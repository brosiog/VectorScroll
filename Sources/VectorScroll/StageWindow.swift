import AppKit

/// Verification harness: one titled window reproducing the mockup
/// backdrop (skeleton text lines + spectrum bar) with the real
/// `NativeGlassView` centred on the bar, appearance forced and the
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
        // Refraction experiment: high-contrast 12pt grid (white lines on
        // black), replacing skeleton + spectrum. Grid-line displacement
        // inside the glass measures refraction.
        if ProcessInfo.processInfo.environment["VS_GRID"] == "1" {
            NSColor.black.setFill()
            bounds.fill()
            NSColor.white.setFill()
            for gx in stride(from: 0, through: Int(bounds.width), by: 12) {
                NSRect(x: CGFloat(gx), y: 0, width: 1, height: bounds.height).fill()
            }
            for gy in stride(from: 0, through: Int(bounds.height), by: 12) {
                NSRect(x: 0, y: CGFloat(gy), width: bounds.width, height: 1).fill()
            }
            return
        }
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
        if ProcessInfo.processInfo.environment["VS_SHOWCASE"] == "1" {
            for offset in [-48, -32, -16, 16, 32, 48] {
                let row = NSRect(x: 192, y: bounds.midY + CGFloat(offset), width: 256, height: 2)
                NSBezierPath(roundedRect: row, xRadius: 1, yRadius: 1).fill()
            }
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
        // VS_NO_GLASS: solid fallback disc (no refraction) for the
        // matched control. VS_HIDE_INDICATOR: bare backdrop.
        let noGlass = ProcessInfo.processInfo.environment["VS_NO_GLASS"] == "1"
        let hide = ProcessInfo.processInfo.environment["VS_HIDE_INDICATOR"] == "1"
        let floating = ProcessInfo.processInfo.environment["VS_FLOATING"] == "1"
        if !hide && !floating {
            let opaque = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
                || ProcessInfo.processInfo.environment["VS_REDUCE_TRANSPARENCY"] == "1"
            if noGlass || opaque {
                let fb = FallbackIndicatorView(frame: NSRect(x: 0, y: 0, width: 144, height: 144), discRadius: 34.5)
                fb.frame = NSRect(x: 640 / 2 - 72, y: 400 / 2 - 72, width: 144, height: 144)
                backdrop.addSubview(fb)
                fb.setTarget(state.target)
            } else if #available(macOS 26, *) {
                let glass = NativeGlassView()
                glass.frame = NSRect(x: 640 / 2 - 72, y: 400 / 2 - 72, width: 144, height: 144)
                backdrop.addSubview(glass)
                glass.setTarget(state.target)
            } else {
                let fb = FallbackIndicatorView(frame: NSRect(x: 0, y: 0, width: 144, height: 144), discRadius: 34.5)
                fb.frame = NSRect(x: 640 / 2 - 72, y: 400 / 2 - 72, width: 144, height: 144)
                backdrop.addSubview(fb)
                fb.setTarget(state.target)
            }
        }
        window.makeKeyAndOrderFront(nil)
        app.activate()
        let showcase = ProcessInfo.processInfo.environment["VS_SHOWCASE"] == "1"
        if floating {
            let overlay = IndicatorWindow()
            let centre = window.convertPoint(toScreen: CGPoint(x: 320, y: 200))
            overlay.show(atCocoaPoint: centre)
            overlay.update(pull: CGPoint(x: state.target.x, y: state.target.y))
            if showcase {
                let pulls: [StageState] = [.up, .idle, .down, .diagonal, .fast, .idle, .fast, .idle]
                for (index, pull) in pulls.enumerated() {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.8 + Double(index) * 0.92) {
                        overlay.update(pull: CGPoint(x: pull.target.x, y: pull.target.y))
                    }
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + (showcase ? 12 : 6)) { overlay.hide() }
            DispatchQueue.main.asyncAfter(deadline: .now() + (showcase ? 13.5 : 7.5)) { exit(0) }
        }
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
        if !floating {
            DispatchQueue.main.asyncAfter(deadline: .now() + (showcase ? 12 : 5)) { exit(0) }
        }
        app.run()
    }
}
