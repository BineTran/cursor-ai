import Foundation

/// Block-level Markdown parsing, kept free of UI so it can be self-checked.
/// Inline syntax (bold, code, links) is left in the text for the renderer.
enum MarkdownParser {
    struct ProseLine: Equatable {
        enum Kind: Equatable {
            case paragraph
            case heading(level: Int)
            /// `marker` is ready to display: "•", "3." or a checkbox.
            case item(marker: String, depth: Int)
            /// A wrapped source line that belongs to the list item above it.
            case continuation(depth: Int)
            case quote
        }

        var kind: Kind
        var text: String
        /// A blank source line preceded this one.
        var startsBlock: Bool
    }

    enum Block: Equatable {
        case prose([ProseLine])
        case code(language: String, code: String)
        case table(header: [String], rows: [[String]], trailing: [Bool])
        case rule
    }

    static func parse(_ input: String) -> [Block] {
        let lines = input.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var blocks: [Block] = []
        var prose: [ProseLine] = []
        var indents: [Int] = []
        var sawBlank = false
        var i = 0

        func flush() {
            if !prose.isEmpty { blocks.append(.prose(prose)) }
            prose = []
            indents = []
            sawBlank = false
        }

        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if let fence = fenceMarker(trimmed) {
                flush()
                let indent = leadingWidth(line)
                let language = trimmed.dropFirst(fence.count).trimmingCharacters(in: .whitespaces)
                var code: [String] = []
                i += 1
                while i < lines.count {
                    let candidate = lines[i].trimmingCharacters(in: .whitespaces)
                    if candidate.hasPrefix(fence), candidate.allSatisfy({ $0 == fence.first }) { break }
                    code.append(dropIndent(lines[i], upTo: indent))
                    i += 1
                }
                i += 1
                blocks.append(.code(language: language, code: code.joined(separator: "\n")))
                continue
            }

            if trimmed.isEmpty {
                sawBlank = true
                i += 1
                continue
            }

            if trimmed.contains("|"), i + 1 < lines.count, let alignment = tableAlignment(lines[i + 1]) {
                let header = tableCells(trimmed)
                if header.count == alignment.count {
                    flush()
                    var rows: [[String]] = []
                    i += 2
                    while i < lines.count {
                        let row = lines[i].trimmingCharacters(in: .whitespaces)
                        guard row.contains("|") else { break }
                        var cells = Array(tableCells(row).prefix(header.count))
                        cells += Array(repeating: "", count: header.count - cells.count)
                        rows.append(cells)
                        i += 1
                    }
                    blocks.append(.table(header: header, rows: rows, trailing: alignment))
                    continue
                }
            }

            if isRule(trimmed) {
                flush()
                blocks.append(.rule)
                i += 1
                continue
            }

            let indent = leadingWidth(line)
            if let heading = heading(trimmed) {
                indents = []
                prose.append(ProseLine(kind: .heading(level: heading.level), text: heading.text, startsBlock: sawBlank))
            } else if let item = listItem(trimmed) {
                while let last = indents.last, indent < last { indents.removeLast() }
                if indents.last.map({ indent > $0 }) ?? true { indents.append(indent) }
                prose.append(ProseLine(
                    kind: .item(marker: item.marker, depth: indents.count - 1),
                    text: item.text,
                    startsBlock: sawBlank
                ))
            } else if trimmed.hasPrefix(">") {
                indents = []
                let text = trimmed.drop { $0 == ">" || $0 == " " }
                prose.append(ProseLine(kind: .quote, text: String(text), startsBlock: sawBlank))
            } else if !indents.isEmpty, indent > 0 || !sawBlank {
                prose.append(ProseLine(kind: .continuation(depth: indents.count - 1), text: trimmed, startsBlock: sawBlank))
            } else {
                indents = []
                prose.append(ProseLine(kind: .paragraph, text: trimmed, startsBlock: sawBlank))
            }
            sawBlank = false
            i += 1
        }

        flush()
        return blocks
    }

    // MARK: - Line helpers

    private static func leadingWidth(_ line: String) -> Int {
        line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
    }

    private static func dropIndent(_ line: String, upTo width: Int) -> String {
        var remaining = width
        var rest = Substring(line)
        while remaining > 0, let first = rest.first, first == " " || first == "\t" {
            remaining -= first == "\t" ? 4 : 1
            rest = rest.dropFirst()
        }
        return String(rest)
    }

    private static func fenceMarker(_ trimmed: String) -> String? {
        for character in ["`", "~"] as [Character] {
            let run = trimmed.prefix { $0 == character }
            // "```code```" on one line is inline code, not a fence
            if run.count >= 3, !trimmed.dropFirst(run.count).contains(character) { return String(run) }
        }
        return nil
    }

    private static func isRule(_ trimmed: String) -> Bool {
        let compact = trimmed.filter { $0 != " " }
        guard compact.count >= 3, let first = compact.first, "-*_".contains(first) else { return false }
        return compact.allSatisfy { $0 == first }
    }

    private static func heading(_ trimmed: String) -> (level: Int, text: String)? {
        let level = trimmed.prefix { $0 == "#" }.count
        guard (1...6).contains(level) else { return nil }
        let rest = trimmed.dropFirst(level)
        guard rest.first == " " else { return nil }
        return (level, rest.trimmingCharacters(in: CharacterSet(charactersIn: " #")))
    }

    private static func listItem(_ trimmed: String) -> (marker: String, text: String)? {
        var marker: String
        var rest: Substring

        if let first = trimmed.first, "-*+•".contains(first), trimmed.dropFirst().first == " " {
            marker = "•"
            rest = trimmed.dropFirst(2)
        } else {
            let digits = trimmed.prefix { $0.isASCII && $0.isNumber }
            let after = trimmed.dropFirst(digits.count)
            guard (1...4).contains(digits.count), let mark = after.first, mark == "." || mark == ")",
                  after.dropFirst().first == " " else { return nil }
            marker = "\(digits)."
            rest = after.dropFirst(2)
        }

        for (source, box) in [("[ ] ", "☐"), ("[x] ", "☑"), ("[X] ", "☑")] where rest.hasPrefix(source) {
            marker = box
            rest = rest.dropFirst(source.count)
        }
        return (marker, rest.trimmingCharacters(in: .whitespaces))
    }

    private static func tableAlignment(_ line: String) -> [Bool]? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains("|"), trimmed.contains("-") else { return nil }
        let cells = tableCells(trimmed)
        guard cells.allSatisfy({ cell in
            cell.contains("-") && cell.allSatisfy { $0 == "-" || $0 == ":" }
        }) else { return nil }
        return cells.map { $0.hasSuffix(":") && !$0.hasPrefix(":") }
    }

    private static func tableCells(_ row: String) -> [String] {
        var cells: [String] = []
        var current = ""
        var inCode = false
        var escaped = false
        for character in row {
            if escaped {
                current += character == "|" ? "|" : "\\\(character)"
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else if character == "|", !inCode {
                cells.append(current)
                current = ""
            } else {
                if character == "`" { inCode.toggle() }
                current.append(character)
            }
        }
        if escaped { current.append("\\") }
        cells.append(current)
        if row.hasPrefix("|") { cells.removeFirst() }
        if row.hasSuffix("|"), cells.count > 1 { cells.removeLast() }
        return cells.map { $0.trimmingCharacters(in: .whitespaces) }
    }
}
