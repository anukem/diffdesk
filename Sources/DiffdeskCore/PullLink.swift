import Foundation

/// Slack-style link text for one or more pull requests, in HTML and Markdown, for the clipboard.
/// Slack reads the HTML flavor; plain-text targets get the Markdown.
package enum PullLink {
    /// `[#102 feat: add retry button](https://github.com/org/repo/pull/102) `+96/-4``
    package static func markdown(_ pulls: [Pull]) -> String {
        pulls.map { pull in
            "[#\(pull.number) \(pull.title)](\(pull.url))\(counts(pull))"
        }.joined(separator: "\n")
    }

    /// `<a href="…">#102 feat: add retry button</a> <code>+96/-4</code>`
    package static func html(_ pulls: [Pull]) -> String {
        pulls.map { pull in
            let code = counts(pull).trimmingCharacters(in: .whitespaces)
                .replacingOccurrences(of: "`", with: "")
            let suffix = code.isEmpty ? "" : " <code>\(code)</code>"
            return "<a href=\"\(escape(pull.url))\">#\(pull.number) \(escape(pull.title))</a>\(suffix)"
        }.joined(separator: "<br>")
    }

    private static func counts(_ pull: Pull) -> String {
        guard let added = pull.additions, let removed = pull.deletions else { return "" }
        return " `+\(added)/-\(removed)`"
    }

    private static func escape(_ value: String) -> String {
        value.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
