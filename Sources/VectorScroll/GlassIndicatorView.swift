import AppKit

/// The anchor indicator as one reusable view, used by the floating
/// `IndicatorWindow` and by the `--show-stage` verification harness.
///
/// macOS 26+: a real `NSGlassEffectView` — `style = .regular` (legibility
/// over a busy backdrop, per HIG), `tintColor = nil` so the system applies
/// the user's Liquid Glass look (`NSGlassTintAmount`) and Reduce
/// Transparency automatically, `effectIsInteractive` on macOS 27+. The
/// glass itself is anisotropically stretched by a `LiquidSpring`, so the
/// refraction stretches with it. `NSGlassEffectView` caps `cornerRadius`
/// (~0.4× width), so a circular `CAShapeLayer` mask clips the rounded
/// square to the mockup's disc.
///
/// Pre-macOS 26: a hand-drawn dome fallback, driven by the same spring.
@MainActor
final class GlassIndicatorView: NSView {
    /// Resting disc diameter (mockup ball size).
    let diameter: CGFloat
    /// Glass view bounds. The disc mask is clipped to layer bounds, so the
    /// field must exceed the stretched pill (1.65× diameter) with margin.
    let fieldSize: CGFloat = 96
    private var glass: NSView?
    private var glassMask: CAShapeLayer?
    private var rim: RimView?
    private var fallback: FallbackIndicatorView?
    private var spring = LiquidSpring()
    private var tickTimer: Timer?
    private var lastTick: TimeInterval?

    init(diameter: CGFloat = 48) {
        self.diameter = diameter
        super.init(frame: NSRect(x: 0, y: 0, width: fieldSize, height: fieldSize))
        wantsLayer = true
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = fieldSize / 2 // glass surface is a disc; the mask then clips it to the pill
            glass.style = .regular
            glass.tintColor = nil // follow System Settings > Liquid Glass
            if #available(macOS 27.0, *) { glass.effectIsInteractive = true }
            glass.frame = bounds
            glass.wantsLayer = true
            let mask = CAShapeLayer()
            mask.fillColor = NSColor.white.cgColor
            mask.path = CGPath(ellipseIn: CGRect(
                x: (fieldSize - diameter) / 2, y: (fieldSize - diameter) / 2,
                width: diameter, height: diameter), transform: nil)
            glass.layer?.mask = mask
            glassMask = mask
            let rim = RimView(frame: bounds, discRadius: diameter / 2 - 1.5)
            glass.contentView = rim
            addSubview(glass)
            self.glass = glass
            self.rim = rim
        } else {
            let fallback = FallbackIndicatorView(frame: bounds, discRadius: diameter / 2 - 1.5)
            addSubview(fallback)
            self.fallback = fallback
        }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    /// Set the spring target (excess pull in points, Cocoa y-up). The
    /// 60 Hz driver advances the spring and re-renders; calling this only
    /// retargets, so it is safe from any 60 Hz tick source.
    func setTarget(_ target: ScrollPoint) {
        spring.reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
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
            Task { @MainActor in self?.tick() }
        }
    }

    private func stopTicking() {
        tickTimer?.invalidate()
        tickTimer = nil
        lastTick = nil
    }

    private func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = lastTick.map { now - $0 } ?? 1.0 / 60
        lastTick = now
        spring.advance(to: spring.target, dt: elapsed)
        applySpringState()
    }

    private func applySpringState() {
        let position = spring.position
        let (along, across) = IndicatorGeometry.stretch(for: position)
        // Deform the container layer, not the glass's own layer:
        // NSGlassEffectView composites its surface in its view bounds and
        // ignores its layer's affine transform (verified empirically).
        // Scaling the container stretches the glass disc and its
        // refraction together, which is the mockup's pill.
        // Deform the disc mask into a rotated ellipse. NSGlassEffectView
        // composites its surface from its view bounds and ignores layer
        // affine transforms on itself and on ancestors (verified
        // empirically), but its layer mask clips the rendered surface —
        // so the pill is produced by the mask, with the glass re-sampling
        // refraction inside the clipped ellipse.
        if #available(macOS 26.0, *), let glass = glass as? NSGlassEffectView, let mask = glassMask {
            let (ux, uy) = IndicatorGeometry.direction(position)
            let theta = atan2(-uy, ux) // layer coordinates are y-down
            // Long axis initially along +x (layer space), then rotated by theta.
            let rect = CGRect(x: (fieldSize - diameter * along) / 2,
                              y: (fieldSize - diameter * across) / 2,
                              width: diameter * along, height: diameter * across)
            var rotation = CGAffineTransform(translationX: fieldSize / 2, y: fieldSize / 2)
                .rotated(by: theta)
                .translatedBy(x: -fieldSize / 2, y: -fieldSize / 2)
            mask.path = CGPath(ellipseIn: rect, transform: &rotation)
            glass.layer?.setNeedsDisplay()
        }
        rim?.render(position: position, speed: spring.speed)
        fallback?.render(position: position, speed: spring.speed)
    }
}

/// Rim-only content inside the glass: the glass supplies refraction and
/// shading; this draws the quiet base rim plus a leading-edge arc that
/// brightens with stretch and spring speed (adaptive rim illumination).
final class RimView: NSView {
    private let discRadius: CGFloat
    private var position: ScrollPoint = .init(x: 0, y: 0)
    private var speed: Double = 0

    init(frame: NSRect, discRadius: CGFloat) {
        self.discRadius = discRadius
        super.init(frame: frame)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    func render(position: ScrollPoint, speed: Double) {
        self.position = position
        self.speed = speed
        needsDisplay = true
    }

    override var intrinsicContentSize: NSSize { .zero }

    override func draw(_ dirtyRect: NSRect) {
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let radius = discRadius
        let (ux, uy) = IndicatorGeometry.direction(position)
        let k = min(hypot(position.x, position.y) / IndicatorGeometry.saturationPoints, 1)
        let glow = IndicatorGeometry.rimGlow(speed: speed)
        // Bright rim in both appearances, per the mockup; the glass
        // material itself adapts luminance to the backdrop.
        NSColor.white.withAlphaComponent(0.55 + 0.25 * k + 0.2 * glow).setStroke()
        let rim = NSBezierPath(ovalIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        rim.lineWidth = 1.25
        rim.stroke()
        if k > 0.02 || glow > 0.05 {
            let arc = LiquidBlob.arcPath(center: center, radius: radius, phi: atan2(uy, ux), halfAngle: 0.9)
            NSColor.white.withAlphaComponent(min(0.55 + 0.45 * k + 0.3 * glow, 1)).setStroke()
            arc.lineWidth = 1.25 + 1.25 * k + 0.75 * glow
            arc.lineCapStyle = .round
            arc.stroke()
        }
    }
}

/// Pre-macOS 26 fallback: hand-drawn dome plus the same rim behaviour.
final class FallbackIndicatorView: NSView {
    private let discRadius: CGFloat
    private var position: ScrollPoint = .init(x: 0, y: 0)
    private var speed: Double = 0

    init(frame: NSRect, discRadius: CGFloat) {
        self.discRadius = discRadius
        super.init(frame: frame)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    func render(position: ScrollPoint, speed: Double) {
        self.position = position
        self.speed = speed
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let s = discRadius * 2 + 2
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let discPath = NSBezierPath(ovalIn: CGRect(
            x: center.x - discRadius - 1, y: center.y - discRadius - 1, width: s, height: s))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        discPath.addClip()
        if let glass = NSGradient(colors: [
            NSColor.white.withAlphaComponent(0.28),
            NSColor(calibratedWhite: 0.35, alpha: 0.45),
            NSColor(calibratedWhite: 0.12, alpha: 0.55),
        ], atLocations: [0, 0.45, 1], colorSpace: NSColorSpace.deviceRGB) {
            glass.draw(from: CGPoint(x: bounds.minX, y: bounds.maxY), to: CGPoint(x: bounds.minX, y: bounds.minY), options: [])
        }
        if let dome = NSGradient(colors: [
            NSColor.white.withAlphaComponent(0.55),
            NSColor.white.withAlphaComponent(0.0),
        ], atLocations: [0, 1], colorSpace: NSColorSpace.deviceRGB) {
            dome.draw(fromCenter: CGPoint(x: center.x - s * 0.18, y: center.y + s * 0.18), radius: s * 0.05,
                      toCenter: CGPoint(x: center.x - s * 0.18, y: center.y + s * 0.18), radius: s * 0.42)
        }
        NSColor.white.withAlphaComponent(0.85).setStroke()
        discPath.lineWidth = 1.25
        discPath.stroke()
        // Reuse the rim arc on top of the dome.
        let radius = discRadius
        let (ux, uy) = IndicatorGeometry.direction(position)
        let k = min(hypot(position.x, position.y) / IndicatorGeometry.saturationPoints, 1)
        if k > 0.02 {
            let arc = LiquidBlob.arcPath(center: center, radius: radius, phi: atan2(uy, ux), halfAngle: 0.9)
            NSColor.white.withAlphaComponent(0.55 + 0.45 * k).setStroke()
            arc.lineWidth = 1.25 + 1.25 * k
            arc.lineCapStyle = .round
            arc.stroke()
        }
    }
}

/// Rim arc geometry (sampled polyline; NSBezierPath has no arc-segment
/// append for this use).
enum LiquidBlob {
    static func arcPath(center: CGPoint, radius: CGFloat, phi: CGFloat, halfAngle: CGFloat) -> NSBezierPath {
        let path = NSBezierPath()
        let steps = 12
        for i in 0...steps {
            let angle = phi - halfAngle + (2 * halfAngle) * CGFloat(i) / CGFloat(steps)
            let point = CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
            if i == 0 { path.move(to: point) } else { path.line(to: point) }
        }
        return path
    }
}
