import AppKit
import SwiftUI

/// Decides whether the transcript keeps following new text.
struct ScrollFollower: Equatable {
    struct Metrics: Equatable {
        var offset: CGFloat
        var content: CGFloat
        var viewport: CGFloat

        var gap: CGFloat { max(0, content - viewport - offset) }
    }

    private(set) var isFollowing = true
    private(set) var isFarFromEnd = false

    var showsJumpButton: Bool { !isFollowing && isFarFromEnd }

    /// Returns true when the caller should scroll to the end.
    mutating func update(from old: Metrics, to new: Metrics) -> Bool {
        isFarFromEnd = new.gap > 40
        // A shrinking answer or a taller viewport also lowers the offset; that is not the user scrolling
        let layoutPulledBack = new.content < old.content - 0.5 || abs(new.viewport - old.viewport) > 0.5
        if new.offset < old.offset - 0.5, !layoutPulledBack, new.gap > 4 {
            isFollowing = false
        } else if new.offset > old.offset + 0.5, !isFarFromEnd {
            isFollowing = true
        }
        let resized = abs(new.content - old.content) > 0.5 || abs(new.viewport - old.viewport) > 0.5
        return isFollowing && resized && new.gap > 0.5
    }

    mutating func follow() {
        isFollowing = true
    }
}

struct ChatTranscript: View {
    @ObservedObject var session: ChatSessionStore
    @ObservedObject var discovery: AIDiscoveryService
    @ObservedObject var settings: AppSettings
    let onOpenSettings: () -> Void

    @State private var follower = ScrollFollower()

    private static let endID = "end"

    var body: some View {
        if session.messages.isEmpty {
            ScrollView {
                ChatEmptyState(session: session, settings: settings)
                    .padding(Theme.Space.l)
            }
            .defaultScrollAnchor(.center, for: .alignment)
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.Space.l) {
                        ForEach(session.messages) { message in
                            row(message)
                        }
                    }
                    .padding(Theme.Space.l)
                    .id(Self.endID)
                }
                .onScrollGeometryChange(for: ScrollFollower.Metrics.self) { geometry in
                    ScrollFollower.Metrics(
                        offset: geometry.contentOffset.y,
                        content: geometry.contentSize.height,
                        viewport: geometry.containerSize.height
                    )
                } action: { old, new in
                    if follower.update(from: old, to: new) {
                        proxy.scrollTo(Self.endID, anchor: .bottom)
                    }
                }
                .onChange(of: session.messages.last?.id) { _, _ in
                    follower.follow()
                    proxy.scrollTo(Self.endID, anchor: .bottom)
                }
                .overlay(alignment: .bottom) {
                    if follower.showsJumpButton {
                        jumpButton {
                            follower.follow()
                            proxy.scrollTo(Self.endID, anchor: .bottom)
                        }
                    }
                }
                .animation(Theme.reduceMotion ? nil : .easeOut(duration: 0.15), value: follower.showsJumpButton)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private func row(_ message: ChatMessage) -> some View {
        if message.role == .user {
            QuestionBubble(message: message)
        } else if message.isError {
            ChatErrorRow(
                message: message,
                isLast: message.id == session.messages.last?.id,
                discovery: discovery,
                onRetry: session.retryLast,
                onOpenSettings: onOpenSettings
            )
        } else {
            AnswerRow(
                message: message,
                isLast: message.id == session.messages.last?.id,
                onRetry: session.retryLast
            )
        }
    }

    private func jumpButton(action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Theme.Space.xs) {
                Image(systemName: "arrow.down").font(.system(size: 10, weight: .medium))
                Text("Xuống cuối")
            }
        }
        .buttonStyle(QuietTextButtonStyle(color: .primary, horizontalPadding: 12))
        .background(Color(nsColor: .windowBackgroundColor), in: Capsule())
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(Theme.separator, lineWidth: 1))
        .padding(.bottom, 10)
        .transition(.opacity)
    }
}

// MARK: - Rows

private struct QuestionBubble: View {
    let message: ChatMessage

    @State private var showsFullText = false

    var body: some View {
        VStack(alignment: .trailing, spacing: Theme.Space.s) {
            if let image = message.attachedImage {
                Image(nsImage: image.preview)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 220, maxHeight: 140)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.inner, style: .continuous))
                    .accessibilityLabel("Ảnh đã gửi")
            }
            if let text = message.attachedText {
                VStack(alignment: .trailing, spacing: Theme.Space.xs) {
                    Button { showsFullText.toggle() } label: {
                        Label("Đoạn đã chọn · \(text.count) ký tự", systemImage: "text.quote")
                            .monospacedDigit()
                    }
                    .buttonStyle(QuietTextButtonStyle())
                    .help(showsFullText ? "Thu gọn" : "Xem hết đoạn đã chọn")
                    .accessibilityValue(showsFullText ? "Đang mở" : "Đang thu gọn")
                    if showsFullText {
                        AttachedTextBody(text: text)
                            .padding(.horizontal, Theme.Space.s)
                    }
                }
            }
            Text(message.content)
                .font(Theme.Typo.body)
                .lineSpacing(2)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, Theme.Space.m)
                .padding(.vertical, 7)
                .background(
                    Theme.bubbleFill,
                    in: RoundedRectangle(cornerRadius: Theme.Radius.inner, style: .continuous)
                )
        }
        .padding(.leading, 56)
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

private struct AnswerRow: View {
    let message: ChatMessage
    let isLast: Bool
    let onRetry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            if message.content.isEmpty, message.isStreaming {
                HStack(spacing: Theme.Space.s) {
                    ProgressView().controlSize(.small)
                    Text("Đang trả lời…")
                        .font(Theme.Typo.body)
                        .foregroundStyle(Theme.secondaryText)
                }
            } else {
                MarkdownBlockView(text: message.content)
            }

            if !message.isStreaming {
                HStack(spacing: 0) {
                    Text(message.modelLabel ?? "")
                        .font(Theme.Typo.label)
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: Theme.Space.s)
                    CopyButton(text: message.content)
                    if isLast {
                        Button("Hỏi lại", action: onRetry)
                            .buttonStyle(QuietTextButtonStyle())
                            .help("Gửi lại câu hỏi này, thay câu trả lời hiện tại")
                    }
                }
                .padding(.trailing, -Theme.Space.s)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ChatErrorRow: View {
    let message: ChatMessage
    let isLast: Bool
    @ObservedObject var discovery: AIDiscoveryService
    let onRetry: () -> Void
    let onOpenSettings: () -> Void

    @State private var isRefreshing = false
    @State private var refreshResult: (success: Bool, text: String)?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Space.xs) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(Theme.warning)
                    .accessibilityLabel("Lỗi")
                Text(title).fontWeight(.semibold)
            }
            .font(Theme.Typo.body)
            .help(message.content)

            Text(detail)
                .font(Theme.Typo.label)
                .lineSpacing(2)
                .foregroundStyle(Theme.secondaryText)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)

            if isLast {
                actions.padding(.top, Theme.Space.s)
            }

            if let refreshResult {
                Group {
                    if refreshResult.success {
                        Text(refreshResult.text).foregroundStyle(Theme.secondaryText)
                    } else {
                        Text(refreshResult.text).foregroundStyle(Theme.warning)
                    }
                }
                .font(Theme.Typo.label)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, Theme.Space.xs)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var actions: some View {
        HStack(spacing: Theme.Space.s) {
            if let account = refreshableAccount, refreshResult?.success != true {
                Button { refresh(account) } label: {
                    HStack(spacing: Theme.Space.xs) {
                        if isRefreshing { ProgressView().controlSize(.mini) }
                        Text(isRefreshing ? "Đang làm mới…" : "Làm mới token")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(isRefreshing)
                Button("Thử lại", action: onRetry).disabled(isRefreshing)
            } else {
                Button("Thử lại", action: onRetry).buttonStyle(.borderedProminent)
            }
            Button("Cài đặt…", action: onOpenSettings)
        }
        .buttonStyle(.bordered)
        .controlSize(.regular)
    }

    private var isTokenError: Bool {
        guard message.ccxProfile != nil else { return false }
        let text = message.content.lowercased()
        return ["401", "unauthorized", "authenticat", "oauth", "/login", "token has expired", "token expired", "hết hạn"]
            .contains { text.contains($0) }
    }

    private var refreshableAccount: String? {
        guard let name = message.ccxProfile else { return nil }
        let needsRefresh = discovery.ccxProfiles.contains { $0.name == name && !$0.isHealthy }
        return isTokenError || needsRefresh ? name : nil
    }

    private var title: String {
        guard isTokenError, let name = message.ccxProfile else { return "Không trả lời được" }
        return "Token của tài khoản \"\(name)\" đã hết hạn"
    }

    private var detail: String {
        isTokenError
            ? "Làm mới token rồi thử lại, hoặc chọn tài khoản khác ở menu phía trên."
            : message.content
    }

    private func refresh(_ account: String) {
        isRefreshing = true
        refreshResult = nil
        Task {
            let result = await discovery.refreshCCXToken(profileName: account)
            isRefreshing = false
            refreshResult = (
                result.success,
                result.success
                    ? "Đã làm mới token. Bấm Thử lại để gửi lại câu hỏi."
                    : (result.message.isEmpty ? "Không làm mới được token. Mở Cài đặt để kiểm tra tài khoản." : result.message)
            )
        }
    }
}

// MARK: - Empty state

private struct ChatEmptyState: View {
    @ObservedObject var session: ChatSessionStore
    @ObservedObject var settings: AppSettings
    @State private var clipboardHasText = false

    private static let imagePrompts: [(title: String, prompt: String)] = [
        ("Mô tả ảnh", "Phân tích và mô tả chi tiết những gì có trong ảnh này bằng tiếng Việt."),
        ("Đọc chữ trong ảnh", "Trích xuất chính xác toàn bộ văn bản xuất hiện trong ảnh này."),
        ("Tìm lỗi trong ảnh", "Xem kỹ ảnh này, chỉ ra lỗi hoặc vấn đề UI/code (nếu có) và gợi ý cách khắc phục."),
        ("Dịch chữ trong ảnh", "Dịch toàn bộ nội dung chữ trong ảnh này sang tiếng Việt tự nhiên.")
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(Theme.Typo.heading)
                .accessibilityAddTraits(.isHeader)
                .padding(.bottom, Theme.Space.xs)
            Text(hint)
                .font(Theme.Typo.body)
                .lineSpacing(2)
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, Theme.Space.m)
            suggestions
                .buttonStyle(RowButtonStyle())
                .padding(.horizontal, -Theme.Space.s)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear(perform: checkClipboard)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            checkClipboard()
        }
    }

    /// Looks at the type only; reading the content here could trigger the macOS paste alert.
    private func checkClipboard() {
        clipboardHasText = ChatSessionStore.pasteboard.availableType(from: [.string]) != nil
    }

    private var title: String {
        if session.attachedImage != nil { return "Hỏi về ảnh vừa chụp" }
        if session.attachedText != nil { return "Hỏi về đoạn đã chọn" }
        return "Hỏi nhanh"
    }

    private var hint: String {
        if session.attachedImage != nil || session.attachedText != nil {
            return "Gõ câu hỏi bên dưới, hoặc chọn nhanh:"
        }
        return Self.generalHint(
            text: settings.enableTextSelectionPopup,
            drag: settings.enableRightDragScreenshot,
            modifier: settings.rightDragModifier
        )
    }

    /// Mentions only the triggers that are switched on, with the key they really need.
    static func generalHint(text: Bool, drag: Bool, modifier: RightDragModifier) -> String {
        let dragHint = modifier == .none
            ? "giữ chuột phải và kéo để chụp một vùng"
            : "giữ \(modifier.displayName) và kéo chuột phải để chụp một vùng"
        switch (text, drag) {
        case (true, true): return "Bôi đen text ở app bất kỳ, hoặc \(dragHint)."
        case (true, false): return "Bôi đen text ở app bất kỳ để hỏi về đoạn đó."
        case (false, true): return dragHint.prefix(1).uppercased() + dragHint.dropFirst() + "."
        case (false, false): return "Gõ câu hỏi bên dưới, hoặc dán ảnh vào ô nhập."
        }
    }

    @ViewBuilder
    private var suggestions: some View {
        VStack(spacing: 0) {
            if session.attachedImage != nil {
                ForEach(Self.imagePrompts, id: \.title) { item in
                    Button(item.title) { session.send(prompt: item.prompt) }
                }
            } else if session.attachedText != nil {
                ForEach([QuickActionPreset.translate, .explain, .summarize, .polish]) { preset in
                    Button(preset.label) { session.send(prompt: preset.autoPrompt ?? "") }
                }
            } else {
                if clipboardHasText {
                    Button("Tóm tắt clipboard") {
                        if !session.summarizeClipboard() { clipboardHasText = false }
                    }
                }
                Button("Soạn email tiếng Anh…") {
                    session.draftInput = "Viết email tiếng Anh với nội dung: "
                }
            }
        }
    }
}
