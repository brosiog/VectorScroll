import Testing
@testable import VectorScroll

@Suite struct LiquidSpringTests {
    private let dt = 1.0 / 60

    private func run(_ spring: inout LiquidSpring, to target: ScrollPoint, seconds: Double) -> [ScrollPoint] {
        var positions: [ScrollPoint] = []
        let steps = Int(seconds / dt)
        for _ in 0..<steps { positions.append(spring.advance(to: target, dt: dt)) }
        return positions
    }

    @Test func settlesAtTarget() {
        var spring = LiquidSpring()
        _ = run(&spring, to: .init(x: 30, y: 40), seconds: 2)
        #expect(abs(spring.position.x - 30) < 0.5)
        #expect(abs(spring.position.y - 40) < 0.5)
        #expect(spring.speed < 5)
    }

    @Test func underdampedSpringOvershoots() {
        var spring = LiquidSpring()
        spring.dampingRatio = 0.55
        let positions = run(&spring, to: .init(x: 40, y: 0), seconds: 1.5)
        let peak = positions.map(\.x).max() ?? 0
        #expect(peak > 44) // overshoot past 40
    }

    @Test func reduceMotionCriticallyDampedNoOvershoot() {
        var spring = LiquidSpring()
        spring.reduceMotion = true
        let positions = run(&spring, to: .init(x: 40, y: 0), seconds: 1.5)
        #expect(positions.allSatisfy { $0.x <= 40.001 })
        #expect(abs(spring.position.x - 40) < 0.5)
    }

    @Test func hugeDtIsClampedAndStable() {
        var spring = LiquidSpring()
        _ = spring.advance(to: .init(x: 100, y: 0), dt: 10)
        #expect(spring.position.x.isFinite)
        #expect(spring.position.x < 200) // one clamped step, not a burst
    }

    @Test func velocityIsNonZeroMidFlight() {
        var spring = LiquidSpring()
        _ = run(&spring, to: .init(x: 40, y: 0), seconds: 0.1)
        #expect(spring.speed > 50)
    }

    @Test func stretchMonotonicAndSaturates() {
        #expect(IndicatorGeometry.stretch(for: .init(x: 0, y: 0)) == (1, 1))
        let small = IndicatorGeometry.stretch(for: .init(x: 0, y: 10))
        let large = IndicatorGeometry.stretch(for: .init(x: 0, y: 40))
        let beyond = IndicatorGeometry.stretch(for: .init(x: 0, y: 10_000))
        #expect(small.along > 1 && small.along < large.along)
        #expect(large.along == IndicatorGeometry.maxAlongScale)
        #expect(large.across == IndicatorGeometry.minAcrossScale)
        #expect(beyond == large)
        #expect(large.along / large.across > 1.9) // 1.65/0.85 ≈ 1.94:1 pill at saturation
    }

    @Test func rimGlowScalesWithSpeedAndCaps() {
        #expect(IndicatorGeometry.rimGlow(speed: 0) == 0)
        #expect(IndicatorGeometry.rimGlow(speed: 200) == 0.5)
        #expect(IndicatorGeometry.rimGlow(speed: 10_000) == 1)
    }

    @Test func directionIdleIsUp() {
        #expect(IndicatorGeometry.direction(.init(x: 0, y: 0)) == (0, 1))
        #expect(IndicatorGeometry.direction(.init(x: 3, y: 4)) == (0.6, 0.8))
    }
}
