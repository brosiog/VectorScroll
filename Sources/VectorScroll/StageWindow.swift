import AppKit

/// Verification harness: one titled window reproducing the mockup
/// backdrop (skeleton text lines + spectrum bar) with the real
/// `GlassIndicatorView` centred on the bar, appearance forced and the
/// spring driven to a named state's target pull. `scripts/capture-states.sh`
/// finds the window by title via CGWindowList and screenshots its rect.
///
/// The backdrop uses system colours under the forced appearance — it is
/// a capture fixture, not app content — while the indicator itself is
/// the production view, unmodified.
enum StageState {
    case idle, up, down, diagonal, fast

    static func parse(_ raw: String) -> StageState? {
        StageState(rawValue: raw)
    }

    /// Excess pull (points, Cocoa y-up) the spring settles at.
    var target: ScrollPoint {
        switch self {
        case .idle: return .init(x: 0, y: 0)
        case .up: return .init(x: 0, y: 32)
        case .down: return .init(x: 0, y: -32)
        case .diagonal: return .init(x: 24, y: -16) // down-right, magnitude ~29: below saturation
        case .fast: return .init(x: 56, y: 56) // magnitude ~79: past saturation
        }
    }
}

extension StageState: RawRepresentable {
    init?(rawValue: String) {
        switch rawValue {
        case "idle": self = .idle
        case "up": self = .up
        case "down": self = .down
        case "diagonal": self = .diagonal
        case "fast": self = .fast
        default: return nil
        }
    }
    var rawValue: String {
        switch self {
        case .idle: return "idle"
        case .up: return "up"
        case .down: return "down"
        case .diagonal: return "diagonal"
        case .fast: return "fast"
        }
    }
}

@MainActor
final class StageBackdropView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    override func draw(_ dirtyRect: NSRect) {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let bg = dark ? NSColor(calibratedRed: 0.08, green: 0.08, blue: 0.09, alpha: 1)
                      : NSColor(calibratedRed: 0.96, green: 0.96, blue: 0.97, alpha: 1)
        bg.setFill()
        bounds.fill()
        // Skeleton text lines, mockup-style.
        let line = NSColor(calibratedWhite: dark ? 0.35 : 0.82, alpha: 1)
        line.setFill()
        let top = bounds.maxY - 44
        for (i, w) in [0.62, 0.58, 0.50, 0.44, 0.38].enumerated() {
            NSBezierPath(roundedRect: NSRect(x: bounds.width * 0.18, y: top - CGFloat(i) * 22,
                                             width: bounds.width * w, height: 5),
                         xRadius: 2.5, yRadius: 2.5).fill()
        }
        for (i, w) in [0.58, 0.54, 0.46, 0.42].enumerated() {
            NSBezierPath(roundedRect: NSRect(x: bounds.width * 0.18, y: bounds.height * 0.24 - CGFloat(i) * 22,
                                             width: bounds.width * w, height: 5),
                         xRadius: 2.5, yRadius: 2.5).fill()
        }
        // Spectrum bar through the centre.
        let bar = NSRect(x: 0, y: bounds.midY - 6, width: bounds.width, height: 12)
        if let gradient = NSGradient(colors: dark
            ? [NSColor(calibratedRed: 0.20, green: 0.75, blue: 0.80, alpha: 1),
               NSColor(calibratedRed: 0.55, green: 0.35, blue: 0.80, alpha: 1),
               NSColor(calibratedRed: 0.90, green: 0.55, blue: 0.25, alpha: 1)]
            : [NSColor(calibratedRed: 0.95, green: 0.35, blue: 0.35, alpha: 1),
               NSColor(calibratedRed: 0.98, green: 0.65, blue: 0.25, alpha: 1),
               NSColor(calibratedRed: 0.35, green: 0.55, blue: 0.95, alpha: 1)],
            atLocations: [0, 0.5, 1], colorSpace: NSColorSpace.deviceRGB) {
            gradient.draw(in: bar, angle: 0)
        }
    }
}

@MainActor
enum StageWindow {
    /// `selfCapture` = (path, delayMs): screenshot the window rect exactly
    /// `delayMs` after `setTarget` (true mid-flight timing — external
    /// capture cannot beat WindowServer lag vs the ~0.3 s settle).
    static func show(appearance: String, state: StageState, selfCapture: (path: String, delayMs: Int)? = nil) {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let dark = appearance == "dark"
        let window = NSWindow(
            contentRect: NSRect(x: 120, y: 120, width: 640, height: 400),
            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "VectorScroll Stage - \(appearance)/\(state.rawValue)"
        if #available(macOS 10.14, *) {
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        }
        let backdrop = StageBackdropView(frame: NSRect(x: 0, y: 0, width: 640, height: 400))
        window.contentView = backdrop
        let indicator = GlassIndicatorView() // diameter 72, fieldSize 144
        indicator.frame = NSRect(x: 640 / 2 - 72, y: 400 / 2 - 72, width: 144, height: 144)
        backdrop.addSubview(indicator)
        window.makeKeyAndOrderFront(nil)
        app.activate()
        indicator.setTarget(state.target)
        // Ready marker: written immediately after retargeting so
        // capture-one.sh can time its settle wait from t=0, not from
        // when CGWindowList happened to see the window.
        let marker = "/tmp/vectorscroll-stage-\(appearance)-\(state.rawValue).ready"
        try? "".write(toFile: marker, atomically: true, encoding: .utf8)
        if let selfCapture {
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(selfCapture.delayMs)) {
                // CG (top-left origin) position of the window's top-left corner.
                let topLeft = ScreenCoordinateConverter.cg(fromCocoa: ScrollPoint(x: Double(window.frame.minX), y: Double(window.frame.maxY)))
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                process.arguments = ["-x", "-R", "\(Int(topLeft.x)),\(Int(topLeft.y)),\(Int(window.frame.width)),\(Int(window.frame.height))", selfCapture.path]
                try? process.run()
                process.waitUntilExit()
                exit(0)
            }
            app.run()
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { exit(0) }
        app.run()
    }
}
