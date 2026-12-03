// Draws AppIcon.icns: swift make_icon.swift <dir> && iconutil -c icns <dir>/AppIcon.iconset -o AppIcon.icns
import AppKit
let out = CommandLine.arguments[1]
func render(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px)
    // macOS icon grid: 824/1024 body, centred.
    let inset = s * 100 / 1024
    let body = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let path = NSBezierPath(roundedRect: body, xRadius: body.width * 0.225, yRadius: body.width * 0.225)
    NSGradient(starting: NSColor(calibratedRed: 0.20, green: 0.52, blue: 0.98, alpha: 1),
               ending: NSColor(calibratedRed: 0.07, green: 0.30, blue: 0.80, alpha: 1))!.draw(in: path, angle: -90)
    // Hand-drawn label printer (in 1024-unit coordinates, origin bottom-left).
    func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> NSRect { NSRect(x: x * s / 1024, y: y * s / 1024, width: w * s / 1024, height: h * s / 1024) }
    func u(_ v: CGFloat) -> CGFloat { v * s / 1024 }
    let white = NSColor.white
    let shade = NSColor(calibratedWhite: 1, alpha: 0.55)
    let ink = NSColor(calibratedRed: 0.08, green: 0.22, blue: 0.55, alpha: 1)
    // printer body
    white.setFill(); NSBezierPath(roundedRect: r(232, 470, 560, 250), xRadius: u(70), yRadius: u(70)).fill()
    // top lid
    shade.setFill(); NSBezierPath(roundedRect: r(302, 690, 420, 70), xRadius: u(30), yRadius: u(30)).fill()
    // output slot
    ink.setFill(); NSBezierPath(roundedRect: r(302, 520, 420, 26), xRadius: u(13), yRadius: u(13)).fill()
    // status light
    NSColor(calibratedRed: 0.35, green: 0.85, blue: 0.45, alpha: 1).setFill()
    NSBezierPath(ovalIn: r(680, 630, 44, 44)).fill()
    // label coming out
    white.setFill(); NSBezierPath(roundedRect: r(342, 250, 340, 290), xRadius: u(18), yRadius: u(18)).fill()
    // barcode
    ink.setFill()
    var x: CGFloat = 382
    for w: CGFloat in [10, 22, 8, 14, 26, 8, 18, 10, 24, 8, 14, 20, 8] { NSBezierPath(rect: r(x, 300, w, 110)).fill(); x += w + 9 }
    // address lines
    NSBezierPath(roundedRect: r(382, 450, 180, 18), xRadius: u(9), yRadius: u(9)).fill()
    NSBezierPath(roundedRect: r(382, 425, 130, 14), xRadius: u(7), yRadius: u(7)).fill()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}
let set = out + "/AppIcon.iconset"
try? FileManager.default.createDirectory(atPath: set, withIntermediateDirectories: true)
for pt in [16, 32, 128, 256, 512] {
    try! render(pt).write(to: URL(fileURLWithPath: "\(set)/icon_\(pt)x\(pt).png"))
    try! render(pt * 2).write(to: URL(fileURLWithPath: "\(set)/icon_\(pt)x\(pt)@2x.png"))
}
