import AppKit
import CoreGraphics

/// Posts synthetic events on behalf of the engine.
///
/// Posting location (`.cgSessionEventTap`, source `nil`) and the
/// `eventSourceUserData` marker are load-bearing: the marker lets the event
/// tap recognise its own injected events and pass them through untouched.
enum ScrollInjector {
    /// ASCII "VECT" — stamped on every event this app posts.
    static let marker: Int64 = 0x56454354

    static func isOurs(_ event: CGEvent) -> Bool {
        event.getIntegerValueField(.eventSourceUserData) == marker
    }

    /// One scroll-wheel tick. `location` is in CG coordinates (top-left
    /// origin), i.e. `event.location` of the triggering event.
    static func postScroll(wheel1: Int32, wheel2: Int32, at location: CGPoint) {
        guard let event = CGEvent(
            scrollWheelEvent2Source: nil,
            units: .pixel,
            wheelCount: 2,
            wheel1: wheel1,
            wheel2: wheel2,
            wheel3: 0
        ) else { return }
        event.setIntegerValueField(.eventSourceUserData, value: marker)
        event.location = location
        event.post(tap: .cgSessionEventTap)
    }

    /// Replays a plain middle-click (down + up) at `location` (CG coordinates)
    /// when a press was swallowed but never left the dead zone, so link and
    /// tab middle-clicks keep working.
    static func postMiddleClick(at location: CGPoint) {
        for type in [CGEventType.otherMouseDown, .otherMouseUp] {
            guard let event = CGEvent(
                mouseEventSource: nil,
                mouseType: type,
                mouseCursorPosition: location,
                mouseButton: .center
            ) else { continue }
            event.setIntegerValueField(.eventSourceUserData, value: marker)
            event.setIntegerValueField(.mouseEventButtonNumber, value: 2)
            event.post(tap: .cgSessionEventTap)
        }
    }
}
