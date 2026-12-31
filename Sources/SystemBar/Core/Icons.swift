import AppKit

/// Factory for crisp, consistently sized menu-bar SF Symbols.
enum Icons {
    static func chevron(collapsed: Bool, warning: Bool = false) -> NSImage? {
        let name = collapsed ? "chevron.left.2" : "chevron.right.2"
        let baseConfig = NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        let image = NSImage(systemSymbolName: name, accessibilityDescription: collapsed ? "Show hidden menu bar icons" : "Hide menu bar icons")?
            .withSymbolConfiguration(baseConfig)
        if warning {
            let colorConfig = NSImage.SymbolConfiguration(paletteColors: [.systemOrange])
            let colored = image?.withSymbolConfiguration(colorConfig)
            colored?.isTemplate = false
            return colored
        }
        image?.isTemplate = true
        return image
    }

    static func divider(highlighted: Bool = false) -> NSImage? {
        if highlighted {
            // Keep the familiar `/` slash inside a vivid non-template orange
            // pill so it stands out immediately from monochrome app icons on
            // any wallpaper during Reveal Divider.
            let size = NSSize(width: 40, height: 18)
            let image = NSImage(size: size, flipped: false) { rect in
                let pill = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6)
                NSColor.systemOrange.setFill()
                pill.fill()
                NSColor.white.withAlphaComponent(0.45).setStroke()
                pill.lineWidth = 0.8
                pill.stroke()

                let label = "‹ / ›" as NSString
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 12, weight: .bold),
                    .foregroundColor: NSColor.white
                ]
                let textSize = label.size(withAttributes: attrs)
                let origin = NSPoint(
                    x: (rect.width - textSize.width) / 2,
                    y: (rect.height - textSize.height) / 2 + 0.5
                )
                label.draw(at: origin, withAttributes: attrs)
                return true
            }
            image.isTemplate = false
            image.accessibilityDescription = "SystemBar divider (highlighted)"
            return image
        }

        let config = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
        let image = NSImage(systemSymbolName: "line.diagonal", accessibilityDescription: "SystemBar divider")?
            .withSymbolConfiguration(config)
        image?.isTemplate = true
        return image
    }
}
