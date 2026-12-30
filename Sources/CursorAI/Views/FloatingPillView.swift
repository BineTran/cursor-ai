import SwiftUI

enum FloatingPillMode: Equatable {
    case textSelection(previewCount: Int)
    case screenshotRegion(size: CGSize)
}

struct FloatingPillView: View {
    let mode: FloatingPillMode
    let onTextAction: (QuickActionPreset) -> Void
    let onScreenshotAskAI: () -> Void
    let onScreenshotCopy: () -> Void
    let onScreenshotSave: () -> Void
    let onDismiss: () -> Void

    @State private var appeared = false

    var body: some View {
        HStack(spacing: 4) {
            switch mode {
            case .textSelection:
                pillButton(
                    title: "Ask AI",
                    icon: "sparkles",
                    primary: true
                ) {
                    onTextAction(.ask)
                }

                pillDivider

                pillButton(title: "Dịch", icon: "character.book.closed") {
                    onTextAction(.translate)
                }

                pillButton(title: "Giải thích", icon: "lightbulb") {
                    onTextAction(.explain)
                }

                pillButton(title: "Tóm tắt", icon: "text.alignleft") {
                    onTextAction(.summarize)
                }

                pillDivider

                closeButton

            case .screenshotRegion:
                pillButton(
                    title: "Hỏi AI",
                    icon: "sparkles",
                    primary: true
                ) {
                    onScreenshotAskAI()
                }

                pillDivider

                pillButton(title: "Copy", icon: "doc.on.doc") {
                    onScreenshotCopy()
                }

                pillButton(title: "Lưu ảnh", icon: "square.and.arrow.down") {
                    onScreenshotSave()
                }

                pillDivider

                closeButton
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .background(
            ZStack {
                VisualEffectBlur(material: .hudWindow, blendingMode: .behindWindow)
                Color(red: 0.08, green: 0.09, blue: 0.13).opacity(0.76)
            }
            .clipShape(Capsule())
        )
        .overlay(
            Capsule()
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.28),
                            Color.white.opacity(0.09)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1
                )
        )
        .shadow(color: .black.opacity(0.42), radius: 14, x: 0, y: 6)
        .padding(10) // shadow breathing room inside borderless panel
        .scaleEffect(appeared ? 1.0 : 0.90)
        .opacity(appeared ? 1.0 : 0.0)
        .onAppear {
            withAnimation(.spring(response: 0.24, dampingFraction: 0.78)) {
                appeared = true
            }
        }
    }

    private var pillDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.14))
            .frame(width: 1, height: 16)
            .padding(.horizontal, 2)
    }

    private var closeButton: some View {
        Button(action: onDismiss) {
            Image(systemName: "xmark")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white.opacity(0.65))
                .frame(width: 24, height: 24)
                .contentShape(Circle())
        }
        .buttonStyle(PillHoverButtonStyle(primary: false, isIconOnly: true))
        .help("Đóng (Esc)")
    }

    private func pillButton(
        title: String,
        icon: String,
        primary: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(.system(size: 12, weight: primary ? .semibold : .medium))
            }
            .foregroundStyle(primary ? Color.white : Color.white.opacity(0.9))
            .padding(.horizontal, primary ? 11 : 8)
            .padding(.vertical, 5)
            .contentShape(Capsule())
        }
        .buttonStyle(PillHoverButtonStyle(primary: primary, isIconOnly: false))
    }
}

private struct PillHoverButtonStyle: ButtonStyle {
    let primary: Bool
    let isIconOnly: Bool
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                Group {
                    if primary {
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: hovering
                                        ? [Color(red: 0.44, green: 0.48, blue: 1.0), Color(red: 0.34, green: 0.37, blue: 0.95)]
                                        : [Color(red: 0.38, green: 0.42, blue: 0.98), Color(red: 0.28, green: 0.32, blue: 0.88)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                    } else if hovering {
                        if isIconOnly {
                            Circle().fill(Color.white.opacity(0.14))
                        } else {
                            Capsule().fill(Color.white.opacity(0.13))
                        }
                    } else {
                        Color.clear
                    }
                }
            )
            .scaleEffect(configuration.isPressed ? 0.95 : 1.0)
            .animation(.easeOut(duration: 0.12), value: hovering)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
            .onHover { hovering = $0 }
    }
}
