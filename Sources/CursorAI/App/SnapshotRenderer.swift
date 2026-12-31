#if DEBUG
import AppKit
import SwiftUI

/// Offscreen windows never become key; without this every control is drawn in its inactive gray.
private final class KeyLookingWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
}

/// Settings that never reach the disk.
private final class MemoryDefaults: UserDefaults {
    private var values: [String: Any] = [:]

    override func object(forKey key: String) -> Any? { values[key] }
    override func string(forKey key: String) -> String? { values[key] as? String }
    override func bool(forKey key: String) -> Bool { values[key] as? Bool ?? false }
    override func double(forKey key: String) -> Double { values[key] as? Double ?? 0 }
    override func set(_ value: Any?, forKey key: String) { values[key] = value }
    override func set(_ value: Bool, forKey key: String) { values[key] = value }
    override func set(_ value: Double, forKey key: String) { values[key] = value }
}

/// `CursorAI --snapshots <dir>`: renders every state with sample data to PNG in Light and Dark,
/// and runs a few self-checks. Add `light`, `dark` or `checks` to run one part; parts can run in parallel.
/// `measure` prints how long the main thread is busy while a screenshot is taken; run it alone.
/// No event tap, no CLI calls, no network.
@MainActor
enum SnapshotRenderer {
    private(set) static var failures = 0
    private static var directory = URL(fileURLWithPath: ".")

    static func run(directory path: String, part: String? = nil) {
        directory = URL(fileURLWithPath: path, isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        NSApp.setActivationPolicy(.prohibited)
        FloatingSurface.usesFlatFill = true
        // Never touch the user's clipboard or settings; the process id keeps parallel runs apart
        let scratch = "CursorAI.snapshots.\(ProcessInfo.processInfo.processIdentifier)"
        ChatSessionStore.pasteboard = NSPasteboard(name: .init(scratch))
        AppSettings.store = MemoryDefaults()
        defer {
            ChatSessionStore.pasteboard.releaseGlobally()
        }

        if part == "measure" { return measureScreenshot() }
        loadSampleAccounts()
        if part == "readme" {
            for (suffix, name) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                let appearance = NSAppearance(named: name)!
                NSApp.appearance = appearance
                renderReadmeAssets(suffix, appearance)
            }
            NSApp.appearance = nil
            print("README assets exported")
            return
        }
        for (suffix, name) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] where part == nil || part == suffix {
            let appearance = NSAppearance(named: name)!
            NSApp.appearance = appearance
            renderOverlays(suffix, appearance)
            renderChat(suffix, appearance)
            renderSettings(suffix, appearance)
        }
        NSApp.appearance = nil
        if part == nil || part == "checks" {
            renderSelection(allowHeadless: part == "checks")
            checkSettings()
            checkMenu()
            checkMarkdown()
            checkRetry()
            checkAttachments()
            checkPNG()
            checkScrollFollower()
            checkLiveScroll()
            checkEditor()
        }
        print(failures == 0 ? "All checks passed" : "\(failures) check(s) failed")
    }

    // MARK: - Rendering

    private static func host(_ view: some View, size: NSSize?, _ appearance: NSAppearance?) -> NSWindow {
        let hosting = NSHostingView(rootView: view)
        let size = size ?? hosting.fittingSize
        let window = KeyLookingWindow(
            contentRect: NSRect(origin: NSPoint(x: -20000, y: -20000), size: size),
            styleMask: [.borderless], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.appearance = appearance
        window.backgroundColor = .clear
        window.isOpaque = false
        window.contentView = hosting
        window.setContentSize(size)
        window.orderFrontRegardless()
        settle()
        return window
    }

    private static func settle(_ seconds: TimeInterval = 0.15) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
    }

    private static func save(_ window: NSWindow, _ name: String) {
        guard let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            return expect(false, "render \(name)")
        }
        window.appearance?.performAsCurrentDrawingAppearance {
            view.cacheDisplay(in: view.bounds, to: rep)
        }
        try? rep.representation(using: .png, properties: [:])?.write(to: directory.appendingPathComponent("\(name).png"))
        window.orderOut(nil)
    }

    static func snapshot(_ view: some View, _ name: String, size: NSSize? = nil, _ appearance: NSAppearance) {
        save(host(view, size: size, appearance), name)
    }

    private static func renderOverlays(_ suffix: String, _ appearance: NSAppearance) {
        let pills = VStack(alignment: .leading, spacing: 16) {
            FloatingPillView(mode: .textSelection, onDismiss: {})
            FloatingPillView(mode: .screenshotRegion, onDismiss: {})
            ToastView(message: "Quota refreshed", kind: .success)
            ToastView(message: "Screen Recording permission required", kind: .warning)
        }
        .padding(20)
        snapshot(pills, "pill-\(suffix)", appearance)
    }

    /// Exports clean, individual UI elements and progressive streaming frames for `scripts/generate-readme-assets.swift`.
    private static func renderReadmeAssets(_ suffix: String, _ appearance: NSAppearance) {
        snapshot(FloatingPillView(mode: .textSelection, onDismiss: {}), "readme-pill-text-\(suffix)", appearance)
        snapshot(FloatingPillView(mode: .screenshotRegion, onDismiss: {}), "readme-pill-shot-\(suffix)", appearance)

        let question = ChatMessage(
            role: .user, content: QuickActionPreset.summarize.autoPrompt ?? "", attachedText: sampleText
        )
        func answer(_ text: String, streaming: Bool = false) -> ChatMessage {
            ChatMessage(role: .assistant, content: text, modelLabel: "Claude Sonnet · work", ccxProfile: "work", isStreaming: streaming)
        }

        let streamSteps: [(String, Bool)] = [
            ("", true),
            ("## Two release-blocking bugs", true),
            ("## Two release-blocking bugs\n- **Duplicate invoices:** customers click Pay again when the page is slow, creating a second invoice.\n- **Slow confirmation email:** arrives more than 10 minutes late.", true),
            ("## Two release-blocking bugs\n- **Duplicate invoices:** customers click Pay again when the page is slow, creating a second invoice.\n- **Slow confirmation email:** arrives more than 10 minutes late.\n\n### Fix\nSend a *unique* key with every payment request:\n\n```swift\nrequest.setValue(orderID,\n  forHTTPHeaderField: \"Idempotency-Key\")\n```", false)
        ]
        for (idx, step) in streamSteps.enumerated() {
            reset([question, answer(step.0, streaming: step.1)])
            snapshot(chat, "readme-chat-step-\(idx)-\(suffix)", size: NSSize(width: 410, height: 440), appearance)
        }

        let imgQuestion = ChatMessage(role: .user, content: "Which channel grew fastest?", attachedImage: sampleChatImage())
        reset([imgQuestion, ChatMessage(role: .assistant, content: "", modelLabel: "GPT-5.6 Luna", isStreaming: true)])
        AppSettings.shared.selectedModelID = "codex:long"
        snapshot(chat, "readme-chat-img-0-\(suffix)", size: NSSize(width: 410, height: 430), appearance)

        let imgAnswer = "**Partners** grew fastest by rate (**+36.7%**), while **Website** added the most orders (**+126**).\n\n| Channel | Change | Rate |\n|---|--:|--:|\n| Partners | +44 | +36.7% |\n| Website | +126 | +30.6% |\n| Store | −14 | −4.7% |"
        reset([imgQuestion, ChatMessage(role: .assistant, content: imgAnswer, modelLabel: "GPT-5.6 Luna", isStreaming: false)])
        AppSettings.shared.selectedModelID = "codex:long"
        snapshot(chat, "readme-chat-img-1-\(suffix)", size: NSSize(width: 410, height: 430), appearance)

        // Full showcase snapshots
        reset([question, answer(sampleAnswer)])
        snapshot(chat, "chat-answer-\(suffix)", size: NSSize(width: 430, height: 740), appearance)

        reset([question, ChatMessage(
            role: .assistant, content: "API Error: 401 OAuth token has expired", ccxProfile: "main", isError: true
        )])
        AppSettings.shared.selectedCCXProfile = "main"
        snapshot(chat, "chat-error-token-\(suffix)", size: NSSize(width: 430, height: 480), appearance)

        AppSettings.shared.ignoredBundleIDsText = "com.apple.Safari, com.figma.Desktop"
        for tab in [SettingsTab.ai, SettingsTab.triggers] {
            let view = tab.content.formStyle(.grouped).background(Color(nsColor: .windowBackgroundColor))
            snapshot(view, "settings-\(tab)-\(suffix)", size: SettingsTab.size, appearance)
        }
        reset()
    }

    // MARK: - Chat states

    private static var chat: MiniChatView {
        MiniChatView(
            session: .shared, discovery: .shared, settings: .shared,
            onClose: {}, onOpenSettings: {}
        )
    }

    private static let standard = NSSize(width: 430, height: 500)

    private static func reset(text: String? = nil, image: Bool = false, _ messages: [ChatMessage] = []) {
        let session = ChatSessionStore.shared
        session.resetEmpty()
        session.attachedText = text
        if image {
            session.attachedImage = sampleChatImage()
        }
        session.messages = messages
        session.isStreaming = messages.last?.isStreaming ?? false
        AppSettings.shared.selectedModelID = "claude_ccx:sonnet"
        AppSettings.shared.selectedCCXProfile = "work"
    }

    private static func sampleChatImage() -> ChatImage {
        ChatImage(png: sampleImage(), size: CGSize(width: 420, height: 180))!
    }

    private static func renderChat(_ suffix: String, _ appearance: NSAppearance) {
        let session = ChatSessionStore.shared
        let settings = AppSettings.shared
        let question = ChatMessage(
            role: .user, content: QuickActionPreset.summarize.autoPrompt ?? "", attachedText: sampleText
        )
        let imageQuestion = ChatMessage(role: .user, content: "What is this image?", attachedImage: sampleChatImage())
        func answer(_ text: String, streaming: Bool = false) -> ChatMessage {
            ChatMessage(role: .assistant, content: text, modelLabel: "Claude Sonnet · work", ccxProfile: "work", isStreaming: streaming)
        }

        ChatSessionStore.pasteboard.clearContents()
        ChatSessionStore.pasteboard.setString("sample", forType: .string)

        reset()
        snapshot(chat, "chat-empty-\(suffix)", size: standard, appearance)
        reset(text: sampleText)
        snapshot(chat, "chat-text-\(suffix)", size: standard, appearance)
        reset(image: true)
        snapshot(chat, "chat-image-\(suffix)", size: standard, appearance)
        reset([imageQuestion, answer("Monthly revenue chart.")])
        snapshot(chat, "chat-image-sent-\(suffix)", size: standard, appearance)
        reset([question, answer("", streaming: true)])
        snapshot(chat, "chat-waiting-\(suffix)", size: standard, appearance)
        reset([question, answer(sampleAnswer)])
        snapshot(chat, "chat-answer-\(suffix)", size: NSSize(width: 430, height: 900), appearance)

        reset([question, ChatMessage(
            role: .assistant, content: "API Error: 401 OAuth token has expired", ccxProfile: "main", isError: true
        )])
        settings.selectedCCXProfile = "main"
        snapshot(chat, "chat-error-token-\(suffix)", size: standard, appearance)
        reset([question, ChatMessage(
            role: .assistant, content: "Codex returned no output (exit 1).", isError: true
        )])
        settings.selectedModelID = "codex:long"
        snapshot(chat, "chat-error-other-\(suffix)", size: standard, appearance)

        // Hard case: smallest window, long model name, 5,000 characters of context, several draft lines
        reset(text: String(repeating: "A long sample paragraph for testing. ", count: 140), [question, answer(sampleAnswer)])
        settings.selectedModelID = "claude_ccx:long"
        session.draftInput = "Line one\nLine two\nLine three, slightly longer so text wraps inside the composer"
        snapshot(chat, "chat-narrow-\(suffix)", size: NSSize(width: 360, height: 340), appearance)
        reset()
    }

    // MARK: - Checks

    private static func expect(_ condition: Bool, _ name: String) {
        print("\(condition ? "ok  " : "FAIL") \(name)")
        if !condition { failures += 1 }
    }

    private static func checkMarkdown() {
        typealias Line = MarkdownParser.ProseLine
        expect(MarkdownParser.parse("## Heading\n- one\n  - two\n- three") == [.prose([
            Line(kind: .heading(level: 2), text: "Heading", startsBlock: false),
            Line(kind: .item(marker: "•", depth: 0), text: "one", startsBlock: false),
            Line(kind: .item(marker: "•", depth: 1), text: "two", startsBlock: false),
            Line(kind: .item(marker: "•", depth: 0), text: "three", startsBlock: false)
        ])], "markdown: heading and nested list")
        expect(MarkdownParser.parse("1. a\n   ```swift\n   let x = 1\n     y\n   ```") == [
            .prose([Line(kind: .item(marker: "1.", depth: 0), text: "a", startsBlock: false)]),
            .code(language: "swift", code: "let x = 1\n  y")
        ], "markdown: fence inside a list loses its indentation")
        expect(MarkdownParser.parse("```\nlet x") == [.code(language: "", code: "let x")], "markdown: open fence while streaming")
        expect(MarkdownParser.parse("| A | B |\n|---|--:|\n| 1 | `x|y` |\n| 2 |") == [
            .table(header: ["A", "B"], rows: [["1", "`x|y`"], ["2", ""]], trailing: [false, true])
        ], "markdown: table")
        expect(MarkdownParser.parse("a | b\nc") == [.prose([
            Line(kind: .paragraph, text: "a | b", startsBlock: false),
            Line(kind: .paragraph, text: "c", startsBlock: false)
        ])], "markdown: a pipe alone is not a table")
        expect(MarkdownParser.parse("a\n\n---\n#tag") == [
            .prose([Line(kind: .paragraph, text: "a", startsBlock: false)]), .rule,
            .prose([Line(kind: .paragraph, text: "#tag", startsBlock: false)])
        ], "markdown: rule, hashtag is not a heading")
        expect(MarkdownStyler.parseInline("[x](file:///etc/hosts)")?.runs.allSatisfy { $0.link == nil } == true
            && MarkdownStyler.parseInline("[x](https://a.vn)")?.runs.contains { $0.link != nil } == true,
            "markdown: only web and mail links are clickable")

        let view = ProseTextView.make()
        view.frame.size.width = 300
        view.apply(MarkdownStyler.attributed([Line(kind: .paragraph, text: "hello world", startsBlock: false)]))
        view.setSelectedRange(NSRange(location: 0, length: 5))
        view.apply(MarkdownStyler.attributed([
            Line(kind: .paragraph, text: "hello world again", startsBlock: false),
            Line(kind: .paragraph, text: "second line", startsBlock: false)
        ]))
        expect(view.selectedRange() == NSRange(location: 0, length: 5) && view.string == "hello world again\nsecond line",
               "prose: selection survives streaming")
    }

    private static func checkRetry() {
        let session = ChatSessionStore.shared
        reset([
            ChatMessage(role: .user, content: "one"), ChatMessage(role: .assistant, content: "1"),
            ChatMessage(role: .user, content: "two"), ChatMessage(role: .assistant, content: "error", isError: true)
        ])
        let question = session.removeLastExchange()
        expect(question?.content == "two" && session.messages.map(\.content) == ["one", "1"], "retry: removes only the last exchange")
        reset()
        expect(session.removeLastExchange() == nil, "retry: nothing to retry in an empty chat")
        ChatSessionStore.pasteboard.clearContents()
        expect(!session.summarizeClipboard() && session.messages.isEmpty, "clipboard: empty clipboard sends nothing")
    }

    private static func checkScrollFollower() {
        typealias Metrics = ScrollFollower.Metrics
        var follower = ScrollFollower()
        expect(follower.update(from: Metrics(offset: 100, content: 400, viewport: 300),
                               to: Metrics(offset: 100, content: 430, viewport: 300)), "follow: new text scrolls to the end")
        _ = follower.update(from: Metrics(offset: 130, content: 430, viewport: 300),
                            to: Metrics(offset: 120, content: 430, viewport: 300))
        expect(!follower.isFollowing, "follow: a small scroll up stops it")
        expect(!follower.update(from: Metrics(offset: 120, content: 430, viewport: 300),
                                to: Metrics(offset: 120, content: 600, viewport: 300)), "follow: stays put afterwards")
        expect(follower.showsJumpButton, "follow: shows the jump button")
        _ = follower.update(from: Metrics(offset: 120, content: 600, viewport: 300),
                            to: Metrics(offset: 280, content: 600, viewport: 300))
        expect(follower.isFollowing, "follow: resumes near the end")
    }

    /// Drives the real scroll view: stream text, scroll up, stream more.
    private static func checkLiveScroll() {
        let session = ChatSessionStore.shared
        reset([
            ChatMessage(role: .user, content: "Ask"),
            ChatMessage(role: .assistant, content: "Start", isStreaming: true)
        ])
        let window = host(chat, size: standard, NSAppearance(named: .aqua))
        defer { window.orderOut(nil); reset() }
        func stream() {
            for index in 0..<25 {
                session.messages[1].content += "\n\nParagraph \(index) adds enough text to make the transcript scroll down."
                settle(0.02)
            }
            settle()
        }
        stream()
        guard let scroll = transcriptScrollView(in: window.contentView) else {
            return expect(false, "live scroll: found the scroll view")
        }
        func gap() -> CGFloat {
            (scroll.documentView?.frame.height ?? 0) - scroll.contentView.bounds.maxY
        }
        expect(gap() < 2 && scroll.contentView.bounds.minY > 50, "live scroll: follows the stream (gap \(Int(gap())))")

        let target = scroll.contentView.bounds.minY - 120
        scroll.contentView.scroll(to: NSPoint(x: 0, y: target))
        scroll.reflectScrolledClipView(scroll.contentView)
        settle()
        stream()
        expect(abs(scroll.contentView.bounds.minY - target) < 2, "live scroll: stays where the reader is")
        if let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?
                .write(to: directory.appendingPathComponent("chat-scrolled-up.png"))
        }

        session.messages[1].isStreaming = false
        session.messages += [
            ChatMessage(role: .user, content: "Follow-up"),
            ChatMessage(role: .assistant, content: "Answer", isStreaming: true)
        ]
        settle(0.3)
        expect(gap() < 2, "live scroll: a new question returns to the end (gap \(Int(gap())))")
    }

    private static func transcriptScrollView(in view: NSView?) -> NSScrollView? {
        guard let view else { return nil }
        if let scroll = view as? NSScrollView, !(scroll.documentView is NSTextView), scroll.frame.height > 150 { return scroll }
        return view.subviews.lazy.compactMap { transcriptScrollView(in: $0) }.first
    }

    private static func checkEditor() {
        func key(_ code: UInt16, _ characters: String, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                             context: nil, characters: characters, charactersIgnoringModifiers: characters,
                             isARepeat: false, keyCode: code)!
        }
        let view = PromptTextView(usingTextLayoutManager: false)
        view.frame = NSRect(x: 0, y: 0, width: 300, height: 26)
        view.font = .systemFont(ofSize: 13)
        var submits = 0, escapes = 0
        view.onSubmit = { submits += 1 }
        view.onEscape = { escapes += 1 }

        view.string = "abc"
        let oneLine = view.fittingHeight(forWidth: 300, maxLines: 6)
        view.keyDown(with: key(36, "\r"))
        expect(submits == 1, "editor: Enter sends")
        view.keyDown(with: key(36, "\r", .shift))
        expect(submits == 1 && view.string.contains("\n"), "editor: Shift+Enter adds a line")
        view.string = Array(repeating: "x", count: 20).joined(separator: "\n")
        let many = view.fittingHeight(forWidth: 300, maxLines: 6)
        expect(oneLine < 30 && many > oneLine * 3 && many < 120, "editor: grows from 1 to 6 lines (\(oneLine) → \(many))")

        view.string = ""
        view.setMarkedText("caf", selectedRange: NSRange(location: 3, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        expect(view.hasMarkedText(), "editor: composing")
        view.keyDown(with: key(36, "\r"))
        view.keyDown(with: key(53, "\u{1b}"))
        expect(submits == 1 && escapes == 0, "editor: Enter and Esc go to the input method while composing")
        view.unmarkText()
        view.replaceFromOutside("Draft an email")
        expect(view.selectedRange().location == 14, "editor: caret goes to the end of filled-in text")

        ChatSessionStore.pasteboard.clearContents()
        ChatSessionStore.pasteboard.setData(sampleImage(), forType: .png)
        var pastedImage = false
        view.onPasteImage = { pastedImage = true }
        let item = NSMenuItem(title: "", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        let valid = view.validateUserInterfaceItem(item)
        view.paste(nil)
        expect(valid && pastedImage, "editor: an image alone can be pasted")
    }

    // MARK: - Sample data

    private static func loadSampleAccounts() {
        let discovery = AIDiscoveryService.shared
        func quota(_ pct: Int) -> CCXQuotaWindow { CCXQuotaWindow(pct: pct, resetsAt: nil, locked: false) }
        func profile(_ name: String, _ plan: String, _ state: String, _ five: Int?, _ seven: Int?) -> CCXProfile {
            CCXProfile(name: name, email: "\(name)@example.com", plan: plan, state: state, running: 0,
                       fiveHour: five.map(quota), sevenDay: seven.map(quota), tokenExpiresAt: nil, error: nil)
        }
        discovery.ccxProfiles = [
            profile("work", "max", "ok", 42, 18), profile("main", "pro", "stale", nil, nil), profile("side", "pro", "ok", 88, 67)
        ]
        discovery.defaultCCXProfileName = "work"
        func model(_ id: String, _ provider: AIProviderKind, _ name: String) -> AIModelOption {
            AIModelOption(id: id, provider: provider, modelID: id, displayName: name, subtitle: "", supportsImages: true)
        }
        discovery.availableModels = [
            model("claude_ccx:sonnet", .claudeCCX, "Claude Sonnet"),
            model("claude_ccx:long", .claudeCCX, "Claude Sonnet with an unusually long model name"),
            model("codex:long", .codex, "GPT-5.6 Luna"),
            model("gemini:pro", .gemini, "Gemini Pro")
        ]
        discovery.providerStatuses = [
            ProviderStatus(provider: .claudeCCX, isInstalled: true, isAuthenticated: true, binaryPath: "/usr/local/bin/ccx", detail: "2/3 accounts ready"),
            ProviderStatus(provider: .codex, isInstalled: true, isAuthenticated: true, binaryPath: "/usr/local/bin/codex", detail: "Signed in"),
            ProviderStatus(provider: .gemini, isInstalled: true, isAuthenticated: false, binaryPath: "/usr/local/bin/gemini", detail: "Not signed in")
        ]
    }

    // MARK: - Settings, selection, menu

    private static func checkAttachments() {
        let session = ChatSessionStore.shared
        func turn(_ prompt: String) -> AIRunRequest {
            let (image, text) = session.takeAttachments()
            return session.beginTurn(prompt: prompt, image: image, text: text)
        }
        func composerIsEmpty() -> Bool { session.attachedImage == nil && session.attachedText == nil }
        func questions() -> [ChatMessage] { session.messages.filter { $0.role == .user } }

        let first = sampleChatImage()
        let secondPNG = NSBitmapImageRep(cgImage: largeImage().cropping(to: CGRect(x: 0, y: 0, width: 20, height: 20))!)
            .representation(using: .png, properties: [:])!
        let second = ChatImage(png: secondPNG, size: CGSize(width: 20, height: 20))!
        reset()
        session.attachedImage = first
        session.attachedText = "snippet one"
        var request = turn("one")
        expect(composerIsEmpty() && questions()[0].attachedImage == first && questions()[0].attachedText == "snippet one",
               "attachments: sending moves them into the message")
        expect(request.imageData == first.png && request.contextText == "snippet one", "attachments: the AI receives them")

        request = turn("two")
        expect(request.imageData == first.png && request.contextText == "snippet one",
               "attachments: a follow-up still sends the latest ones")
        expect(questions()[1].attachedImage == nil && questions()[1].attachedText == nil,
               "attachments: a follow-up does not repeat them in the chat")

        session.attachedImage = second
        session.attachedText = "snippet two"
        request = turn("three")
        expect(request.imageData == second.png && request.contextText == "snippet two" && questions()[2].attachedImage == second,
               "attachments: new ones replace the old ones")

        // Retry, while something else already waits in the composer
        session.attachedImage = first
        session.attachedText = "drafting"
        let question = session.removeLastExchange()!
        request = session.beginTurn(
            prompt: question.content, image: question.attachedImage, text: question.attachedText
        )
        expect(request.userPrompt == "three" && request.imageData == second.png && request.contextText == "snippet two"
            && questions().count == 3 && questions()[2].attachedImage == second,
               "attachments: retry sends the ones of that question")
        expect(session.attachedImage == first && session.attachedText == "drafting",
               "attachments: retry leaves the composer alone")
        reset()
    }

    private static func checkPNG() {
        let image = largeImage()
        guard let small = image.pngData(maxDimension: 1600), let full = image.pngData(maxDimension: 4000),
              let smallRep = NSBitmapImageRep(data: small.data), let fullRep = NSBitmapImageRep(data: full.data) else {
            return expect(false, "png: encodes")
        }
        expect(small.size == CGSize(width: 1600, height: 1067) && smallRep.pixelsWide == 1600 && smallRep.pixelsHigh == 1067,
               "png: scaled down to 1600")
        expect(full.size == CGSize(width: 3000, height: 2000) && fullRep.pixelsWide == 3000, "png: never scaled up")

        // Flat colors must survive scaling, in the color space of a wide-gamut screen too
        for name in [CGColorSpace.sRGB, CGColorSpace.displayP3] {
            let space = CGColorSpace(name: name)!
            let ctx = CGContext(
                data: nil, width: 2000, height: 2000, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            ctx.setFillColor(CGColor(colorSpace: space, components: [0.8, 0.4, 0.2, 1])!)
            ctx.fill(CGRect(x: 0, y: 0, width: 2000, height: 2000))
            // Read the decoded pixel back in the same space; NSBitmapImageRep.colorAt drops the profile
            guard let png = ctx.makeImage()?.pngData(maxDimension: 1600),
                  let decoded = NSBitmapImageRep(data: png.data)?.cgImage else {
                expect(false, "png: decodes (\(name))")
                continue
            }
            var pixel = [UInt8](repeating: 0, count: 4)
            let reader = CGContext(
                data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            reader.draw(decoded, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            expect(zip(pixel, [204, 102, 51]).allSatisfy { abs(Int($0) - $1) <= 2 }, "png: colors unchanged (\(name)) \(pixel)")
        }
    }

    private static func renderSettings(_ suffix: String, _ appearance: NSAppearance) {
        AppSettings.shared.ignoredBundleIDsText = "com.apple.Safari, org.example.missing"
        for tab in SettingsTab.allCases {
            let view = tab.content.formStyle(.grouped).background(Color(nsColor: .windowBackgroundColor))
            snapshot(view, "settings-\(tab)-\(suffix)", size: SettingsTab.size, appearance)
        }
        let icon = Image(nsImage: AppDelegate.createMenuBarIcon()).renderingMode(.template).resizable()
        let sizes = HStack(spacing: 16) {
            icon.frame(width: 18, height: 18)
            icon.frame(width: 72, height: 72)
        }
        snapshot(sizes.padding(16).background(Color(nsColor: .windowBackgroundColor)), "menubar-\(suffix)", appearance)
    }

    private static func renderSelection(allowHeadless: Bool = false) {
        guard let screen = NSScreen.main else {
            if allowHeadless {
                print("skip selection: no display attached")
                return
            }
            return expect(false, "selection overlay needs a screen")
        }
        func overlay() -> SelectionOverlayWindow {
            let overlay = SelectionOverlayWindow(screen: screen)
            overlay.isReleasedWhenClosed = false
            overlay.appearance = NSAppearance(named: .aqua)
            overlay.setFrameOrigin(NSPoint(x: -20000, y: -20000))
            return overlay
        }
        // The coordinator reuses the window while the frames match; a mismatch would rebuild it on every move
        let placed = SelectionOverlayWindow(screen: screen)
        placed.isReleasedWhenClosed = false
        placed.alphaValue = 0
        placed.orderFrontRegardless()
        expect(placed.frame == screen.frame, "selection: overlay covers exactly one screen")
        placed.orderOut(nil)

        let size = screen.frame.size
        let cases = [
            ("selection", NSRect(x: size.width / 2 - 210, y: size.height / 2 - 90, width: 420, height: 180), false),
            ("selection-corner", NSRect(x: size.width - 60, y: size.height - 80, width: 60, height: 80), true)
        ]
        for (name, rect, frozen) in cases {
            let window = overlay()
            window.updateSelection(globalRect: rect.offsetBy(dx: window.frame.minX, dy: window.frame.minY), frozen: frozen)
            save(window, name)
        }
    }

    /// A detailed picture, so PNG encoding has real work to do.
    private static func largeImage() -> CGImage {
        let width = 3000, height = 2000
        let ctx = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        for index in 0..<6000 {
            ctx.setFillColor(CGColor(srgbRed: CGFloat(index % 7) / 7, green: CGFloat(index % 11) / 11, blue: CGFloat(index % 13) / 13, alpha: 1))
            ctx.fill(CGRect(x: (index * 97) % width, y: (index * 61) % height, width: 60, height: 40))
        }
        return ctx.makeImage()!
    }

    private static func milliseconds(_ work: () -> Void) -> Double {
        let time = ContinuousClock().measure(work)
        return Double(time.components.seconds) * 1000 + Double(time.components.attoseconds) / 1e15
    }

    private static func measureScreenshot() {
        guard let screen = NSScreen.main else { return expect(false, "measuring needs a screen") }
        let overlay = SelectionOverlayWindow(screen: screen)
        overlay.isReleasedWhenClosed = false
        // Same size as the real overlay, but out of sight
        overlay.setFrameOrigin(NSPoint(x: -20000, y: -20000))
        overlay.orderFrontRegardless()
        settle()
        var times: [Double] = []
        for step in 1...200 {
            times.append(milliseconds {
                overlay.updateSelection(globalRect: NSRect(
                    x: overlay.frame.minX + 100, y: overlay.frame.minY + 100,
                    width: CGFloat(step) * 8, height: CGFloat(step) * 5
                ))
                overlay.displayIfNeeded()
                CATransaction.flush()
            })
        }
        overlay.orderOut(nil)
        times.sort()

        // A 1000 Hz mouse for half a second: one update per refresh, always with the newest point
        var applied: [Int] = []
        let frames = FrameThrottle<Int> { applied.append($0) }
        var submit: [Double] = []
        let began = ContinuousClock.now
        for move in 1...500 {
            submit.append(milliseconds { frames.submit(move, on: screen) })
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.001))
        }
        let elapsed = (ContinuousClock.now - began) / .seconds(1)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
        frames.stop()
        submit.sort()
        print(String(format: "500 mouse moves in %.2f s: %d updates, median cost of a move %.4f ms",
                     elapsed, applied.count, submit[250]))
        expect(applied.last == 500, "drag: the newest position is always shown")
        expect(Double(applied.count) <= elapsed * Double(screen.maximumFramesPerSecond) + 10,
               "drag: at most one update per screen refresh")
        let create = milliseconds { _ = SelectionOverlayWindow(screen: screen) }
        print(String(format: "creating the overlay: %.1f ms", create))
        print(String(format: "selection update: median %.2f ms, p95 %.2f ms", times[100], times[190]))

        let image = largeImage()
        let encode = milliseconds {
            _ = image.pngData(maxDimension: 1600)
        }
        print(String(format: "PNG encoding (off the main thread in the app): %.0f ms", encode))
    }

    private static func checkSettings() {
        let settings = AppSettings.shared
        settings.ignoredBundleIDsText = "com.a.One, com.b.Two\ncom.A.one"
        expect(settings.ignoredBundleIDList == ["com.a.One", "com.b.Two"], "ignored apps: no duplicates")
        settings.addIgnoredApps(["com.b.two", "com.c.Three"])
        settings.removeIgnoredApp("COM.a.one")
        expect(settings.ignoredBundleIDsText == "com.b.Two, com.c.Three", "ignored apps: add and remove")

        settings.keepChatPinnedByDefault = false
        let unpinned = !ChatSessionStore.shared.isPinned
        settings.keepChatPinnedByDefault = true
        expect(unpinned && ChatSessionStore.shared.isPinned, "pin setting applies at once")

        expect(AppSettings.resolveSystemPrompt(stored: nil) == AppSettings.defaultSystemPrompt,
               "systemPrompt: nil uses English default")
        expect(AppSettings.resolveSystemPrompt(stored: AppSettings.legacyVietnameseSystemPrompt) == AppSettings.defaultSystemPrompt,
               "systemPrompt: legacy Vietnamese default migrates to English")
        expect(AppSettings.resolveSystemPrompt(stored: "Custom prompt") == "Custom prompt",
               "systemPrompt: custom prompt is preserved")

        let window = NSWindow(contentViewController: SettingsTab.makeController())
        window.isReleasedWhenClosed = false
        window.toolbarStyle = .preference
        window.setFrameOrigin(NSPoint(x: -20000, y: -20000))
        window.orderFrontRegardless()
        settle()
        let size = window.contentLayoutRect.size
        expect(abs(size.width - SettingsTab.size.width) < 1 && abs(size.height - SettingsTab.size.height) < 1,
               "settings window size (\(size))")
        expect(window.toolbar?.items.count ?? 0 >= 3, "settings tabs are in the toolbar")
        window.orderOut(nil)
    }

    private static func checkMenu() {
        let keys = AppDelegate.makeMainMenu().items.flatMap { $0.submenu?.items ?? [] }.map(\.keyEquivalent)
        expect(Set("zZxcvaw".map(String.init)).isSubset(of: keys), "main menu has the editing shortcuts")
    }

    private static let sampleText = "Customers click the pay button again when the page responds slowly, and the system creates a duplicate invoice. Confirmation emails arrive more than 10 minutes late."

    private static let sampleAnswer = """
    ## Two release-blocking bugs
    - **Duplicate invoices:** customers click Pay again when the page is slow, creating a second invoice.
      - Only happens on `checkout/v2`
      - See [documentation](https://example.com)
    - **Slow confirmation email:** arrives more than 10 minutes late.

    ### Fix
    Send a *unique* key with every payment request:

    ```swift
    request.setValue(orderID,
      forHTTPHeaderField: "Idempotency-Key")
    ```

    | Channel | Change | Rate |
    |---|--:|--:|
    | Partners | +44 | +36.7% |
    | Website | +126 | +30.6% |

    > Fix the duplicate invoice bug first.

    1. Disable the pay button right after the first click.
    2. Move confirmation emails to a dedicated queue.
    - [x] Customer notified
    - [ ] Check for duplicate invoices
    """

    private static func sampleImage() -> Data {
        let image = NSImage(size: NSSize(width: 420, height: 180), flipped: false) { rect in
            NSColor.white.setFill()
            rect.fill()
            for (index, height) in [60.0, 110, 80, 140].enumerated() {
                NSColor.systemTeal.setFill()
                NSRect(x: 40 + Double(index) * 90, y: 20, width: 50, height: height).fill()
            }
            return true
        }
        return image.pngDataResized(maxDimension: 420)?.data ?? Data()
    }
}
#endif
