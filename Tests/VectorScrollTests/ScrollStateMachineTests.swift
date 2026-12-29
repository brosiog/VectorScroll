import CoreGraphics
import Testing
@testable import VectorScroll

@Suite struct ScrollStateMachineTests {
    private let anchor = ScrollPoint(x: 100, y: 100)
    private let anchorCG = CGPoint(x: 100, y: 980)

    @Test func plainClickReplaysMiddleClick() {
        var m = ScrollStateMachine()
        let down = m.handle(.middleDown(cocoa: anchor, cg: anchorCG))
        #expect(down.contains(.beginPending))
        #expect(down.contains(.armToggleLatch))
        #expect(down.contains(.swallow))
        #expect(m.state == .pending)

        let up = m.handle(.middleUp(cocoa: ScrollPoint(x: 102, y: 102)))
        #expect(up.contains(.replayMiddleClick(at: anchorCG)))
        #expect(up.contains(.armAfterRelease))
        #expect(m.state == .armed)
        #expect(m.afterReleaseTimerFired() == [.stop])
        #expect(m.state == .idle)
    }

    @Test func latchTimerEngagesHeldClickAndReleaseKeepsScrolling() {
        var m = ScrollStateMachine()
        _ = m.handle(.middleDown(cocoa: anchor, cg: anchorCG))
        let fired = m.latchTimerFired()
        #expect(fired == [.engage])
        #expect(m.state == .active)
        // Release after latching must not stop toggle scrolling.
        let up = m.handle(.middleUp(cocoa: anchor))
        #expect(up == [.swallow])
        #expect(m.state == .active)
        // Next press stops it and swallows the click.
        let stop = m.handle(.buttonDown(1))
        #expect(stop.contains(.stop))
        #expect(stop.contains(.swallow))
        #expect(m.state == .idle)
    }

    @Test func latchTimerIsNoOpAfterQuickRelease() {
        var m = ScrollStateMachine()
        _ = m.handle(.middleDown(cocoa: anchor, cg: anchorCG))
        _ = m.handle(.middleUp(cocoa: anchor))
        #expect(m.latchTimerFired() == [])
        #expect(m.state == .armed)
        #expect(m.afterReleaseTimerFired() == [.stop])
        #expect(m.state == .idle)
    }

    @Test func dragBeyondDeadZoneEngagesWhileHeld() {
        var m = ScrollStateMachine()
        _ = m.handle(.middleDown(cocoa: anchor, cg: anchorCG))
        let inside = m.handle(.motion(ScrollPoint(x: 109, y: 109)))
        #expect(inside == [.passThrough])
        #expect(m.state == .pending)
        let outside = m.handle(.motion(ScrollPoint(x: 130, y: 100)))
        #expect(outside.contains(.engage))
        #expect(m.state == .active)
    }

    @Test func keyStopsButPassesThrough() {
        var m = ScrollStateMachine()
        _ = m.handle(.middleDown(cocoa: anchor, cg: anchorCG))
        _ = m.latchTimerFired()
        let actions = m.handle(.keyDown)
        #expect(actions.contains(.stop))
        #expect(actions.contains(.passThrough))
        #expect(m.state == .idle)
    }

    @Test func holdModeReleaseStopsAndNeverArmsLatch() {
        var m = ScrollStateMachine()
        m.mode = .hold
        let down = m.handle(.middleDown(cocoa: anchor, cg: anchorCG))
        #expect(!down.contains(.armToggleLatch))
        _ = m.handle(.motion(ScrollPoint(x: 130, y: 100)))
        #expect(m.state == .active)
        let up = m.handle(.middleUp(cocoa: ScrollPoint(x: 130, y: 100)))
        #expect(up.contains(.stop))
        #expect(m.state == .idle)
    }

    @Test func quickReleaseArmsAndMotionEngages() {
        var m = ScrollStateMachine()
        _ = m.handle(.middleDown(cocoa: anchor, cg: anchorCG))
        let up = m.handle(.middleUp(cocoa: anchor))
        #expect(up.contains(.replayMiddleClick(at: anchorCG)))
        #expect(up.contains(.armAfterRelease))
        #expect(m.state == .armed)
        let motion = m.handle(.motion(ScrollPoint(x: 140, y: 100)))
        #expect(motion.contains(.engage))
        #expect(m.state == .active)
    }

    @Test func armedWindowExpiresToIdle() {
        var m = ScrollStateMachine()
        _ = m.handle(.middleDown(cocoa: anchor, cg: anchorCG))
        _ = m.handle(.middleUp(cocoa: anchor))
        #expect(m.state == .armed)
        #expect(m.afterReleaseTimerFired() == [.stop])
        #expect(m.state == .idle)
        #expect(m.afterReleaseTimerFired() == [])
    }

    @Test func buttonDownCancelsArmedAndPassesThrough() {
        var m = ScrollStateMachine()
        _ = m.handle(.middleDown(cocoa: anchor, cg: anchorCG))
        _ = m.handle(.middleUp(cocoa: anchor))
        let actions = m.handle(.buttonDown(1))
        #expect(actions.contains(.passThrough))
        #expect(!actions.contains(.swallow))
        #expect(m.state == .idle)
    }

    @Test func holdModeQuickReleaseStopsWithoutArming() {
        var m = ScrollStateMachine()
        m.mode = .hold
        _ = m.handle(.middleDown(cocoa: anchor, cg: anchorCG))
        let up = m.handle(.middleUp(cocoa: anchor))
        #expect(!up.contains(.armAfterRelease))
        #expect(m.state == .idle)
    }

    @Test func unmatchedUpsPassThrough() {
        var m = ScrollStateMachine()
        #expect(m.handle(.middleUp(cocoa: anchor)) == [.passThrough])
        #expect(m.handle(.buttonUp(1)) == [.passThrough])
        #expect(m.handle(.buttonDown(1)) == [.passThrough])
    }

    @Test func swallowedStopUpIsSwallowed() {
        var m = ScrollStateMachine()
        _ = m.handle(.middleDown(cocoa: anchor, cg: anchorCG))
        _ = m.latchTimerFired()
        _ = m.handle(.buttonDown(1)) // stop-click, swallowed
        #expect(m.handle(.buttonUp(1)) == [.swallow])
        #expect(m.handle(.buttonUp(1)) == [.passThrough]) // second up is a real event
    }

    @Test func keyDuringPendingCancelsLatch() {
        var m = ScrollStateMachine()
        _ = m.handle(.middleDown(cocoa: anchor, cg: anchorCG))
        let actions = m.handle(.keyDown)
        #expect(actions.contains(.cancelToggleLatch))
        #expect(actions.contains(.passThrough))
        #expect(m.state == .idle)
        #expect(m.latchTimerFired().isEmpty) // latch must not fire after cancel
    }

    @Test func buttonDownDuringPendingCancelsLatch() {
        var m = ScrollStateMachine()
        _ = m.handle(.middleDown(cocoa: anchor, cg: anchorCG))
        let actions = m.handle(.buttonDown(1))
        #expect(actions.contains(.cancelToggleLatch))
        #expect(actions.contains(.passThrough))
        #expect(m.state == .idle)
    }
}
