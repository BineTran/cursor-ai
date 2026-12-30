import AppKit
import Foundation

// MARK: - AI Provider & Models

enum AIProviderKind: String, CaseIterable, Codable, Identifiable {
    case claudeCCX = "claude_ccx"
    case codex = "codex"
    case gemini = "gemini"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .claudeCCX: return "Claude (ccx)"
        case .codex: return "Codex (ChatGPT)"
        case .gemini: return "Gemini CLI"
        }
    }

    var shortName: String {
        switch self {
        case .claudeCCX: return "Claude"
        case .codex: return "Codex"
        case .gemini: return "Gemini"
        }
    }
}

struct AIModelOption: Identifiable, Hashable, Codable {
    let id: String          // e.g. "claude_ccx:sonnet"
    let provider: AIProviderKind
    let modelID: String     // CLI flag value, e.g. "sonnet", "gpt-5.6-luna"
    let displayName: String // e.g. "Claude Sonnet"
    let subtitle: String    // e.g. "Balanced & fast"
    let supportsImages: Bool
}

// MARK: - ccx Profile & Usage

struct CCXQuotaWindow: Codable, Hashable {
    let pct: Int?
    let resetsAt: String?
    let locked: Bool?
}

struct CCXProfile: Identifiable, Codable, Hashable {
    var id: String { name }
    let name: String
    let email: String?
    let plan: String?
    let state: String       // "ok", "stale", "expired", etc.
    let running: Int?
    let fiveHour: CCXQuotaWindow?
    let sevenDay: CCXQuotaWindow?
    let tokenExpiresAt: String?
    let error: String?

    var isHealthy: Bool {
        state.lowercased() == "ok"
    }

    /// Short status used by the chat header, the model menu and the menu bar.
    var statusText: String {
        guard isHealthy else { return "Cần làm mới" }
        if let pct = fiveHour?.pct {
            return "5h \(pct)%"
        }
        return "Sẵn sàng"
    }
}

struct CCXUsagePayload: Codable {
    let updatedAt: String?
    let `default`: String?
    let profiles: [CCXProfile]
}

// MARK: - Provider Availability

struct ProviderStatus: Identifiable {
    var id: AIProviderKind { provider }
    let provider: AIProviderKind
    let isInstalled: Bool
    let isAuthenticated: Bool
    let binaryPath: String?
    let detail: String
}

// MARK: - Chat Models

struct ChatAttachment: Identifiable, Equatable {
    let id = UUID()
    enum Kind: Equatable {
        case text(String)
        case image(data: Data, size: CGSize)
    }

    let kind: Kind

    var previewText: String? {
        if case .text(let s) = kind { return s }
        return nil
    }

    var imageData: Data? {
        if case .image(let data, _) = kind { return data }
        return nil
    }

    var imageSize: CGSize? {
        if case .image(_, let size) = kind { return size }
        return nil
    }
}

/// A picture in the chat. The preview is made once, so redrawing the chat never decodes the PNG again.
struct ChatImage: Identifiable, Equatable {
    let id = UUID()
    let png: Data
    /// In pixels.
    let size: CGSize
    let preview: NSImage

    init?(png: Data, size: CGSize) {
        guard let preview = NSImage(data: png) else { return nil }
        self.png = png
        self.size = size
        self.preview = preview
    }

    static func == (lhs: ChatImage, rhs: ChatImage) -> Bool { lhs.id == rhs.id }
}

struct ChatMessage: Identifiable, Equatable {
    enum Role: String {
        case user
        case assistant
        case system
    }

    let id: UUID
    let role: Role
    var content: String
    let timestamp: Date
    let modelLabel: String?
    /// Claude account that produced this answer, so an auth error can name and refresh it.
    let ccxProfile: String?
    var isStreaming: Bool
    var isError: Bool
    /// What the user attached to this question.
    let attachedImage: ChatImage?
    let attachedText: String?

    init(
        id: UUID = UUID(),
        role: Role,
        content: String,
        timestamp: Date = Date(),
        modelLabel: String? = nil,
        ccxProfile: String? = nil,
        isStreaming: Bool = false,
        isError: Bool = false,
        attachedImage: ChatImage? = nil,
        attachedText: String? = nil
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.timestamp = timestamp
        self.modelLabel = modelLabel
        self.ccxProfile = ccxProfile
        self.isStreaming = isStreaming
        self.isError = isError
        self.attachedImage = attachedImage
        self.attachedText = attachedText
    }
}

// MARK: - Floating Action Trigger Models

enum QuickActionPreset: String, CaseIterable, Identifiable {
    case ask = "ask"
    case translate = "translate"
    case explain = "explain"
    case summarize = "summarize"
    case polish = "polish"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .ask: return "Hỏi AI"
        case .translate: return "Dịch"
        case .explain: return "Giải thích"
        case .summarize: return "Tóm tắt"
        case .polish: return "Cải thiện"
        }
    }

    var autoPrompt: String? {
        switch self {
        case .ask: return nil
        case .translate: return "Dịch đoạn nội dung trên sang tiếng Việt một cách tự nhiên, giữ nguyên các thuật ngữ chuyên ngành nếu phù hợp."
        case .explain: return "Giải thích ngắn gọn, dễ hiểu nội dung trên bằng tiếng Việt."
        case .summarize: return "Tóm tắt các ý chính của nội dung trên bằng gạch đầu dòng ngắn gọn."
        case .polish: return "Chỉnh sửa lại đoạn văn trên cho rõ ràng, tự nhiên và chuyên nghiệp hơn."
        }
    }
}

enum RightDragModifier: String, CaseIterable, Codable, Identifiable {
    case none = "none"
    case option = "option"
    case command = "command"
    case shift = "shift"
    case control = "control"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .none: return "Không cần"
        case .option: return "⌥ Option"
        case .command: return "⌘ Command"
        case .shift: return "⇧ Shift"
        case .control: return "⌃ Control"
        }
    }

    func matches(flags: CGEventFlags) -> Bool {
        switch self {
        case .none: return true
        case .option: return flags.contains(.maskAlternate)
        case .command: return flags.contains(.maskCommand)
        case .shift: return flags.contains(.maskShift)
        case .control: return flags.contains(.maskControl)
        }
    }
}
