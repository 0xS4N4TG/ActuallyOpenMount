import AppKit

/// The menu bar icon: a padlock like the app's logo. A shackle on top, a
/// rounded body with two rounded-square "eyes" and a small keyhole cut
/// out of it. Drawn in code as a template image (black with alpha), so
/// the menu bar tints it for light and dark, at 18 x 18 pt on any
/// density.
///
/// States are small changes to the same lock: a dot while uploading, a
/// ring while paused, a slash when locked or offline.
enum MenuIcon {
    enum State: Equatable {
        case normal, uploading, paused, offline
    }

    static let size = NSSize(width: 18, height: 18)

    static func image(_ state: State = .normal) -> NSImage {
        let img = NSImage(size: size, flipped: false) { _ in
            draw(state)
            return true
        }
        img.isTemplate = true
        img.accessibilityDescription = "Lockling"
        return img
    }

    /// Draws the lock into the current context, 18 x 18, origin bottom left.
    static func draw(_ state: State, ink: NSColor = .black) {
        guard let cg = NSGraphicsContext.current?.cgContext else { return }
        ink.setFill()
        ink.setStroke()

        // Shackle: two legs and an arc, a bold 2 pt line with round caps.
        let shackle = NSBezierPath()
        shackle.lineWidth = 2
        shackle.lineCapStyle = .round
        shackle.lineJoinStyle = .round
        shackle.move(to: NSPoint(x: 5.4, y: 10.4))
        shackle.line(to: NSPoint(x: 5.4, y: 11.8))
        shackle.appendArc(withCenter: NSPoint(x: 9, y: 11.8), radius: 3.6, startAngle: 180, endAngle: 0, clockwise: true)
        shackle.line(to: NSPoint(x: 12.6, y: 10.4))
        shackle.stroke()

        // Body with the cut-outs (even-odd, so the holes are really empty).
        let body = NSBezierPath(roundedRect: NSRect(x: 2, y: 1, width: 14, height: 10), xRadius: 2.8, yRadius: 2.8)
        body.windingRule = .evenOdd
        // Eyes: two rounded squares.
        body.append(NSBezierPath(roundedRect: NSRect(x: 4.6, y: 5.9, width: 3, height: 3), xRadius: 0.8, yRadius: 0.8))
        body.append(NSBezierPath(roundedRect: NSRect(x: 10.4, y: 5.9, width: 3, height: 3), xRadius: 0.8, yRadius: 0.8))
        // Keyhole under them: a small round head and a short stem.
        body.append(NSBezierPath(ovalIn: NSRect(x: 8, y: 3.4, width: 2, height: 2)))
        body.append(NSBezierPath(roundedRect: NSRect(x: 8.4, y: 2.1, width: 1.2, height: 1.3), xRadius: 0.5, yRadius: 0.5))
        body.fill()

        switch state {
        case .normal:
            break
        case .uploading, .paused:
            // A dot at the top right, with a clear halo round it.
            cg.saveGState()
            cg.setBlendMode(.clear)
            cg.fillEllipse(in: CGRect(x: 11.1, y: 11.6, width: 6.8, height: 6.8))
            cg.restoreGState()
            if state == .uploading {
                cg.fillEllipse(in: CGRect(x: 12.4, y: 12.9, width: 4.2, height: 4.2))
            } else {
                cg.setLineWidth(1.2)
                cg.strokeEllipse(in: CGRect(x: 12.6, y: 13.1, width: 3.8, height: 3.8))
            }
        case .offline:
            // A slash from the top right to the bottom left, with a halo.
            let a = CGPoint(x: 15.4, y: 16.2), b = CGPoint(x: 2.6, y: 1.8)
            cg.saveGState()
            cg.setBlendMode(.clear)
            cg.setLineCap(.round)
            cg.setLineWidth(3.8)
            cg.move(to: a); cg.addLine(to: b); cg.strokePath()
            cg.restoreGState()
            cg.setLineCap(.round)
            cg.setLineWidth(1.6)
            cg.move(to: a); cg.addLine(to: b); cg.strokePath()
        }
    }
}
