import Foundation
import Quartz

// Print "x y w h" (top-left screen coordinates, points) of the on-screen
// window whose title contains argv[1] and whose owner is VectorScroll.
// Exit 1 when not found.
let needle = CommandLine.arguments[1]
for info in CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] ?? [] {
    guard info["kCGWindowOwnerName"] as? String == "VectorScroll",
          (info["kCGWindowName"] as? String ?? "").contains(needle),
          (info["kCGWindowLayer"] as? Int ?? 0) == 0,
          let bounds = info["kCGWindowBounds"] as? [String: Any] else { continue }
    print("\(Int(bounds["X"] as? Double ?? 0)) \(Int(bounds["Y"] as? Double ?? 0)) \(Int(bounds["Width"] as? Double ?? 0)) \(Int(bounds["Height"] as? Double ?? 0))")
    exit(0)
}
exit(1)
