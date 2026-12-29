import AppKit

/// Surface the floating indicator can draw: native glass on macOS 26+,
/// opaque fallback otherwise. Both spring-driven.
@MainActor
protocol IndicatorSurface: NSView {
    func setTarget(_ target: ScrollPoint)
    func reset()
}

/// Native Liquid Glass indicator: `NSGlassEffectView` (.clear, capsule
/// cornerRadius) as the panel's contentView. macOS renders clear,
/// refractive glass only when the panel is the key window (see
/// `IndicatorWindow`); a non-key panel gets an opaque slab.
///
/// The spring stretches the capsule anisotropically: the frame takes
/// the axis-aligned bounding box of the rotated ellipse, and
/// `cornerRadius` stays `min(w, h) / 2`. Taper and rotation are not
/// expressible with a standard shape, so they are dropped.
@available(macOS 26, *)
@MainActor
final class NativeGlassView: NSGlassEffectView, IndicatorSurface {
    static let diameter: CGFloat = 72
    static let fieldSize: CGFloat = 144

    private var spring = LiquidSpring()
    private var tickTimer: Timer?
    private var lastTick: TimeInterval?

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: Self.fieldSize, height: Self.fieldSize))
        cornerRadius = Self.diameter / 2
        style = .clear
        contentView = NSView()
        wantsLayer = true
        setAccessibilityHidden(true)
    }

    required init?(coder: NSCoder) { fatalError() }

    func setTarget(_ target: ScrollPoint) {
        spring.reduceMotion = ProcessInfo.processInfo.environment["VS_REDUCE_MOTION"] == "1"
            || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        guard tickTimer != nil || spring.target != target else { return }
        spring.target = target
        startTicking()
    }

    func reset() {
        spring.reset()
        applySpringState()
        stopTicking()
    }

    private func startTicking() {
        guard tickTimer == nil else { return }
        lastTick = ProcessInfo.processInfo.systemUptime
        tickTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    private func stopTicking() {
        tickTimer?.invalidate()
        tickTimer = nil
        lastTick = nil
    }

    private func tick() {
        spring.reduceMotion = ProcessInfo.processInfo.environment["VS_REDUCE_MOTION"] == "1"
            || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = lastTick.map { now - $0 } ?? 1.0 / 60
        lastTick = now
        spring.advance(to: spring.target, dt: elapsed)
        applySpringState()
        let distance = hypot(spring.target.x - spring.position.x, spring.target.y - spring.position.y)
        if distance < 0.001 && spring.speed < 0.01 { stopTicking() }
    }

    private func applySpringState() {
        let position = spring.position
        let direction = IndicatorGeometry.direction(position)
        let scale = IndicatorGeometry.stretch(for: position)
        let phi = atan2(direction.y, direction.x)
        let cosP = cos(phi), sinP = sin(phi)
        let w = Self.diameter * sqrt(scale.along * scale.along * cosP * cosP
                                      + scale.across * scale.across * sinP * sinP)
        let h = Self.diameter * sqrt(scale.along * scale.along * sinP * sinP
                                      + scale.across * scale.across * cosP * cosP)
        frame = CGRect(x: (Self.fieldSize - w) / 2, y: (Self.fieldSize - h) / 2, width: w, height: h)
        cornerRadius = min(w, h) / 2
    }
}

/// Pre-macOS 26 / Reduce Transparency fallback: hand-drawn dome plus
/// the same rim behaviour.
@MainActor
final class FallbackIndicatorView: NSView, IndicatorSurface {
    private var isDarkAppearance: Bool { effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }
    private let discRadius: CGFloat
    private var spring = LiquidSpring()
    private var tickTimer: Timer?
    private var lastTick: TimeInterval?

    init(frame frameRect: NSRect, discRadius: CGFloat) {
        self.discRadius = discRadius
        super.init(frame: frameRect)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    func setTarget(_ target: ScrollPoint) {
        spring.reduceMotion = ProcessInfo.processInfo.environment["VS_REDUCE_MOTION"] == "1"
            || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        guard tickTimer != nil || spring.target != target else { return }
        spring.target = target
        startTicking()
    }

    func reset() {
        spring.reset()
        needsDisplay = true
        stopTicking()
    }

    private func startTicking() {
        guard tickTimer == nil else { return }
        lastTick = ProcessInfo.processInfo.systemUptime
        tickTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    private func stopTicking() {
        tickTimer?.invalidate()
        tickTimer = nil
        lastTick = nil
    }

    private func tick() {
        spring.reduceMotion = ProcessInfo.processInfo.environment["VS_REDUCE_MOTION"] == "1"
            || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = lastTick.map { now - $0 } ?? 1.0 / 60
        lastTick = now
        spring.advance(to: spring.target, dt: elapsed)
        needsDisplay = true
        let distance = hypot(spring.target.x - spring.position.x, spring.target.y - spring.position.y)
        if distance < 0.001 && spring.speed < 0.01 { stopTicking() }
    }

    override func draw(_ dirtyRect: NSRect) {
        let position = spring.position
        let (ux, uy) = IndicatorGeometry.direction(position)
        let (along, across) = IndicatorGeometry.stretch(for: position)
        let k = min(hypot(position.x, position.y) / IndicatorGeometry.saturationPoints, 1)
        let phi = atan2(uy, ux)
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let discPath = LiquidBlob.ellipsePath(center: center, radius: discRadius, phi: phi, along: along, across: across, k: k)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        discPath.addClip()
        // Opaque (Reduce Transparency): no spectrum bleed-through.
        if let glass = NSGradient(colors: [
            NSColor(calibratedWhite: isDarkAppearance ? 0.55 : 0.96, alpha: 1),
            NSColor(calibratedWhite: isDarkAppearance ? 0.35 : 0.84, alpha: 1),
            NSColor(calibratedWhite: isDarkAppearance ? 0.22 : 0.72, alpha: 1),
        ], atLocations: [0, 0.45, 1], colorSpace: NSColorSpace.deviceRGB) {
            glass.draw(from: CGPoint(x: bounds.minX, y: bounds.maxY), to: CGPoint(x: bounds.minX, y: bounds.minY), options: [.drawsBeforeStartingLocation])
        }
        if let dome = NSGradient(colors: [
            NSColor.white.withAlphaComponent(0.35),
            NSColor.white.withAlphaComponent(0.0),
        ], atLocations: [0, 1], colorSpace: NSColorSpace.deviceRGB) {
            dome.draw(fromCenter: CGPoint(x: center.x - discRadius * 0.36, y: center.y + discRadius * 0.36), radius: discRadius * 0.1,
                      toCenter: CGPoint(x: center.x - discRadius * 0.36, y: center.y + discRadius * 0.36), radius: discRadius * 0.84)
        }
        let rimBase = NSColor.white
        rimBase.withAlphaComponent(0.85).setStroke()
        discPath.lineWidth = 1.25
        discPath.stroke()
        // Rim arc on top of the dome, on the same ellipse.
        if k > 0.02 {
            let arc = LiquidBlob.ellipsePath(center: center, radius: discRadius, phi: phi, along: along, across: across, k: k, halfAngle: 1.2)
            rimBase.withAlphaComponent(min(0.85 + 0.15 * k + 0.3 * IndicatorGeometry.rimGlow(speed: spring.speed), 1)).setStroke()
            arc.lineWidth = 1.25 + 2.5 * k + 0.75 * IndicatorGeometry.rimGlow(speed: spring.speed)
            arc.lineCapStyle = .round
            arc.stroke()
        }
    }
}

/// Rim arc geometry (sampled polyline; NSBezierPath has no arc-segment
/// append for this use).
enum LiquidBlob {
    /// Rotated-ellipse path (Cocoa y-up). `halfAngle == nil` draws the
    /// full closed ellipse; otherwise an arc centred on `phi`.
    static func ellipsePath(center: CGPoint, radius: CGFloat, phi: CGFloat, along: Double, across: Double, k: Double = 1, halfAngle: CGFloat? = nil) -> NSBezierPath {
        let path = NSBezierPath()
        let steps = 48
        // Local parameters around +x; rotated by phi below (see RimView).
        let start = halfAngle.map { -$0 } ?? 0
        let end = halfAngle.map { $0 } ?? 2 * .pi
        for i in 0...steps {
            let t = start + (end - start) * CGFloat(i) / CGFloat(steps)
            // Screen-up taper, as in the glass mask (upper end wider).
            let local = CGPoint(x: radius * CGFloat(along) * cos(t),
                                y: radius * CGFloat(across) * sin(t))
            let rx = local.x * cos(phi) - local.y * sin(phi)
            let ry = local.x * sin(phi) + local.y * cos(phi)
            let taper = 1 + 0.18 * CGFloat(k) * max(-1, min(1, ry / (radius * CGFloat(across))))
            let rotated = CGPoint(x: center.x + rx, y: center.y + ry * taper)
            if i == 0 { path.move(to: rotated) } else { path.line(to: rotated) }
        }
        if halfAngle == nil { path.close() }
        return path
    }
}
