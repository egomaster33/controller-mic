// Draws AppIcon.iconset. Usage: make_icon <output.iconset>
import AppKit
let out = CommandLine.arguments[1]
try! FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
func c(_ h: Int, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(h >> 16 & 255)/255, green: CGFloat(h >> 8 & 255)/255, blue: CGFloat(h & 255)/255, alpha: a)
}
func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> NSBezierPath { NSBezierPath(ovalIn: NSRect(x: x-r, y: y-r, width: 2*r, height: 2*r)) }
func shadow(_ col: NSColor, _ blur: CGFloat, _ dy: CGFloat, _ k: CGFloat, _ f: () -> Void) {
    NSGraphicsContext.saveGraphicsState()
    let s = NSShadow(); s.shadowColor = col; s.shadowBlurRadius = blur*k; s.shadowOffset = NSSize(width: 0, height: dy*k); s.set()
    f(); NSGraphicsContext.restoreGraphicsState()
}
func draw(_ px: Int) {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let k = CGFloat(px)/1024
    let t = NSAffineTransform(); t.scale(by: k); t.concat()
    // body
    let body = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    shadow(c(0, 0.35), 24, -12, k) { c(0x16191F).setFill(); body.fill() }
    NSGradient(starting: c(0x3A404B), ending: c(0x12151A))!.draw(in: body, angle: -90)
    // button: dark well, then green cap
    c(0x07090B).setFill(); circle(512, 512, 330).fill()
    shadow(c(0x5CF08A, 0.55), 60, 0, k) { c(0x22B35A).setFill(); circle(512, 512, 286).fill() }
    NSGradient(starting: c(0x6BF29A), ending: c(0x149A4A))!.draw(in: circle(512, 512, 286), angle: -90)
    // microphone
    NSColor.white.set()
    NSBezierPath(roundedRect: NSRect(x: 446, y: 478, width: 132, height: 236), xRadius: 66, yRadius: 66).fill()
    let p = NSBezierPath(); p.lineWidth = 36; p.lineCapStyle = .round
    p.move(to: NSPoint(x: 394, y: 556)); p.line(to: NSPoint(x: 394, y: 536))
    p.appendArc(withCenter: NSPoint(x: 512, y: 536), radius: 118, startAngle: 180, endAngle: 360)
    p.line(to: NSPoint(x: 630, y: 556))
    p.move(to: NSPoint(x: 512, y: 418)); p.line(to: NSPoint(x: 512, y: 334))
    p.move(to: NSPoint(x: 440, y: 334)); p.line(to: NSPoint(x: 584, y: 334))
    p.stroke()
    NSGraphicsContext.restoreGraphicsState()
    let png = rep.representation(using: .png, properties: [:])!
    for (pt, s) in [(16,1),(16,2),(32,1),(32,2),(128,1),(128,2),(256,1),(256,2),(512,1),(512,2)] where pt*s == px {
        try! png.write(to: URL(fileURLWithPath: "\(out)/icon_\(pt)x\(pt)\(s == 2 ? "@2x" : "").png"))
    }
}
[16,32,64,128,256,512,1024].forEach(draw)
