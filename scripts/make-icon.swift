// Draws the app icon. Usage: swift scripts/make-icon.swift  (writes Resources/Stash.icns)
import AppKit

func color(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

func rounded(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> NSBezierPath {
    NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r)
}

func withShadow(_ alpha: CGFloat, blur: CGFloat, dy: CGFloat, scale: CGFloat, _ draw: () -> Void) {
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = color(0x06122B, alpha)
    shadow.shadowBlurRadius = blur * scale // shadows ignore the transform
    shadow.shadowOffset = NSSize(width: 0, height: dy * scale)
    shadow.set()
    draw()
    NSGraphicsContext.restoreGraphicsState()
}

/// Draws on a 1024-point canvas: a stack of clips held by a clipboard clasp.
func drawIcon(scale s: CGFloat) {
    let body = rounded(100, 100, 824, 824, 186)
    withShadow(0.35, blur: 24, dy: -10, scale: s) { color(0x1D4FD8).setFill(); body.fill() }
    NSGradient(starting: color(0x2FB8C6), ending: color(0x1B3FA8))!.draw(in: body, angle: -90)

    // Older clips peeking out below the newest one.
    color(0xFFFFFF, 0.35).setFill(); rounded(342, 212, 340, 200, 44).fill()
    color(0xFFFFFF, 0.6).setFill(); rounded(306, 258, 412, 240, 48).fill()
    withShadow(0.3, blur: 30, dy: -8, scale: s) { NSColor.white.setFill(); rounded(270, 310, 484, 446, 54).fill() }

    color(0xF5A524).setFill(); rounded(336, 564, 270, 48, 24).fill()
    color(0xB9C6DC).setFill()
    rounded(336, 476, 352, 48, 24).fill()
    rounded(336, 388, 210, 48, 24).fill()

    // Clasp
    withShadow(0.3, blur: 14, dy: -5, scale: s) {
        color(0x14264F).setFill(); rounded(392, 692, 240, 112, 40).fill()
    }
    color(0xFFFFFF, 0.9).setFill(); rounded(484, 740, 56, 32, 16).fill()
}

func png(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px) / 1024
    let t = NSAffineTransform(); t.scale(by: s); t.concat()
    drawIcon(scale: s)
    return rep.representation(using: .png, properties: [:])!
}

let fm = FileManager.default
let iconset = fm.temporaryDirectory.appendingPathComponent("Stash-\(UUID().uuidString).iconset")
try fm.createDirectory(at: iconset, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    try png(size).write(to: iconset.appendingPathComponent("icon_\(size)x\(size).png"))
    try png(size * 2).write(to: iconset.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
let tool = Process()
tool.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
tool.arguments = ["-c", "icns", iconset.path, "-o", "Resources/Stash.icns"]
try tool.run()
tool.waitUntilExit()
try fm.removeItem(at: iconset)
exit(tool.terminationStatus)
