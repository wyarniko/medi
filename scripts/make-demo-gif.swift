// Renders docs/images/gestures.gif: an animated illustration of Medi's gestures.
//
//   xcrun swift scripts/make-demo-gif.swift [output.gif]
//
// It's a drawing, not a screen recording: a finger dot walks through each edge and
// corner gesture on a trackpad diagram styled like Medi's panel.
import AppKit
import ImageIO
import UniformTypeIdentifiers

let W = 720.0, H = 450.0, FPS = 15.0, renderScale = 4.0 / 3.0
let sceneLen = 2.8, sceneCount = 6
var currentTime = 0.0

// MARK: - Timing helpers

func clamp(_ x: Double) -> Double { min(max(x, 0), 1) }
func ease(_ x: Double) -> Double { let t = clamp(x); return t * t * (3 - 2 * t) }
func seg(_ t: Double, _ a: Double, _ b: Double) -> Double { ease((t - a) / (b - a)) }
func lerp(_ a: Double, _ b: Double, _ p: Double) -> Double { a + (b - a) * p }

/// Value along eased keyframes (time, value).
func path(_ t: Double, _ keys: [(Double, Double)]) -> Double {
    if t <= keys[0].0 { return keys[0].1 }
    for i in 1..<keys.count where t <= keys[i].0 {
        return lerp(keys[i - 1].1, keys[i].1, seg(t, keys[i - 1].0, keys[i].0))
    }
    return keys.last!.1
}

// MARK: - Layout (points, y down)

let pad = CGRect(x: 110, y: 40, width: 500, height: 310)   // 158 × 98 mm trackpad
let edge = 19.0                                             // 6 mm edge zone
let volX = pad.maxX - 48, brightX = pad.minX + 48
let barTop = 135.0, barBottom = 265.0
let keyY = 66.0, keyX0 = 285.0, keyX1 = 435.0
let mediaY = 315.0

func sliderY(_ level: Double) -> Double { 300 - level * 1.7 }
func keyFingerX(_ level: Double) -> Double { keyX0 + (keyX1 - keyX0) * level / 100 }

let volumeKeys: [(Double, Double)] = [(0.3, 55), (1.2, 85), (1.5, 85), (2.2, 55)]
let brightKeys: [(Double, Double)] = [(0.3, 70), (1.2, 30), (1.5, 30), (2.2, 70)]
let keyKeys: [(Double, Double)] = [(0.3, 30), (1.2, 90), (1.5, 90), (2.2, 30)]

// MARK: - State per moment

struct State {
    var vol = 55.0, bright = 70.0, key = 30.0
    var finger: CGPoint?
    var fingerAlpha = 0.0
    var zone: CGRect?
    var icon: String?
    var title = "", value = ""
    var labelAlpha = 0.0
    var caption = ""
    var captionAlpha = 0.0
    var forwardHighlight = 0.0, pillHighlight = 0.0
    var ripples: [(CGPoint, Double)] = []
    var level: Double?   // the slider being moved, for haptic ticks
    var active = -1      // 0 volume, 1 brightness, 2 keyboard light
    var seekTime: Double?  // Seek mode: playback position, in seconds
    var seekForward = true
}

func state(at t: Double) -> State {
    var s = State()
    let scene = Int(t / sceneLen) % sceneCount
    let u = t - Double(scene) * sceneLen
    let fingerIn = seg(u, 0, 0.25) * (1 - seg(u, 2.3, 2.6))
    s.labelAlpha = seg(u, 0.3, 0.5) * (1 - seg(u, 2.4, 2.75))
    s.captionAlpha = seg(u, 0, 0.3) * (1 - seg(u, 2.55, 2.8))

    switch scene {
    case 0:
        let l = path(u, volumeKeys)
        s.vol = l; s.level = l; s.active = 0
        s.finger = CGPoint(x: pad.maxX - edge / 2, y: sliderY(l)); s.fingerAlpha = fingerIn
        s.zone = CGRect(x: pad.maxX - edge, y: pad.minY, width: edge, height: pad.height)
        s.title = "Volume"; s.value = "\(Int(l.rounded()))%"
        s.caption = "Right edge: slide up or down for volume"
    case 1:
        let l = path(u, brightKeys)
        s.bright = l; s.level = l; s.active = 1
        s.finger = CGPoint(x: pad.minX + edge / 2, y: sliderY(l)); s.fingerAlpha = fingerIn
        s.zone = CGRect(x: pad.minX, y: pad.minY, width: edge, height: pad.height)
        s.title = "Brightness"; s.value = "\(Int(l.rounded()))%"
        s.caption = "Left edge: brightness of the display under the pointer"
    case 2:
        let l = path(u, keyKeys)
        s.key = l; s.level = l; s.active = 2
        s.finger = CGPoint(x: keyFingerX(l), y: pad.minY + edge / 2); s.fingerAlpha = fingerIn
        s.zone = CGRect(x: pad.minX, y: pad.minY, width: pad.width, height: edge)
        s.title = "Keyboard light"; s.value = "\(Int(l.rounded()))%"
        s.caption = "Top edge: slide sideways for the keyboard backlight"
    case 3:
        s.finger = CGPoint(x: lerp(300, 470, seg(u, 0.6, 0.95)), y: pad.maxY - edge / 2)
        s.fingerAlpha = seg(u, 0.2, 0.45) * (1 - seg(u, 1.0, 1.3))
        s.zone = CGRect(x: pad.minX, y: pad.maxY - edge, width: pad.width, height: edge)
        s.forwardHighlight = seg(u, 0.9, 1.05) * (1 - seg(u, 2.0, 2.5))
        s.icon = "forward.fill"; s.title = "Next track"
        s.labelAlpha = seg(u, 0.95, 1.15) * (1 - seg(u, 2.4, 2.75))
        s.caption = "Bottom edge, Tracks mode: swipe for the next or previous track"
    case 4:
        // Slow slide: a few seconds. Quick flick back: minutes.
        s.finger = CGPoint(x: path(u, [(0.3, 300), (1.2, 420), (1.5, 420), (1.95, 330)]), y: pad.maxY - edge / 2)
        s.fingerAlpha = fingerIn
        s.zone = CGRect(x: pad.minX, y: pad.maxY - edge, width: pad.width, height: edge)
        s.seekTime = path(u, [(0.3, 222), (1.2, 252), (1.5, 252), (1.95, 132)])
        s.seekForward = u < 1.35
        s.caption = "Bottom edge, Seek mode: slide to scrub a video, flick to jump far"
    default:
        let corner = CGPoint(x: pad.minX + 16, y: pad.minY + 16)
        let taps = [0.6, 0.85]
        let pressed = taps.contains { abs(u - $0) < 0.06 }
        s.finger = corner
        s.fingerAlpha = seg(u, 0.35, 0.5) * (1 - seg(u, 1.05, 1.3)) * (pressed ? 1 : 0.75)
        s.zone = CGRect(x: pad.minX, y: pad.minY, width: 40, height: 40)
        s.ripples = taps.compactMap { tap in
            let p = (u - tap) / 0.5
            return (0...1).contains(p) ? (corner, p) : nil
        }
        s.pillHighlight = seg(u, 0.9, 1.0) * (1 - seg(u, 2.0, 2.5))
        s.icon = "rectangle.3.group"; s.title = "Mission Control"
        s.labelAlpha = seg(u, 0.95, 1.15) * (1 - seg(u, 2.4, 2.75))
        s.caption = "Corners: double-tap for an action you pick"
    }
    return s
}

// MARK: - Drawing

let videoLength = 605.0
func clock(_ seconds: Double) -> String {
    let s = Int(seconds.rounded())
    return String(format: "%d:%02d", s / 60, s % 60)
}

let bg = NSColor(srgbRed: 0.075, green: 0.075, blue: 0.082, alpha: 1)
let padFill = NSColor(srgbRed: 0.12, green: 0.12, blue: 0.13, alpha: 1)
let padStroke = NSColor(srgbRed: 0.22, green: 0.22, blue: 0.24, alpha: 1)
let track = NSColor(srgbRed: 0.24, green: 0.24, blue: 0.26, alpha: 1)
let accent = NSColor(srgbRed: 0.23, green: 0.51, blue: 0.96, alpha: 1)
let dim = NSColor(white: 0.6, alpha: 1)

func fill(_ r: CGRect, _ radius: Double, _ c: NSColor) {
    c.setFill(); NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius).fill()
}

func text(_ s: String, _ c: CGPoint, _ size: Double, _ weight: NSFont.Weight, _ color: NSColor, mono: Bool = false) {
    let font = mono ? NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
                    : NSFont.systemFont(ofSize: size, weight: weight)
    let str = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color])
    let sz = str.size()
    str.draw(at: NSPoint(x: c.x - sz.width / 2, y: c.y - sz.height / 2))
}

func symbol(_ name: String, _ c: CGPoint, _ size: Double, _ color: NSColor) {
    let cfg = NSImage.SymbolConfiguration(pointSize: size, weight: .semibold)
        .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
    guard let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
        .withSymbolConfiguration(cfg) else { return }
    let r = NSRect(x: c.x - img.size.width / 2, y: c.y - img.size.height / 2,
                   width: img.size.width, height: img.size.height)
    img.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
}

func vBar(x: Double, level: Double, icon: String, active: Bool) {
    let h = barBottom - barTop
    fill(CGRect(x: x - 4, y: barTop, width: 8, height: h), 4, track)
    let fh = h * level / 100
    fill(CGRect(x: x - 4, y: barBottom - fh, width: 8, height: fh), 4, active ? accent : dim)
    symbol(icon, CGPoint(x: x, y: barTop - 22), 15, active ? accent : .white)
    text("\(Int(level.rounded()))", CGPoint(x: x, y: barBottom + 20), 13, .medium, active ? accent : dim, mono: true)
}

func pill(_ label: String, _ c: CGPoint, highlight: Double) {
    let str = NSAttributedString(string: label, attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .semibold)])
    let w = str.size().width + 18
    let r = CGRect(x: c.x - w / 2, y: c.y - 11, width: w, height: 22)
    fill(r, 11, track.blended(withFraction: highlight, of: accent)!)
    text(label, c, 11, .semibold, NSColor(white: lerp(0.8, 1, highlight), alpha: 1))
}

func draw(_ s: State) {
    fill(CGRect(x: 0, y: 0, width: W, height: H), 0, bg)
    fill(pad, 22, padStroke)
    fill(pad.insetBy(dx: 1.5, dy: 1.5), 20.5, padFill)

    // Edge zones: faint always, the active one in accent.
    let faint = NSColor(white: 1, alpha: 0.035)
    fill(CGRect(x: pad.minX + 3, y: pad.minY + 3, width: edge - 3, height: pad.height - 6), 8, faint)
    fill(CGRect(x: pad.maxX - edge, y: pad.minY + 3, width: edge - 3, height: pad.height - 6), 8, faint)
    fill(CGRect(x: pad.minX + 3, y: pad.minY + 3, width: pad.width - 6, height: edge - 3), 8, faint)
    fill(CGRect(x: pad.minX + 3, y: pad.maxY - edge, width: pad.width - 6, height: edge - 3), 8, faint)
    if let z = s.zone {
        fill(z.insetBy(dx: 2, dy: 2), 8, accent.withAlphaComponent(0.25 * max(s.fingerAlpha, s.labelAlpha)))
    }

    // Controls
    let scene = s.active
    vBar(x: volX, level: s.vol, icon: "speaker.wave.2.fill", active: scene == 0)
    vBar(x: brightX, level: s.bright, icon: "sun.max.fill", active: scene == 1)
    fill(CGRect(x: keyX0, y: keyY - 3, width: keyX1 - keyX0, height: 6), 3, track)
    fill(CGRect(x: keyX0, y: keyY - 3, width: (keyX1 - keyX0) * s.key / 100, height: 6), 3, scene == 2 ? accent : dim)
    symbol("light.min", CGPoint(x: keyX0 - 20, y: keyY), 13, scene == 2 ? accent : .white)
    symbol("light.max", CGPoint(x: keyX1 + 20, y: keyY), 13, scene == 2 ? accent : .white)
    pill("Mission Control", CGPoint(x: 190, y: keyY), highlight: s.pillHighlight)
    pill("Mute", CGPoint(x: 560, y: keyY), highlight: 0)
    symbol("backward.fill", CGPoint(x: 320, y: mediaY), 14, .white)
    symbol("playpause.fill", CGPoint(x: 360, y: mediaY), 14, .white)
    symbol("forward.fill", CGPoint(x: 400, y: mediaY), 14 + 4 * s.forwardHighlight,
           NSColor.white.blended(withFraction: s.forwardHighlight, of: accent)!)

    // Center readout
    let mid = CGPoint(x: pad.midX, y: pad.midY - 8)
    if s.labelAlpha < 0.99 {
        text("Slide an edge", mid, 15, .regular, NSColor(white: 0.45, alpha: 1 - s.labelAlpha))
    }
    if s.labelAlpha > 0.01 {
        if let t = s.seekTime {
            let a = s.labelAlpha
            symbol(s.seekForward ? "goforward" : "gobackward", CGPoint(x: mid.x, y: mid.y - 34), 26,
                   NSColor.white.withAlphaComponent(a))
            text("\(clock(t)) / \(clock(videoLength))", CGPoint(x: mid.x, y: mid.y + 4), 26, .bold,
                 NSColor.white.withAlphaComponent(a), mono: true)
            let bar = CGRect(x: mid.x - 100, y: mid.y + 32, width: 200, height: 6)
            fill(bar, 3, track.withAlphaComponent(a))
            fill(CGRect(x: bar.minX, y: bar.minY, width: bar.width * t / videoLength, height: bar.height), 3,
                 accent.withAlphaComponent(a))
        } else if let icon = s.icon {
            symbol(icon, CGPoint(x: mid.x, y: mid.y - 16), 30, NSColor.white.withAlphaComponent(s.labelAlpha))
            text(s.title, CGPoint(x: mid.x, y: mid.y + 22), 18, .semibold, NSColor.white.withAlphaComponent(s.labelAlpha))
        } else {
            text(s.title, CGPoint(x: mid.x, y: mid.y - 24), 14, .medium, dim.withAlphaComponent(s.labelAlpha))
            text(s.value, CGPoint(x: mid.x, y: mid.y + 8), 40, .bold, NSColor.white.withAlphaComponent(s.labelAlpha), mono: true)
        }
    }

    // Ripples for corner taps
    for (c, p) in s.ripples {
        let r = 10 + 26 * p
        accent.withAlphaComponent(0.8 * (1 - p)).setStroke()
        let ring = NSBezierPath(ovalIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
        ring.lineWidth = 2.5; ring.stroke()
    }

    // Finger
    if let f = s.finger, s.fingerAlpha > 0.01 {
        let a = s.fingerAlpha
        for (r, alpha) in [(26.0, 0.10), (20.0, 0.18)] {
            NSColor.white.withAlphaComponent(alpha * a).setFill()
            NSBezierPath(ovalIn: CGRect(x: f.x - r, y: f.y - r, width: 2 * r, height: 2 * r)).fill()
        }
        NSColor.white.withAlphaComponent(0.92 * a).setFill()
        NSBezierPath(ovalIn: CGRect(x: f.x - 13, y: f.y - 13, width: 26, height: 26)).fill()
    }

    // Haptic tick: a ring each time the level crosses a 1/16 step.
    if let f = s.finger, s.level != nil {
        for k in 0..<4 {
            let t1 = currentTime - Double(k) / FPS, t0 = t1 - 1 / FPS
            guard let l1 = state(at: max(t1, 0)).level, let l0 = state(at: max(t0, 0)).level else { continue }
            if Int(l1 / 6.25) != Int(l0 / 6.25) {
                let r = 16 + Double(k) * 5
                accent.withAlphaComponent(0.6 * (1 - Double(k) / 4)).setStroke()
                let ring = NSBezierPath(ovalIn: CGRect(x: f.x - r, y: f.y - r, width: 2 * r, height: 2 * r))
                ring.lineWidth = 2; ring.stroke()
            }
        }
    }

    // Caption
    text(s.caption, CGPoint(x: W / 2, y: pad.maxY + 50), 17, .medium,
         NSColor(white: 0.85, alpha: s.captionAlpha))
}

// MARK: - Render

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "docs/images/gestures.gif"
let pw = Int(W * renderScale), ph = Int(H * renderScale)
let ctx = CGContext(data: nil, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.translateBy(x: 0, y: Double(ph))
ctx.scaleBy(x: renderScale, y: -renderScale)
NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)

let frameCount = Int(sceneLen * Double(sceneCount) * FPS)
let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: out) as CFURL,
                                           UTType.gif.identifier as CFString, frameCount, nil)!
CGImageDestinationSetProperties(dest, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
let frameProps = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 1 / FPS,
                                                  kCGImagePropertyGIFUnclampedDelayTime: 1 / FPS]] as CFDictionary
for i in 0..<frameCount {
    currentTime = Double(i) / FPS
    draw(state(at: currentTime))
    CGImageDestinationAddImage(dest, ctx.makeImage()!, frameProps)
}
guard CGImageDestinationFinalize(dest) else { fatalError("Could not write \(out)") }
print("Wrote \(out): \(frameCount) frames, \(pw)×\(ph)")
