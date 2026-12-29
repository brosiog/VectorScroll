import AppKit

/// The anchor indicator as one reusable view, used by the floating
/// `IndicatorWindow` and by the `--show-stage` verification harness.
///
/// macOS 26+: a real `NSGlassEffectView` — `style = .regular` (legibility
/// over a busy backdrop, per HIG), `tintColor = nil` so the system applies
/// the user's Liquid Glass look (`NSGlassTintAmount`) and Reduce
/// Transparency automatically (no effectIsInteractive — the indicator window ignores mouse events
/// in production: the floating window sets `ignoresMouseEvents = true`
/// so the indicator never intercepts clicks — a deliberate tradeoff).
/// Deformation is by mask ellipse: `NSGlassEffectView` composites its
/// surface from its view bounds; an affine transform on the glass's own
/// layer warps the already-rendered surface (and the mask) at composite
/// time — bbox-identical to the mask clip (asserted by
/// scripts/probe-glass-transform.sh) — it does not deform the
/// refraction field. Ancestor affine warps the rendered surface
/// identically (same pill-region diff), and frame resize shards.
/// No public API deforms the refraction field itself.
/// Probes: scripts/probe-glass-transform.sh (frame resize → shard,
/// centred affine deform → same pill as mask clip).
///
/// Pre-macOS 26: a hand-drawn dome fallback, driven by the same spring.
@MainActor
final class GlassIndicatorView: NSView {
    /// Resting disc diameter (mockup ball size).
    let diameter: CGFloat
    /// Glass view bounds. The disc mask is clipped to layer bounds, so the
    /// field must exceed the stretched pill (1.65× diameter) with margin.
    let fieldSize: CGFloat = 144
    private var glass: NSView?
    private var glassMask: CAShapeLayer?
    private var rim: RimView?
    private var fallback: FallbackIndicatorView?
    private var spring = LiquidSpring()
    private var tickTimer: Timer?
    private var lastTick: TimeInterval?

    init(diameter: CGFloat = 72) {
        self.diameter = diameter
        super.init(frame: NSRect(x: 0, y: 0, width: fieldSize, height: fieldSize))
        setAccessibilityHidden(true) // non-interactive decorative indicator
        wantsLayer = true // required for the VS_PROBE_ANCESTOR layer probe
        // Re-evaluate glass vs solid fallback when Reduce Transparency toggles.
        NotificationCenter.default.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.applySpringState() }
        }
        if #available(macOS 26.0, *) {
            buildGlass()
        } else {
            let fallback = FallbackIndicatorView(frame: bounds, discRadius: diameter / 2 - 1.5)
            addSubview(fallback)
            self.fallback = fallback
        }
    }

    @available(macOS 26.0, *)
    private func buildGlass() {
        let glass = NSGlassEffectView()
        // cornerRadius is capped (~0.4× width) by the system; the
        // mask ellipse below is what shapes the disc/pill.
        glass.cornerRadius = fieldSize / 2
        glass.style = .regular // .clear measured worse on light (245.0 vs 247.4 centre lum)
        glass.tintColor = nil // follow System Settings > Liquid Glass
        // effectIsInteractive deliberately not set: IndicatorWindow sets
        // ignoresMouseEvents = true, so the indicator must never take
        // pointer events; the setting would be inert.
        // Glass surface spans the 144-pt field: shrinking it to the
        // disc clips the deformed mask at the glass's own bounds
        // (verified: 48x48 glass yields no pill). Shading is computed
        // for the field square; the mask shapes the visible disc/pill.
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
        // Timer fires on the main run loop; assumeIsolated is safe for
        // the same reason as EventTapController's tap callback.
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
        // VS_REDUCE_MOTION=1 forces critical damping for the stage harness.
        spring.reduceMotion = ProcessInfo.processInfo.environment["VS_REDUCE_MOTION"] == "1"
            || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = lastTick.map { now - $0 } ?? 1.0 / 60
        lastTick = now
        spring.advance(to: spring.target, dt: elapsed)
        applySpringState()
    }

    private var isDarkAppearance: Bool { effectiveAppearance.name == NSAppearance.Name.darkAqua }

    private func applySpringState() {
        // Reduce Transparency: swap real glass for a solid disc.
        if NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
            || ProcessInfo.processInfo.environment["VS_REDUCE_TRANSPARENCY"] == "1" {
            if glass != nil {
                glass?.removeFromSuperview()
                glass = nil
                glassMask = nil
                if fallback == nil {
                    let fb = FallbackIndicatorView(frame: bounds, discRadius: diameter / 2 - 1.5)
                    fallback = fb
                    addSubview(fb)
                }
            }
        } else if glass == nil {
            // Reduce Transparency was turned off: restore glass.
            fallback?.removeFromSuperview()
            fallback = nil
            if #available(macOS 26.0, *) { buildGlass() }
        }
        let position = spring.position
        let (along, across) = IndicatorGeometry.stretch(for: position)
        // Deform the disc mask into a rotated ellipse. The glass surface
        // is clipped by the mask; the glass's own refraction field is
        // fixed (platform behaviour, see file header).
            // Probe (VS_PROBE_ANCESTOR=1): affine on this view's layer
            // (ancestor of the glass). If honoured, the pill would skew.
            if ProcessInfo.processInfo.environment["VS_PROBE_ANCESTOR"] == "1" {
                layer?.setAffineTransform(CGAffineTransform(rotationAngle: .pi / 4).scaledBy(x: 2, y: 0.5))
            }
            if #available(macOS 26.0, *), let glass = glass as? NSGlassEffectView, let mask = glassMask {
            let (ux, uy) = IndicatorGeometry.direction(position)
            // Sign verified empirically: CGPath transform in layer space
            // rotates opposite to the y-down intuition; atan2(uy, ux)
            // (Cocoa y-up) yields the `/` pill for up-right pull.
            let theta = atan2(uy, ux)
            // Long axis initially along +x (layer space), then rotated by
            // theta around the field centre (fieldSize/2, fieldSize/2).
            // Teardrop taper: upper end wider, lower narrower, scaled
            // by k (idle stays a disc).
            let k = min(hypot(position.x, position.y) / IndicatorGeometry.saturationPoints, 1)
            let maskPath = CGMutablePath()
            let steps = 48
            for i in 0...steps {
                let t = 2 * .pi * CGFloat(i) / CGFloat(steps)
                let localX = diameter * CGFloat(along) / 2 * cos(t)
                let localY = diameter * CGFloat(across) / 2 * sin(t)
                let rx = localX * cos(theta) - localY * sin(theta)
                let ry = localX * sin(theta) + localY * cos(theta)
                // Screen-up taper: upper end wider, lower narrower,
                // regardless of pull direction (mockup dome). Scales
                // with k so idle stays a true disc.
                let taper = 1 + 0.32 * CGFloat(k) * max(-1, min(1, ry / (diameter * CGFloat(across) / 2)))
                let point = CGPoint(x: fieldSize / 2 + rx, y: fieldSize / 2 + ry * taper)
                if i == 0 { maskPath.move(to: point) } else { maskPath.addLine(to: point) }
            }
            maskPath.closeSubpath()
            mask.path = maskPath
            glass.layer?.setNeedsDisplay()
            // Experiment (VS_ANCESTOR_DEFORM=1): deform via ancestor affine
            // only (mask reset to disc) — does the glass surface itself
            // stretch, or just the whole view rendering?
            if ProcessInfo.processInfo.environment["VS_ANCESTOR_DEFORM"] == "1" {
                mask.path = CGPath(ellipseIn: CGRect(x: (fieldSize - diameter) / 2, y: (fieldSize - diameter) / 2, width: diameter, height: diameter), transform: nil)
                let c = fieldSize / 2
                layer?.setAffineTransform(CGAffineTransform(translationX: c, y: c)
                    .rotated(by: theta).scaledBy(x: along, y: across)
                    .translatedBy(x: -c, y: -c))
            }
            // Probe (VS_PROBE_FRAME=1): resize the glass's own frame to the
            // ellipse bbox (axis-aligned). If the glass surface follows
            // its frame, the refraction field should deform with it.
            if ProcessInfo.processInfo.environment["VS_PROBE_FRAME"] == "1" {
                let w = diameter * max(along, across), h = diameter * min(along, across)
                glass.frame = CGRect(x: fieldSize / 2 - w / 2, y: fieldSize / 2 - h / 2, width: w, height: h)
            }
            // Probe (VS_PROBE_AFFINE=1): rotate + scale the glass's own
            // layer. If the glass honoured layer transforms, the pill
            // would skew; empirically it does not.
            if ProcessInfo.processInfo.environment["VS_PROBE_AFFINE"] == "1" {
                glass.layer?.setAffineTransform(CGAffineTransform(rotationAngle: .pi / 4).scaledBy(x: 2, y: 0.5))
            }
            // Experiment (VS_AFFINE_DEFORM=1): deform via layer affine
            // only (mask stays a disc) — does the glass surface itself
            // stretch, or just the whole view rendering?
            if ProcessInfo.processInfo.environment["VS_AFFINE_DEFORM"] == "1" {
                mask.path = CGPath(ellipseIn: CGRect(x: (fieldSize - diameter) / 2, y: (fieldSize - diameter) / 2, width: diameter, height: diameter), transform: nil)
                let c = fieldSize / 2
                glass.layer?.setAffineTransform(CGAffineTransform(translationX: c, y: c)
                    .rotated(by: theta).scaledBy(x: along, y: across)
                    .translatedBy(x: -c, y: -c))
            }
        }
        rim?.render(position: position, speed: spring.speed)
        fallback?.render(position: position, speed: spring.speed)
    }
}

/// Rim-only content inside the glass: the glass supplies refraction and
/// shading; this draws the quiet base rim plus a leading-edge arc that
/// brightens with stretch and spring speed (adaptive rim illumination).
final class RimView: NSView {
    private var isDarkAppearance: Bool { effectiveAppearance.name == NSAppearance.Name.darkAqua }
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

    /// Elliptical rim matching the glass mask's along/across stretch,
    /// rotated by the pull direction (Cocoa y-up, as NSView draws).
    private func ellipsePath(center: CGPoint, radius: CGFloat, phi: CGFloat, along: Double, across: Double, k: Double = 1, halfAngle: CGFloat? = nil) -> NSBezierPath {
        let path = NSBezierPath()
        let steps = 48
        // Arc parameters are LOCAL (around +x); the rotation by phi below
        // places them. Subtracting phi here too would centre the arc at 2φ.
        let start = halfAngle.map { -$0 } ?? 0
        let end = halfAngle.map { $0 } ?? 2 * .pi
        for i in 0...steps {
            let t = start + (end - start) * CGFloat(i) / CGFloat(steps)
            // Screen-up taper, as in the glass mask (upper end wider).
            let local = CGPoint(x: radius * CGFloat(along) * cos(t),
                                y: radius * CGFloat(across) * sin(t))
            let rx = local.x * cos(phi) - local.y * sin(phi)
            let ry = local.x * sin(phi) + local.y * cos(phi)
            let taper = 1 + 0.32 * CGFloat(k) * max(-1, min(1, ry / (radius * CGFloat(across))))
            let rotated = CGPoint(x: center.x + rx, y: center.y + ry * taper)
            if i == 0 { path.move(to: rotated) } else { path.line(to: rotated) }
        }
        if halfAngle == nil { path.close() }
        return path
    }

    override func draw(_ dirtyRect: NSRect) {
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let radius = discRadius
        let (ux, uy) = IndicatorGeometry.direction(position)
        let k = min(hypot(position.x, position.y) / IndicatorGeometry.saturationPoints, 1)
        let glow = IndicatorGeometry.rimGlow(speed: speed)
        let (along, across) = IndicatorGeometry.stretch(for: position)
        let phi = atan2(uy, ux)
        // Specular highlight (dome cue from the mockup): soft white
        // gradient clipped to the ellipse, offset upper-left. Drawn
        // inside the glass contentView, so the mask clips it too.
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        ellipsePath(center: center, radius: radius, phi: phi, along: along, across: across, k: k).addClip()
        if let highlight = NSGradient(colors: [
            NSColor.white.withAlphaComponent(isDarkAppearance ? 0.30 : 0.40),
            NSColor.white.withAlphaComponent(0),
        ], atLocations: [0, 1], colorSpace: NSColorSpace.deviceRGB) {
            let hot = CGPoint(x: center.x - radius * 0.35, y: center.y + radius * 0.35)
            highlight.draw(from: hot, to: CGPoint(x: center.x + radius, y: center.y - radius), options: [])
        }
        // Rim colour: system label colour (adapts, not hardcoded).
        let rimBase = NSColor.labelColor
        rimBase.withAlphaComponent(min(0.65 + 0.25 * k + 0.2 * glow, 1)).setStroke()
        let rim = ellipsePath(center: center, radius: radius, phi: phi, along: along, across: across, k: k)
        rim.lineWidth = 1.25
        rim.stroke()
        if k > 0.02 || glow > 0.05 {
            let arc = ellipsePath(center: center, radius: radius, phi: phi, along: along, across: across, k: k, halfAngle: 1.2)
            rimBase.withAlphaComponent(min(0.85 + 0.15 * k + 0.3 * glow, 1)).setStroke()
            arc.lineWidth = 1.25 + 2.5 * k + 0.75 * glow
            arc.lineCapStyle = .round
            arc.stroke()
        }
    }
}

/// Pre-macOS 26 fallback: hand-drawn dome plus the same rim behaviour.
final class FallbackIndicatorView: NSView {
    private var isDarkAppearance: Bool { effectiveAppearance.name == NSAppearance.Name.darkAqua }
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
        let (ux, uy) = IndicatorGeometry.direction(position)
        let (along, across) = IndicatorGeometry.stretch(for: position)
        let k = min(hypot(position.x, position.y) / IndicatorGeometry.saturationPoints, 1)
        let phi = atan2(uy, ux)
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let discPath = LiquidBlob.ellipsePath(center: center, radius: discRadius, phi: phi, along: along, across: across, k: k)
        // Fallback taper uses k-scaled ellipse (see LiquidBlob).
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        discPath.addClip()
        // Opaque (Reduce Transparency): no spectrum bleed-through.
        if let glass = NSGradient(colors: [
            NSColor(calibratedWhite: 0.75, alpha: 1),
            NSColor(calibratedWhite: 0.55, alpha: 1),
            NSColor(calibratedWhite: 0.35, alpha: 1),
        ], atLocations: [0, 0.45, 1], colorSpace: NSColorSpace.deviceRGB) {
            glass.draw(from: CGPoint(x: bounds.minX, y: bounds.maxY), to: CGPoint(x: bounds.minX, y: bounds.minY), options: [])
        }
        if let dome = NSGradient(colors: [
            NSColor.white.withAlphaComponent(0.35),
            NSColor.white.withAlphaComponent(0.0),
        ], atLocations: [0, 1], colorSpace: NSColorSpace.deviceRGB) {
            dome.draw(fromCenter: CGPoint(x: center.x - discRadius * 0.36, y: center.y + discRadius * 0.36), radius: discRadius * 0.1,
                      toCenter: CGPoint(x: center.x - discRadius * 0.36, y: center.y + discRadius * 0.36), radius: discRadius * 0.84)
        }
        let rimBase = NSColor.labelColor
        rimBase.withAlphaComponent(0.85).setStroke()
        discPath.lineWidth = 1.25
        discPath.stroke()
        // Rim arc on top of the dome, on the same ellipse.
        if k > 0.02 {
            let arc = LiquidBlob.ellipsePath(center: center, radius: discRadius, phi: phi, along: along, across: across, k: k, halfAngle: 1.2)
            rimBase.withAlphaComponent(min(0.85 + 0.15 * k + 0.3 * IndicatorGeometry.rimGlow(speed: speed), 1)).setStroke()
            arc.lineWidth = 1.25 + 2.5 * k + 0.75 * IndicatorGeometry.rimGlow(speed: speed)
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
            let taper = 1 + 0.32 * CGFloat(k) * max(-1, min(1, ry / (radius * CGFloat(across))))
            let rotated = CGPoint(x: center.x + rx, y: center.y + ry * taper)
            if i == 0 { path.move(to: rotated) } else { path.line(to: rotated) }
        }
        if halfAngle == nil { path.close() }
        return path
    }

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
