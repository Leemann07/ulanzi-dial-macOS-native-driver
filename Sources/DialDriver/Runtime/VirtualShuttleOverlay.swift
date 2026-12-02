import AppKit
import ColorSync

@MainActor
final class VirtualShuttleOverlay: NSObject {
    private static let placementKey = "VirtualShuttleOverlayPlacement"
    private static let cornerRadius: CGFloat = 15
    private static let referenceSize = NSSize(width: 278, height: 124)
    private static let minimumScale: CGFloat = 0.8
    private static let glassTint = NSColor(name: nil) { appearance in
        let base: NSColor = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .black : .white
        return base.withAlphaComponent(0.22)
    }
    private let defaults = SharedDriverSettings.defaults
    private var panel: OverlayPanel?
    private var gauge: Gauge?

    override init() {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(updateScreenPlacement),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    func show(position: Int) {
        if let panel, let gauge, panel.isVisible {
            gauge.position = position
            return
        }
        guard let frame = preferredFrame() else { return }
        let storedAppearance = defaults.string(forKey: SharedDriverSettings.virtualShuttleOverlayAppearanceKey)
        let appearance = VirtualShuttleOverlayAppearance(storedValue: storedAppearance)
        let panel = OverlayPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                                 backing: .buffered, defer: true)
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        let bounds = NSRect(origin: .zero, size: frame.size)
        let gauge = Gauge(frame: bounds, appearance: appearance)
        gauge.position = position
        gauge.autoresizingMask = [.width, .height]
        let background = makeBackground(appearance, containing: gauge, bounds: bounds)
        background.autoresizingMask = [.width, .height]
        let content = OverlayContent(frame: bounds)
        content.addSubview(background)
        content.didDrag = { [weak self] in self?.savePlacement() }
        panel.contentView = content
        panel.invalidateShadow()
        panel.orderFrontRegardless()
        self.panel = panel
        self.gauge = gauge
    }

    func hide() {
        panel?.overlayContent?.finishDrag()
        panel?.orderOut(nil)
        panel = nil
        gauge = nil
    }

    private func makeBackground(_ appearance: VirtualShuttleOverlayAppearance, containing gauge: Gauge,
                                bounds: NSRect) -> NSView {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *), appearance != .classic {
            let glass = NSGlassEffectView(frame: bounds)
            glass.cornerRadius = Self.cornerRadius
            glass.style = appearance == .clear ? .clear : .regular
            if appearance == .tinted {
                glass.tintColor = Self.glassTint
            }
            glass.contentView = gauge
            return glass
        }
        #endif
        let material = NSVisualEffectView(frame: bounds)
        material.appearance = NSAppearance(named: .darkAqua)
        material.material = .hudWindow
        material.blendingMode = .behindWindow
        material.state = .active
        material.maskImage = Self.mask
        material.addSubview(gauge)
        return material
    }

    private var pointerScreen: NSScreen? {
        let pointer = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? NSScreen.main
    }

    private func preferredFrame(fallbackScreen: NSScreen? = nil) -> NSRect? {
        let placement = defaults.dictionary(forKey: Self.placementKey)
        let size: NSSize = if let width = placement?["width"] as? Double, width.isFinite, width > 0,
                              let height = placement?["height"] as? Double, height.isFinite, height > 0 {
            NSSize(width: width, height: height)
        } else {
            Self.referenceSize
        }
        if let display = placement?["display"] as? String,
           let x = placement?["x"] as? Double, x.isFinite,
           let y = placement?["y"] as? Double, y.isFinite,
           let screen = NSScreen.screens.first(where: { Self.displayIdentifier(for: $0) == display }),
           let frame = Self.frame(in: screen.visibleFrame, size: size, offset: NSPoint(x: x, y: y)) {
            return frame
        }
        guard let screen = fallbackScreen ?? pointerScreen else { return nil }
        return Self.frame(in: screen.visibleFrame, size: size)
    }

    @objc private func updateScreenPlacement() {
        guard let panel, panel.isVisible, panel.overlayContent?.isDragging == false else { return }
        if let frame = preferredFrame(fallbackScreen: panel.screen) {
            panel.setFrame(frame, display: true)
        } else {
            hide()
        }
    }

    private func savePlacement() {
        guard let panel, let screen = panel.screen ?? pointerScreen else { return }
        let visible = screen.visibleFrame
        let offset = NSPoint(x: panel.frame.minX - visible.minX, y: panel.frame.minY - visible.minY)
        guard let frame = Self.frame(in: visible, size: panel.frame.size, offset: offset) else { return }
        panel.setFrame(frame, display: true)
        if let display = Self.displayIdentifier(for: screen) {
            defaults.set(["display": display, "x": frame.minX - visible.minX, "y": frame.minY - visible.minY,
                          "width": frame.width, "height": frame.height],
                         forKey: Self.placementKey)
        }
    }

    private static func scale(for size: NSSize) -> CGFloat {
        min(size.width / referenceSize.width, size.height / referenceSize.height)
    }

    private static func size(at scale: CGFloat) -> NSSize {
        NSSize(width: referenceSize.width * scale, height: referenceSize.height * scale)
    }

    private static func frame(in visible: NSRect, size requested: NSSize, offset: NSPoint? = nil) -> NSRect? {
        let limit = scale(for: visible.size)
        guard limit >= minimumScale else { return nil }
        let size = size(at: min(max(scale(for: requested), minimumScale), limit))
        let travelX = visible.width - size.width
        let travelY = visible.height - size.height
        let x = min(max(offset?.x ?? travelX / 2, 0), travelX)
        let y = min(max(offset?.y ?? 48, 0), travelY)
        return NSRect(origin: NSPoint(x: visible.minX + x, y: visible.minY + y), size: size)
    }

    private static func displayIdentifier(for screen: NSScreen) -> String? {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue() else {
            return number.stringValue
        }
        return CFUUIDCreateString(nil, uuid) as String
    }

    private final class OverlayPanel: NSPanel {
        var overlayContent: OverlayContent? { contentView as? OverlayContent }
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    @MainActor
    private enum Corner: CaseIterable {
        case topLeft, topRight, bottomLeft, bottomRight

        private var isLeft: Bool { self == .topLeft || self == .bottomLeft }
        private var isTop: Bool { self == .topLeft || self == .topRight }

        var cursor: NSCursor {
            let position: NSCursor.FrameResizePosition = switch self {
            case .topLeft: .topLeft
            case .topRight: .topRight
            case .bottomLeft: .bottomLeft
            case .bottomRight: .bottomRight
            }
            return .frameResize(position: position, directions: .all)
        }

        func hitArea(in bounds: NSRect, length: CGFloat) -> NSRect {
            NSRect(x: isLeft ? bounds.minX : bounds.maxX - length,
                   y: isTop ? bounds.maxY - length : bounds.minY, width: length, height: length)
        }

        func resize(_ frame: NSRect, by delta: NSPoint, within visible: NSRect) -> NSRect {
            let anchor = NSPoint(x: isLeft ? frame.maxX : frame.minX, y: isTop ? frame.minY : frame.maxY)
            let available = NSSize(width: isLeft ? anchor.x - visible.minX : visible.maxX - anchor.x,
                                   height: isTop ? visible.maxY - anchor.y : anchor.y - visible.minY)
            let maximum = scale(for: available)
            guard maximum >= minimumScale else { return frame }

            // Use the component of the drag along the diagonal to keep the original aspect ratio.
            let width = referenceSize.width
            let height = referenceSize.height
            let dx = isLeft ? -delta.x : delta.x
            let dy = isTop ? delta.y : -delta.y
            let change = (dx * width + dy * height) / (width * width + height * height)
            let resized = size(at: min(max(scale(for: frame.size) + change, minimumScale), maximum))
            return NSRect(x: isLeft ? anchor.x - resized.width : anchor.x,
                          y: isTop ? anchor.y : anchor.y - resized.height,
                          width: resized.width, height: resized.height)
        }
    }

    private final class OverlayContent: NSView {
        private struct Drag {
            let pointer: NSPoint
            let frame: NSRect
            let corner: Corner?
            let visible: NSRect?
        }

        private let cornerLength: CGFloat = 22
        private var drag: Drag?
        private var moved = false
        var isDragging: Bool { drag != nil }
        var didDrag: (() -> Void)?

        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        // Keep hit regions independent of the background material and its internal views.
        override func hitTest(_ point: NSPoint) -> NSView? {
            bounds.contains(convert(point, from: superview)) ? self : nil
        }

        override func resetCursorRects() {
            for corner in Corner.allCases {
                addCursorRect(corner.hitArea(in: bounds, length: cornerLength), cursor: corner.cursor)
            }
            addCursorRect(bounds.insetBy(dx: cornerLength, dy: 0), cursor: .openHand)
            for x in [bounds.minX, bounds.maxX - cornerLength] {
                addCursorRect(NSRect(x: x, y: bounds.minY + cornerLength, width: cornerLength,
                                     height: bounds.height - 2 * cornerLength), cursor: .openHand)
            }
        }

        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            let point = convert(event.locationInWindow, from: nil)
            let corner = Corner.allCases.first { $0.hitArea(in: bounds, length: cornerLength).contains(point) }
            drag = Drag(pointer: window.convertPoint(toScreen: event.locationInWindow), frame: window.frame,
                        corner: corner, visible: window.screen?.visibleFrame)
        }

        override func mouseDragged(with event: NSEvent) {
            guard let window, let drag else { return }
            let pointer = window.convertPoint(toScreen: event.locationInWindow)
            let delta = NSPoint(x: pointer.x - drag.pointer.x, y: pointer.y - drag.pointer.y)
            let frame: NSRect
            if let corner = drag.corner {
                guard let visible = drag.visible else { return }
                frame = corner.resize(drag.frame, by: delta, within: visible)
            } else {
                frame = drag.frame.offsetBy(dx: delta.x, dy: delta.y)
            }
            guard frame != window.frame else { return }
            if drag.corner == nil {
                window.setFrameOrigin(frame.origin)
            } else {
                window.setFrame(frame, display: true)
                window.invalidateCursorRects(for: self)
            }
            moved = true
        }

        override func mouseUp(with event: NSEvent) {
            finishDrag()
        }

        func finishDrag() {
            drag = nil
            guard moved else { return }
            moved = false
            didDrag?()
        }
    }

    private static let mask: NSImage = {
        let radius = cornerRadius
        let side = 2 * radius + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.white.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }()

    private final class Gauge: NSView {
        private let overlayAppearance: VirtualShuttleOverlayAppearance

        var position = 0 {
            didSet {
                guard oldValue != position else { return }
                needsDisplay = true
                updateAccessibilityLabel()
            }
        }

        init(frame: NSRect, appearance: VirtualShuttleOverlayAppearance) {
            overlayAppearance = appearance
            super.init(frame: frame)
            setAccessibilityElement(true)
            setAccessibilityRole(.staticText)
            updateAccessibilityLabel()
        }

        required init?(coder: NSCoder) { nil }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            needsDisplay = true
        }

        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            needsDisplay = true
        }

        private func updateAccessibilityLabel() {
            let positionName = VirtualShuttleControl.positionTitle(position)
            setAccessibilityLabel(String(localized: "Virtual Shuttle, \(positionName)"))
        }

        override func draw(_ dirtyRect: NSRect) {
            let classic = overlayAppearance == .classic
            if classic {
                NSColor.black.withAlphaComponent(0.27).setFill()
                NSBezierPath(roundedRect: bounds, xRadius: VirtualShuttleOverlay.cornerRadius,
                             yRadius: VirtualShuttleOverlay.cornerRadius).fill()
            }

            guard let context = NSGraphicsContext.current?.cgContext else { return }
            context.saveGState()
            defer { context.restoreGState() }
            let scale = VirtualShuttleOverlay.scale(for: bounds.size)
            let size = VirtualShuttleOverlay.size(at: scale)
            context.translateBy(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2)
            context.scaleBy(x: scale, y: scale)

            let center = NSPoint(x: VirtualShuttleOverlay.referenceSize.width / 2, y: 18)
            let radius: CGFloat = 78
            let tickFont = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .medium)
            let primary: NSColor = classic ? .white : .labelColor
            let secondary: NSColor = classic ? .white.withAlphaComponent(0.83) : .secondaryLabelColor
            for zone in VirtualShuttleControl.zoneRange {
                let angle = CGFloat(VirtualShuttleControl.detentAngle(for: zone))
                let selected = zone == position
                let lit = VirtualShuttleControl.detent(zone, isLitThrough: position)
                let direction = NSPoint(x: sin(angle), y: cos(angle))
                let length: CGFloat = selected ? 11 : (lit ? 8 : 6)
                let tick = NSBezierPath()
                tick.move(to: NSPoint(x: center.x + (radius - length) * direction.x,
                                      y: center.y + (radius - length) * direction.y))
                tick.line(to: NSPoint(x: center.x + radius * direction.x, y: center.y + radius * direction.y))
                tick.lineWidth = selected ? 4 : 2.5
                tick.lineCapStyle = .round
                NSColor.controlAccentColor.withAlphaComponent(lit ? 1 : 0.45).setStroke()
                tick.stroke()
                let labelRadius = radius + 12
                label(abs(zone).formatted(), at: NSPoint(x: center.x + labelRadius * direction.x,
                                                    y: center.y + labelRadius * direction.y),
                      font: tickFont, color: selected ? primary : secondary)
            }
            label(String(localized: "Virtual Shuttle"), at: NSPoint(x: center.x, y: 54), font: .systemFont(ofSize: 11), color: secondary)
            label(VirtualShuttleControl.positionTitle(position), at: NSPoint(x: center.x, y: 33),
                  font: .systemFont(ofSize: 17, weight: .semibold), color: primary)
        }

        private func label(_ text: String, at center: NSPoint, font: NSFont, color: NSColor) {
            let label = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
            let size = label.size()
            label.draw(at: NSPoint(x: center.x - size.width / 2, y: center.y - size.height / 2))
        }
    }
}
