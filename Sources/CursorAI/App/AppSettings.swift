import Combine
import Foundation

@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    /// Snapshot runs swap in a throwaway store before the first use.
    static var store = UserDefaults.standard
    private let defaults = AppSettings.store

    // MARK: - Trigger Settings

    @Published var enableTextSelectionPopup: Bool {
        didSet { defaults.set(enableTextSelectionPopup, forKey: Keys.enableTextSelectionPopup) }
    }

    @Published var enableClipboardFallback: Bool {
        didSet { defaults.set(enableClipboardFallback, forKey: Keys.enableClipboardFallback) }
    }

    @Published var enableRightDragScreenshot: Bool {
        didSet { defaults.set(enableRightDragScreenshot, forKey: Keys.enableRightDragScreenshot) }
    }

    @Published var rightDragModifier: RightDragModifier {
        didSet { defaults.set(rightDragModifier.rawValue, forKey: Keys.rightDragModifier) }
    }

    @Published var rightDragThreshold: Double {
        didSet { defaults.set(rightDragThreshold, forKey: Keys.rightDragThreshold) }
    }

    @Published var ignoredBundleIDsText: String {
        didSet { defaults.set(ignoredBundleIDsText, forKey: Keys.ignoredBundleIDsText) }
    }

    // MARK: - AI Selection Settings

    @Published var selectedModelID: String {
        didSet { defaults.set(selectedModelID, forKey: Keys.selectedModelID) }
    }

    @Published var selectedCCXProfile: String {
        didSet { defaults.set(selectedCCXProfile, forKey: Keys.selectedCCXProfile) }
    }

    @Published var systemPrompt: String {
        didSet { defaults.set(systemPrompt, forKey: Keys.systemPrompt) }
    }

    @Published var keepChatPinnedByDefault: Bool {
        didSet {
            defaults.set(keepChatPinnedByDefault, forKey: Keys.keepChatPinnedByDefault)
            ChatSessionStore.shared.isPinned = keepChatPinnedByDefault
        }
    }

    var ignoredBundleIDs: Set<String> {
        Set(ignoredBundleIDList.map { $0.lowercased() })
    }

    /// Same setting in the order and spelling the user entered, without duplicates.
    var ignoredBundleIDList: [String] {
        Self.deduplicatedBundleIDs(
            ignoredBundleIDsText
                .split(whereSeparator: { $0 == "," || $0 == "\n" })
                .map(String.init)
        )
    }

    func addIgnoredApps(_ bundleIDs: [String]) {
        ignoredBundleIDsText = Self.deduplicatedBundleIDs(ignoredBundleIDList + bundleIDs)
            .joined(separator: ", ")
    }

    private static func deduplicatedBundleIDs(_ raw: [String]) -> [String] {
        var seen = Set<String>()
        return raw
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }

    func removeIgnoredApp(_ bundleID: String) {
        ignoredBundleIDsText = ignoredBundleIDList
            .filter { $0.lowercased() != bundleID.lowercased() }
            .joined(separator: ", ")
    }

    static let defaultSystemPrompt = "You are a fast, accurate, and concise AI assistant. Reply in the same language as the user (defaulting to English). When analyzing attached text or images, get straight to the point."

    static let legacyVietnameseSystemPrompt = "Bạn là trợ lý AI nhanh, chính xác và ngắn gọn. Trả lời cùng ngôn ngữ với người dùng (ưu tiên tiếng Việt nếu người dùng hỏi tiếng Việt). Khi phân tích ảnh hoặc đoạn text đính kèm, đi thẳng vào trọng tâm."

    static func resolveSystemPrompt(stored: String?) -> String {
        guard let stored else { return defaultSystemPrompt }
        if stored.trimmingCharacters(in: .whitespacesAndNewlines) == legacyVietnameseSystemPrompt {
            return defaultSystemPrompt
        }
        return stored
    }

    private enum Keys {
        static let enableTextSelectionPopup = "enableTextSelectionPopup"
        static let enableClipboardFallback = "enableClipboardFallback"
        static let enableRightDragScreenshot = "enableRightDragScreenshot"
        static let rightDragModifier = "rightDragModifier"
        static let rightDragThreshold = "rightDragThreshold"
        static let ignoredBundleIDsText = "ignoredBundleIDsText"
        static let selectedModelID = "selectedModelID"
        static let selectedCCXProfile = "selectedCCXProfile"
        static let systemPrompt = "systemPrompt"
        static let keepChatPinnedByDefault = "keepChatPinnedByDefault"
    }

    private init() {
        self.enableTextSelectionPopup = defaults.object(forKey: Keys.enableTextSelectionPopup) as? Bool ?? true
        self.enableClipboardFallback = defaults.object(forKey: Keys.enableClipboardFallback) as? Bool ?? true
        self.enableRightDragScreenshot = defaults.object(forKey: Keys.enableRightDragScreenshot) as? Bool ?? true
        let rawMod = defaults.string(forKey: Keys.rightDragModifier) ?? RightDragModifier.none.rawValue
        self.rightDragModifier = RightDragModifier(rawValue: rawMod) ?? .none
        let rawThreshold = defaults.object(forKey: Keys.rightDragThreshold) as? Double ?? 12.0
        self.rightDragThreshold = min(max(rawThreshold, 6.0), 40.0)
        self.ignoredBundleIDsText = defaults.string(forKey: Keys.ignoredBundleIDsText) ?? "org.blenderfoundation.blender, com.figma.Desktop"
        self.selectedModelID = defaults.string(forKey: Keys.selectedModelID) ?? "claude_ccx:sonnet"
        self.selectedCCXProfile = defaults.string(forKey: Keys.selectedCCXProfile) ?? ""
        let storedPrompt = defaults.string(forKey: Keys.systemPrompt)
        let resolvedPrompt = Self.resolveSystemPrompt(stored: storedPrompt)
        self.systemPrompt = resolvedPrompt
        if storedPrompt != nil && resolvedPrompt != storedPrompt {
            defaults.set(resolvedPrompt, forKey: Keys.systemPrompt)
        }
        self.keepChatPinnedByDefault = defaults.object(forKey: Keys.keepChatPinnedByDefault) as? Bool ?? true
    }
}
