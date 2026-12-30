import AppKit
import SwiftUI

/// Lightweight Markdown renderer that preserves fenced code blocks with copy buttons
/// and renders inline bold/italic/code/links cleanly.
struct MarkdownBlockView: View {
    let text: String

    private enum Segment: Identifiable {
        case prose(id: Int, text: String)
        case code(id: Int, language: String, code: String)

        var id: Int {
            switch self {
            case .prose(let id, _): return id
            case .code(let id, _, _): return id
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(parseSegments(text)) { segment in
                switch segment {
                case .prose(_, let prose):
                    if let attributed = try? AttributedString(
                        markdown: prose,
                        options: AttributedString.MarkdownParsingOptions(
                            interpretedSyntax: .inlineOnlyPreservingWhitespace
                        )
                    ) {
                        Text(attributed)
                            .font(.system(size: 13))
                            .lineSpacing(3)
                            .foregroundStyle(Color.white.opacity(0.93))
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text(prose)
                            .font(.system(size: 13))
                            .lineSpacing(3)
                            .foregroundStyle(Color.white.opacity(0.93))
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                case .code(_, let lang, let code):
                    CodeBlockCard(language: lang, code: code)
                }
            }
        }
    }

    private func parseSegments(_ input: String) -> [Segment] {
        var result: [Segment] = []
        let lines = input.components(separatedBy: "\n")
        var inCode = false
        var currentLang = ""
        var buffer: [String] = []
        var nextID = 0

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                if !inCode {
                    if !buffer.isEmpty {
                        let prose = buffer.joined(separator: "\n").trimmingCharacters(in: .newlines)
                        if !prose.isEmpty {
                            result.append(.prose(id: nextID, text: prose))
                            nextID += 1
                        }
                        buffer.removeAll()
                    }
                    inCode = true
                    currentLang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                } else {
                    result.append(.code(id: nextID, language: currentLang, code: buffer.joined(separator: "\n")))
                    nextID += 1
                    buffer.removeAll()
                    currentLang = ""
                    inCode = false
                }
            } else {
                buffer.append(line)
            }
        }

        if !buffer.isEmpty {
            let trailing = buffer.joined(separator: "\n")
            if inCode {
                result.append(.code(id: nextID, language: currentLang, code: trailing))
            } else {
                let clean = trailing.trimmingCharacters(in: .newlines)
                if !clean.isEmpty {
                    result.append(.prose(id: nextID, text: clean))
                }
            }
        }

        return result
    }
}

private struct CodeBlockCard: View {
    let language: String
    let code: String
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language.isEmpty ? "code" : language)
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.55))
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(code, forType: .string)
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                        copied = false
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 10))
                        Text(copied ? "Copied" : "Copy")
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .foregroundStyle(copied ? Color.green : Color.white.opacity(0.7))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Color.white.opacity(0.05))

            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(Color(red: 0.88, green: 0.93, blue: 1.0))
                    .textSelection(.enabled)
                    .padding(10)
            }
        }
        .background(Color.black.opacity(0.42))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.white.opacity(0.1), lineWidth: 1)
        )
    }
}
