import AppKit

let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

func drawIcon(pixels: Int) -> Data {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                 colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    let context = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.current = context
    let scale = CGFloat(pixels) / 1024
    context.cgContext.scaleBy(x: scale, y: scale)

    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824),
                            xRadius: 186, yRadius: 186)
    let fill = NSGradient(starting: NSColor(srgbRed: 0.04, green: 0.24, blue: 0.72, alpha: 1),
                          ending: NSColor(srgbRed: 0, green: 0.74, blue: 0.75, alpha: 1))!
    fill.draw(in: tile, angle: 65)

    func rounded(_ rect: NSRect, radius: CGFloat, color: NSColor) {
        color.setFill()
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
    }

    func display(left: CGFloat, bottom: CGFloat, color: NSColor) {
        let rect = NSRect(x: left, y: bottom, width: 448, height: 310)
        rounded(NSRect(x: rect.midX - 30, y: bottom - 78, width: 60, height: 100), radius: 8, color: color)
        rounded(NSRect(x: rect.midX - 112, y: bottom - 98, width: 224, height: 52), radius: 26, color: color)
        rounded(rect, radius: 56, color: color)
        rounded(rect.insetBy(dx: 52, dy: 52), radius: 12,
                color: NSColor(srgbRed: 0.02, green: 0.16, blue: 0.34, alpha: 1))
    }

    display(left: 394, bottom: 474, color: NSColor(srgbRed: 0.70, green: 1, blue: 1, alpha: 1))
    display(left: 182, bottom: 338, color: .white)
    return bitmap.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    for factor in [1, 2] {
        let suffix = factor == 1 ? "" : "@2x"
        let output = directory.appendingPathComponent("icon_\(size)x\(size)\(suffix).png")
        try drawIcon(pixels: size * factor).write(to: output)
    }
}