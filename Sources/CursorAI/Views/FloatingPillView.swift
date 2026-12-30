import SwiftUI

enum FloatingPillMode: Equatable {
    case textSelection
    case screenshotRegion
}

struct FloatingPillView: View {
    let mode: FloatingPillMode
    var onTextAction: (QuickActionPreset) -> Void = { _ in }
    var onScreenshotAskAI: () -> Void = {}
    var onScreenshotCopy: () -> Void = {}
    var onScreenshotSave: () -> Void = {}
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            switch mode {
            case .textSelection:
                action(QuickActionPreset.ask.label, strong: true) { onTextAction(.ask) }
                divider
                ForEach([QuickActionPreset.translate, .explain, .summarize]) { preset in
                    action(preset.label) { onTextAction(preset) }
                }

            case .screenshotRegion:
                action(QuickActionPreset.ask.label, strong: true, perform: onScreenshotAskAI)
                divider
                action("Copy", perform: onScreenshotCopy)
                action("Lưu ảnh", perform: onScreenshotSave)
            }

            divider
            IconButton(symbol: "xmark", label: "Đóng (Esc)", side: 24, action: onDismiss)
        }
        .padding(Theme.Space.xs)
        .fixedSize()
        .floatingSurface(cornerRadius: Theme.Radius.bar)
    }

    private var divider: some View {
        Theme.separator
            .frame(width: 1, height: 16)
            .padding(.horizontal, Theme.Space.xs)
    }

    private func action(_ title: String, strong: Bool = false, perform: @escaping () -> Void) -> some View {
        Button(title, action: perform)
            .buttonStyle(QuietTextButtonStyle(
                font: strong ? Theme.Typo.bodyStrong : Theme.Typo.body,
                color: .primary,
                horizontalPadding: 10
            ))
    }
}

// MARK: - Toast

enum ToastKind {
    case success
    case warning
}

struct ToastView: View {
    let message: String
    let kind: ToastKind

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: kind == .warning ? "exclamationmark.triangle.fill" : "checkmark")
                .foregroundStyle(kind == .warning ? Theme.warning : Theme.secondaryText)
                .accessibilityHidden(true)
            Text(message)
                .foregroundStyle(.primary)
                .lineLimit(2)
        }
        .font(Theme.Typo.body)
        .padding(.leading, 10)
        .padding(.trailing, 14)
        .padding(.vertical, Theme.Space.s)
        .frame(maxWidth: 420)
        .fixedSize()
        .floatingSurface(cornerRadius: Theme.Radius.bar)
    }
}
