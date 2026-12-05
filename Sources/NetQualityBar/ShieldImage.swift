import AppKit
import NetQualityCore

/// Draws the menu bar shield: the VPN state inside it (nothing, an exclamation mark, or a slash)
/// and the network grade on its outline (see `ShieldOutline`). The result is a template image, so
/// macOS colours it to match the menu bar.
enum ShieldImage {
    static func make(icon: ShieldIcon, grade: Grade?, accessibilityDescription: String?) -> NSImage {
        let layout = ShieldOutline.layout(dottedFraction: ShieldOutline.dottedFraction(for: grade))
        let side = ShieldOutline.size
        let image = NSImage(size: NSSize(width: side, height: side), flipped: true) { _ in
            draw(icon: icon, layout: layout)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = accessibilityDescription
        return image
    }

    private static let slashFrom = NSPoint(x: 2.4, y: 2)
    private static let slashTo = NSPoint(x: 15.6, y: 16.4)

    private static func draw(icon: ShieldIcon, layout: ShieldOutline.Layout) {
        NSColor.black.set()
        NSGraphicsContext.saveGraphicsState()
        if icon == .unprotected {
            // Leave a gap in the outline either side of the slash, so the slash reads as separate
            // from it. A clip rather than an erase, because the image may draw straight into the
            // menu bar's own context.
            let dx = slashTo.x - slashFrom.x, dy = slashTo.y - slashFrom.y
            let len = hypot(dx, dy), half: CGFloat = 1.9
            let nx = -dy / len * half, ny = dx / len * half
            let ex = dx / len * 2, ey = dy / len * 2   // run the gap a little past both ends
            let clip = NSBezierPath(rect: NSRect(x: -1, y: -1, width: ShieldOutline.size + 2, height: ShieldOutline.size + 2))
            clip.move(to: NSPoint(x: slashFrom.x - ex + nx, y: slashFrom.y - ey + ny))
            clip.line(to: NSPoint(x: slashTo.x + ex + nx, y: slashTo.y + ey + ny))
            clip.line(to: NSPoint(x: slashTo.x + ex - nx, y: slashTo.y + ey - ny))
            clip.line(to: NSPoint(x: slashFrom.x - ex - nx, y: slashFrom.y - ey - ny))
            clip.close()
            clip.windingRule = .evenOdd
            clip.addClip()
        }

        if layout.solid.count > 1 {
            let path = NSBezierPath()
            path.move(to: layout.solid[0])
            for p in layout.solid.dropFirst() { path.line(to: p) }
            if layout.solidIsClosed { path.close() }
            path.lineWidth = ShieldOutline.lineWidth
            path.lineJoinStyle = .round
            path.lineCapStyle = .butt
            path.stroke()
        }
        let r = ShieldOutline.lineWidth / 2 + 0.05
        for c in layout.dots {
            NSBezierPath(ovalIn: NSRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)).fill()
        }
        NSGraphicsContext.restoreGraphicsState()

        switch icon {
        case .protected:
            break
        case .leak:
            let bar = NSBezierPath()
            bar.move(to: NSPoint(x: 9, y: 5.4))
            bar.line(to: NSPoint(x: 9, y: 9.9))
            bar.lineWidth = 1.8
            bar.lineCapStyle = .round
            bar.stroke()
            NSBezierPath(ovalIn: NSRect(x: 9 - 1.05, y: 12.8 - 1.05, width: 2.1, height: 2.1)).fill()
        case .unprotected:
            let slash = NSBezierPath()
            slash.move(to: slashFrom)
            slash.line(to: slashTo)
            slash.lineWidth = ShieldOutline.lineWidth
            slash.lineCapStyle = .round
            slash.stroke()
        }
    }

    /// Debug aid (`--icon-sheet`): every VPN state at every grade, on light and dark menu bars,
    /// rendered at 3× and written as a PNG.
    static func writeSheet(to url: URL) throws {
        let grades: [(String, Grade?)] = [("A", .a), ("B", .b), ("C", .c), ("D", .d), ("F", .f), ("–", nil)]
        let rows: [(String, ShieldIcon)] = [("Protected", .protected), ("Leak detected", .leak), ("Not protected", .unprotected)]
        let bars: [(NSColor, NSColor)] = [
            (NSColor(srgbRed: 0.925, green: 0.925, blue: 0.933, alpha: 1), .black),
            (NSColor(srgbRed: 0.165, green: 0.165, blue: 0.176, alpha: 1), .white),
        ]
        let iconSize: CGFloat = 36, cell: CGFloat = 64, labelW: CGFloat = 132, pad: CGFloat = 20, headerH: CGFloat = 28
        let panelW = labelW + cell * CGFloat(grades.count)
        let panelH = headerH + cell * CGFloat(rows.count)
        let size = NSSize(width: pad + (panelW + pad) * CGFloat(bars.count), height: pad * 2 + panelH)
        let scale: CGFloat = 3

        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let bitmap = NSGraphicsContext(bitmapImageRep: rep) else { return }
        // Points at 3×, y pointing down; the context is marked flipped so text and images draw upright.
        let cg = bitmap.cgContext
        cg.translateBy(x: 0, y: size.height * scale)
        cg.scaleBy(x: scale, y: -scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)

        NSColor.white.setFill()
        NSRect(origin: .zero, size: size).fill()
        let font = NSFont.systemFont(ofSize: 13, weight: .medium)
        for (b, (bg, fg)) in bars.enumerated() {
            let x0 = pad + CGFloat(b) * (panelW + pad)
            let panel = NSRect(x: x0, y: pad, width: panelW, height: panelH)
            bg.setFill()
            NSBezierPath(roundedRect: panel, xRadius: 12, yRadius: 12).fill()
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: fg]
            for (i, g) in grades.enumerated() {
                let text = g.0 as NSString
                let w = text.size(withAttributes: attrs).width
                text.draw(at: NSPoint(x: x0 + labelW + CGFloat(i) * cell + (cell - w) / 2, y: pad + 8), withAttributes: attrs)
            }
            for (r, row) in rows.enumerated() {
                let y = pad + headerH + CGFloat(r) * cell
                (row.0 as NSString).draw(at: NSPoint(x: x0 + 16, y: y + cell / 2 - 8), withAttributes: attrs)
                for (i, g) in grades.enumerated() {
                    let image = tinted(make(icon: row.1, grade: g.1, accessibilityDescription: nil), fg, iconSize)
                    image.draw(in: NSRect(x: x0 + labelW + CGFloat(i) * cell + (cell - iconSize) / 2,
                                          y: y + (cell - iconSize) / 2, width: iconSize, height: iconSize),
                               from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                }
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        try rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    /// A template image filled with one colour, as the menu bar would show it.
    private static func tinted(_ template: NSImage, _ color: NSColor, _ side: CGFloat) -> NSImage {
        NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            template.draw(in: rect)
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
    }
}
