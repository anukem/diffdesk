import Foundation
import SwiftUI

package struct DiscussionBody: View {
    package static func severity(_ text: String) -> Color? {
        text.first.flatMap { severities[String($0)] }
    }
    package static func droppingMarker(_ text: String) -> String {
        guard let first = text.first, severities[String(first)] != nil else { return text }
        return String(text.dropFirst()).trimmingCharacters(in: .whitespaces)
    }
    private struct Block {
        let summary: String?
        let markdown: String
        var severity: Color?
    }
    private let blocks: [Block]

    package static let severities: [String: Color] = [
        "🔴": .red, "🟠": .orange, "🟡": .yellow, "🔵": .blue, "🟢": .green, "⚪": .gray
    ]

    package init(_ source: String) {
        var result: [Block] = []
        func append(_ text: String, summary: String? = nil) {
            var markdown = text.trimmingCharacters(in: .whitespacesAndNewlines)
            var severity: Color?
            if let first = markdown.first, let color = Self.severities[String(first)] {
                severity = color
                markdown = markdown.dropFirst().trimmingCharacters(in: .whitespaces)
                // The marker belongs to the title line only, so the rest aligns with other blocks.
                if let end = markdown.firstIndex(where: \.isNewline) {
                    result.append(Block(summary: nil, markdown: String(markdown[..<end]), severity: color))
                    severity = nil
                    markdown = markdown[end...].trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
            if !markdown.isEmpty || summary != nil {
                result.append(Block(summary: summary?.trimmingCharacters(in: .whitespacesAndNewlines), markdown: markdown, severity: severity))
            }
        }
        let text = Self.markdown(source)
        var start = text.startIndex
        for match in text.matches(of: #/(?is)<details\b[^>]*>\s*<summary>(.*?)<\/summary>(.*?)<\/details>/#) {
            append(String(text[start..<match.range.lowerBound]))
            append(String(match.2), summary: String(match.1))
            start = match.range.upperBound
        }
        append(String(text[start...]))
        blocks = result
    }

    package var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(blocks.indices, id: \.self) { index in
                let block = blocks[index]
                if let summary = block.summary {
                    Fold(summary: summary, markdown: block.markdown)
                } else if let severity = block.severity {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Circle().fill(severity).frame(width: 6, height: 6)
                        DescriptionText(markdown: block.markdown)
                    }
                } else {
                    DescriptionText(markdown: block.markdown)
                }
            }
        }
    }

    private struct Fold: View {
        let summary, markdown: String
        @State private var open = false
        var body: some View {
            VStack(alignment: .leading, spacing: 5) {
                Button { open.toggle() } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Icon("chevron.right").fontWeight(.semibold)
                            .rotationEffect(.degrees(open ? 90 : 0))
                        CommentText(bodyText: summary).uiFont(size: 12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }.foregroundStyle(.secondary).contentShape(Rectangle())
                }.buttonStyle(.hover)
                if open {
                    DescriptionText(markdown: markdown)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 14)
                }
            }
        }
    }

    private static func markdown(_ source: String) -> String {
        guard source.contains(#/(?i)<!--|<(?:a|img|details|p|br|strong|b|i|em|pre|code|h[1-6]|div|ul|ol|blockquote)\b/#) else { return source }
        // Tidy collapses whitespace. Preserve Markdown code, autolinks and line breaks.
        var literals: [String] = []
        let token = UUID().uuidString
        let protected = source.replacing(#/(?s)```.*?```|~~~.*?~~~|`[^`\n]*`|<https?:\/\/[^>\s]+>/#) {
            literals.append(String($0.0))
            return "\(token):\(literals.count);"
        }
        // macOS HTML Tidy drops HTML5 details and summary tags.
        let html = protected
            .replacing(#/(?i)<(details|summary)\b[^>]*>/#) { "<div class=\"\($0.1.lowercased())\">" }
            .replacing(#/(?i)<\/(details|summary)>/#, with: "</div>")
            .replacing(#/\R/#, with: "<br/>")
        guard let doc = try? XMLDocument(xmlString: "<html><body>\(html)</body></html>",
                                         options: [.documentTidyHTML, .nodeLoadExternalEntitiesNever]),
              let body = doc.rootElement()?.elements(forName: "body").first else { return source }
        var result = render(body)
        for (index, literal) in literals.enumerated() {
            result = result.replacingOccurrences(of: "\(token):\(index + 1);", with: literal)
        }
        return result
    }

    private static func render(_ node: XMLNode) -> String {
        if node.kind == .text { return node.stringValue ?? "" }
        guard let element = node as? XMLElement, let name = element.name else { return "" }
        let content = (element.children ?? []).map(render).joined()
        switch name {
        case "script", "style", "iframe": return ""
        case "div":
            if let tag = element.attribute(forName: "class")?.stringValue, tag == "summary" || tag == "details" {
                return "<\(tag)>\(content)</\(tag)>"
            }
            return "\n\(content)\n"
        case "p", "blockquote": return "\n\(content)\n"
        case "br": return "\n"
        case "li": return "\n- \(content)\n"
        case "b", "strong": return "**\(content)**"
        case "em", "i": return "*\(content)*"
        case "code": return "`\(content)`"
        case "pre": return "\n```\n\(content)\n```\n"
        case "h1", "h2", "h3", "h4", "h5", "h6":
            return content.isEmpty ? "" : "\n### \(content)\n"
        case "img": return element.attribute(forName: "alt")?.stringValue ?? ""
        case "a":
            guard !content.isEmpty, let href = element.attribute(forName: "href")?.stringValue,
                  let url = URL(string: href), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return content }
            return "[\(content)](<\(url.absoluteString)>)"
        default: return content
        }
    }
}
