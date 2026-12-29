import Testing
@testable import VectorScroll

@Suite struct ScrollMathTests {
    private let dt = 1.0 / 60

    @Test func insideDeadZoneProducesNoDelta() {
        var calc = ScrollVelocityCalculator()
        var settings = VectorScrollSettings()
        settings.deadZonePoints = 10
        #expect(calc.nextDelta(anchor: ScrollPoint(x: 100, y: 100), current: ScrollPoint(x: 109, y: 109), elapsed: dt, settings: settings) == nil)
        #expect(calc.nextDelta(anchor: ScrollPoint(x: 100, y: 100), current: ScrollPoint(x: 100, y: 100), elapsed: dt, settings: settings) == nil)
    }

    @Test func deadZoneIsPerAxis() {
        var calc = ScrollVelocityCalculator()
        var settings = VectorScrollSettings()
        settings.deadZonePoints = 10
        // x inside dead zone, y outside: only vertical scrolls.
        let delta = calc.nextDelta(anchor: ScrollPoint(x: 0, y: 0), current: ScrollPoint(x: 5, y: 60), elapsed: dt, settings: settings)
        #expect(delta != nil)
        #expect(delta?.wheel2 == 0)
        #expect((delta?.wheel1 ?? 0) > 0)
    }

    @Test func pointerUpGivesPositiveWheel1PointerRightGivesNegativeWheel2() {
        var settings = VectorScrollSettings()
        settings.deadZonePoints = 0
        var up = ScrollVelocityCalculator()
        let upDelta = up.nextDelta(anchor: ScrollPoint(x: 0, y: 0), current: ScrollPoint(x: 0, y: 60), elapsed: dt, settings: settings)
        #expect((upDelta?.wheel1 ?? 0) > 0)
        var right = ScrollVelocityCalculator()
        let rightDelta = right.nextDelta(anchor: ScrollPoint(x: 0, y: 0), current: ScrollPoint(x: 60, y: 0), elapsed: dt, settings: settings)
        #expect((rightDelta?.wheel2 ?? 0) < 0)
        var down = ScrollVelocityCalculator()
        let downDelta = down.nextDelta(anchor: ScrollPoint(x: 0, y: 0), current: ScrollPoint(x: 0, y: -60), elapsed: dt, settings: settings)
        #expect((downDelta?.wheel1 ?? 0) < 0)
    }

    @Test func reverseFlagsFlipAxesIndependently() {
        var settings = VectorScrollSettings()
        settings.deadZonePoints = 0
        settings.reverseVertical = true
        var calc = ScrollVelocityCalculator()
        let delta = calc.nextDelta(anchor: ScrollPoint(x: 0, y: 0), current: ScrollPoint(x: 0, y: 60), elapsed: dt, settings: settings)
        #expect((delta?.wheel1 ?? 0) < 0)
        settings.reverseVertical = false
        settings.reverseHorizontal = true
        var calc2 = ScrollVelocityCalculator()
        let delta2 = calc2.nextDelta(anchor: ScrollPoint(x: 0, y: 0), current: ScrollPoint(x: 60, y: 0), elapsed: dt, settings: settings)
        #expect((delta2?.wheel2 ?? 0) > 0)
    }

    @Test func sensitivityScalesVelocityPerAxis() {
        var settings = VectorScrollSettings()
        settings.deadZonePoints = 0
        settings.verticalSensitivity = 1
        settings.horizontalSensitivity = 4
        var fastH = ScrollVelocityCalculator()
        let h = fastH.nextDelta(anchor: ScrollPoint(x: 0, y: 0), current: ScrollPoint(x: 120, y: 0), elapsed: dt, settings: settings)
        settings.horizontalSensitivity = 0.25
        var slowH = ScrollVelocityCalculator()
        let slow = slowH.nextDelta(anchor: ScrollPoint(x: 0, y: 0), current: ScrollPoint(x: 120, y: 0), elapsed: dt, settings: settings)
        // 4x vs 0.25x is a 16:1 ratio; allow one rounding step of slack.
        #expect(abs(Double(h?.wheel2 ?? 0) - 16 * Double(slow?.wheel2 ?? 0)) <= 1)
    }

    @Test func fractionalPixelsAccumulateInsteadOfStepping() {
        // 1 pt beyond a 0 dead zone at sensitivity 0.25 → ~0.04 px/tick.
        // A single tick must emit 0, but 60 ticks must emit a few pixels.
        var settings = VectorScrollSettings()
        settings.deadZonePoints = 0
        settings.verticalSensitivity = 0.25
        var calc = ScrollVelocityCalculator()
        // A single tick rounds to zero and must post nothing (nil), not (0, 0).
        let first = calc.nextDelta(anchor: ScrollPoint(x: 0, y: 0), current: ScrollPoint(x: 0, y: 1), elapsed: dt, settings: settings)
        #expect(first == nil)
        var total = 0
        for _ in 1..<60 {
            if let d = calc.nextDelta(anchor: ScrollPoint(x: 0, y: 0), current: ScrollPoint(x: 0, y: 1), elapsed: dt, settings: settings) {
                total += Int(d.wheel1)
            }
        }
        #expect(total > 0)
        #expect(total <= 3)
    }

    @Test func velocityIsCapped() {
        var settings = VectorScrollSettings()
        settings.deadZonePoints = 0
        settings.verticalSensitivity = 4
        var calc = ScrollVelocityCalculator()
        let delta = calc.nextDelta(anchor: ScrollPoint(x: 0, y: 0), current: ScrollPoint(x: 0, y: 10_000), elapsed: dt, settings: settings)
        #expect(delta?.wheel1 == Int32(VectorScrollSettings.maxVelocityPxPerSecond / 60))
    }

    @Test func excessSubtractsDeadZone() {
        let e = ScrollVelocityCalculator.excess(anchor: ScrollPoint(x: 0, y: 0), current: ScrollPoint(x: 15, y: -5), deadZone: 10)
        #expect(e == ScrollPoint(x: 5, y: 0))
    }

    @Test func settingsSanitizeOutOfRangeValues() {
        var settings = VectorScrollSettings()
        settings.verticalSensitivity = 99
        settings.horizontalSensitivity = 0
        settings.deadZonePoints = -4
        settings.sanitized()
        #expect(settings.verticalSensitivity == 4)
        #expect(settings.horizontalSensitivity == 0.25)
        #expect(settings.deadZonePoints == 0)
    }
}
