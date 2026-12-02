import AppKit

final class MenuBarDeviceRow: NSView {
    private let title: String
    private let subtitle: String
    private let battery: MenuBarBattery
    private let hasSubmenu: Bool
    private let titleFont = NSFont.menuFont(ofSize: 0)
    private let subtitleFont = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
    private let batteryFont = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .semibold)

    var isHighlighted = false {
        didSet { needsDisplay = true }
    }

    init(title: String, subtitle: String, battery: MenuBarBattery, hasSubmenu: Bool) {
        self.title = title
        self.subtitle = subtitle
        self.battery = battery
        self.hasSubmenu = hasSubmenu
        super.init(frame: NSRect(x: 0, y: 0, width: 224, height: 43))
        autoresizingMask = [.width]
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel([title, subtitle, battery.summary].joined(separator: ", "))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let text = isHighlighted ? NSColor.selectedMenuItemTextColor : .labelColor
        let secondary = isHighlighted ? text : .secondaryLabelColor
        if isHighlighted {
            NSColor.selectedContentBackgroundColor.setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 4, dy: 1), xRadius: 5, yRadius: 5).fill()
        }

        let inset: CGFloat = 13
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail

        let batteryAttributes: [NSAttributedString.Key: Any] = [.font: batteryFont, .foregroundColor: text]
        let level = battery.level.formatted() as NSString
        let labelSize = level.size(withAttributes: batteryAttributes)
        let batteryWidth: CGFloat = 28
        let batteryRight = bounds.maxX - inset - (hasSubmenu ? 17 : 0) - 3
        let shell = NSRect(x: batteryRight - batteryWidth, y: bounds.maxY - 21, width: batteryWidth, height: 13)

        (title as NSString).draw(in: NSRect(x: inset, y: bounds.maxY - 24, width: shell.minX - inset - 8, height: 18),
                                 withAttributes: [.font: titleFont, .foregroundColor: text, .paragraphStyle: paragraph])
        (subtitle as NSString).draw(in: NSRect(x: inset, y: 5, width: bounds.width - 2 * inset - (hasSubmenu ? 17 : 0), height: 14),
                                    withAttributes: [.font: subtitleFont, .foregroundColor: secondary, .paragraphStyle: paragraph])

        let outline = NSBezierPath(roundedRect: shell, xRadius: 3, yRadius: 3)
        secondary.setStroke()
        outline.stroke()
        secondary.setFill()
        NSBezierPath(roundedRect: NSRect(x: shell.maxX + 1, y: shell.midY - 2, width: 2, height: 4),
                     xRadius: 1, yRadius: 1).fill()

        var fill = shell.insetBy(dx: 2, dy: 2)
        fill.size.width *= CGFloat(battery.level) / 100
        let fillColor = battery.charging && !isHighlighted ? NSColor.systemGreen : text
        fillColor.withAlphaComponent(0.19).setFill()
        NSBezierPath(roundedRect: fill, xRadius: 2, yRadius: 2).fill()
        level.draw(at: NSPoint(x: shell.midX - labelSize.width / 2, y: shell.midY - labelSize.height / 2),
                   withAttributes: batteryAttributes)

        if hasSubmenu, let chevron = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 9, weight: .semibold).applying(.init(paletteColors: [secondary]))) {
            chevron.draw(at: NSPoint(x: bounds.maxX - inset - chevron.size.width, y: bounds.midY - chevron.size.height / 2),
                         from: .zero, operation: .sourceOver, fraction: 1)
        }
    }
}
