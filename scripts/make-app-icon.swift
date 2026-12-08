// Renders the app icon (Resources/AppIcon.icns): the menu bar shield, left half solid, in a light
// VPN purple on a white macOS-style rounded tile.
// Usage: swift scripts/make-app-icon.swift   (run from the repo root)
import AppKit

let purple = NSColor(srgbRed: 0.553, green: 0.420, blue: 1.0, alpha: 1)   // #8D6BFF

/// The same outline as the menu bar shield (ShieldImage.swift), in an 18 × 18 box, y pointing down.
func shieldOutline() -> NSBezierPath {
    let path = NSBezierPath()
    path.move(to: NSPoint(x: 9, y: 1.4))
    path.line(to: NSPoint(x: 15.4, y: 3.9))
    path.line(to: NSPoint(x: 15.4, y: 8.6))
    path.curve(to: NSPoint(x: 9, y: 16.8), controlPoint1: NSPoint(x: 15.4, y: 12.5), controlPoint2: NSPoint(x: 12.7, y: 15.3))
    path.curve(to: NSPoint(x: 2.6, y: 8.6), controlPoint1: NSPoint(x: 5.3, y: 15.3), controlPoint2: NSPoint(x: 2.6, y: 12.5))
    path.line(to: NSPoint(x: 2.6, y: 3.9))
    path.close()
    path.lineJoinStyle = .round
    return path
}

func render(pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    let cg = ctx.cgContext
    let s = CGFloat(pixels) / 1024
    // Work in a 1024 canvas, y pointing down.
    cg.translateBy(x: 0, y: CGFloat(pixels))
    cg.scaleBy(x: s, y: -s)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)

    // macOS icon grid: an 824 tile centred in 1024, corner radius ~185, with a soft drop shadow.
    let tile = NSRect(x: 100, y: 100, width: 824, height: 824)
    let tilePath = NSBezierPath(roundedRect: tile, xRadius: 185, yRadius: 185)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.25)
    shadow.shadowBlurRadius = 20
    shadow.shadowOffset = NSSize(width: 0, height: 10)   // flipped context: positive is down
    shadow.set()
    NSColor.white.setFill()
    tilePath.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1),
               ending: NSColor(srgbRed: 0.945, green: 0.93, blue: 1, alpha: 1))!.draw(in: tilePath, angle: 90)

    // The shield, scaled from its 18-unit box to fill most of the tile.
    let unit: CGFloat = 36
    let transform = NSAffineTransform()
    transform.translateX(by: 512 - 9 * unit, yBy: 512 - 9.1 * unit)
    transform.scale(by: unit)
    transform.concat()

    let shield = shieldOutline()
    NSGraphicsContext.saveGraphicsState()
    NSBezierPath(rect: NSRect(x: 0, y: 0, width: 9, height: 18)).addClip()
    purple.setFill()
    shield.fill()
    NSGraphicsContext.restoreGraphicsState()

    shield.lineWidth = 1.1
    purple.setStroke()
    shield.stroke()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let fm = FileManager.default
let iconset = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("AppIcon.iconset")
try? fm.removeItem(at: iconset)
try fm.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try render(pixels: base).write(to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    try render(pixels: base * 2).write(to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
try render(pixels: 1024).write(to: URL(fileURLWithPath: "docs/images/app-icon.png"))

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", "Resources/AppIcon.icns"]
try iconutil.run()
iconutil.waitUntilExit()
print(iconutil.terminationStatus == 0 ? "Wrote Resources/AppIcon.icns" : "iconutil failed")
