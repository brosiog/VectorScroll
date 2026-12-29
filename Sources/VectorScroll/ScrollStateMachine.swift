import Foundation

/// Pure Vector Scroll gesture logic, independent of CGEvent taps so the
/// transitions can be unit-tested.
///
/// The controller translates `ScrollAction`s into side effects (timers,
/// indicator, injected events, tap enablement) and reports whether the
/// originating event should pass through or be swallowed.
public enum ScrollInput: Equatable, Sendable {
    case middleDown(cocoa: ScrollPoint, cg: CGPoint)
    case buttonDown(Int64)   // any non-middle button
    case buttonUp(Int64)     // any non-middle button
    case middleUp(cocoa: ScrollPoint)
    case keyDown
    case motion(ScrollPoint) // Cocoa coordinates
}

public enum ScrollAction: Equatable, Sendable {
    case passThrough
    case swallow
    case beginPending
    case armToggleLatch
    case cancelToggleLatch
    case engage
    case stop
    case replayMiddleClick(at: CGPoint)
    case armAfterRelease
    case cancelAfterReleaseArm
}

public struct ScrollStateMachine: Sendable {
    public enum State: Equatable, Sendable {
        // `.armed`: released quickly without moving (click already replayed),
        // but a brief window remains in which moving beyond the dead zone
        // still engages — click-release-then-move works like Smart Scroll.
        case idle, pending, armed, active
    }

    public private(set) var state: State = .idle
    /// Current anchor in Cocoa coordinates (pending or active), if any.
    public private(set) var anchor: ScrollPoint?

    public var mode: VectorScrollSettings.Mode = .toggle
    public var deadZonePoints: Double = 10

    private var anchorCG: CGPoint?
    private var swallowedUps: Set<Int64> = []

    public init() {}

    public mutating func reset() {
        state = .idle
        anchor = nil
        anchorCG = nil
        swallowedUps.removeAll()
    }

    private func beyondDeadZone(_ point: ScrollPoint) -> Bool {
        guard let anchor else { return false }
        let excess = ScrollVelocityCalculator.excess(anchor: anchor, current: point, deadZone: deadZonePoints)
        return excess.x != 0 || excess.y != 0
    }

    /// Fired by the controller when the toggle-delay timer elapses. Latches
    /// a still-held middle button into hands-free scrolling.
    public mutating func latchTimerFired() -> [ScrollAction] {
        guard state == .pending else { return [] }
        state = .active
        return [.engage]
    }

    /// Fired when the post-release armed window expires with no motion.
    public mutating func afterReleaseTimerFired() -> [ScrollAction] {
        guard state == .armed else { return [] }
        stopScrolling()
        return [.stop]
    }

    public mutating func handle(_ input: ScrollInput) -> [ScrollAction] {
        switch input {
        case .keyDown:
            // Any key stops an active scroll; the key itself passes through.
            if state == .pending {
                // A key before engagement cancels the toggle latch: a
                // still-held middle button must not latch hands-free
                // scrolling after other input intervened.
                stopScrolling()
                return [.cancelToggleLatch, .passThrough]
            }
            if state == .armed {
                stopScrolling()
                return [.cancelAfterReleaseArm, .passThrough]
            }
            guard state == .active else { return [.passThrough] }
            stopScrolling()
            return [.stop, .passThrough]

        case .motion(let point):
            // Motion always passes through so the system keeps tracking.
            if (state == .pending || state == .armed), beyondDeadZone(point) {
                state = .active
                return [.cancelAfterReleaseArm, .engage, .passThrough]
            }
            return [.passThrough]

        case .buttonDown(let button):
            if state == .pending {
                stopScrolling()
                return [.cancelToggleLatch, .passThrough]
            }
            if state == .armed {
                stopScrolling()
                return [.cancelAfterReleaseArm, .passThrough]
            }
            if state == .active {
                stopScrolling()
                swallowedUps.insert(button)
                return [.stop, .swallow]
            }
            return [.passThrough]

        case .middleDown(let cocoa, let cg):
            if state == .active {
                // A middle press also stops an active scroll.
                stopScrolling()
                swallowedUps.insert(2)
                return [.stop, .swallow]
            }
            state = .pending
            anchor = cocoa
            anchorCG = cg
            swallowedUps.insert(2)
            var actions: [ScrollAction] = [.beginPending, .swallow]
            if mode == .toggle { actions.insert(.armToggleLatch, at: 1) }
            return actions

        case .buttonUp(let button):
            guard swallowedUps.remove(button) != nil else { return [.passThrough] }
            return [.swallow]

        case .middleUp(let point):
            guard swallowedUps.remove(2) != nil else { return [.passThrough] }
            if state == .pending {
                let moved = beyondDeadZone(point)
                if moved, mode == .toggle {
                    state = .active
                    return [.cancelToggleLatch, .engage, .swallow]
                }
                let cg = anchorCG
                if !moved, mode == .toggle, let cg {
                    // Quick plain click: replay it, but stay armed briefly
                    // so click-release-then-move still engages.
                    state = .armed
                    return [.cancelToggleLatch, .swallow, .replayMiddleClick(at: cg), .armAfterRelease]
                }
                stopScrolling()
                var actions: [ScrollAction] = [.cancelToggleLatch, .stop, .swallow]
                if !moved, let cg { actions.append(.replayMiddleClick(at: cg)) }
                return actions
            }
            if state == .active, mode == .hold {
                stopScrolling()
                return [.stop, .swallow]
            }
            return [.swallow]
        }
    }

    private mutating func stopScrolling() {
        state = .idle
        anchor = nil
        anchorCG = nil
    }
}
