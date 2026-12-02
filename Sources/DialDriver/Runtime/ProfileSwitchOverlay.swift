import AppKit

/// Displays the current mapping briefly without activating the driver or posting a system notification.
@MainActor
final class ProfileSwitchOverlay {
    private static let backgroundMask: NSImage = {
        let radius: CGFloat = 15
        let side = 2 * radius + 1
        let mask = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.white.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        mask.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        mask.resizingMode = .stretch
        return mask
    }()

    private var panel: NSPanel?
    private var dismissal: Task<Void, Never>?

    func show(profile: String, application: String) {
        let pointer = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? NSScreen.main else { return }
        let visible = screen.visibleFrame
        let title = label(profile, font: .systemFont(ofSize: 15, weight: .semibold), color: .labelColor)
        let subtitle = label(application, font: .systemFont(ofSize: 12), color: .secondaryLabelColor)
        let width = min(max(title.intrinsicContentSize.width, subtitle.intrinsicContentSize.width) + 40, 360, visible.width - 32)
        guard width > 0 else { return }
        let frame = NSRect(x: visible.midX - width / 2, y: visible.minY + 48, width: width, height: 62)

        let panel = self.panel ?? makePanel()
        self.panel = panel
        let material = NSVisualEffectView()
        material.material = .hudWindow
        material.blendingMode = .behindWindow
        material.state = .active
        material.maskImage = Self.backgroundMask

        let stack = NSStackView(views: [title, subtitle])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 3
        stack.translatesAutoresizingMaskIntoConstraints = false
        material.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: material.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: material.trailingAnchor, constant: -20),
            stack.centerYAnchor.constraint(equalTo: material.centerYAnchor)
        ])
        panel.contentView = material
        panel.setFrame(frame, display: true)
        panel.invalidateShadow()
        panel.orderFrontRegardless()

        dismissal?.cancel()
        dismissal = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            self?.hide()
        }
    }

    func hide() {
        dismissal?.cancel()
        dismissal = nil
        panel?.orderOut(nil)
        panel = nil
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        return panel
    }

    private func label(_ text: String, font: NSFont, color: NSColor) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = font
        label.textColor = color
        label.usesSingleLineMode = true
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return label
    }
}
