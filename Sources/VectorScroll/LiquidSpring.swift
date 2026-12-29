import Foundation

/// 2-D spring-damper tracking a target excess-pull vector (points, Cocoa y-up).
///
/// Liquid Glass motion is fluid with overshoot, not a linear lerp: the
/// indicator lags the pointer, stretches past the target, then settles.
/// Semi-implicit Euler integration, stable at 60 Hz ticks and immune to
/// run-loop stalls via the dt clamp. Reduce Motion maps to critical
/// damping (ζ = 1): prompt, no overshoot, no stretch flourish.
public struct LiquidSpring: Sendable {
    public var stiffness: Double = 180   // N/m-like; ω = sqrt(k/m) ≈ 13.4 rad/s
    public var dampingRatio: Double = 0.55 // underdamped → visible overshoot
    public var mass: Double = 1
    public var reduceMotion: Bool = false

    public private(set) var position: ScrollPoint = .init(x: 0, y: 0)
    public private(set) var velocity: ScrollPoint = .init(x: 0, y: 0)
    public var target: ScrollPoint = .init(x: 0, y: 0)

    public init() {}

    /// Speed of the spring position (pt/s) — drives rim illumination.
    public var speed: Double { hypot(velocity.x, velocity.y) }

    /// Advance one step toward `newTarget`. Returns the new position.
    @discardableResult
    public mutating func advance(to newTarget: ScrollPoint, dt: TimeInterval) -> ScrollPoint {
        target = newTarget
        let step = min(max(dt, 0), 1.0 / 30) // stall-proof: never integrate >33 ms
        let zeta = reduceMotion ? 1.0 : dampingRatio
        let damping = 2 * zeta * sqrt(stiffness * mass)
        for axis in 0..<2 {
            let p = axis == 0 ? position.x : position.y
            let v = axis == 0 ? velocity.x : velocity.y
            let t = axis == 0 ? target.x : target.y
            let accel = (-stiffness * (p - t) - damping * v) / mass
            let newV = v + accel * step
            let newP = p + newV * step
            if axis == 0 { velocity.x = newV; position.x = newP }
            else { velocity.y = newV; position.y = newP }
        }
        return position
    }

    public mutating func reset() {
        position = .init(x: 0, y: 0)
        velocity = .init(x: 0, y: 0)
        target = .init(x: 0, y: 0)
    }
}

/// Pure stretch/illumination mapping from a spring position to glass
/// deformation. Saturation at 40 pt of excess: beyond it the glass is a
/// 1.65 : 0.85 pill (≈1.94 : 1), matching the mockup's Fast Scroll state.
public enum IndicatorGeometry {
    public static let saturationPoints: Double = 40
    public static let maxAlongScale: Double = 1.65
    public static let minAcrossScale: Double = 0.85 // mockup pill width ≈ 55% of height

    /// (along, across) scale factors for a pull vector. Identity at zero.
    public static func stretch(for pull: ScrollPoint) -> (along: Double, across: Double) {
        let k = min(hypot(pull.x, pull.y) / saturationPoints, 1)
        return (1 + (maxAlongScale - 1) * k, 1 - (1 - minAcrossScale) * k)
    }

    /// Rim glow 0...1 from spring speed; brightens while the glass is moving.
    public static func rimGlow(speed: Double) -> Double {
        min(speed / 400, 1)
    }

    /// Unit pull direction; (0, 1) when idle.
    public static func direction(_ pull: ScrollPoint) -> (x: Double, y: Double) {
        let mag = hypot(pull.x, pull.y)
        guard mag > 0.01 else { return (0, 1) }
        return (pull.x / mag, pull.y / mag)
    }
}
