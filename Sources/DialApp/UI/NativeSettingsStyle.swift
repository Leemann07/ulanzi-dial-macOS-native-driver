import SwiftUI

struct NativeSettingsPicker<Selection: Hashable, Content: View, Fallback: PickerStyle>: View {
    private let title: LocalizedStringKey
    private let selection: Binding<Selection>
    private let fallback: Fallback
    @ViewBuilder private let content: () -> Content

    init(_ title: LocalizedStringKey, selection: Binding<Selection>, fallback: Fallback = DefaultPickerStyle(),
         @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.selection = selection
        self.fallback = fallback
        self.content = content
    }

    var body: some View {
        #if canImport(FoundationModels) && !SCREENSHOT_OFFSCREEN
        if #available(macOS 26.0, *) {
            LabeledContent(title) {
                picker
                    .nativeSettingsPicker(fallback: fallback)
                    .labelsHidden()
            }
        } else {
            picker.pickerStyle(fallback)
        }
        #else
        picker.pickerStyle(fallback)
        #endif
    }

    private var picker: some View {
        Picker(title, selection: selection, content: content)
    }
}

extension View {
    @ViewBuilder
    func nativeSettingsButton(prominent: Bool = false) -> some View {
        if prominent {
            nativeSettingsButton(prominent: true, fallback: .borderedProminent)
        } else {
            nativeSettingsButton(fallback: .bordered)
        }
    }

    @ViewBuilder
    func nativeSettingsButton(prominent: Bool = false, fallback: some PrimitiveButtonStyle) -> some View {
        #if canImport(FoundationModels) && !SCREENSHOT_OFFSCREEN
        if #available(macOS 26.0, *) {
            if prominent {
                buttonStyle(.glassProminent)
            } else {
                buttonStyle(.glass)
            }
        } else {
            buttonStyle(fallback)
        }
        #else
        buttonStyle(fallback)
        #endif
    }

    @ViewBuilder
    func nativeSettingsMenu(compact: Bool = false) -> some View {
        #if canImport(FoundationModels) && !SCREENSHOT_OFFSCREEN
        if #available(macOS 26.0, *) {
            menuStyle(.button)
                .modifier(SettingsGlassDropdown(compact: compact))
        } else {
            standardSettingsMenu(compact: compact)
        }
        #else
        standardSettingsMenu(compact: compact)
        #endif
    }

    @ViewBuilder
    private func standardSettingsMenu(compact: Bool) -> some View {
        if compact {
            menuStyle(.borderlessButton)
        } else {
            self
        }
    }

    @ViewBuilder
    func nativeSettingsPicker(fallback: some PickerStyle = DefaultPickerStyle()) -> some View {
        #if canImport(FoundationModels) && !SCREENSHOT_OFFSCREEN
        if #available(macOS 26.0, *) {
            pickerStyle(.menu)
                .modifier(SettingsGlassDropdown(compact: false))
        } else {
            pickerStyle(fallback)
        }
        #else
        pickerStyle(fallback)
        #endif
    }

    @ViewBuilder
    func nativeSettingsBadge() -> some View {
        #if canImport(FoundationModels) && !SCREENSHOT_OFFSCREEN
        if #available(macOS 26.0, *) {
            glassEffect(.regular, in: Capsule())
        } else {
            background(.quaternary.opacity(0.48), in: Capsule())
        }
        #else
        background(.quaternary.opacity(0.48), in: Capsule())
        #endif
    }

    @ViewBuilder
    func nativeSettingsGlass(in shape: some Shape, tint: Color? = nil, fallback: some ShapeStyle = Color.clear,
                             visible: Bool = true) -> some View {
        #if canImport(FoundationModels) && !SCREENSHOT_OFFSCREEN
        if #available(macOS 26.0, *) {
            glassEffect(visible ? .regular.tint(tint).interactive() : .identity, in: shape)
        } else {
            background(fallback, in: shape)
        }
        #else
        background(fallback, in: shape)
        #endif
    }

    @ViewBuilder
    func nativeSettingsGlassGroup() -> some View {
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
}

#if canImport(FoundationModels) && !SCREENSHOT_OFFSCREEN
@available(macOS 26.0, *)
private struct SettingsGlassDropdown: ViewModifier {
    @Environment(\.controlSize) private var controlSize
    let compact: Bool

    func body(content: Content) -> some View {
        let dropdown = content.buttonStyle(.borderless)
        if compact {
            dropdown
                .frame(width: 21, height: 24)
                .glassEffect(.regular.interactive(), in: Circle())
        } else {
            let metrics = buttonMetrics
            dropdown
                .padding(.horizontal, metrics.horizontal)
                .padding(.vertical, metrics.vertical)
                .glassEffect(.regular.interactive(), in: metrics.shape)
        }
    }

    // Per-edge insets and corner radii of the native Glass button style on macOS.
    private var buttonMetrics: (horizontal: CGFloat, vertical: CGFloat, shape: ButtonBorderShape) {
        switch controlSize {
        case .mini: (8, 1, .roundedRectangle(radius: 4))
        case .small: (10, 3, .roundedRectangle(radius: 5))
        case .large: (14, 6, .capsule)
        case .extraLarge: (18, 10, .capsule)
        default: (12, 4, .roundedRectangle(radius: 6))
        }
    }
}
#endif
