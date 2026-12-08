import AppKit
import NetQualityCore

/// Draws the menu bar shield described by `MenuBarShield`: the grade letter inside, a faded outline
/// when traffic isn't verified as going through the VPN, a `!` badge for a failed leak check, and a
/// pause symbol in place of the letter while checks are paused.
/// The result is a template image, so macOS colours it to match the menu bar.
enum ShieldImage {
    /// The shapes below are laid out in a 20 × 18 box (an 18-unit shield plus room for the badge to
    /// stick out on the right) and drawn scaled up by `scale`, so the shield is about 21 points tall:
    /// roomy around the letter, and still inside a 22–24 point menu bar.
    private static let designSize = NSSize(width: 20, height: 18)
    static let scale: CGFloat = 1.15
    static let size = NSSize(width: (designSize.width * scale).rounded(.up), height: (designSize.height * scale).rounded(.up))
    private static let badgeCentre = NSPoint(x: 15.7, y: 4.3)
    private static let badgeRadius: CGFloat = 4.1
    /// The badge plus the gap that separates it from the shield.
    private static let badgeGapRadius: CGFloat = 5.3

    static func make(icon: ShieldIcon, grade: Grade?, accessibilityDescription: String?) -> NSImage {
        let shield = MenuBarShield(icon: icon, grade: grade)
        let image = NSImage(size: size, flipped: true) { _ in
            draw(shield)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = accessibilityDescription
        return image
    }

    /// The shield outline in an 18 × 18 box, y pointing down.
    private static func outline() -> NSBezierPath {
        let path = NSBezierPath()
        path.move(to: NSPoint(x: 9, y: 1.4))
        path.line(to: NSPoint(x: 15.4, y: 3.9))
        path.line(to: NSPoint(x: 15.4, y: 8.6))
        path.curve(to: NSPoint(x: 9, y: 16.8), controlPoint1: NSPoint(x: 15.4, y: 12.5), controlPoint2: NSPoint(x: 12.7, y: 15.3))
        path.curve(to: NSPoint(x: 2.6, y: 8.6), controlPoint1: NSPoint(x: 5.3, y: 15.3), controlPoint2: NSPoint(x: 2.6, y: 12.5))
        path.line(to: NSPoint(x: 2.6, y: 3.9))
        path.close()
        path.lineWidth = 1.5 / scale   // 1.5 points once scaled: a roomier shield, not a heavier one
        path.lineJoinStyle = .round
        return path
    }

    private static func draw(_ shield: MenuBarShield) {
        // Lay out in design units, centred in the image.
        let transform = NSAffineTransform()
        transform.translateX(by: (size.width - designSize.width * scale) / 2, yBy: (size.height - designSize.height * scale) / 2)
        transform.scale(by: scale)
        transform.concat()

        NSGraphicsContext.saveGraphicsState()
        if shield.leakBadge {
            // Keep the shield and letter out of the badge's area, leaving a thin gap around it.
            // A clip rather than an erase, because the image may draw straight into the menu bar.
            let clip = NSBezierPath(rect: NSRect(x: -1, y: -1, width: designSize.width + 2, height: designSize.height + 2))
            clip.appendOval(in: circleRect(badgeCentre, badgeGapRadius))
            clip.windingRule = .evenOdd
            clip.addClip()
        }

        NSColor.black.withAlphaComponent(shield.outlineOpacity).setStroke()
        outline().stroke()

        if shield.pauseSymbol {
            // Two bars, as tall as a capital letter and sitting where one would.
            NSColor.black.setFill()
            for x in [6.6, 9.8] as [CGFloat] {
                NSBezierPath(roundedRect: NSRect(x: x, y: 6.0, width: 1.6, height: 6.2), xRadius: 0.5, yRadius: 0.5).fill()
            }
        } else {
            // About 10 points once scaled: the letter grows less than the shield, which gives it room.
            let font = NSFont.systemFont(ofSize: 8.7, weight: .bold)
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black]
            let text = shield.letter as NSString
            let width = text.size(withAttributes: attrs).width
            // Baseline at y = 12.2, which centres a capital in the shield.
            text.draw(at: NSPoint(x: 9 - width / 2, y: 12.2 - font.ascender), withAttributes: attrs)
        }
        NSGraphicsContext.restoreGraphicsState()

        if shield.leakBadge {
            // A filled circle with the exclamation mark cut out of it (even-odd fill).
            let badge = NSBezierPath(ovalIn: circleRect(badgeCentre, badgeRadius))
            badge.append(NSBezierPath(roundedRect: NSRect(x: badgeCentre.x - 0.7, y: badgeCentre.y - 2.8, width: 1.4, height: 3.4),
                                      xRadius: 0.7, yRadius: 0.7))
            badge.appendOval(in: circleRect(NSPoint(x: badgeCentre.x, y: badgeCentre.y + 2.3), 0.75))
            badge.windingRule = .evenOdd
            NSColor.black.setFill()
            badge.fill()
        }
    }

    private static func circleRect(_ c: NSPoint, _ r: CGFloat) -> NSRect {
        NSRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)
    }

    /// Debug aid (`--icon-sheet`): every VPN state at every grade, on light and dark menu bars,
    /// rendered at 3× and written as a PNG.
    static func writeSheet(to url: URL) throws {
        let grades: [(String, Grade?)] = [("A", .a), ("B", .b), ("C", .c), ("D", .d), ("F", .f), ("No grade", nil)]
        let rows: [(String, ShieldIcon)] = [("Protected", .protected), ("Leak detected", .leak), ("Not protected", .unprotected), ("Paused", .paused)]
        let bars: [(NSColor, NSColor)] = [
            (NSColor(srgbRed: 0.925, green: 0.925, blue: 0.933, alpha: 1), .black),
            (NSColor(srgbRed: 0.165, green: 0.165, blue: 0.176, alpha: 1), .white),
        ]
        let iconH = size.height * 2, iconW = size.width * 2   // 2×, as on a Retina menu bar
        let cell: CGFloat = 80, labelW: CGFloat = 132, pad: CGFloat = 20, headerH: CGFloat = 28
        let panelW = labelW + cell * CGFloat(grades.count)
        let panelH = headerH + cell * CGFloat(rows.count)
        let sheet = NSSize(width: pad + (panelW + pad) * CGFloat(bars.count), height: pad * 2 + panelH)
        let scale: CGFloat = 3

        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(sheet.width * scale), pixelsHigh: Int(sheet.height * scale),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let bitmap = NSGraphicsContext(bitmapImageRep: rep) else { return }
        // Points at 3×, y pointing down; the context is marked flipped so text and images draw upright.
        let cg = bitmap.cgContext
        cg.translateBy(x: 0, y: sheet.height * scale)
        cg.scaleBy(x: scale, y: -scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)

        NSColor.white.setFill()
        NSRect(origin: .zero, size: sheet).fill()
        let font = NSFont.systemFont(ofSize: 13, weight: .medium)
        for (b, (bg, fg)) in bars.enumerated() {
            let x0 = pad + CGFloat(b) * (panelW + pad)
            bg.setFill()
            NSBezierPath(roundedRect: NSRect(x: x0, y: pad, width: panelW, height: panelH), xRadius: 12, yRadius: 12).fill()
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
                    let image = tinted(make(icon: row.1, grade: g.1, accessibilityDescription: nil), fg, NSSize(width: iconW, height: iconH))
                    image.draw(in: NSRect(x: x0 + labelW + CGFloat(i) * cell + (cell - iconW) / 2,
                                          y: y + (cell - iconH) / 2, width: iconW, height: iconH),
                               from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                }
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        try rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    /// A template image filled with one colour, as the menu bar would show it.
    private static func tinted(_ template: NSImage, _ color: NSColor, _ size: NSSize) -> NSImage {
        NSImage(size: size, flipped: false) { rect in
            template.draw(in: rect)
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
    }
}
