import SwiftUI

struct ShuttleImportDiagram: View {
    let model: ShuttleSettingsBackup.Model
    let selected: ShuttleDiagramControl?
    var mapped: Set<ShuttleDiagramControl> = []
    let onSelect: (ShuttleDiagramControl) -> Void

    var body: some View {
        GeometryReader { geometry in
            let artwork = ShuttleArtwork.artwork(for: model)
            let scale = drawingScale(for: artwork, in: geometry.size)

            ZStack(alignment: .topLeading) {
                Canvas { context, _ in
                    var context = context
                    context.scaleBy(x: scale, y: scale)
                    draw(artwork, in: context, scale: scale)
                }
                .accessibilityHidden(true)

                ForEach(artwork.buttons) { button in
                    hotspot(.button(button.id), path: button.path, scale: scale)
                }
                ForEach([-1, 1], id: \.self) { direction in
                    hotspot(.jog(direction), path: artwork.wheel.half(direction: direction, ring: false), scale: scale)
                    hotspot(.ring(direction), path: artwork.wheel.half(direction: direction, ring: true), scale: scale)
                }
            }
            .environment(\.layoutDirection, .leftToRight)
            .frame(width: artwork.size.width * scale, height: min(artwork.size.height * scale, geometry.size.height))
            .clipped()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(model.name)
    }

    private func drawingScale(for artwork: ShuttleArtwork, in viewport: CGSize) -> CGFloat {
        let widthScale = viewport.width / artwork.size.width
        let fit = min(widthScale, viewport.height / artwork.size.height)
        guard model != .express else { return fit }

        let express = ShuttleArtwork.express
        let expressScale = min(viewport.width / express.size.width, viewport.height / express.size.height)
        let matchedScale = expressScale * ShuttleArtwork.proScaleForExpressWidth
        let controlsScale = viewport.height / ShuttleArtwork.proMinimumCropHeight
        return max(fit, min(widthScale, matchedScale, controlsScale))
    }

    private func hotspot(_ control: ShuttleDiagramControl, path: Path, scale: CGFloat) -> some View {
        let bounds = path.boundingRect
        let hitShape = path.offsetBy(dx: -bounds.minX, dy: -bounds.minY)
            .applying(CGAffineTransform(scaleX: scale, y: scale))
        let title: String
        switch control {
        case .button(let number): title = String(localized: "Button \(number)")
        case .jog(let direction): title = direction < 0 ? String(localized: "Jog Counterclockwise") : String(localized: "Jog Clockwise")
        case .ring(let direction): title = direction < 0 ? String(localized: "Ring Counterclockwise") : String(localized: "Ring Clockwise")
        }

        return Button { onSelect(control) } label: {
            hitShape.fill(.clear)
                .frame(width: bounds.width * scale, height: bounds.height * scale)
                .contentShape(hitShape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected == control ? .isSelected : [])
        .help(title)
        .position(x: bounds.midX * scale, y: bounds.midY * scale)
    }

    private func draw(_ artwork: ShuttleArtwork, in context: GraphicsContext, scale: CGFloat) {
        guard scale > 0 else { return }
        context.stroke(artwork.cable, with: .color(.primary.opacity(0.26)), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
        context.fill(artwork.body, with: .color(.primary.opacity(0.045)))
        context.stroke(artwork.body, with: .color(.primary.opacity(0.34)), lineWidth: 1.8)

        for button in artwork.buttons {
            let control = ShuttleDiagramControl.button(button.id)
            let focused = selected == control
            let hasMapping = mapped.contains(control)
            let tint = focused || hasMapping ? Color.accentColor : .primary
            context.fill(button.path, with: .color(tint.opacity(focused ? 0.32 : hasMapping ? 0.13 : 0.065)))
            context.stroke(button.path, with: .color(tint.opacity(focused ? 0.95 : hasMapping ? 0.67 : 0.36)),
                           lineWidth: focused ? 2.8 : 1.8)
            let labelCenter = button.labelCenter ?? CGPoint(x: button.path.boundingRect.midX, y: button.path.boundingRect.midY)
            var labelContext = context
            labelContext.translateBy(x: labelCenter.x, y: labelCenter.y)
            labelContext.rotate(by: button.labelAngle)
            labelContext.draw(
                Text(button.id.formatted())
                    .font(.system(size: max(15, 8 / scale), weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(focused || hasMapping ? Color.accentColor : .secondary),
                at: .zero
            )
        }

        let wheel = artwork.wheel
        let outer = circle(center: wheel.center, radius: wheel.outerRadius)
        let rim = circle(center: wheel.center, radius: wheel.gripRadius - 8)
        let jog = circle(center: wheel.center, radius: wheel.jogRadius)
        context.fill(outer, with: .color(.primary.opacity(0.085)))

        for direction in [-1, 1] {
            for control in [ShuttleDiagramControl.ring(direction), .jog(direction)] {
                let focused = selected == control
                guard focused || mapped.contains(control) else { continue }
                let isRing = control == .ring(direction)
                let path = wheel.half(direction: direction, ring: isRing)
                context.fill(path, with: .color(.accentColor.opacity(focused ? 0.30 : 0.13)))
                if focused { context.stroke(path, with: .color(.accentColor), lineWidth: 2.8) }
            }
        }

        for index in 0..<wheel.gripCount {
            let angle = 2 * CGFloat.pi * CGFloat(index) / CGFloat(wheel.gripCount)
            context.fill(wheel.grip(at: angle), with: .color(.primary.opacity(0.34)))
        }
        for path in [outer, rim, jog] {
            context.stroke(path, with: .color(.primary.opacity(0.34)), lineWidth: 1.5)
        }
        for well in wheel.wells {
            let path = circle(center: well, radius: wheel.wellRadius)
            context.fill(path, with: .color(.primary.opacity(0.07)))
            context.stroke(path, with: .color(.primary.opacity(0.25)), lineWidth: 1.2)
        }
        for direction in [-1, 1] {
            let jog = ShuttleDiagramControl.jog(direction)
            context.draw(
                Text(Image(systemName: direction < 0 ? "chevron.left" : "chevron.right"))
                    .font(.system(size: max(12, 6 / scale), weight: .semibold))
                    .foregroundStyle(selected == jog || mapped.contains(jog) ? Color.accentColor : .secondary),
                at: CGPoint(x: wheel.center.x + CGFloat(direction) * wheel.jogRadius * 0.79, y: wheel.center.y - 4)
            )
        }
    }
}

// Keep the outline, wheel geometry, and numbering in sync with Shuttle OSS DeviceIllustration.swift.
private struct ShuttleArtwork {
    struct FaceButton: Identifiable {
        let id: Int
        let path: Path
        var labelCenter: CGPoint? = nil
        var labelAngle: Angle = .zero
    }

    struct Wheel {
        let center: CGPoint
        let outerRadius: CGFloat
        let gripCount = 36
        let wells: [CGPoint]
        let wellRadius: CGFloat

        var gripRadius: CGFloat { outerRadius * (68.0 / 77.0) }
        var jogRadius: CGFloat { outerRadius * (62.0 / 90.0) }

        func fitted(center newCenter: CGPoint, outerRadius newRadius: CGFloat) -> Self {
            let scale = newRadius / outerRadius
            let wells = wells.map {
                CGPoint(x: newCenter.x + ($0.x - center.x) * scale,
                        y: newCenter.y + ($0.y - center.y) * scale)
            }
            return Self(center: newCenter, outerRadius: newRadius, wells: wells, wellRadius: wellRadius * scale)
        }

        func half(direction: Int, ring: Bool) -> Path {
            let start = Angle.degrees(-90)
            let delta = Angle.degrees(Double(direction) * 180)
            return Path { path in
                path.addRelativeArc(center: center, radius: ring ? outerRadius : jogRadius, startAngle: start, delta: delta)
                if ring {
                    path.addRelativeArc(center: center, radius: jogRadius, startAngle: start + delta, delta: -delta)
                }
                path.closeSubpath()
            }
        }

        func grip(at angle: CGFloat) -> Path {
            let scale = outerRadius / 77
            return roundedKey(x: center.x + sin(angle) * gripRadius, y: center.y - cos(angle) * gripRadius,
                              width: 4.3 * scale, height: 10.5 * scale, radius: 2.2 * scale, angle: angle)
        }
    }

    let size: CGSize
    let body: Path
    let cable: Path
    let buttons: [FaceButton]
    let wheel: Wheel

    static func artwork(for model: ShuttleSettingsBackup.Model) -> Self {
        switch model {
        case .express: .express
        case .proV1: .proV1
        case .proV2: .proV2
        }
    }

    static let proScaleForExpressWidth = express.body.boundingRect.width / proV2.body.boundingRect.width

    static let proMinimumCropHeight: CGFloat = {
        let lastButtonBottom = proV2.buttons.map { $0.path.boundingRect.maxY }.max() ?? 0
        let wheelBottom = proV2.wheel.center.y + proV2.wheel.outerRadius
        return max(lastButtonBottom, wheelBottom) + 6
    }()

    static let express: Self = {
        let left = Path { path in
            path.move(to: CGPoint(x: 60, y: 200))
            path.addQuadCurve(to: CGPoint(x: 41, y: 207), control: CGPoint(x: 46, y: 194))
            path.addQuadCurve(to: CGPoint(x: 34, y: 300), control: CGPoint(x: 23, y: 256))
            path.addQuadCurve(to: CGPoint(x: 53, y: 313), control: CGPoint(x: 38, y: 318))
            path.addLine(to: CGPoint(x: 73, y: 306))
            path.addQuadCurve(to: CGPoint(x: 78, y: 288), control: CGPoint(x: 82, y: 301))
            path.addQuadCurve(to: CGPoint(x: 83, y: 219), control: CGPoint(x: 71, y: 259))
            path.addQuadCurve(to: CGPoint(x: 77, y: 209), control: CGPoint(x: 85, y: 212))
            path.closeSubpath()
        }
        let upperLeft = Path { path in
            path.move(to: CGPoint(x: 115, y: 116))
            path.addQuadCurve(to: CGPoint(x: 137, y: 124), control: CGPoint(x: 130, y: 109))
            path.addLine(to: CGPoint(x: 145, y: 143))
            path.addQuadCurve(to: CGPoint(x: 140, y: 152), control: CGPoint(x: 148, y: 150))
            path.addQuadCurve(to: CGPoint(x: 96, y: 189), control: CGPoint(x: 113, y: 164))
            path.addQuadCurve(to: CGPoint(x: 80, y: 193), control: CGPoint(x: 91, y: 198))
            path.addLine(to: CGPoint(x: 65, y: 186))
            path.addQuadCurve(to: CGPoint(x: 60, y: 169), control: CGPoint(x: 54, y: 179))
            path.addQuadCurve(to: CGPoint(x: 115, y: 116), control: CGPoint(x: 81, y: 135))
            path.closeSubpath()
        }
        let top = Path { path in
            path.move(to: CGPoint(x: 157, y: 101))
            path.addQuadCurve(to: CGPoint(x: 233, y: 101), control: CGPoint(x: 195, y: 91))
            path.addQuadCurve(to: CGPoint(x: 242, y: 119), control: CGPoint(x: 247, y: 105))
            path.addLine(to: CGPoint(x: 236, y: 137))
            path.addQuadCurve(to: CGPoint(x: 226, y: 141), control: CGPoint(x: 234, y: 144))
            path.addQuadCurve(to: CGPoint(x: 166, y: 141), control: CGPoint(x: 194, y: 131))
            path.addQuadCurve(to: CGPoint(x: 155, y: 136), control: CGPoint(x: 159, y: 143))
            path.addLine(to: CGPoint(x: 148, y: 120))
            path.addQuadCurve(to: CGPoint(x: 157, y: 101), control: CGPoint(x: 143, y: 106))
            path.closeSubpath()
        }
        let mirror = CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: 390, ty: 0)

        return Self(
            size: CGSize(width: 390, height: 452),
            body: circle(center: CGPoint(x: 195, y: 262), radius: 174),
            cable: usbCable(x: 195, top: 24, bottom: 89),
            buttons: [left, upperLeft, top, upperLeft.applying(mirror), left.applying(mirror)].enumerated().map {
                FaceButton(id: $0.offset + 1, path: $0.element)
            },
            wheel: Wheel(center: CGPoint(x: 195, y: 259), outerRadius: 90,
                         wells: [CGPoint(x: 195, y: 224)], wellRadius: 18)
        )
    }()

    static let proV2: Self = {
        let body = Path { path in
            path.move(to: CGPoint(x: 160, y: 44))
            path.addCurve(to: CGPoint(x: 296, y: 143), control1: CGPoint(x: 239, y: 44), control2: CGPoint(x: 282, y: 77))
            path.addCurve(to: CGPoint(x: 305, y: 253), control1: CGPoint(x: 304, y: 176), control2: CGPoint(x: 308, y: 208))
            path.addCurve(to: CGPoint(x: 271, y: 376), control1: CGPoint(x: 303, y: 296), control2: CGPoint(x: 282, y: 336))
            path.addCurve(to: CGPoint(x: 253, y: 488), control1: CGPoint(x: 258, y: 422), control2: CGPoint(x: 258, y: 460))
            path.addCurve(to: CGPoint(x: 162, y: 565), control1: CGPoint(x: 244, y: 545), control2: CGPoint(x: 204, y: 564))
            path.addCurve(to: CGPoint(x: 54, y: 469), control1: CGPoint(x: 95, y: 568), control2: CGPoint(x: 69, y: 533))
            path.addCurve(to: CGPoint(x: 44, y: 383), control1: CGPoint(x: 49, y: 438), control2: CGPoint(x: 48, y: 407))
            path.addCurve(to: CGPoint(x: 15, y: 280), control1: CGPoint(x: 40, y: 350), control2: CGPoint(x: 19, y: 317))
            path.addCurve(to: CGPoint(x: 17, y: 178), control1: CGPoint(x: 9, y: 241), control2: CGPoint(x: 15, y: 211))
            path.addCurve(to: CGPoint(x: 70, y: 67), control1: CGPoint(x: 20, y: 127), control2: CGPoint(x: 43, y: 87))
            path.addCurve(to: CGPoint(x: 160, y: 44), control1: CGPoint(x: 95, y: 48), control2: CGPoint(x: 130, y: 44))
            path.closeSubpath()
        }
        let wheelCenter = CGPoint(x: 158, y: 250)
        let mirror = CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: 2 * wheelCenter.x, ty: 0)

        let topOuter = roundedKey(x: 86, y: 116, width: 42, height: 30, radius: 14, angle: -.pi * 24 / 180)
        let topInner = roundedKey(x: 133, y: 102, width: 42, height: 30, radius: 14, angle: -.pi * 9 / 180)
        let middleOuter = roundedKey(x: 66, y: 174, width: 45, height: 31, radius: 15, angle: -.pi * 42 / 180)
        let middleInner = roundedKey(x: 109, y: 149, width: 45, height: 31, radius: 15, angle: -.pi * 21 / 180)
        let middleCenter = roundedKey(x: 158, y: 139, width: 45, height: 30, radius: 15, angle: 0)

        // Center the lower labels on the arcs and follow the tangent at each midpoint.
        func lowerButtonPair(firstID: Int, radius: CGFloat, from: Double, to: Double) -> [FaceButton] {
            let path = Path { path in
                path.addRelativeArc(center: wheelCenter, radius: radius, startAngle: .degrees(from), delta: .degrees(to - from))
            }
            .strokedPath(StrokeStyle(lineWidth: 22, lineCap: .round))
            let midpoint = Angle.degrees((from + to) / 2)
            let center = CGPoint(x: wheelCenter.x + radius * cos(midpoint.radians),
                                 y: wheelCenter.y + radius * sin(midpoint.radians))
            let tangent = midpoint.degrees - 90
            return [
                FaceButton(id: firstID, path: path, labelCenter: center, labelAngle: .degrees(tangent)),
                FaceButton(id: firstID + 1, path: path.applying(mirror),
                           labelCenter: center.applying(mirror), labelAngle: .degrees(-tangent)),
            ]
        }
        let lowerButtons = lowerButtonPair(firstID: 10, radius: 98, from: 121, to: 153)
            + lowerButtonPair(firstID: 12, radius: 128, from: 118, to: 141)

        // Each side button bows toward the body edge.
        let side = Path { path in
            path.move(to: CGPoint(x: 44, y: 217))
            path.addCurve(to: CGPoint(x: 40, y: 272),
                          control1: CGPoint(x: 39, y: 235), control2: CGPoint(x: 37, y: 257))
        }
        .strokedPath(StrokeStyle(lineWidth: 22, lineCap: .round))

        let upperButtons = [
            topOuter, topInner, topInner.applying(mirror), topOuter.applying(mirror),
            middleOuter, middleInner, middleCenter, middleInner.applying(mirror), middleOuter.applying(mirror),
        ]
        .enumerated().map { FaceButton(id: $0.offset + 1, path: $0.element) }

        let sideLabel = CGPoint(x: 39, y: 246)
        let sideButtons = [
            FaceButton(id: 14, path: side, labelCenter: sideLabel),
            FaceButton(id: 15, path: side.applying(mirror), labelCenter: sideLabel.applying(mirror)),
        ]

        return Self(
            size: CGSize(width: 320, height: 580),
            body: body,
            cable: usbCable(x: 160, top: 12, bottom: 44),
            buttons: upperButtons + lowerButtons + sideButtons,
            wheel: Wheel(center: wheelCenter, outerRadius: 77,
                         wells: [CGPoint(x: 158, y: 220), CGPoint(x: 132, y: 265), CGPoint(x: 184, y: 265)],
                         wellRadius: 15.5)
        )
    }()

    static let proV1 = Self(
        size: proV2.size,
        body: proV2.body,
        cable: proV2.cable,
        buttons: proV2.buttons.filter { $0.id <= ShuttleSettingsBackup.Model.proV1.buttonCount },
        wheel: express.wheel.fitted(center: proV2.wheel.center, outerRadius: proV2.wheel.outerRadius)
    )
}

private func roundedKey(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat, radius: CGFloat, angle: CGFloat) -> Path {
    Path(roundedRect: CGRect(x: -width / 2, y: -height / 2, width: width, height: height), cornerRadius: radius)
        .applying(CGAffineTransform(rotationAngle: angle).concatenating(CGAffineTransform(translationX: x, y: y)))
}

private func usbCable(x: CGFloat, top: CGFloat, bottom: CGFloat) -> Path {
    Path { path in
        for edge in [x - 5, x + 5] {
            path.move(to: CGPoint(x: edge + 10, y: top))
            path.addQuadCurve(to: CGPoint(x: edge, y: bottom), control: CGPoint(x: edge, y: (top + bottom) / 2))
        }
    }
}

private func circle(center: CGPoint, radius: CGFloat) -> Path {
    Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius))
}
