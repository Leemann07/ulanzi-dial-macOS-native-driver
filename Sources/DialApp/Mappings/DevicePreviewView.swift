import SwiftUI

struct DevicePreviewView: View {
    let preview: DiagramPreview
    let activity: DiagramPreview.Activity
    let activeDialTurn: D100HControl?
    var initialSelection: DiagramPreview.Entry.ID? = nil
    let onSelect: (DiagramPreview.Entry.ID) -> Void

    @ViewState private var selection: DiagramPreview.Entry.ID?
    @ViewState private var liveSelection: DiagramPreview.Entry.ID?

    var body: some View {
        let live = preview.liveRows(activity)
        let activeRows = Set(live)
        let selected = liveSelection ?? selection ?? initialSelection
        let focus = preview.showsShuttleControls || selected?.components.shuttle == nil ? selected : nil

        VStack(spacing: 0) {
            diagram(focus: focus, live: activeRows)
                .frame(height: 236)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            Divider()
            HStack(spacing: 0) {
                mappingColumn("Wheel", rows: preview.wheel, focus: focus, live: live)
                Divider()
                mappingColumn("Combinations", rows: preview.combinations, focus: focus, live: live,
                              buttonTriggers: preview.gestures, showsEmptyCombinations: true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: live, initial: true) { previous, current in
            let previous = Set(previous)
            liveSelection = current.first(where: { !previous.contains($0) })
                ?? current.first(where: { $0 == liveSelection }) ?? current.first
        }
    }

    private func diagram(focus: DiagramPreview.Entry.ID?, live: Set<DiagramPreview.Entry.ID>) -> some View {
        GeometryReader { geometry in
            let viewport = geometry.size
            let columnWidth = min(200, viewport.width * 0.27)
            let drawingWidth = max(1, min(viewport.width - 2 * (columnWidth + 16),
                                          viewport.height * DeviceDiagram.drawingAspectRatio))
            let drawingHeight = drawingWidth / DeviceDiagram.drawingAspectRatio
            let illustration = CGRect(x: (viewport.width - drawingWidth) / 2, y: (viewport.height - drawingHeight) / 2,
                                      width: drawingWidth, height: drawingHeight)
            let components = focus?.components
            let mappedPhysical = Set((preview.buttons + preview.wheel).compactMap { entry -> D100HControl? in
                if case .physical(let control) = entry.id, entry.isAssigned { return control }
                return nil
            })
            let detents = preview.showsShuttleControls ? DeviceDiagram.ShuttlePositions(
                selection: components?.shuttle,
                livePosition: activity.shuttlePosition ?? activity.shuttleMovement?.destinationPosition,
                mapped: Set(preview.wheel.compactMap { $0.isAssigned ? $0.id.components.shuttle : nil }),
                select: { select(.shuttle($0)) }
            ) : nil
            let callouts = calloutLayout(in: viewport, illustration: illustration, columnWidth: columnWidth)
            let labelClearance = Path { path in
                for label in DeviceDiagram.previewLabelFrames(in: illustration) {
                    path.addRect(label.insetBy(dx: -2, dy: -2))
                }
            }
            let connectorArea = Path(CGRect(origin: .zero, size: viewport)).subtracting(labelClearance)

            ZStack(alignment: .topLeading) {
                DeviceDiagram(selection: components?.control, active: activity.physical, activeDialTurn: activeDialTurn,
                              compact: true, mapped: mappedPhysical, showsRotationControls: false, shuttlePositions: detents,
                              selectedButtons: components?.buttons ?? [], drawingMaxWidth: drawingWidth, drawingPadding: 0,
                              select: { select(.physical($0)) })
                    .frame(width: illustration.width, height: illustration.height)
                    .position(x: illustration.midX, y: illustration.midY)
                Canvas { context, _ in
                    var context = context
                    // Keep the overlay clear of the actual two-line label areas, even at small sizes.
                    context.clip(to: connectorArea)
                    for callout in callouts {
                        let focused = callout.entry.id == focus || callout.entry.id.components.control.map {
                            components?.buttons.contains($0) == true
                        } == true
                        drawConnector(callout, focused: focused, live: live.contains(callout.entry.id), in: context)
                    }
                    if let shuttle = components?.shuttle {
                        drawShuttleFocus(shuttle, in: context, illustration: illustration)
                    }
                }
                .accessibilityHidden(true)
                .allowsHitTesting(false)
                ForEach(callouts) { callout in
                    let focused = callout.entry.id == focus || callout.entry.id.components.control.map {
                        components?.buttons.contains($0) == true
                    } == true
                    calloutLabel(callout, width: columnWidth, focused: focused, live: live.contains(callout.entry.id))
                        .position(callout.labelCenter)
                }
            }
            .previewCalloutContainer()
            .environment(\.layoutDirection, .leftToRight)
        }
    }

    private func select(_ id: DiagramPreview.Entry.ID) {
        selection = id
        liveSelection = nil
        onSelect(id)
    }

    private func calloutLabel(_ callout: Callout, width: CGFloat, focused: Bool, live: Bool) -> some View {
        let entry = callout.entry
        let alignment: HorizontalAlignment = callout.isLeft ? .trailing : .leading
        return Button { select(entry.id) } label: {
            VStack(alignment: alignment, spacing: 2) {
                Text(verbatim: entry.title)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(verbatim: entry.caption)
                    .font(.callout.weight(focused || live ? .semibold : .regular))
                    .foregroundStyle(live ? Color.accentColor : entry.isAssigned || entry.note != nil ? .primary : .secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(callout.isLeft ? .trailing : .leading)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .frame(width: width, alignment: callout.isLeft ? .trailing : .leading)
            .previewCalloutSurface(live: live)
            .overlay {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(focused || live ? Color.accentColor.opacity(live ? 0.85 : 0.55) : Color.secondary.opacity(0.22))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: entry.title))
        .accessibilityValue(Text(verbatim: entry.details))
        .accessibilityAddTraits(focused ? .isSelected : [])
        .help(entry.details)
    }

    private func mappingColumn(_ title: LocalizedStringKey, rows: [DiagramPreview.Entry], focus: DiagramPreview.Entry.ID?,
                               live: [DiagramPreview.Entry.ID], buttonTriggers: [DiagramPreview.Entry] = [],
                               showsEmptyCombinations: Bool = false) -> some View {
        let visible = Set((rows + buttonTriggers).map(\.id))
        let liveRows = live.filter(visible.contains)
        return VStack(alignment: .leading, spacing: 0) {
            heading(title)
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        if showsEmptyCombinations, rows.isEmpty {
                            Text("No combinations configured.")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 8)
                        }
                        ForEach(rows) { entry in
                            mappingRow(entry, focused: entry.id == focus, live: liveRows.contains(entry.id))
                                .id(entry.id)
                        }
                        if !buttonTriggers.isEmpty {
                            Text("Button Triggers")
                                .font(.headline)
                                .accessibilityAddTraits(.isHeader)
                                .padding(.horizontal, 8)
                                .padding(.top, 12)
                            ForEach(buttonTriggers) { entry in
                                mappingRow(entry, focused: entry.id == focus, live: false).id(entry.id)
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.bottom, 10)
                }
                .onChange(of: liveRows, initial: true) { previous, current in
                    let previous = Set(previous)
                    if let target = current.first(where: { !previous.contains($0) }) ?? current.first {
                        scroll.scrollTo(target)
                    }
                }
                .onChange(of: focus) { _, target in
                    if let target, visible.contains(target) { scroll.scrollTo(target) }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func heading(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.headline)
            .accessibilityAddTraits(.isHeader)
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
    }

    private func mappingRow(_ entry: DiagramPreview.Entry, focused: Bool, live: Bool) -> some View {
        Button { select(entry.id) } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: entry.title)
                        .font(.callout.weight(focused || live ? .semibold : .medium))
                        .foregroundStyle(focused || live ? Color.accentColor : .primary)
                    Spacer(minLength: 0)
                    Text(verbatim: entry.assignment)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if let note = entry.note {
                    Text(verbatim: note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .previewMappingRowSurface(highlighted: focused || live, live: live)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: entry.title))
        .accessibilityValue(Text(verbatim: entry.details))
        .accessibilityAddTraits(focused ? .isSelected : [])
        .help(entry.details)
    }

    private struct Callout: Identifiable {
        let entry: DiagramPreview.Entry
        let isLeft: Bool
        let labelCenter: CGPoint
        let lineStart: CGPoint
        let connection: DeviceDiagram.PreviewConnection
        var id: DiagramPreview.Entry.ID { entry.id }
    }

    private func calloutLayout(in viewport: CGSize, illustration: CGRect, columnWidth: CGFloat) -> [Callout] {
        let leftControls: Set<D100HControl> = [.topLeft, .topMiddle, .upperLeft, .lowerLeft]
        let items = preview.buttons.compactMap { entry -> (DiagramPreview.Entry, Bool, DeviceDiagram.PreviewConnection)? in
            guard let control = entry.id.components.control,
                  let connection = DeviceDiagram.previewConnection(for: control, in: illustration) else { return nil }
            return (entry, leftControls.contains(control), connection)
        }
        return [true, false].flatMap { isLeft in
            let column = items.filter { $0.1 == isLeft }.sorted { $0.2.target.y < $1.2.target.y }
            let rowHeight = viewport.height / CGFloat(max(1, column.count))
            let labelX = isLeft ? columnWidth / 2 : viewport.width - columnWidth / 2
            let startX = isLeft ? columnWidth : viewport.width - columnWidth
            return column.enumerated().map { index, item in
                let y = (CGFloat(index) + 0.5) * rowHeight
                return Callout(entry: item.0, isLeft: isLeft, labelCenter: CGPoint(x: labelX, y: y),
                               lineStart: CGPoint(x: startX, y: y), connection: item.2)
            }
        }
    }

    private func drawConnector(_ callout: Callout, focused: Bool, live: Bool, in context: GraphicsContext) {
        let color = live ? Color.accentColor : focused ? Color.accentColor.opacity(0.75) : Color.secondary.opacity(0.55)
        let connection = callout.connection
        let curveEnd = connection.approach ?? connection.target
        let midpoint = (callout.lineStart.x + curveEnd.x) / 2
        let path = Path { path in
            path.move(to: callout.lineStart)
            path.addCurve(to: curveEnd,
                          control1: CGPoint(x: midpoint, y: callout.lineStart.y),
                          control2: CGPoint(x: midpoint, y: curveEnd.y))
            if connection.approach != nil { path.addLine(to: connection.target) }
        }
        context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: live ? 2 : focused ? 1.5 : 1, lineCap: .round))
        drawDot(at: connection.target, color: color, in: context)
    }

    private func drawShuttleFocus(_ control: VirtualShuttleControl, in context: GraphicsContext, illustration: CGRect) {
        guard case .transition(let from, let to) = control else { return }
        let path = DeviceDiagram.previewTransition(from: from, to: to, in: illustration)
        context.stroke(path, with: .color(.accentColor), style: StrokeStyle(lineWidth: 1.5, dash: [3, 2]))
        for position in [from, to] {
            drawDot(at: DeviceDiagram.previewDetent(position, in: illustration), color: .accentColor, in: context)
        }
    }

    private func drawDot(at point: CGPoint, color: Color, in context: GraphicsContext) {
        let dot = CGRect(x: point.x - 2, y: point.y - 2, width: 4, height: 4)
        context.fill(Path(ellipseIn: dot), with: .color(color))
    }
}

private extension View {
    @ViewBuilder
    func previewCalloutContainer() -> some View {
        #if canImport(FoundationModels) && !SCREENSHOT_OFFSCREEN
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: 0) { self }
        } else {
            self
        }
        #else
        self
        #endif
    }

    @ViewBuilder
    func previewCalloutSurface(live: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 6)
        #if canImport(FoundationModels) && !SCREENSHOT_OFFSCREEN
        if #available(macOS 26.0, *) {
            glassEffect(.regular.tint(live ? Color.accentColor.opacity(0.18) : nil).interactive(), in: shape)
        } else {
            previewCalloutBackground(live: live, in: shape)
        }
        #else
        previewCalloutBackground(live: live, in: shape)
        #endif
    }

    private func previewCalloutBackground(live: Bool, in shape: RoundedRectangle) -> some View {
        background(Color.accentColor.opacity(live ? 0.14 : 0), in: shape)
            .background(.background, in: shape)
    }

    @ViewBuilder
    func previewMappingRowSurface(highlighted: Bool, live: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 6)
        let opacity = live ? 0.25 : 0.12
        if highlighted {
            #if canImport(FoundationModels) && !SCREENSHOT_OFFSCREEN
            if #available(macOS 26.0, *) {
                glassEffect(.regular.tint(Color.accentColor.opacity(opacity)).interactive(), in: shape)
            } else {
                background(.tint.opacity(opacity), in: shape)
            }
            #else
            background(.tint.opacity(opacity), in: shape)
            #endif
        } else {
            self
        }
    }
}
