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
        let name = highlighted ? "arrow.left.and.right.circle.fill" : "line.diagonal"
        let config = NSImage.SymbolConfiguration(pointSize: highlighted ? 13 : 12, weight: highlighted ? .semibold : .medium)
        let image = NSImage(systemSymbolName: name, accessibilityDescription: "SystemBar divider")?
            .withSymbolConfiguration(config)
        image?.isTemplate = true
        return image
    }
}
