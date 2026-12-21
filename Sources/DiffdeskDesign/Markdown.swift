import SwiftUI

package struct CommentText: View {
    @State private var hovered = false
    @Environment(\.interfaceSize) private var interfaceSize
    let bodyText: String
    /// The size of the text around it, when that is not the interface size.
    let size: CGFloat?
    package init(bodyText: String, size: CGFloat? = nil) {
        self.bodyText = bodyText
        self.size = size
    }
    private var text: AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        var text = (try? AttributedString(markdown: bodyText, options: options)) ?? AttributedString(bodyText)
        // Left alone, inline code takes the system monospaced font, which runs larger and heavier than the text
        // around it. The code font, a little under the text size, sits level with it.
        let code = (size ?? interfaceSize ?? 12) * 0.94
        for run in text.runs where run.inlinePresentationIntent?.contains(.code) == true {
            text[run.range].backgroundColor = Color.primary.opacity(0.07)
            text[run.range].font = .code(code, bold: run.inlinePresentationIntent?.contains(.stronglyEmphasized) == true)
        }
        return text
    }

    package var body: some View {
        Text(text).lineSpacing(2).tint(hovered ? Color.blue : .primary)
            .onHover { hovered = $0 }
            .environment(\.openURL, OpenURLAction { url in
                ["https", "http"].contains(url.scheme?.lowercased() ?? "") ? .systemAction : .discarded
            })
    }
}

package struct DescriptionText: View {
    @Environment(\.interfaceFont) private var family
    @Environment(\.interfaceSize) private var interfaceSize
    let markdown: String
    let size: CGFloat
    package init(markdown: String, size: CGFloat = 12) {
        self.markdown = markdown
        self.size = size
    }

    package var body: some View {
        let lines = blocks
        VStack(alignment: .leading, spacing: 10) {
            if lines.isEmpty { Text("No description").foregroundStyle(.secondary) }
            ForEach(lines.indices, id: \.self) { i in
                let line = lines[i].text
                if lines[i].table, let table = MarkdownTable(line) {
                    TableBlock(table: table, size: interfaceSize ?? size)
                } else if lines[i].code {
                    HStack(alignment: .top, spacing: 10) {
                        Text(verbatim: line).font(.code((interfaceSize ?? size) * 11.5 / 13))
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(line, forType: .string)
                        } label: { Icon("doc.on.doc") }
                            .buttonStyle(.hover).foregroundStyle(.secondary).help("Copy code")
                    }.padding(14).background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 7))
                        .padding(.vertical, 4)
                } else if let heading = line.firstMatch(of: #/^#{1,6}\s+(.+)/#) {
                    CommentText(bodyText: String(heading.1), size: (interfaceSize ?? size) * 16 / 13)
                        .font(family.font(size: (interfaceSize ?? size) * 16 / 13, weight: .semibold))
                        .padding(.top, i == 0 ? 0 : 9)
                } else if line == "---" || line == "***" {
                    Divider()
                } else if let item = line.firstMatch(of: #/^[-*] (?:\[([xX ])\] )?(.+)/#) {
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        if let mark = item.1 {
                            Icon(mark == " " ? "square" : "checkmark.square.fill").foregroundStyle(.secondary)
                        } else { Text("•").foregroundStyle(.secondary) }
                        CommentText(bodyText: String(item.2), size: interfaceSize ?? size)
                    }
                } else {
                    CommentText(bodyText: line, size: interfaceSize ?? size)
                }
            }
        }.uiFont(size: size).textSelection(.enabled)
    }

    private var blocks: [(text: String, code: Bool, table: Bool)] {
        var result: [(String, Bool, Bool)] = []
        var fence: String?
        var code: [String] = []
        let all = markdown.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        var index = 0
        // Whether the block before this line is a paragraph it continues: GitHub keeps a single line
        // break inside a paragraph as a line break, not as a new paragraph.
        var open = false
        while index < all.count {
            let raw = all[index]
            let line = raw.trimmingCharacters(in: .whitespaces)
            index += 1
            let continues = open
            open = false
            if let marker = fence {
                if line == marker {
                    result.append((code.joined(separator: "\n"), true, false))
                    code.removeAll()
                    fence = nil
                } else { code.append(raw) }
            } else if line.hasPrefix("```") || line.hasPrefix("~~~") {
                fence = String(line.prefix(while: { $0 == line.first }))
            } else if line.contains("|"), index < all.count, MarkdownTable.isRule(all[index]) {
                // A header row, the rule under it, then rows until a line without a column break.
                var rows = [line]
                while index < all.count, all[index].contains("|") {
                    rows.append(all[index].trimmingCharacters(in: .whitespaces))
                    index += 1
                }
                result.append((rows.joined(separator: "\n"), false, true))
            } else if !line.isEmpty {
                let plain = line.wholeMatch(of: #/#{1,6}\s+.+|---|\*\*\*|[-*] .+|>.*/#) == nil
                if plain, continues, !result.isEmpty {
                    result[result.count - 1].0 += "\n" + line
                } else {
                    result.append((line, false, false))
                }
                open = plain
            }
        }
        if !code.isEmpty { result.append((code.joined(separator: "\n"), true, false)) }
        return result
    }
}

/// A Markdown pipe table: a header row, a rule of dashes that may set each column's alignment, then rows.
package struct MarkdownTable: Equatable {
    package enum Side: Equatable { case leading, center, trailing }
    package let header: [String]
    package let sides: [Side]
    package let rows: [[String]]
    package let source: String

    package init?(_ text: String) {
        let lines = text.split(whereSeparator: \.isNewline).map(String.init)
        guard lines.count >= 2, Self.isRule(lines[1]) else { return nil }
        let header = Self.cells(lines[0])
        self.header = header
        sides = Self.cells(lines[1]).map { rule in
            rule.hasSuffix(":") ? (rule.hasPrefix(":") ? .center : .trailing) : .leading
        }
        // A short row gets blanks and a long one loses its extras, so every row has the header's columns.
        rows = lines.dropFirst(2).map { line in
            let found = Self.cells(line)
            return (0..<header.count).map { $0 < found.count ? found[$0] : "" }
        }
        source = text
    }

    package static func isRule(_ line: String) -> Bool {
        let found = cells(line)
        return line.contains("-") && !found.isEmpty && found.allSatisfy { $0.wholeMatch(of: #/:?-+:?/#) != nil }
    }

    /// Splits a row at its column breaks. A break inside inline code or after a backslash is text.
    package static func cells(_ line: String) -> [String] {
        var found: [String] = [], cell = "", inCode = false, escaped = false
        for character in line.trimmingCharacters(in: .whitespaces) {
            if escaped {
                if character != "|" { cell.append("\\") }
                cell.append(character)
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else if character == "|" && !inCode {
                found.append(cell)
                cell = ""
            } else {
                if character == "`" { inCode.toggle() }
                cell.append(character)
            }
        }
        found.append(cell)
        // The breaks at the two edges of a row enclose nothing.
        if found.first?.trimmingCharacters(in: .whitespaces).isEmpty == true { found.removeFirst() }
        if found.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { found.removeLast() }
        return found.map { $0.trimmingCharacters(in: .whitespaces) }
    }
}

private struct TableBlock: View {
    let table: MarkdownTable
    let size: CGFloat
    @State private var hovered = false

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: size * 1.8, verticalSpacing: size * 1.1) {
            GridRow {
                ForEach(table.header.indices, id: \.self) { column in
                    CommentText(bodyText: table.header[column], size: size).foregroundStyle(.secondary)
                        .gridColumnAlignment(alignment(column))
                }
            }
            ForEach(table.rows.indices, id: \.self) { row in
                GridRow {
                    ForEach(table.rows[row].indices, id: \.self) { column in
                        CommentText(bodyText: table.rows[row][column], size: size).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }.padding(.horizontal, size * 1.3).padding(.vertical, size * 1.1).frame(maxWidth: .infinity, alignment: .leading)
            .background(.primary.opacity(0.02), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.primary.opacity(0.1), lineWidth: 0.8))
            .overlay(alignment: .topTrailing) {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(table.source, forType: .string)
                } label: { Icon("doc.on.doc") }
                    .buttonStyle(.hover).foregroundStyle(.secondary).help("Copy table as Markdown")
                    .padding(8).opacity(hovered ? 1 : 0)
            }
            .onHover { hovered = $0 }
            .padding(.vertical, 4)
    }

    private func alignment(_ column: Int) -> HorizontalAlignment {
        guard column < table.sides.count else { return .leading }
        switch table.sides[column] {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }
}
