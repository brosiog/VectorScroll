import AppKit
import CoreGraphics

/// Global middle-button Vector Scroll.
///
/// Two taps at `.cgSessionEventTap`:
/// - a filtering tap (`.defaultTap`) that can swallow the middle button,
///   other buttons that stop a scroll, and their matching ups;
/// - a listen-only tail tap for pointer motion, so drags always pass through
///   and macOS keeps updating the pointer position. It is enabled only while
///   a gesture is pending or active.
///
/// Gesture decisions live in `ScrollStateMachine`; this class translates
/// `ScrollAction`s into side effects. If the filtering tap cannot be created
/// (permission missing), a listen-only tap is used instead: events pass
/// through and scrolling stays off.
@MainActor
final class EventTapController {
    private let model: SettingsModel
    private var filteringTap: CFMachPort?
    private var filteringSource: CFRunLoopSource?
    private var motionTap: CFMachPort?
    private var motionSource: CFRunLoopSource?
    private var isFilteringTap = false

    private var machine = ScrollStateMachine()
    private var lastPointer: ScrollPoint? // Cocoa coordinates
    private var calculator = ScrollVelocityCalculator()
    private var tickTimer: DispatchSourceTimer?
    private var lastTick: TimeInterval?
    private var latchWorkItem: DispatchWorkItem?
    private var armWorkItem: DispatchWorkItem?
    private var permissionPollTimer: DispatchSourceTimer?
    private let indicator = IndicatorWindow()

    init(model: SettingsModel) {
        self.model = model
    }

    // MARK: Lifecycle

    func start() {
        model.onSettingsChanged = { [weak self] in self?.applyEnabledState() }
        installFilteringTap()
        installMotionTap()
        model.filteringTapAvailable = isFilteringTap
        model.motionTapAvailable = motionTap != nil
        applyEnabledState()
        startPermissionPoll()
    }

    func stop() {
        permissionPollTimer?.cancel()
        permissionPollTimer = nil
        machine.reset()
        stopScrolling()
        for (tap, source) in [(filteringTap, filteringSource), (motionTap, motionSource)] {
            if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
            if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        }
        filteringTap = nil; filteringSource = nil; motionTap = nil; motionSource = nil
        model.filteringTapAvailable = false
        model.motionTapAvailable = false
    }

    private func applyEnabledState() {
        guard model.settings.enabled else {
            machine.reset()
            stopScrolling()
            if let filteringTap { CGEvent.tapEnable(tap: filteringTap, enable: false) }
            if let motionTap { CGEvent.tapEnable(tap: motionTap, enable: false) }
            return
        }
        if let filteringTap { CGEvent.tapEnable(tap: filteringTap, enable: true) }
        setMotionTapEnabled(machine.state != .idle)
    }

    private func setMotionTapEnabled(_ enabled: Bool) {
        guard let motionTap, model.settings.enabled else { return }
        CGEvent.tapEnable(tap: motionTap, enable: enabled)
    }

    // MARK: Tap installation

    private static func mask(_ types: [CGEventType]) -> CGEventMask {
        types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << CGEventMask($1.rawValue)) }
    }

    private func installFilteringTap() {
        let types: [CGEventType] = [
            .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
            .otherMouseDown, .otherMouseUp, .otherMouseDragged, .keyDown,
        ]
        for options in [CGEventTapOptions.defaultTap, .listenOnly] {
            guard let tap = CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .headInsertEventTap,
                options: options,
                eventsOfInterest: Self.mask(types),
                callback: Self.filteringCallback,
                userInfo: Unmanaged.passUnretained(self).toOpaque()
            ) else {
                Self.debugLog("installFilteringTap: \(options == .defaultTap ? "defaultTap" : "listenOnly") created=false")
                continue
            }
            filteringTap = tap
            isFilteringTap = options == .defaultTap
            filteringSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
            if let filteringSource {
                CFRunLoopAddSource(CFRunLoopGetMain(), filteringSource, .commonModes)
                CGEvent.tapEnable(tap: tap, enable: model.settings.enabled)
            }
            Self.debugLog("installFilteringTap: \(options == .defaultTap ? "defaultTap" : "listenOnly") created=true enabled=\(CGEvent.tapIsEnabled(tap: tap)) source=\(filteringSource != nil)")
            model.filteringTapAvailable = isFilteringTap
            return
        }
    }

    /// Buffered, non-blocking: the tap callback must never do file I/O,
    /// or it exceeds the tap timeout and macOS disables the tap. Lines are
    /// flushed from the permission poll (main thread, off the callback path).
    private static let debugBufferLock = NSLock()
    private static var debugBuffer: [String] = []

    private static func debugLog(_ message: String) {
        guard FileManager.default.fileExists(atPath: "/tmp/vectorscroll-debug") else { return }
        debugBufferLock.lock()
        debugBuffer.append("\(Date()) \(message)")
        debugBufferLock.unlock()
    }

    private static func flushDebugLog() {
        debugBufferLock.lock()
        let lines = debugBuffer
        debugBuffer.removeAll()
        debugBufferLock.unlock()
        guard !lines.isEmpty else { return }
        let text = lines.joined(separator: "\n") + "\n"
        if let handle = try? FileHandle(forWritingTo: URL(fileURLWithPath: "/tmp/vectorscroll-debug.log")) {
            handle.seekToEndOfFile()
            handle.write(Data(text.utf8))
            try? handle.close()
        } else {
            try? text.write(toFile: "/tmp/vectorscroll-debug.log", atomically: true, encoding: .utf8)
        }
    }

    /// Grants made in System Settings after launch take effect without a
    /// relaunch: poll trust and, while only a listen-only fallback exists,
    /// tear it down and retry `.defaultTap` (which needs Input Monitoring).
    private func startPermissionPoll() {
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 2, repeating: 2)
        timer.setEventHandler { [weak self] in self?.pollPermissions() }
        permissionPollTimer = timer
        timer.resume()
    }

    private func pollPermissions() {
        Self.flushDebugLog()
        model.refreshPermissions()
        Self.debugLog("poll: isFilteringTap=\(isFilteringTap) filteringTapAvailable=\(model.filteringTapAvailable)")
        guard !isFilteringTap else { return }
        teardownFilteringTap()
        installFilteringTap()
        if isFilteringTap { applyEnabledState() }
    }

    private func teardownFilteringTap() {
        if let filteringSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), filteringSource, .commonModes)
        }
        if let filteringTap { CGEvent.tapEnable(tap: filteringTap, enable: false) }
        filteringTap = nil
        filteringSource = nil
        isFilteringTap = false
    }

    private func installMotionTap() {
        let types: [CGEventType] = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: CGEventTapPlacement(rawValue: 1)!, // tail (push) tap
            options: .listenOnly,
            eventsOfInterest: Self.mask(types),
            callback: Self.motionCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ), let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else { return }
        motionTap = tap
        motionSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: false) // enabled only while pending/active
        model.motionTapAvailable = true
    }

    /// Value-type snapshot of a `CGEvent`, safe to carry across the actor hop.
    struct TapEvent: Sendable {
        let type: CGEventType
        let location: CGPoint
        let unflippedLocation: CGPoint
        let button: Int64
    }

    private enum TapRole { case filtering, motion }

    private static let filteringCallback: CGEventTapCallBack = { _, type, event, refcon in
        dispatch(type, event, refcon, role: .filtering)
    }

    private static let motionCallback: CGEventTapCallBack = { _, type, event, refcon in
        dispatch(type, event, refcon, role: .motion)
    }

    private static func dispatch(_ type: CGEventType, _ event: CGEvent, _ refcon: UnsafeMutableRawPointer?, role: TapRole) -> Unmanaged<CGEvent>? {
        // Our own injected events are recognised on the calling thread and
        // passed through without touching the actor.
        if ScrollInjector.isOurs(event) { return Unmanaged.passUnretained(event) }
        guard let refcon else { return Unmanaged.passUnretained(event) }
        let snapshot = TapEvent(
            type: type,
            location: event.location,
            unflippedLocation: event.unflippedLocation,
            button: event.getIntegerValueField(.mouseEventButtonNumber)
        )
        let controller = Unmanaged<EventTapController>.fromOpaque(refcon).takeUnretainedValue()
        let pass = MainActor.assumeIsolated { controller.handle(snapshot, role: role) }
        return pass ? Unmanaged.passUnretained(event) : nil
    }

    // MARK: Event handling

    /// Returns `true` to pass the event through, `false` to swallow it.
    private func handle(_ e: TapEvent, role: TapRole) -> Bool {
        let type = e.type
        Self.debugLog("raw[\(role)] type=\(type) button=\(e.button) isFiltering=\(isFilteringTap) enabled=\(model.settings.enabled)")

        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            // Never call tapEnable synchronously inside the callback, and
            // never reset the gesture: re-enabling from within the
            // callback re-fires the disable event (observed: 446k events
            // in seconds). Re-enable only the fired tap, asynchronously,
            // and only if it should currently be on.
            let tap = role == .filtering ? filteringTap : motionTap
            let shouldEnable = role == .filtering
                ? (isFilteringTap && model.settings.enabled)
                : (model.settings.enabled && machine.state != .idle)
            if let tap, shouldEnable {
                DispatchQueue.main.async { CGEvent.tapEnable(tap: tap, enable: true) }
            }
            return true
        }

        guard isFilteringTap && model.settings.enabled else { return true }

        machine.mode = model.settings.mode
        machine.deadZonePoints = model.settings.deadZonePoints
        let point = ScrollPoint(x: Double(e.unflippedLocation.x), y: Double(e.unflippedLocation.y))

        let input: ScrollInput
        switch type {
        case .keyDown:
            input = .keyDown
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            lastPointer = point
            input = .motion(point)
        case .otherMouseDown where e.button == 2:
            lastPointer = point
            input = .middleDown(cocoa: point, cg: e.location)
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            input = .buttonDown(e.button)
        case .otherMouseUp where e.button == 2:
            input = .middleUp(cocoa: point)
        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            input = .buttonUp(e.button)
        default:
            return true
        }

        Self.debugLog("handle type=\(type) button=\(e.button) state=\(machine.state) input=\(input)")
        var pass = true
        for action in machine.handle(input) {
            Self.debugLog("  action=\(action) state=\(machine.state)")
            switch action {
            case .passThrough: pass = true
            case .swallow: pass = false
            case .beginPending:
                calculator.reset()
                setMotionTapEnabled(true)
            case .armToggleLatch:
                armToggleLatch()
            case .cancelToggleLatch:
                cancelToggleLatch()
            case .engage:
                engage()
            case .stop:
                stopScrolling()
            case .replayMiddleClick(let cg):
                ScrollInjector.postMiddleClick(at: cg)
            case .armAfterRelease:
                armAfterRelease()
            case .cancelAfterReleaseArm:
                cancelAfterReleaseArm()
            }
        }
        return pass
    }

    // MARK: Scrolling

    /// Toggle mode: a middle press held past `toggleDelayMs` without leaving
    /// the dead zone latches hands-free scrolling, so click-release-then-move
    /// works while a quick click still replays as a plain middle click.
    private func armToggleLatch() {
        cancelToggleLatch()
        guard model.settings.toggleDelayMs > 0 else { return }
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.machine.state == .pending else { return }
            for action in self.machine.latchTimerFired() {
                if action == .engage { self.engage() }
            }
        }
        latchWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(model.settings.toggleDelayMs), execute: item)
    }

    private func cancelToggleLatch() {
        latchWorkItem?.cancel()
        latchWorkItem = nil
    }

    /// Toggle mode: after a quick plain click, keep the anchor armed for
    /// 500 ms so click-release-then-move engages; otherwise disarm.
    private func armAfterRelease() {
        cancelAfterReleaseArm()
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.machine.state == .armed else { return }
            for action in self.machine.afterReleaseTimerFired() {
                if action == .stop { self.stopScrolling() }
            }
        }
        armWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(500), execute: item)
    }

    private func cancelAfterReleaseArm() {
        armWorkItem?.cancel()
        armWorkItem = nil
    }

    private func engage() {
        guard machine.state == .active, let anchor = machine.anchor else { return }
        cancelToggleLatch()
        cancelAfterReleaseArm()
        calculator.reset()
        lastTick = ProcessInfo.processInfo.systemUptime
        if model.settings.showIndicator { indicator.show(atCocoaPoint: CGPoint(x: anchor.x, y: anchor.y)) }
        let timer = DispatchSource.makeTimerSource(queue: .main)
        tickTimer = timer
        timer.schedule(deadline: .now() + 1.0 / 60, repeating: 1.0 / 60)
        timer.setEventHandler { [weak self] in self?.tick() }
        timer.resume()
    }

    private func stopScrolling() {
        cancelToggleLatch()
        cancelAfterReleaseArm()
        tickTimer?.cancel()
        tickTimer = nil
        indicator.hide()
        lastTick = nil
        lastPointer = nil
        setMotionTapEnabled(false)
    }

    private func tick() {
        guard machine.state == .active, let anchor = machine.anchor else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = lastTick.map { now - $0 } ?? 1.0 / 60
        lastTick = now
        let mouse = NSEvent.mouseLocation
        let current = lastPointer ?? ScrollPoint(x: Double(mouse.x), y: Double(mouse.y))
        if model.settings.showIndicator {
            let excess = ScrollVelocityCalculator.excess(
                anchor: anchor, current: current, deadZone: model.settings.deadZonePoints)
            indicator.update(pull: CGPoint(x: excess.x, y: excess.y))
        }
        guard let delta = calculator.nextDelta(anchor: anchor, current: current, elapsed: elapsed, settings: model.settings) else {
            return // back inside the dead zone (or sub-pixel tick); keep the anchor
        }
        Self.debugLog("tick post wheel1=\(delta.wheel1) wheel2=\(delta.wheel2) at=\(eventCGLocation(current))")
        ScrollInjector.postScroll(wheel1: delta.wheel1, wheel2: delta.wheel2, at: eventCGLocation(current))
    }

    private func eventCGLocation(_ point: ScrollPoint) -> CGPoint {
        // Convert a Cocoa point back to CG coordinates using the primary screen.
        guard let primary = NSScreen.screens.first else { return CGPoint(x: point.x, y: point.y) }
        return CGPoint(x: point.x, y: primary.frame.maxY - point.y)
    }
}
