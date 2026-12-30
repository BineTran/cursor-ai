import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum SettingsTab: Int, CaseIterable {
    case ai, triggers, permissions

    var title: String {
        switch self {
        case .ai: return "AI"
        case .triggers: return "Thao tác"
        case .permissions: return "Quyền"
        }
    }

    var symbol: String {
        switch self {
        case .ai: return "text.bubble"
        case .triggers: return "cursorarrow.motionlines"
        case .permissions: return "hand.raised"
        }
    }

    static let size = NSSize(width: 520, height: 580)

    @MainActor @ViewBuilder
    var content: some View {
        switch self {
        case .ai: AISettingsView(settings: .shared, discovery: .shared)
        case .triggers: TriggerSettingsView(settings: .shared)
        case .permissions: PermissionSettingsView(permissions: .shared)
        }
    }

    /// Toolbar tabs, like the Settings window of Mail or Safari.
    @MainActor
    static func makeController() -> NSTabViewController {
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar
        tabs.canPropagateSelectedChildViewControllerTitle = false
        for tab in allCases {
            let hosting = NSHostingController(rootView: AnyView(tab.content.formStyle(.grouped)))
            hosting.sizingOptions = []
            hosting.preferredContentSize = size
            let item = NSTabViewItem(viewController: hosting)
            item.label = tab.title
            item.image = NSImage(systemSymbolName: tab.symbol, accessibilityDescription: nil)
            tabs.addTabViewItem(item)
        }
        return tabs
    }
}

/// Title with an optional explanation below it.
private struct RowLabel: View {
    let title: String
    var note: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            if let note {
                Text(note)
                    .font(Theme.Typo.small)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - AI

struct AISettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var discovery: AIDiscoveryService

    var body: some View {
        Form {
            Section {
                ForEach(AIProviderKind.allCases) { provider in
                    LabeledContent(provider.shortName) { serviceStatus(provider) }
                }
            } header: {
                HStack {
                    Text("Dịch vụ")
                    Spacer()
                    Button(discovery.isRefreshing ? "Đang kiểm tra…" : "Kiểm tra lại") {
                        Task { await discovery.refreshAll(forceCCXRefresh: true) }
                    }
                    .buttonStyle(QuietTextButtonStyle())
                    .padding(.trailing, -Theme.Space.s)
                    .disabled(discovery.isRefreshing)
                }
            }

            if !discovery.ccxProfiles.isEmpty {
                Section("Tài khoản Claude") {
                    ForEach(discovery.ccxProfiles) { profile in
                        AccountRow(
                            profile: profile,
                            isSelected: discovery.activeCCXProfile()?.name == profile.name,
                            discovery: discovery
                        ) {
                            settings.selectedCCXProfile = profile.name
                        }
                    }
                }
            }

            Section("Trả lời") {
                Picker("Model mặc định", selection: $settings.selectedModelID) {
                    ForEach(discovery.availableModels) { model in
                        Text(model.displayName).tag(model.id)
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Chỉ dẫn cho AI")
                    TextEditor(text: $settings.systemPrompt)
                        .font(Theme.Typo.body)
                        .scrollContentBackground(.hidden)
                        .padding(Theme.Space.xs)
                        .frame(height: 84)
                        .background(
                            Color(nsColor: .textBackgroundColor),
                            in: RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                                .strokeBorder(Theme.separator, lineWidth: 1)
                        )
                        .accessibilityLabel("Chỉ dẫn cho AI")
                }
            }
        }
    }

    @ViewBuilder
    private func serviceStatus(_ provider: AIProviderKind) -> some View {
        if let status = discovery.status(for: provider) {
            let detail = status.detail.replacingOccurrences(of: "`", with: "")
            if status.isInstalled, status.isAuthenticated {
                Text(detail).foregroundStyle(Theme.secondaryText)
            } else {
                WarningLabel(text: detail)
            }
        } else {
            Text("Đang kiểm tra…").foregroundStyle(Theme.secondaryText)
        }
    }
}

private struct AccountRow: View {
    let profile: CCXProfile
    let isSelected: Bool
    @ObservedObject var discovery: AIDiscoveryService
    let onSelect: () -> Void

    @State private var isRefreshing = false
    @State private var refreshError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: Theme.Space.m) {
                Button(action: onSelect) {
                    HStack(spacing: Theme.Space.s) {
                        Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                            .foregroundStyle(isSelected ? Color.accentColor : Theme.secondaryText)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(profile.name)
                                if let plan = profile.plan, !plan.isEmpty {
                                    Text(plan.capitalized)
                                        .font(Theme.Typo.small)
                                        .foregroundStyle(Theme.secondaryText)
                                }
                            }
                            if let email = profile.email, !email.isEmpty {
                                Text(email)
                                    .font(Theme.Typo.small)
                                    .foregroundStyle(Theme.secondaryText)
                                    .truncationMode(.middle)
                            }
                        }
                        .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])

                if profile.isHealthy {
                    VStack(spacing: Theme.Space.xs) {
                        quota("5 giờ", profile.fiveHour?.pct)
                        quota("7 ngày", profile.sevenDay?.pct)
                    }
                } else {
                    WarningLabel(text: profile.statusText).font(Theme.Typo.label)
                    Button(isRefreshing ? "Đang làm mới…" : "Làm mới token", action: refresh)
                        .disabled(isRefreshing)
                }
            }
            if let refreshError {
                Text(refreshError)
                    .font(Theme.Typo.small)
                    .foregroundStyle(Theme.warning)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func quota(_ label: String, _ pct: Int?) -> some View {
        if let pct {
            HStack(spacing: 6) {
                Text(label).frame(width: 42, alignment: .leading)
                ProgressView(value: Double(min(max(pct, 0), 100)), total: 100)
                    .progressViewStyle(QuotaBarStyle(
                        color: pct >= 85 ? Color(nsColor: .systemRed) : pct >= 65 ? Color(nsColor: .systemOrange) : .secondary
                    ))
                    .frame(width: 84)
                Text("\(pct)%").frame(width: 36, alignment: .trailing)
            }
            .font(Theme.Typo.small)
            .monospacedDigit()
            .foregroundStyle(Theme.secondaryText)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Đã dùng \(pct)% quota \(label)")
        }
    }

    private func refresh() {
        isRefreshing = true
        refreshError = nil
        Task {
            let result = await discovery.refreshCCXToken(profileName: profile.name)
            isRefreshing = false
            if !result.success {
                refreshError = result.message.isEmpty ? "Không làm mới được token." : result.message
            }
        }
    }
}

/// The system bar ignores the tint in inactive windows, which would hide the warning colors.
private struct QuotaBarStyle: ProgressViewStyle {
    let color: Color

    func makeBody(configuration: Configuration) -> some View {
        GeometryReader { geometry in
            Capsule().fill(Theme.separator)
            Capsule().fill(color).frame(width: geometry.size.width * (configuration.fractionCompleted ?? 0))
        }
        .frame(height: 4)
    }
}

// MARK: - Triggers

struct TriggerSettingsView: View {
    @ObservedObject var settings: AppSettings
    @State private var selectedApp: String?

    var body: some View {
        Form {
            Section("Bôi đen text") {
                Toggle("Hiện thanh nổi khi bôi đen text", isOn: $settings.enableTextSelectionPopup)
                Toggle(isOn: $settings.enableClipboardFallback) {
                    RowLabel(
                        title: "Hỗ trợ app Electron và web",
                        note: "Dùng ⌘C khi app không cho đọc trực tiếp, sau đó trả lại clipboard cũ."
                    )
                }
                .disabled(!settings.enableTextSelectionPopup)
            }

            Section("Kéo chuột phải để chụp") {
                Toggle("Bật kéo chuột phải để chụp một vùng", isOn: $settings.enableRightDragScreenshot)
                Group {
                    Picker("Phím bổ trợ", selection: $settings.rightDragModifier) {
                        ForEach(RightDragModifier.allCases) { Text($0.displayName).tag($0) }
                    }
                    LabeledContent {
                        HStack {
                            // No `step:` here: it would draw a tick mark for every value
                            Slider(value: threshold, in: 6...36)
                                .frame(width: 130)
                                .accessibilityLabel("Khoảng kéo tối thiểu")
                            Text("\(Int(settings.rightDragThreshold)) px")
                                .monospacedDigit()
                                .frame(width: 40, alignment: .trailing)
                        }
                    } label: {
                        RowLabel(
                            title: "Khoảng kéo tối thiểu",
                            note: "Kéo ngắn hơn mức này thì vẫn là click chuột phải."
                        )
                    }
                }
                .disabled(!settings.enableRightDragScreenshot)
            }

            Section("Không chạy trong các app này") {
                ForEach(ignoredApps, id: \.self) { bundleID in
                    IgnoredAppRow(bundleID: bundleID, isSelected: selectedApp == bundleID) {
                        selectedApp = selectedApp == bundleID ? nil : bundleID
                    }
                }
                HStack(spacing: Theme.Space.xs) {
                    IconButton(symbol: "plus", label: "Thêm app", side: 22, action: addApps)
                    IconButton(symbol: "minus", label: "Xoá app đang chọn", side: 22, action: removeSelected)
                        .disabled(selectedApp == nil)
                }
            }

            Section("Khung chat") {
                Toggle("Giữ khung chat mở khi bấm ra ngoài", isOn: $settings.keepChatPinnedByDefault)
                LabeledContent("Mở hoặc ẩn khung chat", value: "⌥ Space")
                LabeledContent("Chụp một vùng màn hình", value: "⌥ ⇧ S")
            }
        }
    }

    private var threshold: Binding<Double> {
        Binding(
            get: { settings.rightDragThreshold },
            set: { settings.rightDragThreshold = ($0 / 2).rounded() * 2 }
        )
    }

    private var ignoredApps: [String] { settings.ignoredBundleIDList }

    private func addApps() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.prompt = "Thêm"
        panel.message = "Chọn app mà CursorAI không nên chạy"
        guard panel.runModal() == .OK else { return }
        settings.addIgnoredApps(panel.urls.compactMap { Bundle(url: $0)?.bundleIdentifier })
    }

    private func removeSelected() {
        guard let selectedApp else { return }
        settings.removeIgnoredApp(selectedApp)
        self.selectedApp = nil
    }
}

private struct IgnoredAppRow: View {
    let bundleID: String
    let isSelected: Bool
    let onSelect: () -> Void

    var body: some View {
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        Button(action: onSelect) {
            HStack(spacing: Theme.Space.s) {
                if let url {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                        .resizable()
                        .frame(width: 20, height: 20)
                        .accessibilityHidden(true)
                    Text(FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: ""))
                } else {
                    Image(systemName: "app.dashed")
                        .frame(width: 20, height: 20)
                        .accessibilityHidden(true)
                    Text(bundleID)
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(isSelected ? Theme.onAccent : Color.primary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(bundleID)
        .listRowBackground(isSelected ? Color.accentColor : nil)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Permissions

struct PermissionSettingsView: View {
    @ObservedObject var permissions: PermissionService

    var body: some View {
        Form {
            Section {
                row(
                    "Trợ năng (Accessibility)",
                    note: "Để biết khi nào bạn bôi đen text hoặc kéo chuột phải.",
                    granted: permissions.accessibilityGranted,
                    request: permissions.requestAccessibilityPrompt
                )
                row(
                    "Ghi màn hình (Screen Recording)",
                    note: "Để chụp đúng vùng bạn kéo chọn.",
                    granted: permissions.screenRecordingGranted,
                    request: permissions.requestScreenRecordingPrompt
                )
            } header: {
                Text("Quyền trên macOS")
            } footer: {
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    Text("Đã cấp mà vẫn báo thiếu? Xoá CursorAI khỏi danh sách trong System Settings rồi thêm lại.")
                        .font(Theme.Typo.small)
                        .foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Kiểm tra lại", action: recheck)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .onAppear(perform: permissions.refresh)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            permissions.refresh()
        }
    }

    private func row(_ title: String, note: String, granted: Bool, request: @escaping () -> Void) -> some View {
        LabeledContent {
            if granted {
                Label("Đã cấp", systemImage: "checkmark").foregroundStyle(Theme.secondaryText)
            } else {
                Button("Cấp quyền…", action: request).buttonStyle(.borderedProminent)
            }
        } label: {
            RowLabel(title: title, note: note)
        }
    }

    private func recheck() {
        permissions.refresh()
        if permissions.accessibilityGranted {
            _ = GlobalEventMonitor.shared.start()
        }
    }
}
