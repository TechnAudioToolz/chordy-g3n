// Draws the app icon: swift scripts/icon.swift <output.iconset>
import AppKit
let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for (points, scale) in [16, 32, 128, 256, 512].flatMap({ p in [1, 2].map { (p, $0) } }) {
    let px = points * scale
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let t = NSAffineTransform(); t.scale(by: CGFloat(px) / 1024); t.concat()
    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
    NSColor(srgbRed: 0.24, green: 0.15, blue: 0.115, alpha: 1).setFill(); tile.fill(); tile.addClip()
    NSColor(white: 0.62, alpha: 1).setFill()
    for y in [330.0, 600] { NSRect(x: 100, y: y, width: 824, height: 18).fill() }
    NSColor(srgbRed: 0.93, green: 0.91, blue: 0.85, alpha: 1).setFill()
    NSRect(x: 100, y: 850, width: 824, height: 74).fill()
    NSColor(srgbRed: 0.85, green: 0.78, blue: 0.62, alpha: 1).setFill()
    for i in 0..<4 { NSRect(x: 235 + Double(i) * 180, y: 100, width: 20 - Double(i) * 3, height: 750).fill() }
    func dot(_ x: Double, _ y: Double, _ c: NSColor) { c.setFill(); NSBezierPath(ovalIn: NSRect(x: x - 72, y: y - 72, width: 144, height: 144)).fill() }
    let surf = NSColor(srgbRed: 0.55, green: 0.83, blue: 0.74, alpha: 1)
    dot(245, 220, NSColor(srgbRed: 0.95, green: 0.42, blue: 0.35, alpha: 1)); dot(425, 470, surf); dot(780, 735, surf)
    NSGraphicsContext.restoreGraphicsState()
    let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
    try rep.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name))
}
