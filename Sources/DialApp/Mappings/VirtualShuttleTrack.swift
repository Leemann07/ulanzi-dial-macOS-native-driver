import SwiftUI

struct VirtualShuttleTrack: View {
    let selection: VirtualShuttleControl?
    let position: Int?
    var movement: VirtualShuttleControl? = nil
    var activeTransitions: Set<VirtualShuttleControl> = []
    var mappedControls: Set<VirtualShuttleControl> = []
    var showsHeading = true
    let select: (VirtualShuttleControl) -> Void

    private static let positions = VirtualShuttleControl.zoneRange

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if showsHeading {
                HStack(spacing: 6) {
                    Text("Virtual Shuttle").font(.callout.weight(.semibold))
                    if case .transition(let from, let to) = movement {
                        Text("\(VirtualShuttleControl.detentLabel(from)) → \(VirtualShuttleControl.detentLabel(to))")
                            .font(.caption.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(.tint)
                            .accessibilityLabel("Shuttle moved from \(VirtualShuttleControl.positionTitle(from)) to \(VirtualShuttleControl.positionTitle(to))")
                    }
                }
            }

            GeometryReader { geometry in
                let step = geometry.size.width / CGFloat(Self.positions.count)
                let positionSize = max(0, min(24, step - 2))
                ZStack(alignment: .topLeading) {
                    ForEach(Self.positions.dropLast(), id: \.self) { left in
                        let x = CGFloat(left - Self.positions.lowerBound + 1) * step
                        Capsule()
                            .fill(.quaternary)
                            .frame(width: max(0, step - 20), height: 1)
                            .position(x: x, y: 30)
                            .accessibilityHidden(true)

                        arrow(from: left, to: left + 1)
                            .position(x: x, y: 10)
                        arrow(from: left + 1, to: left)
                            .position(x: x, y: 50)
                    }

                    ForEach(Self.positions, id: \.self) { detent in
                        let live = livePosition == detent
                        trackButton(.zone(detent), size: positionSize, live: live) {
                            Text(abs(detent), format: .number)
                                .font(.system(.caption, design: .rounded, weight: .semibold))
                                .monospacedDigit()
                        }
                        .position(x: (CGFloat(detent - Self.positions.lowerBound) + 0.5) * step, y: 30)
                    }
                }
                .nativeSettingsGlassGroup()
            }
            .frame(height: 60)

            HStack {
                Text("Left")
                Spacer()
                Text("Right")
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 4)
            .accessibilityHidden(true)
        }
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Virtual Shuttle track")
    }

    private var livePosition: Int? {
        if let position { return position }
        if case .transition(_, 0) = movement { return 0 }
        return nil
    }

    private func arrow(from: Int, to: Int) -> some View {
        let control = VirtualShuttleControl.transition(from: from, to: to)
        return trackButton(control, size: 18, live: activeTransitions.contains(control), mapped: mappedControls.contains(control)) {
            Image(systemName: from < to ? "arrow.right" : "arrow.left")
        }
    }

    private func trackButton<Label: View>(
        _ control: VirtualShuttleControl, size: CGFloat, live: Bool = false, mapped: Bool = false,
        @ViewBuilder label: () -> Label
    ) -> some View {
        let selected = selection == control
        let highlighted = selected || live
        let tint = Color.accentColor.opacity(live ? 0.30 : 0.17)
        let isPosition = if case .zone = control { true } else { false }
        let shape = RoundedRectangle(cornerRadius: isPosition ? size / 2 : 5)
        let fallback = if highlighted {
            AnyShapeStyle(tint)
        } else if isPosition {
            AnyShapeStyle(Color.primary.opacity(control == .zone(0) ? 0.12 : 0.06))
        } else if mapped {
            AnyShapeStyle(.quaternary)
        } else {
            AnyShapeStyle(Color.clear)
        }
        let description = switch control {
        case .transition(let from, let to):
            String(localized: "Transition from \(VirtualShuttleControl.positionTitle(from)) to \(VirtualShuttleControl.positionTitle(to))")
        default:
            control.mappingTitle
        }

        return Button { select(control) } label: {
            label()
                .font(.caption.weight(highlighted || mapped ? .semibold : .regular))
                .foregroundStyle(highlighted ? Color.accentColor : (isPosition || mapped ? .primary : .secondary))
                .frame(width: size, height: size)
                .nativeSettingsGlass(in: shape, tint: highlighted ? tint : nil, fallback: fallback,
                                     visible: isPosition || highlighted || mapped)
                .overlay {
                    if selected && isPosition {
                        shape.strokeBorder(Color.accentColor.opacity(0.55), lineWidth: 1)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(description)
        .accessibilityValue(live ? (isPosition ? String(localized: "Current position") : String(localized: "Recent movement"))
                                    : mappedControls.contains(control) ? String(localized: "Mapped") : "")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(description)
    }
}

