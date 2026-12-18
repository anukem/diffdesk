import Foundation

package struct DiscussionFeed {
    package struct Issue: Identifiable {
        package let id, title: String
    }

    package private(set) var conversation: [ThreadInfo.Comment] = []
    package private(set) var activity: [ThreadInfo.Comment] = []
    package private(set) var issues: [Issue] = []

    package init(_ comments: [ThreadInfo.Comment], reviews: [ReviewPost]? = nil) {
        var all = comments
        for review in reviews ?? [] {
            guard let body = review.body, !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  let id = review.id else { continue }
            all.append(ThreadInfo.Comment(id: id, body: body, author: review.author, createdAt: review.submittedAt,
                                          viewerCanDelete: false, reactionGroups: nil, reviewState: review.state))
        }
        for comment in all.sorted(by: { ($0.createdAt ?? "") < ($1.createdAt ?? "") }) {
            let body = comment.body
            let login = comment.author?.login.lowercased().replacingOccurrences(of: "[bot]", with: "")
            let linear = login == "linear-code" || body.contains("<!-- linear-linkback -->")
            // Graphite also publishes stack summaries under the PR author's login.
            let stack = body.contains("This stack of pull requests is managed by") && body.contains("graphite.dev/")
            if linear || stack || login == "graphite-app" {
                activity.append(comment)
            } else {
                conversation.append(comment)
            }
            for match in body.matches(of: #/(?i)https:\/\/linear\.app\/[^\/\s"]+\/issue\/([a-z][a-z0-9]*-\d+)\b[^"'\s<>)]*/#) {
                let id = match.1.uppercased()
                guard !issues.contains(where: { $0.id == id }) else { continue }
                let after = body[match.range.upperBound...]
                let label = after.prefixMatch(of: #/^[^>]*>([^<]*)<\/a>/#).map { String($0.1) } ?? ""
                let title = label.hasPrefix(id) ? String(label.dropFirst(id.count)) : label
                issues.append(Issue(id: id, title: title.trimmingCharacters(in: .whitespacesAndNewlines)))
            }
        }
    }
}
