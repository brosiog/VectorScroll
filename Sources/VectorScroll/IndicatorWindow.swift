import AppKit

/// Borderless windows cannot become key unless this is overridden.
final class KeyableWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// Non-activating floating anchor marker shown while Vector Scroll is
/// engaged. Clicks pass through (`ignoresMouseEvents`), but the panel
/// becomes the key window on engage and resigns on release: macOS
/// renders clear, refractive `NSGlassEffectView` glass only in a key
/// window — a non-key panel gets an opaque frost slab. Cocoa
/// coordinates (bottom-left origin).
@MainActor
final class IndicatorWindow {
    private let window: KeyableWindow
    private var surface: (any IndicatorSurface)?
    private var lastPull: ScrollPoint = .init(x: 0, y: 0)
    private static let windowSize: CGFloat = 144

    init() {
        window = KeyableWindow(
            contentRect: NSRect(x: 0, y: 0, width: Self.windowSize, height: Self.windowSize),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(refreshSurface),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        refreshSurface()
    }

    deinit {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    @objc private func refreshSurface() {
        let opaque = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
            || ProcessInfo.processInfo.environment["VS_REDUCE_TRANSPARENCY"] == "1"
        if #available(macOS 26, *), !opaque {
            guard !(surface is NativeGlassView) else { return }
        } else {
            guard !(surface is FallbackIndicatorView) else { return }
        }
        let next: any IndicatorSurface
        if #available(macOS 26, *), !opaque {
            next = NativeGlassView()
        } else {
            next = FallbackIndicatorView(frame: NSRect(x: 0, y: 0, width: Self.windowSize, height: Self.windowSize), discRadius: 34.5)
        }
        next.frame = NSRect(x: 0, y: 0, width: Self.windowSize, height: Self.windowSize)
        next.setTarget(lastPull)
        window.contentView = next
        surface = next
    }

    func show(atCocoaPoint point: CGPoint) {
        refreshSurface()
        // Accessory (menu-bar) apps cannot become active or key; the
        // glass only renders clear in a key window. Promote for the
        // engagement, demote again in hide().
        let promoted = NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
        window.setFrameOrigin(CGPoint(x: point.x - Self.windowSize / 2, y: point.y - Self.windowSize / 2))
        window.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
        if ProcessInfo.processInfo.environment["VS_DEBUG_FOCUS"] == "1" {
            NSLog("VectorScroll: show policy promoted=\(promoted) now=\(NSApplication.shared.activationPolicy().rawValue)")
        }
        debugFocus("show")
    }

    /// Excess vector beyond the dead zone (Cocoa points, y up). Retargets
    /// the surface's spring; rendering advances on its own 60 Hz timer.
    func update(pull: CGPoint) {
        lastPull = ScrollPoint(x: Double(pull.x), y: Double(pull.y))
        surface?.setTarget(lastPull)
    }

    func hide() {
        surface?.reset()
        window.resignKey()
        window.orderOut(nil)
        NSApplication.shared.setActivationPolicy(.accessory)
        debugFocus("hide")
    }

    private func debugFocus(_ event: String) {
        guard ProcessInfo.processInfo.environment["VS_DEBUG_FOCUS"] == "1" else { return }
        // Key state lands asynchronously; read it after WindowServer settles.
        // Strong capture on purpose: hide() may drop the last other ref.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            NSLog("VectorScroll: indicator \(event) key=\(self.window.isKeyWindow) appKey=\(NSApplication.shared.keyWindow?.windowNumber as Any) ignoresMouse=\(self.window.ignoresMouseEvents) appActive=\(NSApplication.shared.isActive)")
        }
    }
}
