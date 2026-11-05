// Renders the app icon into an .icns file.
//   xcrun swift scripts/make-icon.swift Resources/AppIcon.icns
import AppKit

let output = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Resources/AppIcon.icns"

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

func render(size: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(size) / 1024

    // Squircle-ish tile, inset like system icons.
    let tile = NSRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s)
    let tilePath = NSBezierPath(roundedRect: tile, xRadius: 185 * s, yRadius: 185 * s)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
    shadow.shadowBlurRadius = 24 * s
    shadow.shadowOffset = NSSize(width: 0, height: -10 * s)
    shadow.set()
    color(0x1B1D2A).setFill()
    tilePath.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: color(0x2E3350), ending: color(0x12131C))!.draw(in: tilePath, angle: -90)

    // Trackpad surface.
    let pad = NSRect(x: 205 * s, y: 270 * s, width: 614 * s, height: 484 * s)
    let padPath = NSBezierPath(roundedRect: pad, xRadius: 58 * s, yRadius: 58 * s)
    NSGradient(starting: color(0xFFFFFF, 0.16), ending: color(0xFFFFFF, 0.06))!.draw(in: padPath, angle: -90)
    color(0xFFFFFF, 0.22).setStroke()
    padPath.lineWidth = 5 * s
    padPath.stroke()

    let accent = NSGradient(starting: color(0x8FB4FF), ending: color(0xC08CFF))!

    // Right edge: volume, tall bar.
    let trackW: CGFloat = 26 * s
    func bar(_ rect: NSRect, fill: CGFloat, vertical: Bool) {
        let track = NSBezierPath(roundedRect: rect, xRadius: trackW / 2, yRadius: trackW / 2)
        color(0xFFFFFF, 0.12).setFill()
        track.fill()
        var filled = rect
        if vertical { filled.size.height *= fill } else { filled.size.width *= fill }
        let fillPath = NSBezierPath(roundedRect: filled, xRadius: trackW / 2, yRadius: trackW / 2)
        accent.draw(in: fillPath, angle: vertical ? 90 : 0)
    }
    bar(NSRect(x: pad.maxX - 58 * s, y: pad.minY + 70 * s, width: trackW, height: pad.height - 150 * s), fill: 0.72, vertical: true)
    bar(NSRect(x: pad.minX + 32 * s, y: pad.minY + 70 * s, width: trackW, height: pad.height - 150 * s), fill: 0.42, vertical: true)
    bar(NSRect(x: pad.midX - 120 * s, y: pad.maxY - 56 * s, width: 240 * s, height: trackW), fill: 0.6, vertical: false)

    // Corner dots.
    for point in [NSPoint(x: pad.minX + 45 * s, y: pad.maxY - 43 * s), NSPoint(x: pad.maxX - 45 * s, y: pad.maxY - 43 * s)] {
        color(0xFFFFFF, 0.55).setFill()
        NSBezierPath(ovalIn: NSRect(x: point.x - 11 * s, y: point.y - 11 * s, width: 22 * s, height: 22 * s)).fill()
    }

    // Bottom media hint.
    color(0xFFFFFF, 0.35).setFill()
    NSBezierPath(roundedRect: NSRect(x: pad.midX - 70 * s, y: pad.minY + 34 * s, width: 140 * s, height: 10 * s),
                 xRadius: 5 * s, yRadius: 5 * s).fill()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let fm = FileManager.default
let iconset = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("Medi-\(UUID().uuidString).iconset")
try! fm.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try! render(size: base).write(to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    try! render(size: base * 2).write(to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
task.arguments = ["-c", "icns", iconset.path, "-o", output]
try! task.run()
task.waitUntilExit()
try? fm.removeItem(at: iconset)
print(task.terminationStatus == 0 ? "Wrote \(output)" : "iconutil failed")
