import Foundation

/// Sidebar list filtering for the review queue. Authors and check categories start visible:
/// hiding one removes it, so newly appearing authors and states show without opt-in.
package struct ReviewFilter: Equatable {
    package var search = ""
    package var hiddenAuthors: Set<String> = []
    /// Hidden check categories: passing, failing, pending or none.
    package var hiddenChecks: Set<String> = []
    package var hideDrafts = false
    package init() {}

    package var active: Bool {
        !search.isEmpty || !hiddenAuthors.isEmpty || !hiddenChecks.isEmpty || hideDrafts
    }

    package static func checkCategory(_ checks: String?) -> String {
        switch checks {
        case "SUCCESS": return "passing"
        case "FAILURE", "ERROR": return "failing"
        case nil: return "none"
        default: return "pending"
        }
    }

    package func includes(_ pull: Pull, checks: String?) -> Bool {
        if hideDrafts && pull.isDraft { return false }
        if hiddenAuthors.contains(pull.author?.login ?? "Unknown author") { return false }
        if hiddenChecks.contains(ReviewFilter.checkCategory(checks)) { return false }
        let words = search.split(whereSeparator: \.isWhitespace)
        let haystack = "\(pull.title) \(pull.headRefName) \(pull.author?.login ?? "") \(pull.number)"
        return words.allSatisfy { haystack.localizedCaseInsensitiveContains($0) }
    }

    package func apply(_ pulls: [Pull], statuses: [String: PullStatus]) -> [Pull] {
        guard active else { return pulls }
        return pulls.filter { includes($0, checks: statuses[$0.url]?.checks) }
    }
}
