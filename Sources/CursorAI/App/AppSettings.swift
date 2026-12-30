import Combine
import Foundation

@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    private let defaults = UserDefaults.standard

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
        didSet { defaults.set(keepChatPinnedByDefault, forKey: Keys.keepChatPinnedByDefault) }
    }

    var ignoredBundleIDs: Set<String> {
        let items = ignoredBundleIDsText
            .split(whereSeparator: { $0 == "," || $0 == "\n" })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }
        return Set(items)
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
        self.systemPrompt = defaults.string(forKey: Keys.systemPrompt) ?? "Bạn là trợ lý AI nhanh, chính xác và ngắn gọn. Trả lời cùng ngôn ngữ với người dùng (ưu tiên tiếng Việt nếu người dùng hỏi tiếng Việt). Khi phân tích ảnh hoặc đoạn text đính kèm, đi thẳng vào trọng tâm."
        self.keepChatPinnedByDefault = defaults.object(forKey: Keys.keepChatPinnedByDefault) as? Bool ?? true
    }
}
