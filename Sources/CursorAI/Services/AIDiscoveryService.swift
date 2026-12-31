import Combine
import Foundation

enum CLIEnvironment {
    static let searchPaths: [String] = {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "\(home)/.local/bin",
            "\(home)/.npm-global/bin",
            "\(home)/.nvm/current/bin",
            "/usr/bin",
            "/bin",
            "/usr/sbin",
            "/sbin"
        ]
    }()

    static func enrichedEnvironment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let existing = env["PATH"] ?? ""
        let existingParts = existing.split(separator: ":").map(String.init)
        var merged: [String] = []
        for p in searchPaths + existingParts {
            if !p.isEmpty && !merged.contains(p) {
                merged.append(p)
            }
        }
        env["PATH"] = merged.joined(separator: ":")
        if env["HOME"] == nil {
            env["HOME"] = FileManager.default.homeDirectoryForCurrentUser.path
        }
        return env
    }

    static func resolveBinary(_ name: String) -> String? {
        let fm = FileManager.default
        for dir in searchPaths {
            let candidate = (dir as NSString).appendingPathComponent(name)
            if fm.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        if let envPath = ProcessInfo.processInfo.environment["PATH"] {
            for dir in envPath.split(separator: ":").map(String.init) {
                let candidate = (dir as NSString).appendingPathComponent(name)
                if fm.isExecutableFile(atPath: candidate) {
                    return candidate
                }
            }
        }
        return nil
    }
}

@MainActor
final class AIDiscoveryService: ObservableObject {
    static let shared = AIDiscoveryService()

    @Published var ccxProfiles: [CCXProfile] = []
    @Published var defaultCCXProfileName: String = ""
    @Published var providerStatuses: [ProviderStatus] = []
    @Published var availableModels: [AIModelOption] = []
    @Published var isRefreshing: Bool = false
    @Published var lastUpdated: Date?

    private init() {
        // Seed initial model catalog immediately so UI never appears empty
        self.availableModels = Self.defaultClaudeModels()
    }

    func start() {
        loadCachedCCXImmediately()
        Task {
            await refreshAll(forceCCXRefresh: false)
        }
    }

    func refreshAll(forceCCXRefresh: Bool = false) async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer {
            isRefreshing = false
            lastUpdated = Date()
        }

        async let ccxTask = discoverCCX(forceRefresh: forceCCXRefresh)
        async let codexTask = discoverCodex()
        async let geminiTask = discoverGemini()

        let (ccxResult, codexResult, geminiResult) = await (ccxTask, codexTask, geminiTask)

        self.ccxProfiles = ccxResult.profiles
        if let def = ccxResult.defaultProfile, !def.isEmpty {
            self.defaultCCXProfileName = def
        } else if let firstHealthy = ccxResult.profiles.first(where: { $0.isHealthy }) {
            self.defaultCCXProfileName = firstHealthy.name
        } else if let first = ccxResult.profiles.first {
            self.defaultCCXProfileName = first.name
        }

        // Sync active profile in AppSettings if unset or missing
        let settings = AppSettings.shared
        let validNames = Set(ccxResult.profiles.map(\.name))
        if settings.selectedCCXProfile.isEmpty || (!validNames.isEmpty && !validNames.contains(settings.selectedCCXProfile)) {
            if let healthy = ccxResult.profiles.first(where: { $0.name == self.defaultCCXProfileName && $0.isHealthy }) {
                settings.selectedCCXProfile = healthy.name
            } else if let anyHealthy = ccxResult.profiles.first(where: { $0.isHealthy }) {
                settings.selectedCCXProfile = anyHealthy.name
            } else if !self.defaultCCXProfileName.isEmpty {
                settings.selectedCCXProfile = self.defaultCCXProfileName
            }
        }

        self.providerStatuses = [ccxResult.status, codexResult.status, geminiResult.status]

        var models: [AIModelOption] = []
        models.append(contentsOf: Self.defaultClaudeModels())
        models.append(contentsOf: codexResult.models)
        models.append(contentsOf: geminiResult.models)
        self.availableModels = models

        // Ensure selectedModelID exists in availableModels
        if !models.contains(where: { $0.id == settings.selectedModelID }), let first = models.first {
            settings.selectedModelID = first.id
        }
    }

    func activeModel() -> AIModelOption {
        let selectedID = AppSettings.shared.selectedModelID
        if let found = availableModels.first(where: { $0.id == selectedID }) {
            return found
        }
        return availableModels.first ?? Self.defaultClaudeModels()[0]
    }

    func activeCCXProfile() -> CCXProfile? {
        let chosen = AppSettings.shared.selectedCCXProfile
        if let match = ccxProfiles.first(where: { $0.name == chosen }) {
            return match
        }
        if let def = ccxProfiles.first(where: { $0.name == defaultCCXProfileName }) {
            return def
        }
        return ccxProfiles.first(where: { $0.isHealthy }) ?? ccxProfiles.first
    }

    func status(for provider: AIProviderKind) -> ProviderStatus? {
        providerStatuses.first(where: { $0.provider == provider })
    }

    func refreshCCXToken(profileName: String) async -> (success: Bool, message: String) {
        guard let ccxPath = CLIEnvironment.resolveBinary("ccx") else {
            return (false, "Couldn't find the `ccx` binary.")
        }
        let result = await runCapture(executable: ccxPath, arguments: ["refresh", profileName], timeout: 25)
        await refreshAll(forceCCXRefresh: true)
        if result.exitCode == 0 {
            return (true, "Refreshed token for profile \(profileName).")
        } else {
            let msg = result.stderr.isEmpty ? result.stdout : result.stderr
            return (false, msg.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    // MARK: - Cached Quick Load

    private func loadCachedCCXImmediately() {
        let cacheURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".ccx/usage-cache.json")
        guard let data = try? Data(contentsOf: cacheURL),
              let payload = try? JSONDecoder().decode(CCXUsagePayload.self, from: data) else {
            return
        }
        self.ccxProfiles = payload.profiles
        if let def = payload.default {
            self.defaultCCXProfileName = def
        }
    }

    // MARK: - Provider Discovery

    private static func defaultClaudeModels() -> [AIModelOption] {
        [
            AIModelOption(
                id: "claude_ccx:sonnet",
                provider: .claudeCCX,
                modelID: "sonnet",
                displayName: "Claude Sonnet",
                subtitle: "Balanced speed & quality",
                supportsImages: true
            ),
            AIModelOption(
                id: "claude_ccx:opus",
                provider: .claudeCCX,
                modelID: "opus",
                displayName: "Claude Opus",
                subtitle: "Deepest reasoning",
                supportsImages: true
            ),
            AIModelOption(
                id: "claude_ccx:haiku",
                provider: .claudeCCX,
                modelID: "haiku",
                displayName: "Claude Haiku",
                subtitle: "Fastest (~1 sec)",
                supportsImages: true
            )
        ]
    }

    private func discoverCCX(forceRefresh: Bool) async -> (profiles: [CCXProfile], defaultProfile: String?, status: ProviderStatus) {
        let ccxPath = CLIEnvironment.resolveBinary("ccx")
        let claudePath = CLIEnvironment.resolveBinary("claude")

        if let ccxPath {
            var args = ["usage", "--json"]
            if forceRefresh {
                args.insert("--refresh", at: 1)
            }
            let res = await runCapture(executable: ccxPath, arguments: args, timeout: 15)
            if res.exitCode == 0, let data = res.stdout.data(using: .utf8),
               let payload = try? JSONDecoder().decode(CCXUsagePayload.self, from: data) {
                let healthyCount = payload.profiles.filter(\.isHealthy).count
                let detail: String
                if healthyCount > 0 {
                    let defName = payload.default ?? payload.profiles.first(where: \.isHealthy)?.name ?? "main"
                    detail = "\(healthyCount)/\(payload.profiles.count) accounts ready (default: \(defName))"
                } else if !payload.profiles.isEmpty {
                    detail = "\(payload.profiles.count) profile(s) need token refresh"
                } else {
                    detail = "No profiles yet — run `ccx add <name>`"
                }
                let status = ProviderStatus(
                    provider: .claudeCCX,
                    isInstalled: true,
                    isAuthenticated: healthyCount > 0,
                    binaryPath: ccxPath,
                    detail: detail
                )
                return (payload.profiles, payload.default, status)
            }
        }

        if let claudePath {
            let status = ProviderStatus(
                provider: .claudeCCX,
                isInstalled: true,
                isAuthenticated: true,
                binaryPath: claudePath,
                detail: "Using Claude Code CLI directly (no ccx)"
            )
            return ([], nil, status)
        }

        let status = ProviderStatus(
            provider: .claudeCCX,
            isInstalled: false,
            isAuthenticated: false,
            binaryPath: nil,
            detail: "`ccx` or `claude` CLI not installed"
        )
        return ([], nil, status)
    }

    private func discoverCodex() async -> (models: [AIModelOption], status: ProviderStatus) {
        let codexPath = CLIEnvironment.resolveBinary("codex")
        let home = FileManager.default.homeDirectoryForCurrentUser

        var models: [AIModelOption] = []
        let cacheURL = home.appendingPathComponent(".codex/models_cache.json")
        if let data = try? Data(contentsOf: cacheURL),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let list = json["models"] as? [[String: Any]] {
            for item in list {
                guard let slug = item["slug"] as? String,
                      (item["visibility"] as? String) == "list" else { continue }
                let displayName = (item["display_name"] as? String) ?? slug
                let desc = (item["description"] as? String) ?? "ChatGPT Codex subscription"
                let shortDesc = desc.count > 44 ? String(desc.prefix(44)) + "…" : desc
                models.append(AIModelOption(
                    id: "codex:\(slug)",
                    provider: .codex,
                    modelID: slug,
                    displayName: displayName,
                    subtitle: shortDesc,
                    supportsImages: true
                ))
            }
        }
        if models.isEmpty {
            models = [
                AIModelOption(
                    id: "codex:default",
                    provider: .codex,
                    modelID: "",
                    displayName: "Codex Default",
                    subtitle: "Default model from ~/.codex",
                    supportsImages: true
                )
            ]
        }

        guard let codexPath else {
            return (models, ProviderStatus(
                provider: .codex,
                isInstalled: false,
                isAuthenticated: false,
                binaryPath: nil,
                detail: "`codex` CLI not installed"
            ))
        }

        let res = await runCapture(executable: codexPath, arguments: ["login", "status"], timeout: 6)
        let combined = (res.stdout + " " + res.stderr).trimmingCharacters(in: .whitespacesAndNewlines)
        let loggedIn = res.exitCode == 0 && combined.lowercased().contains("logged in")
        let modelCount = models.count == 1 ? "1 model" : "\(models.count) models"
        let detail = loggedIn ? "\(combined) · \(modelCount)" : "Not signed in — run `codex login`"

        return (models, ProviderStatus(
            provider: .codex,
            isInstalled: true,
            isAuthenticated: loggedIn,
            binaryPath: codexPath,
            detail: detail
        ))
    }

    private func discoverGemini() async -> (models: [AIModelOption], status: ProviderStatus) {
        let geminiPath = CLIEnvironment.resolveBinary("gemini")
        let models: [AIModelOption] = [
            AIModelOption(
                id: "gemini:gemini-2.5-flash",
                provider: .gemini,
                modelID: "gemini-2.5-flash",
                displayName: "Gemini 2.5 Flash",
                subtitle: "Fast, multimodal",
                supportsImages: true
            ),
            AIModelOption(
                id: "gemini:gemini-2.5-pro",
                provider: .gemini,
                modelID: "gemini-2.5-pro",
                displayName: "Gemini 2.5 Pro",
                subtitle: "Strong for analysis & code",
                supportsImages: true
            )
        ]

        guard let geminiPath else {
            return (models, ProviderStatus(
                provider: .gemini,
                isInstalled: false,
                isAuthenticated: false,
                binaryPath: nil,
                detail: "`gemini` CLI not installed"
            ))
        }

        let env = CLIEnvironment.enrichedEnvironment()
        let hasEnvAuth = !(env["GEMINI_API_KEY"] ?? "").isEmpty || !(env["GOOGLE_GENAI_USE_GCA"] ?? "").isEmpty
        let settingsURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".gemini/settings.json")
        var hasSelectedAuth = false
        if let data = try? Data(contentsOf: settingsURL),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let auth = json["selectedAuthType"] as? String, !auth.isEmpty {
                hasSelectedAuth = true
            } else if let security = json["security"] as? [String: Any],
                      let authObj = security["auth"] as? [String: Any],
                      let selected = authObj["selectedType"] as? String, !selected.isEmpty {
                hasSelectedAuth = true
            }
        }

        let isAuth = hasEnvAuth || hasSelectedAuth
        let detail = isAuth
            ? "Gemini CLI auth configured"
            : "Sign in to Gemini CLI (run `gemini` once)"

        return (models, ProviderStatus(
            provider: .gemini,
            isInstalled: true,
            isAuthenticated: isAuth,
            binaryPath: geminiPath,
            detail: detail
        ))
    }

    // MARK: - Subprocess Helper

    private func runCapture(executable: String, arguments: [String], timeout: TimeInterval) async -> (exitCode: Int32, stdout: String, stderr: String) {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executable)
                process.arguments = arguments
                process.environment = CLIEnvironment.enrichedEnvironment()

                let outPipe = Pipe()
                let errPipe = Pipe()
                process.standardOutput = outPipe
                process.standardError = errPipe

                do {
                    try process.run()
                } catch {
                    continuation.resume(returning: (-1, "", error.localizedDescription))
                    return
                }

                let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global())
                timer.schedule(deadline: .now() + timeout)
                timer.setEventHandler {
                    if process.isRunning {
                        process.terminate()
                    }
                }
                timer.resume()

                // Drain stdout and stderr concurrently to avoid pipe-buffer deadlocks
                final class PipeBox: @unchecked Sendable {
                    var data = Data()
                }
                let outBox = PipeBox()
                let errBox = PipeBox()
                let group = DispatchGroup()

                group.enter()
                DispatchQueue.global(qos: .utility).async {
                    outBox.data = outPipe.fileHandleForReading.readDataToEndOfFile()
                    group.leave()
                }

                group.enter()
                DispatchQueue.global(qos: .utility).async {
                    errBox.data = errPipe.fileHandleForReading.readDataToEndOfFile()
                    group.leave()
                }

                group.wait()
                process.waitUntilExit()
                timer.cancel()

                let outStr = String(data: outBox.data, encoding: .utf8) ?? ""
                let errStr = String(data: errBox.data, encoding: .utf8) ?? ""
                continuation.resume(returning: (process.terminationStatus, outStr, errStr))
            }
        }
    }
}
