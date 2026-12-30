import AppKit
import SwiftUI

struct SettingsView: View {
    @ObservedObject var settings = AppSettings.shared
    @ObservedObject var discovery = AIDiscoveryService.shared
    @ObservedObject var permissions = PermissionService.shared

    @State private var selectedTab: SettingsTab = .ai
    @State private var refreshingProfile: String?
    @State private var feedbackBanner: String?

    enum SettingsTab: String, CaseIterable, Identifiable {
        case ai = "AI & ccx"
        case gestures = "Thao tác chuột"
        case permissions = "Quyền hệ thống"

        var id: String { rawValue }
        var icon: String {
            switch self {
            case .ai: return "sparkles"
            case .gestures: return "cursorarrow.click.2"
            case .permissions: return "lock.shield"
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Top segmented tab bar
            HStack(spacing: 6) {
                ForEach(SettingsTab.allCases) { tab in
                    Button {
                        selectedTab = tab
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: tab.icon)
                                .font(.system(size: 12, weight: .semibold))
                            Text(tab.rawValue)
                                .font(.system(size: 12.5, weight: .medium))
                        }
                        .foregroundStyle(selectedTab == tab ? .white : .secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(
                            selectedTab == tab
                                ? Color.accentColor
                                : Color.primary.opacity(0.06)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                if !permissions.allGranted {
                    Button {
                        selectedTab = .permissions
                    } label: {
                        Label("Cần cấp quyền", systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(Color.orange.opacity(0.14))
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch selectedTab {
                    case .ai:
                        aiSubscriptionsTab
                    case .gestures:
                        gesturesTab
                    case .permissions:
                        permissionsTab
                    }
                }
                .padding(18)
            }
        }
        .frame(width: 560, height: 500)
        .onAppear {
            permissions.refresh()
            if !permissions.accessibilityGranted {
                selectedTab = .permissions
            }
        }
    }

    // MARK: - Tab 1: AI & ccx Subscriptions

    private var aiSubscriptionsTab: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Local AI Subscriptions")
                        .font(.headline)
                    Text("Tự động nhận diện `ccx` (Claude), `codex` (ChatGPT) và `gemini` CLI trên máy.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    Task { await discovery.refreshAll(forceCCXRefresh: true) }
                } label: {
                    HStack(spacing: 5) {
                        if discovery.isRefreshing {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                        Text("Làm mới")
                    }
                }
                .disabled(discovery.isRefreshing)
            }

            if let feedbackBanner {
                Text(feedbackBanner)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.accentColor.opacity(0.1))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }

            // Provider Overview Cards
            VStack(spacing: 8) {
                ForEach(discovery.providerStatuses) { status in
                    HStack(spacing: 10) {
                        Circle()
                            .fill(status.isAuthenticated ? Color.green : (status.isInstalled ? Color.orange : Color.red))
                            .frame(width: 9, height: 9)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(status.provider.displayName)
                                .font(.system(size: 13, weight: .semibold))
                            Text(status.detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        if let path = status.binaryPath {
                            Text((path as NSString).lastPathComponent)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(Color.primary.opacity(0.06))
                                .clipShape(Capsule())
                        }
                    }
                    .padding(10)
                    .background(Color.primary.opacity(0.04))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }

            // ccx Profiles Section
            if !discovery.ccxProfiles.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Tài khoản Claude (`ccx`)")
                        .font(.subheadline.weight(.semibold))

                    ForEach(discovery.ccxProfiles) { profile in
                        let isSelected = settings.selectedCCXProfile == profile.name
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                Button {
                                    settings.selectedCCXProfile = profile.name
                                } label: {
                                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                                        .font(.system(size: 15))
                                }
                                .buttonStyle(.plain)

                                VStack(alignment: .leading, spacing: 1) {
                                    HStack(spacing: 6) {
                                        Text(profile.name)
                                            .font(.system(size: 13, weight: .semibold))
                                        if let plan = profile.plan {
                                            Text(plan.uppercased())
                                                .font(.system(size: 9.5, weight: .bold))
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 1.5)
                                                .background(Color.accentColor.opacity(0.16))
                                                .foregroundStyle(Color.accentColor)
                                                .clipShape(Capsule())
                                        }
                                        Text(profile.isHealthy ? "Sẵn sàng" : profile.state.capitalized)
                                            .font(.system(size: 10, weight: .medium))
                                            .foregroundStyle(profile.isHealthy ? .green : .orange)
                                    }
                                    if let email = profile.email {
                                        Text(email)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }

                                Spacer()

                                if !profile.isHealthy {
                                    Button {
                                        refreshingProfile = profile.name
                                        Task {
                                            let res = await discovery.refreshCCXToken(profileName: profile.name)
                                            feedbackBanner = res.message
                                            refreshingProfile = nil
                                        }
                                    } label: {
                                        if refreshingProfile == profile.name {
                                            ProgressView().controlSize(.mini)
                                        } else {
                                            Text("Refresh token")
                                                .font(.caption)
                                        }
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }

                            if let five = profile.fiveHour?.pct, let seven = profile.sevenDay?.pct {
                                HStack(spacing: 14) {
                                    quotaBar(label: "5 giờ", pct: five)
                                    quotaBar(label: "7 ngày", pct: seven)
                                }
                                .padding(.leading, 24)
                            }
                        }
                        .padding(10)
                        .background(isSelected ? Color.accentColor.opacity(0.08) : Color.primary.opacity(0.04))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(isSelected ? Color.accentColor.opacity(0.4) : Color.clear, lineWidth: 1)
                        )
                    }
                }
            }

            // Default Model Picker
            VStack(alignment: .leading, spacing: 6) {
                Text("Model mặc định")
                    .font(.subheadline.weight(.semibold))
                Picker("Model mặc định", selection: $settings.selectedModelID) {
                    ForEach(discovery.availableModels) { model in
                        Text("\(model.provider.shortName) — \(model.displayName)")
                            .tag(model.id)
                    }
                }
                .labelsHidden()
            }

            // System Prompt
            VStack(alignment: .leading, spacing: 6) {
                Text("System Prompt")
                    .font(.subheadline.weight(.semibold))
                TextEditor(text: $settings.systemPrompt)
                    .font(.system(size: 12))
                    .frame(height: 68)
                    .padding(6)
                    .background(Color.primary.opacity(0.04))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                    )
            }
        }
    }

    private func quotaBar(label: String, pct: Int) -> some View {
        let clamped = min(max(Double(pct), 0), 100) / 100.0
        let barColor: Color = pct >= 85 ? .red : (pct >= 65 ? .orange : .green)
        return VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(label)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(pct)%")
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(barColor)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.1))
                    Capsule().fill(barColor).frame(width: geo.size.width * clamped)
                }
            }
            .frame(height: 5)
        }
    }

    // MARK: - Tab 2: Gestures & Shortcuts

    private var gesturesTab: some View {
        VStack(alignment: .leading, spacing: 16) {
            GroupBox("Bôi đen văn bản (Highlight → Mini Chat)") {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle("Hiện thanh nổi khi bôi đen đoạn text", isOn: $settings.enableTextSelectionPopup)
                    Toggle("Dùng fallback ⌘C không làm mất Clipboard cho Electron/Web app", isOn: $settings.enableClipboardFallback)
                        .disabled(!settings.enableTextSelectionPopup)
                    Toggle("Ghim khung chat nổi khi click ra ngoài", isOn: $settings.keepChatPinnedByDefault)
                }
                .padding(6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            GroupBox("Chuột phải kéo chụp vùng màn hình") {
                VStack(alignment: .leading, spacing: 12) {
                    Toggle("Bật nhấn chuột phải + kéo để chọn vùng chụp gửi AI", isOn: $settings.enableRightDragScreenshot)

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Phím bổ trợ (nếu muốn tránh đụng app khác)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Picker("Phím bổ trợ", selection: $settings.rightDragModifier) {
                            ForEach(RightDragModifier.allCases) { mod in
                                Text(mod.displayName).tag(mod)
                            }
                        }
                        .labelsHidden()
                        .disabled(!settings.enableRightDragScreenshot)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Ngưỡng khoảng cách kéo (phân biệt click chuột phải & kéo)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("\(Int(settings.rightDragThreshold)) px")
                                .font(.system(size: 11.5, design: .monospaced))
                        }
                        Slider(value: $settings.rightDragThreshold, in: 6...36, step: 2)
                            .disabled(!settings.enableRightDragScreenshot)
                    }
                }
                .padding(6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            GroupBox("Danh sách app bỏ qua (Bundle ID, cách nhau dấu phẩy)") {
                VStack(alignment: .leading, spacing: 6) {
                    TextField("org.blenderfoundation.blender, com.figma.Desktop", text: $settings.ignoredBundleIDsText)
                        .textFieldStyle(.roundedBorder)
                    Text("Ví dụ các app thiết kế/3D dùng chuột phải để xoay camera.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(6)
            }

            GroupBox("Phím tắt toàn hệ thống") {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Mở / ẩn nhanh khung Chat AI")
                        Spacer()
                        Text("⌥ Space")
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(Color.primary.opacity(0.08))
                            .clipShape(RoundedRectangle(cornerRadius: 5))
                    }
                    HStack {
                        Text("Chọn vùng màn hình chụp gửi AI")
                        Spacer()
                        Text("⌥ ⇧ S")
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(Color.primary.opacity(0.08))
                            .clipShape(RoundedRectangle(cornerRadius: 5))
                    }
                }
                .padding(6)
            }
        }
    }

    // MARK: - Tab 3: Permissions

    private var permissionsTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Quyền cần thiết trên macOS")
                .font(.headline)
            Text("Để bắt sự kiện bôi đen văn bản, chuột phải kéo trên mọi ứng dụng và chụp vùng màn hình, CursorAI cần 2 quyền sau:")
                .font(.caption)
                .foregroundStyle(.secondary)

            permissionCard(
                title: "Accessibility (Trợ năng)",
                description: "Bắt sự kiện bôi đen text, đọc đoạn text đang chọn và nhận diện thao tác chuột phải kéo.",
                granted: permissions.accessibilityGranted,
                buttonTitle: "Cấp quyền Accessibility"
            ) {
                permissions.requestAccessibilityPrompt()
            }

            permissionCard(
                title: "Screen Recording (Ghi màn hình)",
                description: "Chụp chính xác vùng màn hình bạn kéo chọn để gửi trực tiếp cho AI phân tích.",
                granted: permissions.screenRecordingGranted,
                buttonTitle: "Cấp quyền Screen Recording"
            ) {
                permissions.requestScreenRecordingPrompt()
            }

            HStack {
                Button("Kiểm tra lại trạng thái quyền") {
                    permissions.refresh()
                    if permissions.accessibilityGranted {
                        _ = GlobalEventMonitor.shared.start()
                    }
                }
                Spacer()
                if GlobalEventMonitor.shared.isRunning {
                    Label("Bộ bắt chuột toàn hệ thống đang chạy", systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                } else {
                    Label("Đang chờ cấp quyền Accessibility", systemImage: "clock")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            .padding(.top, 4)
        }
    }

    private func permissionCard(
        title: String,
        description: String,
        granted: Bool,
        buttonTitle: String,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: granted ? "checkmark.shield.fill" : "exclamationmark.shield.fill")
                .font(.system(size: 24))
                .foregroundStyle(granted ? .green : .orange)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.system(size: 13.5, weight: .semibold))
                    Text(granted ? "Đã cấp" : "Chưa cấp")
                        .font(.system(size: 10.5, weight: .semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background((granted ? Color.green : Color.orange).opacity(0.15))
                        .foregroundStyle(granted ? .green : .orange)
                        .clipShape(Capsule())
                }
                Text(description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if !granted {
                Button(buttonTitle, action: action)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
        }
        .padding(12)
        .background(Color.primary.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
