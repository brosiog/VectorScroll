import AppKit
import Foundation

/// One point in Cocoa coordinates (origin bottom-left, y up), as reported by
/// `CGEvent.unflippedLocation` and `NSEvent.mouseLocation`.
public struct ScrollPoint: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public init(x: Double, y: Double) { self.x = x; self.y = y }
}

/// User-facing Vector Scroll settings. All values are clamped on write so a
/// corrupt or hand-edited defaults entry can never produce a wild scroll rate.
public struct VectorScrollSettings: Equatable, Codable, Sendable {
    public enum Mode: String, Equatable, Codable, Sendable {
        case toggle  // click once to start; any mouse button or key stops
        case hold    // scroll only while the middle button is held
    }

    public var enabled: Bool = true
    public var mode: Mode = .toggle
    public var verticalSensitivity: Double = 1.0     // 0.25...4.0
    public var horizontalSensitivity: Double = 1.0   // 0.25...4.0
    public var deadZonePoints: Double = 10           // 0...30, per axis
    public var toggleDelayMs: Int = 200              // 0...1000; hold this long to latch toggle scrolling
    public var reverseVertical: Bool = false
    public var reverseHorizontal: Bool = false
    public var showIndicator: Bool = true
    public var openSettingsOnLaunch: Bool = true

    public init() {}

    public static let defaults = VectorScrollSettings()

    /// Distance from the anchor (pt) that maps to one px/s of scroll velocity
    /// at sensitivity 1.0. 10 pt beyond the dead zone → 100 px/s; 200 pt → 2000 px/s.
    public static let pixelsPerSecondPerPoint = 10.0
    /// Hard cap so a pointer flung across a large display cannot teleport.
    public static let maxVelocityPxPerSecond = 6_000.0

    public mutating func sanitized() {
        verticalSensitivity = min(4, max(0.25, verticalSensitivity))
        horizontalSensitivity = min(4, max(0.25, horizontalSensitivity))
        deadZonePoints = min(30, max(0, deadZonePoints))
        toggleDelayMs = min(1000, max(0, toggleDelayMs))
    }
}

/// Cocoa (y-up) point → CG (top-left origin) point. Both coordinate
/// systems share the primary display's origin; only the y axis flips,
/// by the primary display's height. `NSScreen.screens.first` is the
/// primary display by definition, so this is correct on any display.
public enum ScreenCoordinateConverter {
    public static func cg(fromCocoa point: ScrollPoint) -> CGPoint {
        guard let primary = NSScreen.screens.first else { return CGPoint(x: point.x, y: point.y) }
        return CGPoint(x: point.x, y: primary.frame.maxY - point.y)
    }
}

/// Pure conversion from pointer displacement to scroll-wheel deltas.
///
/// Sign convention (Cocoa coordinates, y up), matching the behaviour of the
/// reference implementations: pointer moving up → positive `wheel1`;
/// pointer moving right → negative `wheel2`. The reverse flags flip an axis.
///
/// Fractional pixels are carried in `remainder` so slow speeds do not step.
public struct ScrollVelocityCalculator: Sendable {
    // Fractional pixels carried between ticks, in wheel-delta domain
    // (remainderVertical feeds wheel1, remainderHorizontal feeds wheel2).
    private var remainderVertical: Double = 0
    private var remainderHorizontal: Double = 0

    public init() {}

    public mutating func reset() {
        remainderVertical = 0
        remainderHorizontal = 0
    }

    /// Displacement beyond the dead zone, per axis. Zero on an axis whose
    /// displacement is inside the dead zone.
    public static func excess(anchor: ScrollPoint, current: ScrollPoint, deadZone: Double) -> ScrollPoint {
        func excess(_ d: Double) -> Double {
            guard abs(d) > deadZone else { return 0 }
            return d - (d > 0 ? deadZone : -deadZone)
        }
        return ScrollPoint(x: excess(current.x - anchor.x), y: excess(current.y - anchor.y))
    }

    /// Wheel deltas for one tick, or `nil` when the pointer is inside the dead
    /// zone on both axes (nothing to scroll).
    public mutating func nextDelta(
        anchor: ScrollPoint,
        current: ScrollPoint,
        elapsed: TimeInterval,
        settings: VectorScrollSettings
    ) -> (wheel1: Int32, wheel2: Int32)? {
        let e = Self.excess(anchor: anchor, current: current, deadZone: settings.deadZonePoints)
        guard e.x != 0 || e.y != 0 else { return nil }

        let dt = min(max(elapsed, 0), 0.05) // ignore a stalled run loop, don't burst
        let scale = VectorScrollSettings.pixelsPerSecondPerPoint * dt
        let cap = VectorScrollSettings.maxVelocityPxPerSecond * dt

        let vy = min(max(e.y * settings.verticalSensitivity * scale, -cap), cap)
        let vx = min(max(e.x * settings.horizontalSensitivity * scale, -cap), cap)
        remainderVertical += vy * (settings.reverseVertical ? -1 : 1)
        // Pointer right (vx > 0) must scroll left: negative wheel2.
        remainderHorizontal += -vx * (settings.reverseHorizontal ? -1 : 1)

        let wheel1 = Int32(remainderVertical.rounded())
        let wheel2 = Int32(remainderHorizontal.rounded())
        remainderVertical -= Double(wheel1)
        remainderHorizontal -= Double(wheel2)
        // Fractional pixels stay banked; a zero-rounded tick posts nothing.
        guard wheel1 != 0 || wheel2 != 0 else { return nil }
        return (wheel1, wheel2)
    }
}
