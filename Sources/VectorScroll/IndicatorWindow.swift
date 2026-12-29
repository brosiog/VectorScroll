import AppKit

/// Non-activating anchor marker shown while Vector Scroll is engaged.
/// A small Liquid Glass ball that is pulled toward the pointer (deforms
/// and illuminates on the pull side) as scrolling accelerates.
/// The window is in Cocoa coordinates (bottom-left origin).
@MainActor
final class IndicatorWindow {
    private let window: NSWindow
    /// Window is larger than the glass so anisotropic stretching
    /// (up to 1.65x) is not clipped at the window bounds.
    private let windowSize: CGFloat = 80
    private let glassSize: CGFloat = 40
    private var glassView: NSView?
    private var pullView: (any PullUpdatable)?

    init() {
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: windowSize, height: windowSize),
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

        if #available(macOS 26.0, *) {
            // Real Liquid Glass: NSGlassEffectView renders the glass and
            // follows System Settings > Appearance > Liquid Glass
            // (NSGlassTintAmount) automatically when tintColor is nil.
            // The liquid blob lives inside its contentView.
            let glass = NSGlassEffectView()
            glass.cornerRadius = glassSize / 2
            glass.style = .regular
            glass.tintColor = nil
            glass.frame = NSRect(
                x: (windowSize - glassSize) / 2, y: (windowSize - glassSize) / 2,
                width: glassSize, height: glassSize)
            glass.wantsLayer = true
            // cornerRadius is capped (~0.4x width) — glass renders as a
            // rounded square. A circular layer mask clips it to a disc.
            let mask = CAShapeLayer()
            mask.path = CGPath(ellipseIn: CGRect(x: 0, y: 0, width: glassSize, height: glassSize), transform: nil)
            glass.layer?.mask = mask
            let blob = LiquidBlobView(frame: glass.bounds)
            glass.contentView = blob
            window.contentView = glass
            glassView = glass
            pullView = blob
        } else {
            let fallback = FallbackIndicatorView()
            window.contentView = fallback
            pullView = fallback
        }
    }

    func show(atCocoaPoint point: CGPoint) {
        window.setFrameOrigin(CGPoint(x: point.x - windowSize / 2, y: point.y - windowSize / 2))
        window.orderFrontRegardless()
    }

    /// Excess vector beyond the dead zone (Cocoa points, y up). Drives
    /// the ball's deformation and illumination.
    func update(pull: CGPoint) {
        pullView?.update(pull: pull)
        if #available(macOS 26.0, *) { stretchGlass(pull: pull) }
    }

    func hide() {
        pullView?.update(pull: .zero)
        if #available(macOS 26.0, *) { resetGlassTransform() }
        window.orderOut(nil)
    }

    /// Anisotropic stretch of the glass itself along the pull direction:
    /// idle circle → pill up to ~2.4:1 at saturation (40 pt of excess).
    /// The glass refraction stretches with the layer, like the concept.
    @available(macOS 26.0, *)
    private func stretchGlass(pull: CGPoint) {
        guard let glass = glassView as? NSGlassEffectView else { return }
        let mag = hypot(pull.x, pull.y)
        guard mag > 0.5 else {
            glass.layer?.setAffineTransform(.identity)
            return
        }
        let k = min(mag / 40, 1)
        // CALayer coordinates are y-down; negate the Cocoa y component.
        let ux = pull.x / mag, uy = -pull.y / mag
        let s1 = 1 + 0.65 * k, s2 = 1 - 0.30 * k
        let a = s1 * ux * ux + s2 * uy * uy
        let b = (s1 - s2) * ux * uy
        let c = -(s1 - s2) * ux * uy
        let d = s1 * uy * uy + s2 * ux * ux
        glass.layer?.setAffineTransform(CGAffineTransform(a: a, b: b, c: c, d: d, tx: 0, ty: 0))
    }

    @available(macOS 26.0, *)
    private func resetGlassTransform() {
        (glassView as? NSGlassEffectView)?.layer?.setAffineTransform(.identity)
    }
}

@MainActor
protocol PullUpdatable: AnyObject {
    func update(pull: CGPoint)
}

/// Liquid blob geometry + drawing: a circle deformed toward the pull
/// vector, brightened and rim-lit on the pull side.
enum LiquidBlob {
    /// Pull magnitude (points) at which deformation/illumination saturate.
    static let saturation: CGFloat = 24

    static func deformation(_ pull: CGPoint) -> (k: CGFloat, ux: CGFloat, uy: CGFloat) {
        let mag = hypot(pull.x, pull.y)
        guard mag > 0.01 else { return (0, 0, 1) }
        return (min(mag / saturation, 1) * 0.22, pull.x / mag, pull.y / mag)
    }

    static func path(in rect: NSRect, pull: CGPoint) -> NSBezierPath {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) * 0.40
        let (k, ux, uy) = deformation(pull)
        let phi = atan2(uy, ux)
        let count = 40
        var points: [CGPoint] = []
        points.reserveCapacity(count)
        for i in 0..<count {
            let theta = Double(i) / Double(count) * 2 * .pi
            let align = max(0, cos(theta - phi))
            let r = radius * (1 + k * pow(align, 1.5))
            points.append(CGPoint(x: center.x + r * cos(theta), y: center.y + r * sin(theta)))
        }
        let path = NSBezierPath()
        var midpoint = CGPoint(
            x: (points[0].x + points[count - 1].x) / 2,
            y: (points[0].y + points[count - 1].y) / 2)
        path.move(to: midpoint)
        for i in 0..<count {
            let next = points[(i + 1) % count]
            midpoint = CGPoint(x: (points[i].x + next.x) / 2, y: (points[i].y + next.y) / 2)
            path.curve(to: midpoint, controlPoint1: points[i], controlPoint2: points[i])
        }
        path.close()
        return path
    }

    /// Arc segment centered on angle `phi` (Cocoa, y up).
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

    static func draw(in rect: NSRect, pull: CGPoint) {
        let (k, ux, uy) = deformation(pull)
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) * 0.40
        let highlight = CGPoint(x: center.x + ux * radius * (0.15 + 0.35 * k),
                                y: center.y + uy * radius * (0.15 + 0.35 * k))
        let blob = path(in: rect, pull: pull)

        // Body: translucent fill brighter toward the pull side.
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        blob.addClip()
        if let body = NSGradient(colors: [
            NSColor.white.withAlphaComponent(0.50 + 0.30 * k),
            NSColor.white.withAlphaComponent(0.06),
        ], atLocations: [0, 1], colorSpace: NSColorSpace.deviceRGB) {
            body.draw(from: highlight, to: CGPoint(x: center.x - ux * radius, y: center.y - uy * radius), options: [])
        }
        // Specular highlight, offset toward the pull direction.
        if let spec = NSGradient(colors: [
            NSColor.white.withAlphaComponent(0.45 + 0.45 * k),
            NSColor.white.withAlphaComponent(0),
        ], atLocations: [0, 1], colorSpace: NSColorSpace.deviceRGB) {
            spec.draw(fromCenter: highlight, radius: radius * 0.05,
                      toCenter: highlight, radius: radius * (0.30 + 0.14 * k))
        }
        NSColor.white.withAlphaComponent(0.55).setStroke()
        blob.lineWidth = 1.25
        blob.stroke()

        if k > 0.02 {
            let arc = arcPath(center: center, radius: radius, phi: atan2(uy, ux), halfAngle: 0.9)
            NSColor.white.withAlphaComponent(0.95).setStroke()
            arc.lineWidth = 2.0
            arc.lineCapStyle = .round
            arc.stroke()
        }
    }
}

/// Content view inside the glass: only the rim. The glass itself
/// provides refraction and shading; the rim arc brightens on the
/// pull side (adaptive rim illumination). Pull is smoothed (lerped)
/// so motion feels jelly-like at 60 Hz ticks.
final class LiquidBlobView: NSView, PullUpdatable {
    private var smoothedPull: CGPoint = .zero

    func update(pull: CGPoint) {
        smoothedPull = CGPoint(
            x: smoothedPull.x + (pull.x - smoothedPull.x) * 0.35,
            y: smoothedPull.y + (pull.y - smoothedPull.y) * 0.35)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let radius = min(bounds.width, bounds.height) / 2 - 1.5
        let (k, ux, uy) = LiquidBlob.deformation(smoothedPull)
        // Base rim: quiet at rest.
        NSColor.white.withAlphaComponent(0.35 + 0.25 * k).setStroke()
        let rim = NSBezierPath(ovalIn: CGRect(
            x: center.x - radius, y: center.y - radius,
            width: radius * 2, height: radius * 2))
        rim.lineWidth = 1.25
        rim.stroke()
        // Leading-edge illumination: bright arc toward the pull.
        if k > 0.02 {
            let phi = atan2(uy, ux)
            let arc = LiquidBlob.arcPath(center: center, radius: radius, phi: phi, halfAngle: 0.9)
            NSColor.white.withAlphaComponent(0.55 + 0.45 * k).setStroke()
            arc.lineWidth = 1.25 + 1.25 * k
            arc.lineCapStyle = .round
            arc.stroke()
        }
    }
}

/// Pre-macOS 26 fallback: hand-drawn dome plus the same liquid blob.
final class FallbackIndicatorView: NSView, PullUpdatable {
    private var smoothedPull: CGPoint = .zero

    func update(pull: CGPoint) {
        smoothedPull = CGPoint(
            x: smoothedPull.x + (pull.x - smoothedPull.x) * 0.35,
            y: smoothedPull.y + (pull.y - smoothedPull.y) * 0.35)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let s = bounds.width
        let center = CGPoint(x: s / 2, y: s / 2)
        let disc = bounds.insetBy(dx: 1, dy: 1)
        let discPath = NSBezierPath(ovalIn: disc)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        discPath.addClip()
        if let glass = NSGradient(colors: [
            NSColor.white.withAlphaComponent(0.28),
            NSColor(calibratedWhite: 0.35, alpha: 0.45),
            NSColor(calibratedWhite: 0.12, alpha: 0.55),
        ], atLocations: [0, 0.45, 1], colorSpace: NSColorSpace.deviceRGB) {
            glass.draw(from: CGPoint(x: disc.minX, y: disc.maxY), to: CGPoint(x: disc.minX, y: disc.minY), options: [])
        }
        if let dome = NSGradient(colors: [
            NSColor.white.withAlphaComponent(0.55),
            NSColor.white.withAlphaComponent(0.0),
        ], atLocations: [0, 1], colorSpace: NSColorSpace.deviceRGB) {
            dome.draw(fromCenter: CGPoint(x: center.x - s * 0.18, y: center.y + s * 0.18), radius: s * 0.05,
                      toCenter: CGPoint(x: center.x - s * 0.18, y: center.y + s * 0.18), radius: s * 0.42)
        }
        NSGraphicsContext.restoreGraphicsState()
        NSColor.white.withAlphaComponent(0.85).setStroke()
        discPath.lineWidth = 1.25
        discPath.stroke()
        LiquidBlob.draw(in: bounds, pull: smoothedPull)
    }
}
