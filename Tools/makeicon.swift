// Draws the app icon, so the repo carries no binary artwork.
// Usage: swift Tools/makeicon.swift <output.iconset directory>
import AppKit

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Deckle.iconset"
try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)

func colour(_ hex: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: a)
}

func draw(_ s: CGFloat) {
    let body = NSRect(x: s * 0.098, y: s * 0.098, width: s * 0.804, height: s * 0.804)
    let w = body.width
    NSBezierPath(roundedRect: body, xRadius: w * 0.2237, yRadius: w * 0.2237).addClip()
    NSGradient(colors: [colour(0x33291F), colour(0x15110D)])!.draw(in: body, angle: -90)
    // Lamplight from the top right.
    let light = NSPoint(x: body.minX + w * 0.72, y: body.minY + w * 0.8)
    NSGradient(colors: [colour(0xF2A65A, 0.5), colour(0xF2A65A, 0)])!
        .draw(fromCenter: light, radius: 0, toCenter: light, radius: w * 0.75, options: [])

    // A sheet with one torn (deckled) edge down the right.
    let left = body.minX + w * 0.24, right = body.minX + w * 0.755
    let bottom = body.minY + w * 0.17, top = body.minY + w * 0.83
    let sheet = NSBezierPath()
    sheet.move(to: NSPoint(x: left, y: bottom))
    sheet.line(to: NSPoint(x: left, y: top))
    for i in 0...36 {
        let t = CGFloat(i) / 36
        let tear = sin(t * 23) * 0.009 + sin(t * 51 + 1) * 0.007 + sin(t * 9 + 2) * 0.010
        sheet.line(to: NSPoint(x: right + w * tear, y: top - (top - bottom) * t))
    }
    sheet.close()
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.5)
    shadow.shadowBlurRadius = w * 0.06
    shadow.shadowOffset = NSSize(width: -w * 0.015, height: -w * 0.03)
    shadow.set()
    colour(0xF3E9D2).setFill()
    sheet.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(colors: [colour(0xE2D0AB), colour(0xFAF2E0)])!.draw(in: sheet, angle: 50)

    // Lines of text, the last one short.
    colour(0x2A241C, 0.85).setFill()
    for (i, length) in [0.34, 0.37, 0.35, 0.2].enumerated() {
        let bar = NSRect(x: left + w * 0.07, y: top - w * (0.16 + 0.115 * CGFloat(i)),
                         width: w * length, height: w * 0.038)
        NSBezierPath(roundedRect: bar, xRadius: bar.height / 2, yRadius: bar.height / 2).fill()
    }
}

for (name, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128),
                   ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512),
                   ("512x512@2x", 1024)] {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    draw(CGFloat(px))
    try rep.representation(using: .png, properties: [:])!.write(to: URL(filePath: "\(out)/icon_\(name).png"))
}
