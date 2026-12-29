import AppKit

/// Non-activating floating anchor marker shown while Vector Scroll is
/// engaged. Hosts `GlassIndicatorView` (real `NSGlassEffectView` on
/// macOS 26+, dome fallback below). The window is larger than the glass
/// so the spring's anisotropic stretch (up to 1.65× along the pull) is
/// not clipped. Cocoa coordinates (bottom-left origin).
@MainActor
final class IndicatorWindow {
    private let window: NSWindow
    private let indicator = GlassIndicatorView() // diameter 72, fieldSize 144
    private let windowSize: CGFloat = 144 // == indicator.fieldSize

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
        window.contentView = indicator
        indicator.frame = NSRect(x: 0, y: 0, width: windowSize, height: windowSize)
    }

    func show(atCocoaPoint point: CGPoint) {
        window.setFrameOrigin(CGPoint(x: point.x - windowSize / 2, y: point.y - windowSize / 2))
        window.orderFrontRegardless()
    }

    /// Excess vector beyond the dead zone (Cocoa points, y up). Retargets
    /// the indicator's spring; rendering advances on its own 60 Hz timer.
    func update(pull: CGPoint) {
        indicator.setTarget(ScrollPoint(x: Double(pull.x), y: Double(pull.y)))
    }

    func hide() {
        indicator.reset()
        window.orderOut(nil)
    }
}
