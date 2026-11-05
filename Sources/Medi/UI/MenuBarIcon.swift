import AppKit

/// Template glyph: a trackpad outline with a slider on each side edge.
enum MenuBarIcon {
    static let image: NSImage = {
        let image = NSImage(size: NSSize(width: 20, height: 16), flipped: false) { _ in
            NSColor.black.setStroke()
            NSColor.black.setFill()

            let body = NSBezierPath(roundedRect: NSRect(x: 1.5, y: 1.5, width: 17, height: 13), xRadius: 3, yRadius: 3)
            body.lineWidth = 1.4
            body.stroke()

            // Right edge: volume, mostly full.
            NSBezierPath(roundedRect: NSRect(x: 14.2, y: 4, width: 1.8, height: 6.5), xRadius: 0.9, yRadius: 0.9).fill()
            // Left edge: brightness, lower.
            NSBezierPath(roundedRect: NSRect(x: 4, y: 4, width: 1.8, height: 3.8), xRadius: 0.9, yRadius: 0.9).fill()
            // Top edge: key light.
            NSBezierPath(roundedRect: NSRect(x: 7.5, y: 11.6, width: 4, height: 1.2), xRadius: 0.6, yRadius: 0.6).fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Medi"
        return image
    }()
}
