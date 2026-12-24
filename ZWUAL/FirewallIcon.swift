import AppKit

/// The menu bar icon.
enum FirewallIcon {
    /// Draws the usual network-diagram symbol for a firewall: a triangle pointing
    /// right with a vertical bar at its tip, inside a circle, like a diode symbol.
    /// Drawn in code, not taken from the asset catalog, so it can be a template image.
    static func makeImage() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { _ in
            let cx: CGFloat = 9, cy: CGFloat = 9
            let r:  CGFloat = 7.5   // circle radius
            let lw: CGFloat = 1.4   // line width

            NSColor.black.set()

            // Circle (outline only)
            let circle = NSBezierPath(ovalIn: NSRect(x: cx - r, y: cy - r,
                                                     width: r * 2, height: r * 2))
            circle.lineWidth = lw
            circle.stroke()

            // Triangle pointing right
            // Base (left): x = cx - r*0.38, top/bottom: cy ± r*0.55
            // Tip (right): x = cx + r*0.32
            let bx: CGFloat = cx - r * 0.38   // base x
            let px: CGFloat = cx + r * 0.32   // tip x
            let hh: CGFloat = r * 0.55        // half height

            let tri = NSBezierPath()
            tri.move(to: NSPoint(x: bx, y: cy + hh))   // top left
            tri.line(to: NSPoint(x: bx, y: cy - hh))   // bottom left
            tri.line(to: NSPoint(x: px, y: cy))        // tip, right
            tri.close()
            tri.fill()

            // Vertical bar at the tip (right side, like a diode's cathode)
            let lx = px + 1.5
            let bar = NSBezierPath()
            bar.move(to: NSPoint(x: lx, y: cy + hh))
            bar.line(to: NSPoint(x: lx, y: cy - hh))
            bar.lineWidth = lw + 0.2
            bar.stroke()

            return true
        }
        image.isTemplate = true
        return image
    }

    static func tinted(_ source: NSImage, color: NSColor) -> NSImage {
        guard let copy = source.copy() as? NSImage else { return source }
        copy.isTemplate = false
        copy.lockFocus()
        color.set()
        NSRect(origin: .zero, size: copy.size).fill(using: .sourceAtop)
        copy.unlockFocus()
        return copy
    }
}
