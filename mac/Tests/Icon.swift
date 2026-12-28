// Draws the app icon: swift Icon.swift out.png [square]   (square = no margin, for Windows)
import AppKit
let S: CGFloat = 1024, square = CommandLine.arguments.count > 2
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
func c(_ h: UInt32, _ a: CGFloat = 1) -> NSColor { NSColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a) }
let m: CGFloat = square ? 24 : 100, box = NSRect(x: m, y: m, width: S - 2 * m, height: S - 2 * m), k = box.width / 824
let bg = NSBezierPath(roundedRect: box, xRadius: 185 * k, yRadius: 185 * k)
NSGradient(starting: c(0x2F74FF), ending: c(0x0A2A86))!.draw(in: bg, angle: -70)
bg.addClip()
func window(_ r: NSRect, _ bar: UInt32, _ body: UInt32, _ lines: UInt32) {
    NSGraphicsContext.saveGraphicsState()
    let s = NSShadow(); s.shadowColor = c(0, 0.35); s.shadowBlurRadius = 34 * k; s.shadowOffset = NSSize(width: 0, height: -14 * k); s.set()
    let p = NSBezierPath(roundedRect: r, xRadius: 44 * k, yRadius: 44 * k); c(body).setFill(); p.fill()
    NSGraphicsContext.restoreGraphicsState(); NSGraphicsContext.saveGraphicsState(); p.addClip()
    c(bar).setFill(); NSRect(x: r.minX, y: r.maxY - 92 * k, width: r.width, height: 92 * k).fill()
    c(lines).setFill()
    for (i, w) in [0.62, 0.44, 0.54].enumerated() { NSBezierPath(roundedRect: NSRect(x: r.minX + 40 * k, y: r.maxY - (160 + CGFloat(i) * 62) * k, width: (r.width - 40 * k) * w, height: 26 * k), xRadius: 13 * k, yRadius: 13 * k).fill() }
    NSGraphicsContext.restoreGraphicsState()
}
func at(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> NSRect { NSRect(x: box.minX + x * k, y: box.minY + y * k, width: w * k, height: h * k) }
window(at(116, 196, 280, 400), 0xF2B14A, 0xFFF6E6, 0xEBCB93)
window(at(428, 196, 280, 400), 0x7DB0FF, 0xF5F8FF, 0xB3CDF7)
// The swipe that put them there.
let a = NSBezierPath(); a.lineWidth = 34 * k; a.lineCapStyle = .round; a.lineJoinStyle = .round
let t = at(568, 632, 0, 0).origin
a.move(to: t); a.line(to: NSPoint(x: t.x, y: t.y + 96 * k)); a.move(to: NSPoint(x: t.x - 46 * k, y: t.y + 54 * k)); a.line(to: NSPoint(x: t.x, y: t.y + 100 * k)); a.line(to: NSPoint(x: t.x + 46 * k, y: t.y + 54 * k))
c(0xFFFFFF).setStroke(); a.stroke()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
