import AppKit
import SwiftUI

/// Renders an answer: prose, code blocks, tables and rules.
struct MarkdownBlockView: View {
    let text: String

    var body: some View {
        let blocks = MarkdownParser.parse(text)
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .prose(let lines):
                    ProseText(content: MarkdownStyler.attributed(lines))
                case .code(let language, let code):
                    CodeBlockCard(language: language, code: code)
                case .table(let header, let rows, let trailing):
                    MarkdownTable(header: header, rows: rows, trailing: trailing)
                case .rule:
                    Divider()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Styling

private extension NSAttributedString.Key {
    static let markdownQuote = NSAttributedString.Key("CursorAI.quote")
}

enum MarkdownStyler {
    private static let bodySize: CGFloat = 13
    private static let indentStep: CGFloat = 18

    static func attributed(_ lines: [MarkdownParser.ProseLine]) -> NSAttributedString {
        let result = NSMutableAttributedString()
        for (index, line) in lines.enumerated() {
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = 3
            paragraph.paragraphSpacingBefore = index == 0 ? 0 : (line.startsBlock ? 8 : 0)

            var font = NSFont.systemFont(ofSize: bodySize)
            var color = NSColor.labelColor
            var prefix = ""

            switch line.kind {
            case .paragraph:
                break
            case .heading(let level):
                font = .systemFont(ofSize: level <= 3 ? 15 : bodySize, weight: .semibold)
                paragraph.paragraphSpacingBefore = index == 0 ? 0 : 14
                paragraph.paragraphSpacing = 2
            case .item(let marker, let depth):
                let start = CGFloat(depth) * indentStep
                // Two-digit numbers need a wider gutter than a bullet
                let gutter = max(16, (marker as NSString).size(withAttributes: [.font: font]).width + 6)
                paragraph.firstLineHeadIndent = start
                paragraph.headIndent = start + gutter
                paragraph.tabStops = [NSTextTab(textAlignment: .left, location: start + gutter)]
                paragraph.paragraphSpacingBefore = index == 0 ? 0 : (line.startsBlock ? 6 : 3)
                prefix = marker + "\t"
            case .continuation(let depth):
                let start = CGFloat(depth) * indentStep + 16
                paragraph.firstLineHeadIndent = start
                paragraph.headIndent = start
            case .quote:
                paragraph.firstLineHeadIndent = 12
                paragraph.headIndent = 12
                color = Theme.secondaryNSColor
            }

            let piece = NSMutableAttributedString(
                string: prefix,
                attributes: [.font: font, .foregroundColor: Theme.secondaryNSColor]
            )
            piece.append(inline(line.text, font: font, color: color))
            if index < lines.count - 1 {
                piece.append(NSAttributedString(string: "\n", attributes: [.font: font]))
            }
            piece.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: piece.length))
            if line.kind == .quote {
                piece.addAttribute(.markdownQuote, value: true, range: NSRange(location: 0, length: piece.length))
            }
            result.append(piece)
        }
        return result
    }

    static func inline(_ markdown: String, font: NSFont, color: NSColor) -> NSAttributedString {
        guard let parsed = parseInline(markdown) else {
            return NSAttributedString(string: markdown, attributes: [.font: font, .foregroundColor: color])
        }
        let result = NSMutableAttributedString()
        for run in parsed.runs {
            var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
            let intent = run.inlinePresentationIntent ?? []
            if intent.contains(.code) {
                attributes[.font] = NSFont.monospacedSystemFont(ofSize: font.pointSize - 1, weight: .regular)
                attributes[.backgroundColor] = Theme.codeNSColor
            } else {
                var traits: NSFontTraitMask = []
                if intent.contains(.stronglyEmphasized) { traits.insert(.boldFontMask) }
                if intent.contains(.emphasized) { traits.insert(.italicFontMask) }
                if !traits.isEmpty {
                    attributes[.font] = NSFontManager.shared.convert(font, toHaveTrait: traits)
                }
            }
            if intent.contains(.strikethrough) {
                attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
            }
            if let link = run.link { attributes[.link] = link }
            result.append(NSAttributedString(string: String(parsed[run.range].characters), attributes: attributes))
        }
        return result
    }

    /// Answers can contain any URL scheme; only web and mail links stay clickable.
    static func parseInline(_ markdown: String) -> AttributedString? {
        guard var parsed = try? AttributedString(
            markdown: markdown,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) else { return nil }
        for run in parsed.runs {
            if let scheme = run.link?.scheme?.lowercased(), ["http", "https", "mailto"].contains(scheme) { continue }
            if run.link != nil { parsed[run.range].link = nil }
        }
        return parsed
    }
}

// MARK: - Prose

/// Read-only NSTextView, so a selection can span headings, lists and paragraphs.
private struct ProseText: NSViewRepresentable {
    let content: NSAttributedString

    func makeNSView(context: Context) -> ProseTextView {
        ProseTextView.make()
    }

    func updateNSView(_ view: ProseTextView, context: Context) {
        view.apply(content)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ProseTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        return CGSize(width: width, height: nsView.height(forWidth: width))
    }
}

final class ProseTextView: NSTextView {
    static func make() -> ProseTextView {
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 300, height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)

        let view = ProseTextView(frame: .zero, textContainer: container)
        view.isEditable = false
        view.isSelectable = true
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = false
        view.linkTextAttributes = [
            .foregroundColor: NSColor.linkColor,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
            .cursor: NSCursor.pointingHand
        ]
        return view
    }

    override var mouseDownCanMoveWindow: Bool { false }

    /// Draws the bar beside quoted paragraphs.
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let textStorage, let layoutManager, let textContainer else { return }
        textStorage.enumerateAttribute(.markdownQuote, in: NSRange(location: 0, length: textStorage.length)) { value, range, _ in
            guard value != nil else { return }
            let glyphs = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            let rect = layoutManager.boundingRect(forGlyphRange: glyphs, in: textContainer)
            NSColor.separatorColor.setFill()
            NSRect(x: 0, y: rect.minY, width: 2, height: rect.height).fill()
        }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        setContainerWidth(newSize.width)
    }

    private func setContainerWidth(_ width: CGFloat) {
        guard let textContainer, width > 0, textContainer.size.width != width else { return }
        textContainer.size = NSSize(width: width, height: .greatestFiniteMagnitude)
    }

    func height(forWidth width: CGFloat) -> CGFloat {
        guard let textContainer, let layoutManager else { return 0 }
        setContainerWidth(width)
        layoutManager.ensureLayout(for: textContainer)
        return ceil(layoutManager.usedRect(for: textContainer).height)
    }

    /// Streaming only appends, so replace just the changed tail: the selection above it survives.
    func apply(_ content: NSAttributedString) {
        guard let textStorage, !textStorage.isEqual(to: content) else { return }
        let old = textStorage.string as NSString
        let new = content.string as NSString
        var keep = (old.commonPrefix(with: content.string, options: .literal) as NSString).length
        keep = keep == 0 ? 0 : old.lineRange(for: NSRange(location: keep - 1, length: 0)).location
        let head = NSRange(location: 0, length: keep)
        if keep > 0, !textStorage.attributedSubstring(from: head).isEqual(to: content.attributedSubstring(from: head)) {
            keep = 0
        }

        let selection = selectedRange()
        let selected = old.substring(with: selection)
        textStorage.replaceCharacters(
            in: NSRange(location: keep, length: old.length - keep),
            with: content.attributedSubstring(from: NSRange(location: keep, length: new.length - keep))
        )
        if selection.length > 0, NSMaxRange(selection) <= new.length, new.substring(with: selection) == selected {
            setSelectedRange(selection)
        }
    }
}

// MARK: - Table

private struct MarkdownTable: View {
    let header: [String]
    let rows: [[String]]
    let trailing: [Bool]

    private static let maxColumnWidth: CGFloat = 220

    var body: some View {
        let widths = columnWidths
        ScrollView(.horizontal) {
            Grid(alignment: .topLeading, horizontalSpacing: Theme.Space.l, verticalSpacing: 6) {
                row(header, widths: widths, isHeader: true)
                ForEach(Array(rows.enumerated()), id: \.offset) { _, cells in
                    Divider()
                    row(cells, widths: widths, isHeader: false)
                }
            }
            .padding(.bottom, 2)
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
    }

    private func row(_ cells: [String], widths: [CGFloat], isHeader: Bool) -> some View {
        GridRow {
            ForEach(Array(cells.enumerated()), id: \.offset) { column, cell in
                Text(MarkdownStyler.parseInline(cell) ?? AttributedString(cell))
                    .font(isHeader ? .system(size: 12, weight: .semibold) : Theme.Typo.body)
                    .monospacedDigit()
                    .textSelection(.enabled)
                    .multilineTextAlignment(trailing[column] ? .trailing : .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: widths[column], alignment: trailing[column] ? .topTrailing : .topLeading)
            }
        }
    }

    private var columnWidths: [CGFloat] {
        header.indices.map { column in
            let cells = [header[column]] + rows.map { $0[column] }
            let widest = cells.map { cell in
                MarkdownStyler.inline(cell, font: .systemFont(ofSize: 13, weight: .medium), color: .labelColor).size().width
            }.max() ?? 0
            return min(max(ceil(widest) + 4, 28), Self.maxColumnWidth)
        }
    }
}

// MARK: - Code

private struct CodeBlockCard: View {
    let language: String
    let code: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language.isEmpty ? "code" : language)
                    .font(Theme.Typo.label)
                    .foregroundStyle(Theme.secondaryText)
                Spacer()
                CopyButton(text: code)
            }
            .padding(.leading, Theme.Space.m)
            .padding(.trailing, Theme.Space.xs)
            .padding(.vertical, 3)

            ScrollView(.horizontal) {
                Text(code)
                    .font(Theme.Typo.code)
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .padding(.horizontal, Theme.Space.m)
                    .padding(.top, 2)
                    .padding(.bottom, 10)
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        }
        .background(Theme.codeFill)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.inner, style: .continuous))
    }
}

/// "Copy" that confirms in place, without changing width.
struct CopyButton: View {
    let text: String
    @State private var copied = false
    @State private var resetTask: Task<Void, Never>?

    var body: some View {
        Button {
            ChatSessionStore.pasteboard.clearContents()
            ChatSessionStore.pasteboard.setString(text, forType: .string)
            copied = true
            resetTask?.cancel()
            resetTask = Task {
                try? await Task.sleep(for: .seconds(1.4))
                if !Task.isCancelled { copied = false }
            }
        } label: {
            ZStack(alignment: .trailing) {
                Text("Copied").opacity(copied ? 1 : 0)
                Text("Copy").opacity(copied ? 0 : 1)
            }
        }
        .buttonStyle(QuietTextButtonStyle())
        .accessibilityLabel(copied ? "Copied" : "Copy")
    }
}
