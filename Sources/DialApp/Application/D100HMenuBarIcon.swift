import AppKit
import CoreText

@MainActor
enum MenuBarIconChoice: String, CaseIterable {
    case dial
    case device

    var title: String {
        switch self {
        case .dial: String(localized: "Dial Only", comment: "Icon choice that shows only the dial.")
        case .device: "D100H"
        }
    }

    var image: NSImage {
        switch self {
        case .dial: Self.dialImage
        case .device: Self.deviceImage
        }
    }

    func image(virtualShuttlePosition: Int?) -> NSImage {
        guard let virtualShuttlePosition else { return image }
        return Self.makeImage(drawing: self == .dial ? Self.drawDial : Self.drawDevice,
                              position: virtualShuttlePosition)
    }

    private static let dialImage = makeImage(drawing: drawDial)
    private static let deviceImage = makeImage(drawing: drawDevice)

    private static func makeImage(drawing: @escaping (CGContext, Int?) -> Void, position: Int? = nil) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: true) { bounds in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.saveGState()
            defer { context.restoreGState() }
            context.translateBy(x: bounds.minX, y: bounds.minY)
            context.scaleBy(x: bounds.width / size.width, y: bounds.height / size.height)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.setStrokeColor(NSColor.black.cgColor)
            context.setFillColor(NSColor.black.cgColor)
            drawing(context, position)
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func drawDial(_ context: CGContext, position: Int?) {
        if let position {
            drawShuttle(position, at: CGPoint(x: 9, y: 9), scale: 1, showsCenterArrows: true, in: context)
            return
        }

        context.setLineWidth(0.65)
        context.strokeEllipse(in: CGRect(x: 3.15, y: 3.15, width: 11.7, height: 11.7))
        context.fillEllipse(in: CGRect(x: 7.375, y: 4.40, width: 3.25, height: 3.25))
        context.setLineWidth(1.15)
        context.strokeEllipse(in: CGRect(x: 1.35, y: 1.35, width: 15.3, height: 15.3))
    }

    private static func drawDevice(_ context: CGContext, position: Int?) {
        // Keep the three top keys, four side buttons, and recessed dial readable at 18 pt.
        let body = CGRect(x: 2.4, y: 1.15, width: 13.2, height: 15.7)
        context.setLineWidth(1.1)
        context.addPath(CGPath(roundedRect: body, cornerWidth: 2.1, cornerHeight: 2.1, transform: nil))
        context.strokePath()

        context.setLineWidth(0.8)
        context.move(to: CGPoint(x: body.minX, y: 5))
        context.addLine(to: CGPoint(x: body.maxX, y: 5))
        for x in [6.8, 11.2] {
            context.move(to: CGPoint(x: x, y: body.minY))
            context.addLine(to: CGPoint(x: x, y: 5))
        }
        context.strokePath()

        context.setLineWidth(0.95)
        for x in [1.6, 16.4] {
            for y in [6.25, 10.15] {
                context.move(to: CGPoint(x: x, y: y))
                context.addLine(to: CGPoint(x: x, y: y + 2.8))
            }
        }
        context.strokePath()
        if let position {
            drawShuttle(position, at: CGPoint(x: 9, y: 11), scale: 2 / 3, in: context)
            return
        }

        context.fillEllipse(in: CGRect(x: 8.1, y: 8.08, width: 1.8, height: 1.8))
        context.setLineWidth(1.1)
        context.strokeEllipse(in: CGRect(x: 4.75, y: 6.75, width: 8.5, height: 8.5))
    }

    private static func drawShuttle(_ position: Int, at center: CGPoint, scale: CGFloat,
                                    showsCenterArrows: Bool = false, in context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: center.x, y: center.y)
        context.scaleBy(x: scale, y: scale)

        // Use the outline and radial grooves of the 18-point ShuttlePRO v2 menu bar icon.
        context.setLineWidth(0.9)
        context.strokeEllipse(in: CGRect(x: -7.3, y: -7.3, width: 14.6, height: 14.6))
        context.setLineWidth(0.52)
        context.setAlpha(0.65)
        for index in 0..<20 {
            let angle = CGFloat(index) * .pi / 10
            let x = sin(angle)
            let y = -cos(angle)
            context.move(to: CGPoint(x: 6.87 * x, y: 6.87 * y))
            context.addLine(to: CGPoint(x: 5.82 * x, y: 5.82 * y))
        }
        context.strokePath()
        context.setAlpha(1)
        if position == 0 && showsCenterArrows {
            drawCenterArrows(in: context)
        } else {
            drawPosition(position, in: context)
        }
    }

    private static func drawCenterArrows(in context: CGContext) {
        let radius: CGFloat = 3.5
        let top = -CGFloat.pi / 2
        let halfGap = CGFloat.pi / 11
        let headHeight: CGFloat = 1.8
        let headHalfWidth: CGFloat = 1.45
        context.setLineWidth(1)
        for direction: CGFloat in [1, -1] {
            let start = top + direction * halfGap
            let end = top + direction * acos((headHeight - 0.25) / radius)
            context.move(to: CGPoint(x: radius * cos(start), y: radius * sin(start)))
            context.addArc(center: .zero, radius: radius, startAngle: start, endAngle: end, clockwise: direction < 0)
            context.strokePath()

            let baseX = direction * sqrt(radius * radius - headHeight * headHeight)
            context.move(to: CGPoint(x: baseX - headHalfWidth, y: -headHeight))
            context.addLine(to: CGPoint(x: direction * radius, y: 0))
            context.addLine(to: CGPoint(x: baseX + headHalfWidth, y: -headHeight))
            context.closePath()
            context.fillPath()
        }
    }

    private static func drawPosition(_ position: Int, in context: CGContext) {
        let digit = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
        let text = NSMutableAttributedString(string: String(position.magnitude), attributes: [.font: digit])
        if position != 0 {
            let sign = NSFont.systemFont(ofSize: 7, weight: .semibold)
            text.insert(NSAttributedString(string: position < 0 ? "−" : "+", attributes: [
                .font: sign,
                NSAttributedString.Key(kCTKernAttributeName as String): -1,
                NSAttributedString.Key(kCTBaselineOffsetAttributeName as String): (digit.capHeight - sign.capHeight) / 2
            ]), at: 0)
        }
        text.addAttribute(NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String), value: true,
                          range: NSRange(location: 0, length: text.length))
        let line = CTLineCreateWithAttributedString(text)
        let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)

        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: -bounds.midX, y: bounds.midY)
        context.scaleBy(x: 1, y: -1)
        context.textMatrix = .identity
        context.textPosition = .zero
        CTLineDraw(line, context)
    }
}
