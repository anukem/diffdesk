import DiffdeskCore
import DiffdeskDesign
import Foundation

func comment(_ body: String, login: String = "devin-ai-integration[bot]") -> ThreadInfo.Comment {
    let fields: [String: Any] = ["id": "c1", "author": ["login": login], "body": body]
    do { return try JSONDecoder().decode(ThreadInfo.Comment.self, from: JSONSerialization.data(withJSONObject: fields)) }
    catch { preconditionFailure("fixture: \(error)") }
}

func testThreadPreviewExtraction() {
    precondition(ThreadPreview.title(nil) == "View discussion", "missing comments fall back")
    let body = """
    🔴 **Missing payday before account creation**

    Before plan account creation, `getEmployeeEstimates` ignores the configured calendar when counting remaining paydays. [More](https://example.com) details follow.
    """
    let first = comment(body)
    precondition(ThreadPreview.title(first) == "Missing payday before account creation", "title strips the marker and bold markup, got: \(ThreadPreview.title(first))")
    let detail = ThreadPreview.detail(first)
    precondition(detail.hasPrefix("Before plan account creation, getEmployeeEstimates ignores"), "detail starts with the body words, got: \(detail)")
    precondition(detail.hasSuffix("…"), "detail is capped with an ellipsis, got: \(detail)")
    precondition(!detail.contains("`") && !detail.contains("**"), "detail has no markup, got: \(detail)")

    let short = comment("🟡 **Small thing**\n\nOne line body.")
    precondition(ThreadPreview.detail(short) == "One line body.", "short bodies are not truncated, got: \(ThreadPreview.detail(short))")
    precondition(ThreadPreview.title(short) == "Small thing", "title, got: \(ThreadPreview.title(short))")

    let plainComment = comment("Can we keep the selection when switching tabs?", login: "avery")
    precondition(ThreadPreview.title(plainComment) == "Can we keep the selection when switching tabs?", "human comments keep their first line, got: \(ThreadPreview.title(plainComment))")
    precondition(ThreadPreview.detail(plainComment) == "", "single-line comments have no detail, got: \(ThreadPreview.detail(plainComment))")

    let noMarker = comment(body, login: "avery")
    precondition(ThreadPreview.title(noMarker) == "Missing payday before account creation", "the marker is stripped wherever it appears, got: \(ThreadPreview.title(noMarker))")

    precondition(DiscussionBody.severity(body) != nil, "severity detected for the dotted body")
    precondition(DiscussionBody.severity("plain text") == nil, "no severity for plain text")
}
