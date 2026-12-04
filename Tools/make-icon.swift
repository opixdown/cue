// Renders Resources/AppIcon.icns. Run: swift Tools/make-icon.swift
import AppKit

func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

func render(size: Int) -> Data {
    let s = CGFloat(size)
    let k = s / 1024
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
    // Flip so y grows downward, like the design.
    ctx.translateBy(x: 0, y: s)
    ctx.scaleBy(x: 1, y: -1)

    // Squircle-ish tile on Apple's icon grid.
    let tile = CGRect(x: 100 * k, y: 100 * k, width: 824 * k, height: 824 * k)
    let tilePath = CGPath(roundedRect: tile, cornerWidth: 185 * k, cornerHeight: 185 * k, transform: nil)
    ctx.saveGState()
    ctx.addPath(tilePath)
    ctx.clip()
    let bg = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                        colors: [color(0x4A4A4E), color(0x232325)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: tile.minY), end: CGPoint(x: 0, y: tile.maxY), options: [])

    // The prompter: a notch tab flowing into a wide rounded body.
    let body = CGRect(x: 212 * k, y: 300 * k, width: 600 * k, height: 330 * k)
    let tab = CGRect(x: 392 * k, y: 100 * k, width: 240 * k, height: 230 * k)
    let shape = CGMutablePath()
    shape.addRoundedRect(in: body, cornerWidth: 70 * k, cornerHeight: 70 * k)
    shape.addRect(tab)

    ctx.addPath(shape)
    ctx.setFillColor(color(0x050404))
    ctx.fillPath()

    // Lines of script: read (dim), current, upcoming.
    func bar(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ c: CGColor) {
        let r = CGRect(x: x * k, y: y * k, width: w * k, height: 34 * k)
        ctx.addPath(CGPath(roundedRect: r, cornerWidth: 17 * k, cornerHeight: 17 * k, transform: nil))
        ctx.setFillColor(c)
        ctx.fillPath()
    }
    bar(276, 372, 300, color(0xFFFFFF, 0.28))
    bar(596, 372, 150, color(0xFFFFFF, 0.28))
    bar(276, 446, 150, color(0xFFFFFF))
    bar(446, 446, 300, color(0xFFFFFF, 0.8))
    bar(276, 520, 380, color(0xFFFFFF, 0.5))

    // Camera dot in the notch.
    ctx.addEllipse(in: CGRect(x: 496 * k, y: 186 * k, width: 32 * k, height: 32 * k))
    ctx.setFillColor(color(0x1E2A33))
    ctx.fillPath()
    ctx.restoreGState()

    // Hairline edge on the tile.
    ctx.addPath(tilePath)
    ctx.setStrokeColor(color(0xFFFFFF, 0.08))
    ctx.setLineWidth(3 * k)
    ctx.strokePath()

    return rep.representation(using: .png, properties: [:])!
}

let root = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
let iconset = root.appendingPathComponent("build/AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try render(size: base).write(to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    try render(size: base * 2).write(to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
try render(size: 1024).write(to: root.appendingPathComponent("build/AppIcon-1024.png"))
print("Wrote \(iconset.path)")
