import SwiftUI

struct ChatHeader: View {
    @ObservedObject var session: ChatSessionStore
    @ObservedObject var discovery: AIDiscoveryService
    @ObservedObject var settings: AppSettings

    let onClose: () -> Void
    let onOpenSettings: () -> Void

    var body: some View {
        HStack(spacing: Theme.Space.xs) {
            modelMenu
            Spacer(minLength: Theme.Space.xs)
            IconButton(
                symbol: session.isPinned ? "pin.fill" : "pin",
                label: session.isPinned ? "Bỏ ghim khung chat" : "Ghim khung chat",
                isOn: session.isPinned
            ) {
                session.isPinned.toggle()
            }
            IconButton(symbol: "square.and.pencil", label: "Chat mới") {
                session.resetEmpty()
            }
            IconButton(symbol: "xmark", label: "Đóng", action: onClose)
        }
        .padding(Theme.Space.s)
    }

    // MARK: - Model menu

    private var modelMenu: some View {
        let model = discovery.activeModel()
        return Menu {
            Picker("Model", selection: $settings.selectedModelID) {
                ForEach(AIProviderKind.allCases) { provider in
                    let models = discovery.availableModels.filter { $0.provider == provider }
                    if !models.isEmpty {
                        Section(sectionTitle(provider)) {
                            ForEach(models) { Text($0.displayName).tag($0.id) }
                        }
                    }
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()

            if !discovery.ccxProfiles.isEmpty {
                Picker("Tài khoản Claude", selection: accountSelection) {
                    ForEach(discovery.ccxProfiles) { profile in
                        Text("\(profile.name) · \(profile.statusText)").tag(profile.name)
                    }
                }
                .pickerStyle(.inline)
            }

            Divider()
            Button("Làm mới quota") {
                Task { await discovery.refreshAll(forceCCXRefresh: true) }
            }
            .disabled(discovery.isRefreshing)
            Button("Cài đặt…", action: onOpenSettings)
        } label: {
            // Drop the account text rather than clip it when the window is narrow
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Theme.Space.s) {
                    modelName(model)
                    status(for: model)
                        .font(Theme.Typo.label)
                        .monospacedDigit()
                }
                modelName(model)
            }
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(QuietTextButtonStyle())
        .help("Đổi model hoặc tài khoản")
        .accessibilityLabel("Model: \(model.displayName)")
    }

    private func modelName(_ model: AIModelOption) -> some View {
        HStack(spacing: 3) {
            Text(model.displayName)
                .font(Theme.Typo.bodyStrong)
                .foregroundStyle(Color.primary)
                .truncationMode(.middle)
            Image(systemName: "chevron.down")
                .font(.system(size: 9, weight: .semibold))
                .accessibilityHidden(true)
        }
    }

    /// The menu shows the account that will really be used, also when none was picked yet.
    private var accountSelection: Binding<String> {
        Binding(
            get: { discovery.activeCCXProfile()?.name ?? "" },
            set: { settings.selectedCCXProfile = $0 }
        )
    }

    private func sectionTitle(_ provider: AIProviderKind) -> String {
        guard let problem = problem(provider) else { return provider.shortName }
        return "\(provider.shortName) · \(problem)"
    }

    private func problem(_ provider: AIProviderKind) -> String? {
        guard let status = discovery.status(for: provider) else { return nil }
        if !status.isInstalled { return "Chưa cài" }
        return status.isAuthenticated ? nil : "Chưa đăng nhập"
    }

    @ViewBuilder
    private func status(for model: AIModelOption) -> some View {
        if let problem = problem(model.provider) {
            WarningLabel(text: problem)
        } else if model.provider == .claudeCCX {
            if let profile = discovery.activeCCXProfile() {
                if profile.isHealthy {
                    Text("\(profile.name) · \(profile.statusText)")
                } else {
                    WarningLabel(text: "\(profile.name) · \(profile.statusText)")
                }
            }
        } else {
            Text(model.provider.shortName)
        }
    }
}
