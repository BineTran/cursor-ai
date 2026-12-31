import AppKit
import SwiftUI

struct ChatComposer: View {
    @ObservedObject var session: ChatSessionStore
    let onStartScreenshot: () -> Void
    let onEscape: () -> Void

    @State private var showsFullText = false
    @State private var showsImage = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            if let text = session.attachedText {
                textStrip(text)
            }
            if let image = session.attachedImage {
                imageStrip(image)
            }
            ChatPromptEditor(
                text: $session.draftInput,
                placeholder: placeholder,
                onSubmit: session.sendCurrentDraft,
                onPasteImage: { _ = session.attachImageFromPasteboard() },
                onEscape: onEscape
            )
            HStack {
                IconButton(
                    symbol: "camera.viewfinder",
                    label: "Capture screen region (⌥⇧S)",
                    action: onStartScreenshot
                )
                Spacer()
                sendButton
                    .padding(.trailing, Theme.Space.s)
            }
            .padding(.top, Theme.Space.xs)
        }
        .padding([.horizontal, .top], Theme.Space.s)
        .padding(.bottom, Theme.Space.m)
        .onChange(of: session.attachedText) { _, _ in showsFullText = false }
    }

    private var placeholder: String {
        if session.attachedImage != nil { return "Ask about this image…" }
        if session.attachedText != nil { return "Ask about this text…" }
        if !session.messages.isEmpty { return "Ask a follow-up…" }
        return "Ask a question or paste an image…"
    }

    // MARK: - Context

    private func textStrip(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            HStack(spacing: Theme.Space.xs) {
                Image(systemName: "text.quote")
                    .foregroundStyle(Theme.secondaryText)
                    .frame(width: Theme.controlSide)
                    .accessibilityHidden(true)
                stripTitle("Selected text", detail: text.count == 1 ? "1 char" : "\(text.count) chars")
                Spacer(minLength: 0)
                Button(showsFullText ? "Collapse" : "Show all") { showsFullText.toggle() }
                    .buttonStyle(QuietTextButtonStyle())
                IconButton(symbol: "xmark", label: "Remove selected text", side: 22, action: session.clearAttachedText)
                    .frame(width: Theme.controlSide)
            }
            .font(Theme.Typo.label)
            if showsFullText {
                AttachedTextBody(text: text)
                    .padding(.horizontal, Theme.Space.s)
            }
        }
    }

    private func imageStrip(_ image: ChatImage) -> some View {
        HStack(spacing: Theme.Space.s) {
            Button { showsImage.toggle() } label: {
                Image(nsImage: image.preview)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 72, height: 48)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                            .strokeBorder(Theme.separator, lineWidth: 1)
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("View full image")
            .accessibilityLabel("View full image")
            .popover(isPresented: $showsImage) {
                Image(nsImage: image.preview)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 480, maxHeight: 360)
                    .padding(Theme.Space.s)
            }
            stripTitle("Captured image", detail: "\(Int(image.size.width)) × \(Int(image.size.height))")
            Spacer(minLength: 0)
            IconButton(symbol: "xmark", label: "Remove image", side: 22, action: session.clearAttachedImage)
                .frame(width: Theme.controlSide)
        }
        .font(Theme.Typo.label)
        .padding(.leading, Theme.Space.s)
    }

    private func stripTitle(_ title: String, detail: String) -> some View {
        Text("\(Text(title).foregroundStyle(Color.primary)) · \(detail)")
            .foregroundStyle(Theme.secondaryText)
            .monospacedDigit()
            .lineLimit(1)
    }

    // MARK: - Send

    @ViewBuilder
    private var sendButton: some View {
        if session.isStreaming {
            Button(action: session.stopStreaming) {
                Image(systemName: "stop.fill")
            }
            .buttonStyle(SendButtonStyle(isStop: true))
            .help("Stop response")
            .accessibilityLabel("Stop response")
        } else {
            Button(action: session.sendCurrentDraft) {
                Image(systemName: "arrow.up")
            }
            .buttonStyle(SendButtonStyle(isStop: false))
            .disabled(session.draftInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .help("Send (Enter)")
            .accessibilityLabel("Send")
        }
    }
}

/// The full selected text, in the composer and under a sent question.
struct AttachedTextBody: View {
    let text: String

    var body: some View {
        ScrollView {
            Text(text)
                .font(Theme.Typo.label)
                .lineSpacing(2)
                .foregroundStyle(Theme.secondaryText)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: 96)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct SendButtonStyle: ButtonStyle {
    let isStop: Bool
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: isStop ? 10 : 12, weight: .semibold))
            .foregroundStyle(foreground)
            .frame(width: Theme.controlSide, height: Theme.controlSide)
            .background(background, in: Circle())
            .contentShape([.interaction, .focusEffect], Circle())
            .opacity(configuration.isPressed ? 0.75 : 1)
    }

    private var foreground: Color {
        guard isEnabled else { return Theme.secondaryText }
        return isStop ? Color(nsColor: .windowBackgroundColor) : Theme.onAccent
    }

    private var background: Color {
        guard isEnabled else { return Theme.pressedFill }
        return isStop ? .primary : .accentColor
    }
}
