import AppKit
import SwiftUI

struct MiniChatView: View {
    @ObservedObject var session: ChatSessionStore
    @ObservedObject var discovery: AIDiscoveryService
    @ObservedObject var settings: AppSettings

    let onClose: () -> Void
    let onOpenSettings: () -> Void
    let onStartScreenshot: () -> Void

    @State private var expandContextText = false
    @State private var showImagePreview = false
    @State private var copiedMessageID: UUID?
    @State private var refreshingTokenProfile: String?

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider().overlay(Color.white.opacity(0.09))

            if session.attachedText != nil || session.attachedImageData != nil {
                attachedContextStrip
                Divider().overlay(Color.white.opacity(0.07))
            }

            messagesArea

            Divider().overlay(Color.white.opacity(0.09))
            composerArea
        }
        .frame(minWidth: 360, minHeight: 340)
        .background(
            ZStack {
                VisualEffectBlur(material: .hudWindow, blendingMode: .behindWindow)
                Color(red: 0.07, green: 0.08, blue: 0.12).opacity(0.84)
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.24), Color.white.opacity(0.08)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1
                )
        )
    }

    // MARK: - Header Bar

    private var headerBar: some View {
        HStack(spacing: 8) {
            // App badge
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color(red: 0.42, green: 0.46, blue: 1.0), Color(red: 0.25, green: 0.65, blue: 0.98)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 24, height: 24)
                Image(systemName: "sparkles")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
            }

            modelPickerMenu

            Spacer(minLength: 4)

            // Capture screenshot shortcut button
            headerIconButton(icon: "camera.viewfinder", help: "Chụp vùng màn hình (⌥⇧S)") {
                onStartScreenshot()
            }

            // Pin button
            headerIconButton(
                icon: session.isPinned ? "pin.fill" : "pin",
                tint: session.isPinned ? Color(red: 0.56, green: 0.66, blue: 1.0) : Color.white.opacity(0.68),
                help: session.isPinned ? "Bỏ ghim cửa sổ" : "Ghim cửa sổ nổi"
            ) {
                session.isPinned.toggle()
            }

            // New chat
            headerIconButton(icon: "square.and.pencil", help: "Cuộc trò chuyện mới") {
                session.resetEmpty()
            }

            // Settings
            headerIconButton(icon: "gearshape", help: "Cài đặt & tài khoản AI") {
                onOpenSettings()
            }

            // Close
            headerIconButton(icon: "xmark", help: "Đóng (Esc)") {
                onClose()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private var modelPickerMenu: some View {
        let activeModel = discovery.activeModel()
        let activeProfile = discovery.activeCCXProfile()

        return Menu {
            // Section 1: Claude via ccx
            Section("Claude (ccx local subscription)") {
                ForEach(discovery.availableModels.filter { $0.provider == .claudeCCX }) { model in
                    Button {
                        settings.selectedModelID = model.id
                    } label: {
                        if settings.selectedModelID == model.id {
                            Label("\(model.displayName) — \(model.subtitle)", systemImage: "checkmark")
                        } else {
                            Text("\(model.displayName) — \(model.subtitle)")
                        }
                    }
                }
            }

            // ccx account switcher submenu
            if !discovery.ccxProfiles.isEmpty {
                Menu("Tài khoản ccx (\(activeProfile?.name ?? "default"))") {
                    ForEach(discovery.ccxProfiles) { profile in
                        Button {
                            settings.selectedCCXProfile = profile.name
                        } label: {
                            let statusMark = profile.isHealthy ? "●" : "○"
                            let planTag = (profile.plan ?? "").uppercased()
                            let label = "\(statusMark) \(profile.name) · \(planTag) · \(profile.shortQuotaBadge)"
                            if settings.selectedCCXProfile == profile.name {
                                Label(label, systemImage: "checkmark")
                            } else {
                                Text(label)
                            }
                        }
                    }
                }
            }

            Divider()

            // Section 2: OpenAI Codex
            let codexModels = discovery.availableModels.filter { $0.provider == .codex }
            if !codexModels.isEmpty {
                let codexReady = discovery.status(for: .codex)?.isAuthenticated == true
                Section(codexReady ? "Codex (ChatGPT Subscription)" : "Codex (Chưa đăng nhập)") {
                    ForEach(codexModels) { model in
                        Button {
                            settings.selectedModelID = model.id
                        } label: {
                            if settings.selectedModelID == model.id {
                                Label(model.displayName, systemImage: "checkmark")
                            } else {
                                Text(model.displayName)
                            }
                        }
                    }
                }
            }

            Divider()

            // Section 3: Gemini CLI
            let geminiModels = discovery.availableModels.filter { $0.provider == .gemini }
            if !geminiModels.isEmpty {
                let geminiReady = discovery.status(for: .gemini)?.isAuthenticated == true
                Section(geminiReady ? "Gemini CLI" : "Gemini CLI (Cần cấu hình auth)") {
                    ForEach(geminiModels) { model in
                        Button {
                            settings.selectedModelID = model.id
                        } label: {
                            if settings.selectedModelID == model.id {
                                Label(model.displayName, systemImage: "checkmark")
                            } else {
                                Text(model.displayName)
                            }
                        }
                    }
                }
            }

            Divider()

            Button {
                Task { await discovery.refreshAll(forceCCXRefresh: true) }
            } label: {
                Label("Làm mới danh sách & quota AI…", systemImage: "arrow.clockwise")
            }
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(statusDotColor(for: activeModel.provider))
                    .frame(width: 7, height: 7)

                Text(activeModel.displayName)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)

                if activeModel.provider == .claudeCCX, let p = activeProfile {
                    Text("\(p.name) · \(p.shortQuotaBadge)")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.62))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.white.opacity(0.09))
                        .clipShape(Capsule())
                }

                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white.opacity(0.55))
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Color.white.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.1), lineWidth: 1)
            )
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    private func statusDotColor(for provider: AIProviderKind) -> Color {
        guard let st = discovery.status(for: provider) else { return .gray }
        if st.isAuthenticated { return Color(red: 0.25, green: 0.86, blue: 0.55) }
        if st.isInstalled { return .orange }
        return .red
    }

    private func headerIconButton(
        icon: String,
        tint: Color = Color.white.opacity(0.68),
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 26, height: 26)
                .background(Color.white.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(help)
    }

    // MARK: - Attached Context Strip

    private var attachedContextStrip: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let text = session.attachedText {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Image(systemName: "text.quote")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(Color(red: 0.55, green: 0.68, blue: 1.0))
                        Text("Đoạn text đã chọn (\(text.count) ký tự)")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.72))
                        Spacer()
                        Button(expandContextText ? "Thu gọn" : "Xem thêm") {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                expandContextText.toggle()
                            }
                        }
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Color(red: 0.55, green: 0.68, blue: 1.0))
                        .buttonStyle(.plain)

                        Button {
                            session.clearAttachedText()
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(.white.opacity(0.45))
                        }
                        .buttonStyle(.plain)
                    }

                    Text(text)
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.84))
                        .lineLimit(expandContextText ? 10 : 2)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(9)
                .background(Color.white.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color(red: 0.45, green: 0.55, blue: 1.0).opacity(0.28), lineWidth: 1)
                )
            }

            if let data = session.attachedImageData, let nsImage = NSImage(data: data) {
                HStack(spacing: 10) {
                    Image(nsImage: nsImage)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 58, height: 42)
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.2), lineWidth: 1)
                        )
                        .onTapGesture { showImagePreview.toggle() }
                        .popover(isPresented: $showImagePreview) {
                            Image(nsImage: nsImage)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(maxWidth: 520, maxHeight: 420)
                                .padding(10)
                        }

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Image(systemName: "photo.fill")
                                .font(.system(size: 10.5))
                                .foregroundStyle(Color(red: 0.45, green: 0.85, blue: 0.72))
                            Text("Ảnh chụp màn hình đã đính kèm")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.88))
                        }
                        if let size = session.attachedImageSize {
                            Text("\(Int(size.width)) × \(Int(size.height)) px · Bấm ảnh để phóng to")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.white.opacity(0.55))
                        }
                    }

                    Spacer()

                    Button {
                        session.clearAttachedImage()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(.white.opacity(0.45))
                    }
                    .buttonStyle(.plain)
                }
                .padding(8)
                .background(Color.white.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color(red: 0.35, green: 0.82, blue: 0.68).opacity(0.32), lineWidth: 1)
                )
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    // MARK: - Messages Area

    private var messagesArea: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if session.messages.isEmpty {
                        emptyStateView
                    } else {
                        ForEach(session.messages) { msg in
                            messageRow(msg)
                                .id(msg.id)
                        }
                    }
                    Color.clear.frame(height: 1).id("bottom-anchor")
                }
                .padding(12)
            }
            .onChange(of: session.messages.last?.content) { _, _ in
                withAnimation(.easeOut(duration: 0.12)) {
                    proxy.scrollTo("bottom-anchor", anchor: .bottom)
                }
            }
            .onChange(of: session.messages.count) { _, _ in
                withAnimation(.easeOut(duration: 0.15)) {
                    proxy.scrollTo("bottom-anchor", anchor: .bottom)
                }
            }
        }
    }

    private var emptyStateView: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(emptyHeadline)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                Text(emptySubheadline)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.55))
            }
            .padding(.top, 8)

            // Quick prompt chips
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), spacing: 8)], alignment: .leading, spacing: 8) {
                ForEach(quickPromptChips, id: \.title) { chip in
                    Button {
                        session.send(prompt: chip.prompt)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: chip.icon)
                                .font(.system(size: 11))
                                .foregroundStyle(Color(red: 0.56, green: 0.68, blue: 1.0))
                            Text(chip.title)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.white.opacity(0.88))
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(Color.white.opacity(0.06))
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.1), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var emptyHeadline: String {
        if session.attachedImageData != nil {
            return "Bạn muốn AI làm gì với ảnh này?"
        } else if session.attachedText != nil {
            return "Bạn muốn hỏi gì về đoạn text này?"
        } else {
            return "Hỏi nhanh AI ngay tại con trỏ"
        }
    }

    private var emptySubheadline: String {
        if session.attachedImageData != nil {
            return "Chọn gợi ý nhanh bên dưới hoặc nhập câu hỏi của bạn."
        } else if session.attachedText != nil {
            return "Đang dùng local subscription — đổi model hoặc tài khoản ccx ở góc trên."
        } else {
            return "Bôi đen text bất kỳ đâu hoặc nhấn chuột phải kéo để chụp vùng màn hình."
        }
    }

    private var quickPromptChips: [(title: String, icon: String, prompt: String)] {
        if session.attachedImageData != nil {
            return [
                ("Mô tả & phân tích ảnh", "eye", "Phân tích và mô tả chi tiết những gì có trong ảnh này bằng tiếng Việt."),
                ("Đọc toàn bộ chữ (OCR)", "doc.text.viewfinder", "Trích xuất chính xác toàn bộ văn bản xuất hiện trong ảnh này."),
                ("Giải thích lỗi / UI", "ladybug", "Xem kỹ ảnh này, chỉ ra lỗi hoặc vấn đề UI/code (nếu có) và gợi ý cách khắc phục."),
                ("Dịch nội dung ảnh", "character.book.closed", "Dịch toàn bộ nội dung chữ trong ảnh này sang tiếng Việt tự nhiên.")
            ]
        } else if session.attachedText != nil {
            return [
                ("Giải thích dễ hiểu", "lightbulb", "Giải thích ngắn gọn, dễ hiểu đoạn nội dung trên bằng tiếng Việt."),
                ("Dịch sang Tiếng Việt", "character.book.closed", "Dịch đoạn nội dung trên sang tiếng Việt tự nhiên."),
                ("Tóm tắt ý chính", "text.alignleft", "Tóm tắt ngắn gọn các ý chính của đoạn trên bằng bullet points."),
                ("Sửa lỗi & viết lại", "wand.and.rays", "Cải thiện cách diễn đạt đoạn trên cho rõ ràng, mạch lạc hơn.")
            ]
        } else {
            return [
                ("Tóm tắt clipboard", "doc.on.clipboard", "Hãy trả lời ngắn gọn: bạn sẵn sàng hỗ trợ tôi rồi chứ?"),
                ("Viết email lịch sự", "envelope", "Giúp tôi viết một email ngắn gọn, lịch sự bằng tiếng Anh để cập nhật tiến độ dự án.")
            ]
        }
    }

    // MARK: - Message Bubble

    @ViewBuilder
    private func messageRow(_ msg: ChatMessage) -> some View {
        if msg.role == .user {
            HStack {
                Spacer(minLength: 44)
                VStack(alignment: .trailing, spacing: 6) {
                    if let imgData = msg.attachedImageData, let nsImage = NSImage(data: imgData) {
                        Image(nsImage: nsImage)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(maxWidth: 180, maxHeight: 110)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    Text(msg.content)
                        .font(.system(size: 13))
                        .foregroundStyle(.white)
                        .textSelection(.enabled)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(
                            LinearGradient(
                                colors: [Color(red: 0.36, green: 0.42, blue: 0.96), Color(red: 0.28, green: 0.33, blue: 0.85)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: msg.isError ? "exclamationmark.triangle.fill" : "sparkles")
                        .font(.system(size: 10.5))
                        .foregroundStyle(msg.isError ? Color.orange : Color(red: 0.56, green: 0.68, blue: 1.0))

                    Text(msg.modelLabel ?? "AI")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.65))

                    if msg.isStreaming {
                        ProgressView()
                            .controlSize(.mini)
                            .scaleEffect(0.75)
                    }

                    Spacer()

                    if !msg.isStreaming && !msg.content.isEmpty {
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(msg.content, forType: .string)
                            copiedMessageID = msg.id
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                                if copiedMessageID == msg.id { copiedMessageID = nil }
                            }
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: copiedMessageID == msg.id ? "checkmark" : "doc.on.doc")
                                    .font(.system(size: 10))
                                Text(copiedMessageID == msg.id ? "Đã copy" : "Copy")
                                    .font(.system(size: 10.5))
                            }
                            .foregroundStyle(copiedMessageID == msg.id ? Color.green : Color.white.opacity(0.55))
                        }
                        .buttonStyle(.plain)
                    }
                }

                if msg.isError {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(msg.content)
                            .font(.system(size: 12.5))
                            .foregroundStyle(Color(red: 1.0, green: 0.78, blue: 0.62))
                            .textSelection(.enabled)

                        if discovery.activeModel().provider == .claudeCCX,
                           let prof = discovery.activeCCXProfile() {
                            HStack(spacing: 8) {
                                Button {
                                    refreshingTokenProfile = prof.name
                                    Task {
                                        _ = await discovery.refreshCCXToken(profileName: prof.name)
                                        refreshingTokenProfile = nil
                                    }
                                } label: {
                                    HStack(spacing: 4) {
                                        if refreshingTokenProfile == prof.name {
                                            ProgressView().controlSize(.mini)
                                        }
                                        Text("Làm mới token `\(prof.name)`")
                                            .font(.system(size: 11, weight: .semibold))
                                    }
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(Color.orange.opacity(0.22))
                                    .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)

                                Button("Mở Cài đặt AI") {
                                    onOpenSettings()
                                }
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.white.opacity(0.8))
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.orange.opacity(0.32), lineWidth: 1)
                    )
                } else if msg.content.isEmpty && msg.isStreaming {
                    HStack(spacing: 6) {
                        Text("Đang suy nghĩ…")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.white.opacity(0.5))
                    }
                    .padding(.vertical, 4)
                } else {
                    MarkdownBlockView(text: msg.content)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.white.opacity(0.05))
                        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.07), lineWidth: 1)
                        )
                }
            }
        }
    }

    // MARK: - Composer Footer

    private var composerArea: some View {
        VStack(spacing: 6) {
            HStack(alignment: .bottom, spacing: 8) {
                ChatPromptEditor(
                    text: $session.draftInput,
                    placeholder: "Nhập câu hỏi… (Enter để gửi, ⇧Enter xuống dòng, ⌘V dán ảnh)",
                    onSubmit: {
                        if !session.isStreaming {
                            session.sendCurrentDraft()
                        }
                    },
                    onPasteImage: {
                        _ = session.attachImageFromPasteboard()
                    },
                    onEscape: onClose
                )
                .frame(minHeight: 34, maxHeight: 92)

                if session.isStreaming {
                    Button {
                        session.stopStreaming()
                    } label: {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 32, height: 32)
                            .background(Color.red.opacity(0.82))
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help("Dừng phản hồi")
                } else {
                    Button {
                        session.sendCurrentDraft()
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 32, height: 32)
                            .background(
                                session.draftInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                    ? Color.white.opacity(0.12)
                                    : Color(red: 0.38, green: 0.44, blue: 1.0)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(session.draftInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .help("Gửi (Enter)")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color.black.opacity(0.28))
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
            )
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }
}

// MARK: - NSTextView Wrapper (Enter sends, Shift+Enter newline, Cmd+V pastes image)

struct ChatPromptEditor: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let onSubmit: () -> Void
    let onPasteImage: () -> Void
    let onEscape: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.drawsBackground = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder

        let textView = CustomPromptTextView()
        textView.delegate = context.coordinator
        textView.onSubmit = onSubmit
        textView.onPasteImage = onPasteImage
        textView.onEscape = onEscape
        textView.placeholderText = placeholder
        textView.font = NSFont.systemFont(ofSize: 13)
        textView.textColor = NSColor.white.withAlphaComponent(0.94)
        textView.insertionPointColor = NSColor(calibratedRed: 0.56, green: 0.68, blue: 1.0, alpha: 1.0)
        textView.drawsBackground = false
        textView.isRichText = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.textContainerInset = NSSize(width: 2, height: 6)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true

        scrollView.documentView = textView

        DispatchQueue.main.async {
            textView.window?.makeFirstResponder(textView)
        }
        return scrollView
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        guard let textView = nsView.documentView as? CustomPromptTextView else { return }
        if textView.string != text {
            textView.string = text
            textView.needsDisplay = true
        }
        textView.onSubmit = onSubmit
        textView.onPasteImage = onPasteImage
        textView.onEscape = onEscape
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        let parent: ChatPromptEditor
        init(parent: ChatPromptEditor) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let tv = notification.object as? NSTextView else { return }
            parent.text = tv.string
            tv.needsDisplay = true
        }
    }
}

private final class CustomPromptTextView: NSTextView {
    var onSubmit: (() -> Void)?
    var onPasteImage: (() -> Void)?
    var onEscape: (() -> Void)?
    var placeholderText: String = ""

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if string.isEmpty && !placeholderText.isEmpty {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font ?? NSFont.systemFont(ofSize: 13),
                .foregroundColor: NSColor.white.withAlphaComponent(0.36)
            ]
            (placeholderText as NSString).draw(at: NSPoint(x: 7, y: 6), withAttributes: attrs)
        }
    }

    override func keyDown(with event: NSEvent) {
        // Return / Enter without Shift -> Submit
        if event.keyCode == 36 || event.keyCode == 76 {
            if !event.modifierFlags.contains(.shift) {
                onSubmit?()
                return
            }
        }
        // Escape -> close
        if event.keyCode == 53 {
            onEscape?()
            return
        }
        super.keyDown(with: event)
    }

    override func paste(_ sender: Any?) {
        let pb = NSPasteboard.general
        if pb.canReadObject(forClasses: [NSImage.self], options: nil),
           pb.string(forType: .string) == nil {
            onPasteImage?()
            return
        }
        super.paste(sender)
    }
}
