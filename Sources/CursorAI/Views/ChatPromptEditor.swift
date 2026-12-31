import AppKit
import SwiftUI

/// Growing text input: Enter sends, Shift+Enter adds a line, ⌘V also accepts images.
struct ChatPromptEditor: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let onSubmit: () -> Void
    let onPasteImage: () -> Void
    let onEscape: () -> Void

    static let maxVisibleLines: CGFloat = 6

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.drawsBackground = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder

        let textView = PromptTextView(usingTextLayoutManager: false)
        textView.delegate = context.coordinator
        textView.font = .systemFont(ofSize: 13)
        textView.textColor = .labelColor
        textView.insertionPointColor = .controlAccentColor
        textView.drawsBackground = false
        textView.isRichText = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.textContainerInset = NSSize(width: 3, height: 5)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.setAccessibilityLabel("Question")
        scrollView.documentView = textView

        DispatchQueue.main.async {
            textView.window?.makeFirstResponder(textView)
        }
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? PromptTextView else { return }
        context.coordinator.text = $text
        textView.onSubmit = onSubmit
        textView.onPasteImage = onPasteImage
        textView.onEscape = onEscape
        if textView.placeholder != placeholder {
            textView.placeholder = placeholder
            textView.setAccessibilityPlaceholderValue(placeholder)
            textView.needsDisplay = true
        }
        textView.replaceFromOutside(text)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0,
              let textView = nsView.documentView as? PromptTextView else { return nil }
        return CGSize(width: width, height: textView.fittingHeight(forWidth: width, maxLines: Self.maxVisibleLines))
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>

        init(text: Binding<String>) {
            self.text = text
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            text.wrappedValue = textView.string
            textView.needsDisplay = true
        }
    }
}

final class PromptTextView: NSTextView {
    var onSubmit: (() -> Void)?
    var onPasteImage: (() -> Void)?
    var onEscape: (() -> Void)?
    var placeholder = ""

    override var mouseDownCanMoveWindow: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, !placeholder.isEmpty else { return }
        let origin = NSPoint(
            x: textContainerInset.width + (textContainer?.lineFragmentPadding ?? 0),
            y: textContainerInset.height
        )
        (placeholder as NSString).draw(at: origin, withAttributes: [
            .font: font ?? NSFont.systemFont(ofSize: 13),
            .foregroundColor: Theme.secondaryNSColor
        ])
    }

    /// Applies text set by the app (cleared after sending, or filled by a suggestion).
    func replaceFromOutside(_ newText: String) {
        guard string != newText else { return }
        if hasMarkedText() {
            // Only sending may interrupt a composition; anything else would drop typed letters
            guard newText.isEmpty else { return }
            inputContext?.discardMarkedText()
            unmarkText()
        }
        string = newText
        undoManager?.removeAllActions(withTarget: textStorage as Any)
        setSelectedRange(NSRange(location: (newText as NSString).length, length: 0))
        needsDisplay = true
        if !newText.isEmpty { window?.makeFirstResponder(self) }
    }

    func fittingHeight(forWidth width: CGFloat, maxLines: CGFloat) -> CGFloat {
        guard let layoutManager, let textContainer else { return 26 }
        let lineHeight = layoutManager.defaultLineHeight(for: font ?? .systemFont(ofSize: 13))
        let textWidth = width - textContainerInset.width * 2 - textContainer.lineFragmentPadding * 2
        // Measured apart from the live container, whose width follows the view
        let sample = string.hasSuffix("\n") || string.isEmpty ? string + " " : string
        let bounds = (sample as NSString).boundingRect(
            with: NSSize(width: max(textWidth, 1), height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font ?? NSFont.systemFont(ofSize: 13)]
        )
        let lines = min(max((bounds.height / lineHeight).rounded(), 1), maxLines)
        return ceil(lines * lineHeight + textContainerInset.height * 2)
    }

    override func keyDown(with event: NSEvent) {
        // While an input method is composing, Enter and Esc belong to it
        guard !hasMarkedText() else {
            super.keyDown(with: event)
            return
        }
        switch event.keyCode {
        case 36, 76:
            if event.modifierFlags.contains(.shift) {
                insertNewline(nil)
            } else {
                onSubmit?()
            }
        case 53:
            onEscape?()
        default:
            super.keyDown(with: event)
        }
    }

    override func paste(_ sender: Any?) {
        if pasteboardHasOnlyImage {
            onPasteImage?()
        } else {
            super.paste(sender)
        }
    }

    /// AppKit disables Paste for plain-text views when the clipboard holds just an image.
    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(paste(_:)), pasteboardHasOnlyImage { return true }
        return super.validateUserInterfaceItem(item)
    }

    private var pasteboardHasOnlyImage: Bool {
        let pasteboard = ChatSessionStore.pasteboard
        return pasteboard.availableType(from: [.string]) == nil
            && pasteboard.canReadObject(forClasses: [NSImage.self], options: nil)
    }
}
