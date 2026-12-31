import AppKit
import Combine
import Foundation

@MainActor
final class ChatSessionStore: ObservableObject {
    static let shared = ChatSessionStore()
    /// Replaced by a private pasteboard in snapshot runs.
    static var pasteboard = NSPasteboard.general

    @Published var messages: [ChatMessage] = []
    /// Waiting in the composer; sending moves both into the message.
    @Published var attachedText: String?
    @Published var attachedImage: ChatImage?
    @Published var draftInput: String = ""
    @Published var isStreaming: Bool = false
    @Published var isPinned: Bool = AppSettings.shared.keepChatPinnedByDefault

    private var activeRun: ActiveAIRun?

    private init() {}

    func resetForText(_ text: String, autoPrompt: String? = nil) {
        stopStreaming()
        messages = []
        attachedText = text
        attachedImage = nil
        draftInput = ""

        if let autoPrompt, !autoPrompt.isEmpty {
            send(prompt: autoPrompt)
        }
    }

    func resetForImage(_ image: ChatImage, autoPrompt: String? = nil) {
        stopStreaming()
        messages = []
        attachedText = nil
        attachedImage = image
        draftInput = ""

        if let autoPrompt, !autoPrompt.isEmpty {
            send(prompt: autoPrompt)
        }
    }

    func resetEmpty() {
        stopStreaming()
        messages = []
        attachedText = nil
        attachedImage = nil
        draftInput = ""
    }

    func attachImageFromPasteboard() -> Bool {
        let pb = Self.pasteboard
        guard let pasted = NSImage(pasteboard: pb),
              let png = pasted.pngDataResized(maxDimension: 1600),
              let image = ChatImage(png: png.data, size: png.size) else { return false }
        attachedImage = image
        return true
    }

    func clearAttachedText() {
        attachedText = nil
    }

    func clearAttachedImage() {
        attachedImage = nil
    }

    func stopStreaming() {
        activeRun?.cancel()
        activeRun = nil
        isStreaming = false
        if let lastIdx = messages.indices.last, messages[lastIdx].isStreaming {
            messages[lastIdx].isStreaming = false
            if messages[lastIdx].content.isEmpty {
                messages[lastIdx].content = "_(Response stopped)_"
            }
        }
    }

    func sendCurrentDraft() {
        let trimmed = draftInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        draftInput = ""
        send(prompt: trimmed)
    }

    /// Sends the last question again, replacing its answer instead of appending a duplicate pair.
    func retryLast() {
        guard let question = removeLastExchange() else { return }
        run(beginTurn(prompt: question.content, image: question.attachedImage, text: question.attachedText))
    }

    /// Drops the last question and everything after it; returns the question.
    func removeLastExchange() -> ChatMessage? {
        guard let index = messages.lastIndex(where: { $0.role == .user }) else { return nil }
        stopStreaming()
        let question = messages[index]
        messages.removeSubrange(index...)
        return question
    }

    /// Reads the clipboard only when the user asks for it. Returns false when it holds no text.
    @discardableResult
    func summarizeClipboard() -> Bool {
        let text = Self.pasteboard.string(forType: .string)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !text.isEmpty else { return false }
        attachedText = text
        send(prompt: QuickActionPreset.summarize.autoPrompt ?? "")
        return true
    }

    func send(prompt: String) {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let (image, text) = takeAttachments()
        run(beginTurn(prompt: trimmed, image: image, text: text))
    }

    /// Empties the composer's attachments and returns what was there.
    func takeAttachments() -> (image: ChatImage?, text: String?) {
        defer {
            attachedImage = nil
            attachedText = nil
        }
        return (attachedImage, attachedText)
    }

    /// Adds the question and an empty answer to the chat, and returns what the AI should receive.
    /// The AI keeps no memory between turns and the history is text only, so a question without
    /// its own image or text goes out with the latest one in the chat.
    func beginTurn(prompt: String, image: ChatImage?, text: String?) -> AIRunRequest {
        stopStreaming()

        let discovery = AIDiscoveryService.shared
        let model = discovery.activeModel()
        let ccxProfile = discovery.activeCCXProfile()?.name

        let modelBadge: String
        if model.provider == .claudeCCX, let p = ccxProfile, !p.isEmpty {
            modelBadge = "\(model.displayName) · \(p)"
        } else {
            modelBadge = model.displayName
        }

        let priorHistory = messages

        let userMsg = ChatMessage(
            role: .user,
            content: prompt,
            attachedImage: image,
            attachedText: text
        )
        let assistantMsg = ChatMessage(
            role: .assistant,
            content: "",
            modelLabel: modelBadge,
            ccxProfile: model.provider == .claudeCCX ? ccxProfile : nil,
            isStreaming: true
        )

        messages.append(userMsg)
        messages.append(assistantMsg)
        isStreaming = true

        return AIRunRequest(
            model: model,
            ccxProfile: ccxProfile,
            systemPrompt: AppSettings.shared.systemPrompt,
            contextText: text ?? priorHistory.last { $0.attachedText != nil }?.attachedText,
            history: priorHistory,
            userPrompt: prompt,
            imageData: (image ?? priorHistory.last { $0.attachedImage != nil }?.attachedImage)?.png
        )
    }

    /// Streams the answer into the last message.
    private func run(_ request: AIRunRequest) {
        guard let assistantID = messages.last?.id else { return }
        activeRun = AIRunnerService.shared.stream(
            request: request,
            onDelta: { [weak self] delta in
                guard let self,
                      let idx = self.messages.firstIndex(where: { $0.id == assistantID }) else { return }
                self.messages[idx].content += delta
            },
            onComplete: { [weak self] finalText in
                guard let self else { return }
                self.isStreaming = false
                self.activeRun = nil
                if let idx = self.messages.firstIndex(where: { $0.id == assistantID }) {
                    if self.messages[idx].content.isEmpty && !finalText.isEmpty {
                        self.messages[idx].content = finalText
                    }
                    self.messages[idx].isStreaming = false
                }
            },
            onError: { [weak self] errorMsg in
                guard let self else { return }
                self.isStreaming = false
                self.activeRun = nil
                if let idx = self.messages.firstIndex(where: { $0.id == assistantID }) {
                    self.messages[idx].content = errorMsg
                    self.messages[idx].isStreaming = false
                    self.messages[idx].isError = true
                }
            }
        )
    }
}

// MARK: - NSImage PNG Helper

extension NSImage {
    func pngDataResized(maxDimension: CGFloat) -> (data: Data, size: CGSize)? {
        guard let tiff = tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else { return nil }
        let srcW = CGFloat(rep.pixelsWide)
        let srcH = CGFloat(rep.pixelsHigh)
        guard srcW > 0 && srcH > 0 else { return nil }

        let scale = min(1.0, maxDimension / max(srcW, srcH))
        let dstW = max(1, Int((srcW * scale).rounded()))
        let dstH = max(1, Int((srcH * scale).rounded()))

        if scale >= 0.999, let data = rep.representation(using: .png, properties: [:]) {
            return (data, CGSize(width: srcW, height: srcH))
        }

        guard let targetRep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: dstW,
            pixelsHigh: dstH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: targetRep)
        NSGraphicsContext.current?.imageInterpolation = .high
        draw(in: NSRect(x: 0, y: 0, width: dstW, height: dstH),
             from: NSRect(origin: .zero, size: size),
             operation: .copy,
             fraction: 1.0)
        NSGraphicsContext.restoreGraphicsState()

        guard let pngData = targetRep.representation(using: .png, properties: [:]) else { return nil }
        return (pngData, CGSize(width: dstW, height: dstH))
    }
}
