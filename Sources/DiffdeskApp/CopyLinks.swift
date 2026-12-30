import AppKit
import DiffdeskCore

/// Copies pull requests as Slack-style links. Slack reads the HTML flavor and renders
/// linked titles with inline code counts; plain-text targets receive the Markdown.
enum CopyLinks {
    static func copy(_ pulls: [Pull]) {
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(PullLink.markdown(pulls), forType: .string)
        board.setString(PullLink.html(pulls), forType: .html)
    }
}
