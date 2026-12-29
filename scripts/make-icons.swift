import AppKit
import CoreGraphics

// Renders a Liquid Glass style app icon — translucent gradient dome,
// specular highlight, rim light, glass ring with four outward chevrons —
// into an .iconset, then converts it to VectorScroll.icns with iconutil.
// Usage: swift scripts/make-icons.swift [output-dir]

let outDir = CommandLine.arguments.count > 1
    ? URL(fileURLWithPath: CommandLine.arguments[1])
    : URL(fileURLWithPath: "dist/VectorScroll.iconset", relativeTo: URL(fileURLWithPath: FileManager.default.currentDirectoryPath))
try? FileManager.default.removeItem(at: outDir)
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

func renderIcon(pixelSize: Int) -> Data {
    let s = CGFloat(pixelSize)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
    guard let ctx = CGContext(data: nil, width: pixelSize, height: pixelSize, bitsPerComponent: 8,
                              bytesPerRow: 0, space: colorSpace, bitmapInfo: bitmapInfo) else {
        fatalError("context creation failed")
    }
    // Work in top-left coordinates (y down).
    ctx.translateBy(x: 0, y: s)
    ctx.scaleBy(x: 1, y: -1)

    let pad = s * 0.02
    let body = CGRect(x: pad, y: pad, width: s - 2 * pad, height: s - 2 * pad)
    let corner = s * 0.2237
    let bodyPath = CGPath(roundedRect: body, cornerWidth: corner, cornerHeight: corner, transform: nil)

    // Drop shadow.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.02, color: NSColor.black.withAlphaComponent(0.35).cgColor)
    ctx.setFillColor(NSColor.black.withAlphaComponent(0.9).cgColor)
    ctx.addPath(bodyPath); ctx.fillPath()
    ctx.restoreGState()

    // Base liquid gradient, clipped to the puck.
    ctx.saveGState()
    ctx.addPath(bodyPath); ctx.clip()
    let base = CGGradient(colorsSpace: colorSpace, colors: [
        NSColor(calibratedRed: 0.16, green: 0.22, blue: 0.72, alpha: 1).cgColor,
        NSColor(calibratedRed: 0.10, green: 0.55, blue: 0.85, alpha: 1).cgColor,
        NSColor(calibratedRed: 0.45, green: 0.25, blue: 0.85, alpha: 1).cgColor,
    ] as CFArray, locations: [0, 0.55, 1])!
    ctx.drawLinearGradient(base, start: CGPoint(x: 0, y: s), end: CGPoint(x: s, y: 0), options: [])

    // Glass dome highlight from the top-left, as soft nested ellipses
    // (a radial gradient rendered as a hard disc in this context).
    for (radius, alpha) in [(0.34, 0.30), (0.24, 0.22), (0.14, 0.18)] {
        ctx.setFillColor(NSColor.white.withAlphaComponent(alpha).cgColor)
        ctx.fillEllipse(in: CGRect(x: s * 0.32 - radius * s, y: s * 0.22 - radius * s * 0.75,
                                   width: radius * 2 * s, height: radius * 1.5 * s))
    }
    // Bottom bounce light.
    let bounce = CGGradient(colorsSpace: colorSpace, colors: [
        NSColor.white.withAlphaComponent(0.0).cgColor,
        NSColor.white.withAlphaComponent(0.18).cgColor,
    ] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(bounce, start: CGPoint(x: 0, y: s * 0.72), end: CGPoint(x: 0, y: s), options: [])
    // Specular streak along the top edge.
    ctx.setFillColor(NSColor.white.withAlphaComponent(0.35).cgColor)
    let streak = CGPath(roundedRect: CGRect(x: body.minX + corner * 0.6, y: body.minY + s * 0.045, width: s * 0.55, height: s * 0.035),
                        cornerWidth: s * 0.017, cornerHeight: s * 0.017, transform: nil)
    ctx.addPath(streak); ctx.fillPath()
    ctx.restoreGState()

    // Rim light.
    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.8).cgColor)
    ctx.setLineWidth(s * 0.008)
    ctx.addPath(bodyPath); ctx.strokePath()

    // Foreground: glass ring + four outward chevrons.
    let center = CGPoint(x: s / 2, y: s / 2)
    let ringRadius = s * 0.26
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.006), blur: s * 0.012, color: NSColor.black.withAlphaComponent(0.35).cgColor)
    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.95).cgColor)
    ctx.setLineWidth(s * 0.022)
    ctx.strokeEllipse(in: CGRect(x: center.x - ringRadius, y: center.y - ringRadius, width: ringRadius * 2, height: ringRadius * 2))
    let arm = s * 0.09
    let gap = ringRadius + s * 0.055
    for (dx, dy) in [(0.0, 1.0), (0.0, -1.0), (-1.0, 0.0), (1.0, 0.0)] {
        let tip = CGPoint(x: center.x + dx * (gap + arm * 0.65), y: center.y + dy * (gap + arm * 0.65))
        let b1 = CGPoint(x: tip.x - dy * arm * 0.55 - dx * arm * 0.28, y: tip.y + dx * arm * 0.55 - dy * arm * 0.28)
        let b2 = CGPoint(x: tip.x + dy * arm * 0.55 - dx * arm * 0.28, y: tip.y - dx * arm * 0.55 - dy * arm * 0.28)
        let path = CGMutablePath()
        path.move(to: b1); path.addLine(to: tip); path.addLine(to: b2)
        ctx.addPath(path)
        ctx.setLineCap(.round)
        ctx.strokePath()
    }
    ctx.restoreGState()

    guard let image = ctx.makeImage() else { fatalError("makeImage failed") }
    let rep = NSBitmapImageRep(cgImage: image)
    guard let data = rep.representation(using: .png, properties: [:]) else { fatalError("png export failed") }
    return data
}

let sizes: [(String, Int)] = [
    ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024),
    ("icon_1024x1024.png", 1024),
]
for (name, px) in sizes {
    try renderIcon(pixelSize: px).write(to: outDir.appendingPathComponent(name))
    print("wrote \(name) (\(px)px)")
}
