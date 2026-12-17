import SwiftUI

package struct CommentText: View {
    @State private var hovered = false
    let bodyText: String
    package init(bodyText: String) { self.bodyText = bodyText }
    private var text: AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        var text = (try? AttributedString(markdown: bodyText, options: options)) ?? AttributedString(bodyText)
        for run in text.runs where run.inlinePresentationIntent?.contains(.code) == true {
            text[run.range].backgroundColor = Color.primary.opacity(0.07)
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
                if lines[i].code {
                    HStack(alignment: .top, spacing: 10) {
                        Text(verbatim: line).font(.code((interfaceSize ?? size) * 11.5 / 13))
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(line, forType: .string)
                        } label: { Image(systemName: "doc.on.doc") }
                            .buttonStyle(.plain).foregroundStyle(.secondary).help("Copy code")
                    }.padding(14).background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 7))
                        .padding(.vertical, 4)
                } else if let heading = line.firstMatch(of: #/^#{1,6}\s+(.+)/#) {
                    CommentText(bodyText: String(heading.1)).font(family.font(size: (interfaceSize ?? size) * 16 / 13, weight: .semibold))
                        .padding(.top, i == 0 ? 0 : 9)
                } else if line == "---" || line == "***" {
                    Divider()
                } else if let item = line.firstMatch(of: #/^[-*] (?:\[([xX ])\] )?(.+)/#) {
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        if let mark = item.1 {
                            Image(systemName: mark == " " ? "square" : "checkmark.square.fill").foregroundStyle(.secondary)
                        } else { Text("•").foregroundStyle(.secondary) }
                        CommentText(bodyText: String(item.2))
                    }
                } else {
                    CommentText(bodyText: line)
                }
            }
        }.uiFont(size: size).textSelection(.enabled)
    }

    private var blocks: [(text: String, code: Bool)] {
        var result: [(String, Bool)] = []
        var fence: String?
        var code: [String] = []
        for raw in markdown.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if let marker = fence {
                if line == marker {
                    result.append((code.joined(separator: "\n"), true))
                    code.removeAll()
                    fence = nil
                } else { code.append(String(raw)) }
            } else if line.hasPrefix("```") || line.hasPrefix("~~~") {
                fence = String(line.prefix(while: { $0 == line.first }))
            } else if !line.isEmpty {
                result.append((line, false))
            }
        }
        if !code.isEmpty { result.append((code.joined(separator: "\n"), true)) }
        return result
    }
}
