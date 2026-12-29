import AppKit
import CoreGraphics
import SwiftUI

/// Hidden verification modes, run before any window exists:
///   VectorScroll --diagnose     print permission + tap-creation status, exit
///   VectorScroll --probe-scroll post a real scroll into a test NSScrollView
///                               via ScrollInjector and print origins, exit
@MainActor
enum HiddenModes {
    static func runIfRequested() -> Bool {
        let args = CommandLine.arguments
        if args.contains("--diagnose") { diagnose(); return true }
        if args.contains("--probe-scroll") { probeScroll(); return true }
        if args.contains("--show-indicator") || args.contains("--show-indicator-pull") {
            showIndicator(); return true
        }
        if let idx = args.firstIndex(of: "--show-stage"), args.count > idx + 2,
           (args[idx + 1] == "light" || args[idx + 1] == "dark"),
           let state = StageState.parse(args[idx + 2]) {
            var selfCapture: (path: String, delayMs: Int)?
            if let cidx = args.firstIndex(of: "--self-capture"), args.count > cidx + 2,
               let delay = Int(args[cidx + 2]) {
                selfCapture = (args[cidx + 1], delay)
            }
            StageWindow.show(appearance: args[idx + 1], state: state, selfCapture: selfCapture); return true
        }
        return false
    }

    /// Shows the anchor indicator at the screen centre for 3 s (visual check).
    @MainActor
    private static func showIndicator() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let indicator = IndicatorWindow()
        let screen = NSScreen.main?.frame ?? .zero
        indicator.show(atCocoaPoint: CGPoint(x: screen.midX, y: screen.midY))
        // --show-indicator-pull: drive a full-strength diagonal pull
        // (repeatedly, so the smoothing converges) for visual checks.
        if CommandLine.arguments.contains("--show-indicator-pull") {
            for i in 0..<20 {
                DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(100 * i)) {
                    indicator.update(pull: CGPoint(x: 40, y: 40))
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { exit(0) }
        app.run()
    }

    private static func diagnose() {
        func log(_ s: String) {
            print(s)
            if let h = try? FileHandle(forWritingTo: URL(fileURLWithPath: "/tmp/vectorscroll-diagnose.log")) {
                h.seekToEndOfFile(); h.write(Data((s + "\n").utf8)); try? h.close()
            } else {
                try? s.write(toFile: "/tmp/vectorscroll-diagnose.log", atomically: true, encoding: .utf8)
            }
        }
        log("VectorScroll --diagnose argv=\(CommandLine.arguments.joined(separator: " ")) bundle=\(Bundle.main.bundleURL.path) executable=\(Bundle.main.executableURL?.path ?? "<nil>")")
        log("accessibilityTrusted=\(AXIsProcessTrusted())")
        let mask: CGEventMask = (1 << CGEventType.otherMouseDown.rawValue) | (1 << CGEventType.mouseMoved.rawValue)
        let cb: CGEventTapCallBack = { _, _, event, _ in Unmanaged.passUnretained(event) }
        func maskOf(_ types: [CGEventType]) -> CGEventMask {
            types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << CGEventMask($1.rawValue)) }
        }
        let fullMask: CGEventMask = maskOf([
            .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
            .otherMouseDown, .otherMouseUp, .otherMouseDragged, .keyDown,
        ])
        for (label, m) in [("small", mask), ("full", fullMask)] {
            if let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: m, callback: cb, userInfo: nil) {
                CGEvent.tapEnable(tap: tap, enable: true)
                log("defaultTap \(label) created=true enabled=\(CGEvent.tapIsEnabled(tap: tap))")
            } else {
                log("defaultTap \(label) created=false")
            }
        }
        for t in [CGEventType.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp, .otherMouseDragged, .keyDown, .mouseMoved] {
            if let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: maskOf([t]), callback: cb, userInfo: nil) {
                log("defaultTap single \(t) created=true")
            } else {
                log("defaultTap single \(t) created=false")
            }
        }
        exit(0)
    }

    private static func probeScroll() {
        func log(_ s: String) {
            print(s)
            if let h = try? FileHandle(forWritingTo: URL(fileURLWithPath: "/tmp/vectorscroll-probe.log")) {
                h.seekToEndOfFile(); h.write(Data((s + "\n").utf8)); try? h.close()
            } else {
                try? s.write(toFile: "/tmp/vectorscroll-probe.log", atomically: true, encoding: .utf8)
            }
        }
        let app = NSApplication.shared
        let policyOK = app.setActivationPolicy(.regular)
        log("probe setActivationPolicy(.regular) -> \(policyOK), policy now \(app.activationPolicy().rawValue)")
        let window = NSWindow(
            contentRect: NSRect(x: 100, y: 100, width: 400, height: 300),
            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        let document = NSView(frame: NSRect(x: 0, y: 0, width: 2000, height: 2000))
        document.wantsLayer = true
        document.layer?.backgroundColor = NSColor.red.cgColor
        scroll.documentView = document
        window.contentView = scroll
        window.makeKeyAndOrderFront(nil)
        app.activate()
        log("probe initial origin=\(scroll.contentView.bounds.origin) key=\(window.isKeyWindow) active=\(app.isActive)")
        // Post via the exact production injector, at the window's centre.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            app.activate()
            window.makeKeyAndOrderFront(nil)
            log("probe re-activated key=\(window.isKeyWindow) active=\(app.isActive)")
        }
        // Post at the window's actual centre, converted Cocoa → CG
        // (top-left origin). Hard-coding a screen point lands outside the
        // test window on any display whose origin differs.
        func windowCentreCG() -> CGPoint {
            ScreenCoordinateConverter.cg(fromCocoa: ScrollPoint(x: Double(window.frame.midX), y: Double(window.frame.midY)))
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            ScrollInjector.postScroll(wheel1: 100, wheel2: 0, at: windowCentreCG())
            log("probe posted wheel1=100 at \(windowCentreCG()) window.frame=\(window.frame)")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
            log("probe after +100 vertical origin=\(scroll.contentView.bounds.origin)")
            // wheel2 -100 moves the origin right (pointer-right sign);
            // +100 from x=0 would clamp and look like a no-op.
            ScrollInjector.postScroll(wheel1: 0, wheel2: -100, at: windowCentreCG())
            log("probe posted wheel2=-100")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            log("probe after +100 horizontal origin=\(scroll.contentView.bounds.origin)")
            exit(0)
        }
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = SettingsModel()
    private var controller: EventTapController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let controller = EventTapController(model: model)
        self.controller = controller
        controller.start()
        if model.settings.openSettingsOnLaunch {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
                NSApp.activate()
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false // menu-bar agent: closing Settings must not quit
    }
}

@main
struct VectorScrollEntry {
    static func main() {
        // Hidden modes run before any SwiftUI app object exists: probeScroll
        // needs a plain NSApplication that can become key.
        if HiddenModes.runIfRequested() { exit(0) }
        VectorScrollApp.main()
    }
}

struct VectorScrollApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Settings {
            SettingsView()
                .environment(delegate.model)
        }
        MenuBarExtra("Vector Scroll", image: "arrow.up.arrow.down") {
            Toggle("Vector Scroll enabled", isOn: Binding(
                get: { delegate.model.settings.enabled },
                set: { delegate.model.settings.enabled = $0 }
            ))
            Divider()
            Button("Settings…") {
                NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
                NSApp.activate()
            }
            Button("Quit Vector Scroll") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        }
    }
}
