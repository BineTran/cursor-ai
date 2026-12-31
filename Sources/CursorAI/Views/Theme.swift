import AppKit
import SwiftUI

/// Design tokens shared by every surface. Views never hard-code colors: everything here
/// derives from system colors, so Light/Dark and the user's accent color just work.
enum Theme {
    enum Radius {
        static let window: CGFloat = 12
        static let bar: CGFloat = 10
        static let inner: CGFloat = 8
        static let button: CGFloat = 6
    }

    enum Space {
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
    }

    /// Side of a standard icon button; icons in a column share this slot so their centers line up.
    static let controlSide: CGFloat = 26

    enum Typo {
        static let heading = Font.system(size: 15, weight: .semibold)
        static let body = Font.system(size: 13)
        static let bodyStrong = Font.system(size: 13, weight: .semibold)
        static let label = Font.system(size: 12)
        static let small = Font.system(size: 11)
        static let code = Font.system(size: 12, design: .monospaced)
    }

    /// The system secondary label is about 4:1 in Light Mode; this one stays above 4.5:1.
    static let secondaryNSColor = NSColor(name: nil) { appearance in
        if NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast { return .labelColor }
        return (appearance.isDark ? NSColor.white : NSColor.black).withAlphaComponent(0.62)
    }

    /// systemOrange as text is too light on light surfaces, so darken it there.
    static let warningNSColor = NSColor(name: nil) { appearance in
        appearance.isDark
            ? .systemOrange
            : (NSColor.systemOrange.blended(withFraction: 0.42, of: .black) ?? .systemOrange)
    }

    static let codeNSColor = NSColor(name: nil) { appearance in
        appearance.isDark
            ? NSColor.white.withAlphaComponent(0.07)
            : NSColor.black.withAlphaComponent(0.05)
    }

    static let secondaryText = Color(nsColor: secondaryNSColor)
    static let warning = Color(nsColor: warningNSColor)
    static let separator = Color(nsColor: .separatorColor)
    static let codeFill = Color(nsColor: codeNSColor)
    static let hoverFill = Color.primary.opacity(0.08)
    static let pressedFill = Color.primary.opacity(0.15)
    static let bubbleFill = Color.primary.opacity(0.09)
    static let onAccent = Color(nsColor: .alternateSelectedControlTextColor)

    static var reduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }
}

extension NSAppearance {
    var isDark: Bool {
        bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }
}

// MARK: - Button styles

/// Hover/pressed/disabled background shared by every borderless button.
private struct QuietButtonBody<Label: View>: View {
    let label: Label
    let isPressed: Bool

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
        label
            .background(shape.fill(fill))
            .contentShape([.interaction, .focusEffect], shape)
            .opacity(isEnabled ? 1 : 0.45)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovering)
            .onHover { hovering = $0 }
    }

    private var fill: Color {
        guard isEnabled else { return .clear }
        if isPressed { return Theme.pressedFill }
        return hovering ? Theme.hoverFill : .clear
    }
}

/// Square icon-only button. Always pair with `.help` and `.accessibilityLabel`.
struct IconButtonStyle: ButtonStyle {
    var isOn = false
    var side: CGFloat = Theme.controlSide

    func makeBody(configuration: Configuration) -> some View {
        QuietButtonBody(
            label: configuration.label
                .font(.system(size: 13))
                .foregroundStyle(isOn ? Color.accentColor : Theme.secondaryText)
                .frame(width: side, height: side),
            isPressed: configuration.isPressed
        )
    }
}

/// Small text button used in message footers, the context strip and the pill.
struct QuietTextButtonStyle: ButtonStyle {
    var font = Theme.Typo.label
    var color = Theme.secondaryText
    var horizontalPadding: CGFloat = 8

    func makeBody(configuration: Configuration) -> some View {
        QuietButtonBody(
            label: configuration.label
                .font(font)
                .foregroundStyle(color)
                .lineLimit(1)
                .padding(.horizontal, horizontalPadding)
                .padding(.vertical, 4),
            isPressed: configuration.isPressed
        )
    }
}

/// Full-width row with a trailing chevron, used for suggestions.
struct RowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        QuietButtonBody(
            label: HStack(spacing: Theme.Space.s) {
                configuration.label
                    .font(Theme.Typo.body)
                    .foregroundStyle(.primary)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Theme.secondaryText)
                    .accessibilityHidden(true)
            }
            .padding(Theme.Space.s),
            isPressed: configuration.isPressed
        )
    }
}

// MARK: - Icon button

struct IconButton: View {
    let symbol: String
    let label: String
    var isOn = false
    var side: CGFloat = Theme.controlSide
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
        }
        .buttonStyle(IconButtonStyle(isOn: isOn, side: side))
        .help(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

struct WarningLabel: View {
    let text: String

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "exclamationmark.triangle.fill")
                .imageScale(.small)
                .accessibilityHidden(true)
            Text(text)
        }
        .foregroundStyle(Theme.warning)
        .lineLimit(1)
    }
}

// MARK: - Floating surface

/// Material + hairline shared by the pill, the chat window and toasts.
/// The drop shadow comes from the panel (`hasShadow`), so it follows the rounded mask.
struct FloatingSurface: ViewModifier {
    var cornerRadius: CGFloat = Theme.Radius.window

    /// Offscreen snapshots cannot capture behind-window blur; they use a flat fill instead.
    static var usesFlatFill = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background {
                if Self.usesFlatFill {
                    Color(nsColor: .windowBackgroundColor)
                } else {
                    VisualEffectBlur(material: .popover, cornerRadius: cornerRadius)
                }
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(Theme.separator, lineWidth: 1))
    }
}

extension View {
    func floatingSurface(cornerRadius: CGFloat = Theme.Radius.window) -> some View {
        modifier(FloatingSurface(cornerRadius: cornerRadius))
    }
}
