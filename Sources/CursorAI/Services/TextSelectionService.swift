import AppKit
import ApplicationServices
import Carbon
import Foundation

@MainActor
final class TextSelectionService {
    static let shared = TextSelectionService()
    private init() {}

    /// Extracts currently highlighted text from the focused app.
    /// 1. First tries macOS Accessibility API (zero clipboard side-effects).
    /// 2. Falls back to non-destructive Cmd+C snapshot & restore for Electron/Web apps that omit AXSelectedText.
    func captureSelectedText(allowClipboardFallback: Bool) async -> String? {
        if let axText = readViaAccessibility(), isMeaningfulSelection(axText) {
            return normalizeSelection(axText)
        }

        guard allowClipboardFallback else { return nil }
        if let clipText = await readViaClipboardFallback(), isMeaningfulSelection(clipText) {
            return normalizeSelection(clipText)
        }

        return nil
    }

    private func isMeaningfulSelection(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.count >= 2 && trimmed.count <= 40_000
    }

    private func normalizeSelection(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Tier 1: Accessibility API

    private func readViaAccessibility() -> String? {
        guard AXIsProcessTrusted() else { return nil }

        let systemWide = AXUIElementCreateSystemWide()
        var focusedObj: CFTypeRef?
        let focusErr = AXUIElementCopyAttributeValue(
            systemWide,
            kAXFocusedUIElementAttribute as CFString,
            &focusedObj
        )
        guard focusErr == .success, let focused = focusedObj,
              CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        let element = focused as! AXUIElement

        // Direct kAXSelectedTextAttribute
        var selectedObj: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXSelectedTextAttribute as CFString, &selectedObj) == .success,
           let str = selectedObj as? String,
           !str.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return str
        }

        // Secondary AX path: kAXSelectedTextRangeAttribute + kAXValueAttribute
        var rangeObj: CFTypeRef?
        var valueObj: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &rangeObj) == .success,
           AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &valueObj) == .success,
           let axVal = rangeObj,
           CFGetTypeID(axVal) == AXValueGetTypeID(),
           let fullStr = valueObj as? String {
            var cfRange = CFRange(location: 0, length: 0)
            if AXValueGetValue(axVal as! AXValue, .cfRange, &cfRange), cfRange.length > 0 {
                let ns = fullStr as NSString
                if cfRange.location >= 0 && cfRange.location + cfRange.length <= ns.length {
                    return ns.substring(with: NSRange(location: cfRange.location, length: cfRange.length))
                }
            }
        }

        return nil
    }

    // MARK: - Tier 2: Non-destructive Clipboard Fallback

    private func readViaClipboardFallback() async -> String? {
        guard AXIsProcessTrusted() else { return nil }

        let pb = NSPasteboard.general
        let savedItems = snapshotPasteboard(pb)
        let beforeCount = pb.changeCount

        postSyntheticCopy()

        // Wait briefly for the frontmost app to process Cmd+C
        try? await Task.sleep(nanoseconds: 95_000_000) // 95 ms

        guard pb.changeCount != beforeCount else {
            return nil
        }

        let copiedText = pb.string(forType: .string)

        // Restore the user's previous clipboard cleanly
        restorePasteboard(pb, items: savedItems)
        return copiedText
    }

    private func snapshotPasteboard(_ pb: NSPasteboard) -> [[NSPasteboard.PasteboardType: Data]] {
        guard let items = pb.pasteboardItems else { return [] }
        return items.map { item in
            var dict: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) {
                    dict[type] = data
                }
            }
            return dict
        }
    }

    private func restorePasteboard(_ pb: NSPasteboard, items: [[NSPasteboard.PasteboardType: Data]]) {
        pb.clearContents()
        guard !items.isEmpty else { return }
        let restored: [NSPasteboardItem] = items.compactMap { dict in
            guard !dict.isEmpty else { return nil }
            let item = NSPasteboardItem()
            for (type, data) in dict {
                item.setData(data, forType: type)
            }
            return item
        }
        if !restored.isEmpty {
            pb.writeObjects(restored)
        }
    }

    private func postSyntheticCopy() {
        let source = CGEventSource(stateID: .hidSystemState)
        let keyCode = CGKeyCode(kVK_ANSI_C)
        guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else {
            return
        }
        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand
        keyDown.setIntegerValueField(.eventSourceUserData, value: GlobalEventMonitor.syntheticEventMarker)
        keyUp.setIntegerValueField(.eventSourceUserData, value: GlobalEventMonitor.syntheticEventMarker)
        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
    }
}
