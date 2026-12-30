import Foundation

package func command(_ tool: String, _ arguments: [String], root: String, input: Data? = nil) throws -> String {
    let task = Process(), output = Pipe()
    task.executableURL = URL(filePath: "/usr/bin/env")
    task.arguments = [tool] + arguments
    task.currentDirectoryURL = URL(filePath: root)
    task.standardOutput = output
    task.standardInput = FileHandle.nullDevice
    let temp = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? FileManager.default.removeItem(at: temp) }
    if let input {
        let url = temp.appending(path: "input")
        try input.write(to: url)
        task.standardInput = try FileHandle(forReadingFrom: url)
    }
    let log = temp.appending(path: "error")
    try Data().write(to: log)
    task.standardError = try FileHandle(forWritingTo: log)
    try task.run()
    let data = output.fileHandleForReading.readDataToEndOfFile()
    task.waitUntilExit()
    guard task.terminationStatus == 0 else {
        let detail = try String(contentsOf: log, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        // Claude print mode returns errors such as expired login on stdout.
        if tool == "claude" {
            let message = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            if !message.isEmpty { throw Failure(message) }
        }
        throw Failure(detail.isEmpty ? "\(tool) failed (\(task.terminationStatus))" : detail)
    }
    return String(decoding: data, as: UTF8.self)
}

package struct Pull: Codable, Identifiable, Equatable {
    package let number: Int
    package let title, url, state, headRefName, baseRefName, updatedAt: String
    package let reviewDecision, body, mergeStateStatus: String?
    /// The reviewed commit. Mutable only so a status refresh can keep the pinned revision.
    package var headRefOid, baseRefOid: String?
    package let author: ThreadInfo.Comment.Author?
    package let createdAt: String?
    package let comments: [ThreadInfo.Comment]?
    package let isDraft: Bool
    /// Mutable so a quick listing, which has no reviews, can keep the ones already read.
    package var reviews: [ReviewPost]?
    package let isCrossRepository: Bool?
    package let additions, deletions: Int?
    package struct ReviewRequest: Codable, Equatable { package let login, name, slug: String? }
    package let reviewRequests: [ReviewRequest]?
    package struct Check: Codable, Equatable {
        package let name, context, conclusion, status, state: String?
        package var label: String { "\(name ?? context ?? "Check"): \(conclusion?.isEmpty == false ? conclusion! : status ?? state ?? "Pending")" }
    }
    package let statusCheckRollup: [Check]?
    package var id: Int { number }
    package var displayTitle: String {
        guard let prefix = title.prefixMatch(of: #/^(?:feat|fix|chore|docs|refactor|test|perf|build|ci|style|revert)(?:\([^)]+\))?!?:\s+/#),
              prefix.range.upperBound < title.endIndex else { return title }
        let subject = title[prefix.range.upperBound...]
        return subject.prefix(1).uppercased() + subject.dropFirst()
    }

    package var descriptionMarkdown: String {
        // Devin adds marked blocks to a description: a banner, a review badge. They are not part of what the author wrote.
        (body ?? "").replacing(#/(?s)<!--\s*(devin-[\w-]+?)-begin\s*-->.*?<!--\s*\1-end\s*-->/#, with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    /// Whether the pull request is approved or has changes requested. GitHub's own decision is blank when the
    /// base branch requires no review, as in the middle of a stack, so each reviewer's latest verdict decides then.
    package var verdict: String? {
        if reviewDecision == "APPROVED" || reviewDecision == "CHANGES_REQUESTED" { return reviewDecision }
        var latest: [String: String] = [:]
        for review in (reviews ?? []).sorted(by: { ($0.submittedAt ?? "") < ($1.submittedAt ?? "") }) {
            guard let who = review.author?.login, let state = review.state else { continue }
            if state == "APPROVED" || state == "CHANGES_REQUESTED" { latest[who] = state }
            if state == "DISMISSED" { latest[who] = nil }
        }
        if latest.values.contains("CHANGES_REQUESTED") { return "CHANGES_REQUESTED" }
        return latest.values.contains("APPROVED") ? "APPROVED" : nil
    }
    package var group: String {
        switch state {
        case "MERGED": "Merged"
        case "CLOSED": "Closed"
        default: isDraft ? "Draft" : mergeStateStatus == "CLEAN" && reviewDecision == "APPROVED" ? "Ready to merge" : reviewDecision?.isEmpty == false ? "In review" : "Open"
        }
    }
    package var issue: String? {
        (title + " " + headRefName + " " + (body ?? "")).firstMatch(of: #/\bENG-\d+\b/#).map { String($0.output) }
    }
    package var repo: String { url.components(separatedBy: "/").dropFirst(3).prefix(2).joined(separator: "/") }
    package var graphiteURL: String { "https://app.graphite.dev/github/pr/\(repo)/\(number)" }
}

/// A submitted review's summary, which GitHub shows in the conversation. Without it,
/// replies to a review read as context-free comments.
package struct ReviewPost: Codable, Equatable {
    package let id, body, state, submittedAt: String?
    package let author: ThreadInfo.Comment.Author?
}

package struct ThreadInfo: Codable, Identifiable, Equatable {
    package let id, path: String
    package let line, originalLine, startLine, originalStartLine: Int?
    package let diffSide: String
    package var lineLabel: String {
        let end = line ?? originalLine ?? 0
        guard let first = startLine ?? originalStartLine, first != end else { return "\(end)" }
        return "\(first)–\(end)"
    }
    package func matches(_ row: Row) -> Bool {
        guard !isOutdated, let line else { return false }
        return diffSide == "LEFT" ? row.old == line : row.new == line
    }
    package let isResolved, isOutdated: Bool
    package struct Comment: Codable, Identifiable, Equatable {
        package struct Author: Codable, Equatable { package let login: String }
        package let id, body: String
        package let author: Author?
        package let createdAt: String?
        /// Missing in threads cached before deletion was supported.
        package let viewerCanDelete: Bool?
        package struct Reaction: Codable, Equatable {
            package struct Count: Codable, Equatable { package let totalCount: Int }
            package let content: String
            package let viewerHasReacted: Bool
            package let reactors: Count

            private enum Keys: String, CodingKey { case content, viewerHasReacted, reactors, users }

            /// `gh pr view` reports the count as `users` and omits `viewerHasReacted`. Review threads use GraphQL names.
            package init(from decoder: Decoder) throws {
                let values = try decoder.container(keyedBy: Keys.self)
                content = try values.decode(String.self, forKey: .content)
                viewerHasReacted = try values.decodeIfPresent(Bool.self, forKey: .viewerHasReacted) ?? false
                reactors = try values.decodeIfPresent(Count.self, forKey: .reactors)
                    ?? values.decodeIfPresent(Count.self, forKey: .users) ?? Count(totalCount: 0)
            }

            package func encode(to encoder: Encoder) throws {
                var values = encoder.container(keyedBy: Keys.self)
                try values.encode(content, forKey: .content)
                try values.encode(viewerHasReacted, forKey: .viewerHasReacted)
                try values.encode(reactors, forKey: .reactors)
            }
            package static let emoji = [
                "THUMBS_UP": "👍", "THUMBS_DOWN": "👎", "LAUGH": "😄", "HOORAY": "🎉",
                "CONFUSED": "😕", "HEART": "❤️", "ROCKET": "🚀", "EYES": "👀"
            ]
            package static let order = ["THUMBS_UP", "THUMBS_DOWN", "LAUGH", "HOORAY", "CONFUSED", "HEART", "ROCKET", "EYES"]
        }
        package let reactionGroups: [Reaction]?
        /// Set when this entry is a review summary rather than an issue comment: APPROVED, CHANGES_REQUESTED, …
        package var reviewState: String?
        package var isDevin: Bool {
            author?.login == "devin-ai-integration" || author?.login == "devin-ai-integration[bot]"
        }
        package var displayBody: String {
            guard isDevin else { return body }
            let text = body
                .replacing(#/(?s)<!--\s*devin-review-comment\b.*?-->/#, with: "")
                .replacing(#/(?s)<!--\s*devin-review-badge-begin\s*-->.*?<!--\s*devin-review-badge-end\s*-->/#, with: "")
                .replacing(#/\s*---\s*\*?Was this helpful\? React with [^\n]+to provide feedback\.\*?\s*$/#, with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? body : text
        }
    }
    package struct Comments: Codable, Equatable { package let nodes: [Comment] }
    package let comments: Comments
}

package struct ReviewQueue: Codable {
    package let direct: [Pull]
    package let teams: [Pull]
    /// Open pull requests you have already reviewed. A new direct request moves one back to `direct`.
    package let reviewed: [Pull]

    package init(direct: [Pull], combined: [Pull], reviewed: [Pull] = []) {
        self.direct = direct
        let personal = Set(direct.map(\.url))
        self.reviewed = reviewed.filter { !personal.contains($0.url) }
        let done = Set(reviewed.map(\.url))
        teams = combined.filter { !personal.contains($0.url) && !done.contains($0.url) }
    }

    /// The queue after you review a waiting pull request, before GitHub's search catches up.
    package func reviewing(_ url: String) -> ReviewQueue {
        guard let pull = (direct + teams).first(where: { $0.url == url }) else { return self }
        return ReviewQueue(direct: direct.filter { $0.url != url }, combined: teams, reviewed: [pull] + reviewed)
    }
}

/// What the inbox needs beyond the list query. GitHub times out when asked for every check of 100 PRs.
package struct PullStatus: Codable, Equatable {
    /// The rolled-up check state: SUCCESS, FAILURE, ERROR, PENDING or EXPECTED.
    package let checks: String?
    /// A person, not a bot, has reviewed.
    package let reviewed: Bool
    package init(checks: String?, reviewed: Bool) {
        self.checks = checks
        self.reviewed = reviewed
    }
}

package struct Remote {
    package let root: String
    package init(_ root: String) { self.root = root }
    private let fields = "number,title,url,state,headRefName,baseRefName,updatedAt,author,reviewDecision,isDraft,isCrossRepository,additions,deletions"

    package func read<T: Decodable>(_ args: [String]) throws -> T {
        let result = try gh(args)
        return try JSONDecoder().decode(T.self, from: Data(result.utf8))
    }
    /// Runs a read-only gh query, retrying once when GitHub's edge answers 5xx. Search-backed
    /// queries hit that often enough, and a refresh fires several at once, that one retry
    /// hides most of the failures. Only reads go through here, so a retry cannot repeat a write.
    private func gh(_ args: [String]) throws -> String {
        do {
            return try command("gh", args, root: root)
        } catch let error as Failure where error.errorDescription?.contains("HTTP 5") == true {
            Thread.sleep(forTimeInterval: 2)
            return try command("gh", args, root: root)
        }
    }
    package func reviewQueue() async throws -> ReviewQueue {
        // A busy team can fill the combined result before any direct requests appear.
        async let direct = inbox("Direct")
        async let combined = inbox("To review")
        async let reviewed = inbox("Reviewed")
        return try await ReviewQueue(direct: direct, combined: combined, reviewed: reviewed)
    }
    package static func recentFirst(_ pulls: [Pull]) -> [Pull] {
        pulls.sorted { $0.updatedAt > $1.updatedAt }
    }
    package struct AuthorGroup: Equatable {
        package let author: String
        package let pulls: [Pull]
    }
    /// Newest activity first within each group, groups ordered by their newest pull request.
    package static func authorGroups(_ pulls: [Pull]) -> [AuthorGroup] {
        var order: [String] = []
        var grouped: [String: [Pull]] = [:]
        for pull in recentFirst(pulls) {
            let author = pull.author?.login ?? "Unknown author"
            if grouped[author] == nil { order.append(author) }
            grouped[author, default: []].append(pull)
        }
        return order.map { AuthorGroup(author: $0, pulls: grouped[$0] ?? []) }
    }
    package func inbox(_ filter: String) throws -> [Pull] {
        let requests = ["Direct", "To review", "Reviewed"].contains(filter)
        var args = ["pr", "list", "--state", requests ? "open" : "all", "--limit", "100", "--json", fields + ",mergeStateStatus"]
        switch filter {
        case "Created": args += ["--author", "@me"]
        case "Direct": args += ["--search", "user-review-requested:@me"]
        case "To review": args += ["--search", "review-requested:@me"]
        case "Reviewed": args += ["--search", "reviewed-by:@me -author:@me"]
        default: break
        }
        let list = Remote.recentFirst(try read(args))
        guard ["Created", "Direct", "To review"].contains(filter) else { return list }
        // Filtered queries read the search index, which can lag minutes behind creation. The unfiltered
        // listing is live, so it supplies pull requests the index has not caught up with yet.
        guard let me = login,
              let fresh: [Pull] = try? read(["pr", "list", "--state", "open", "--limit", "100", "--json", fields + ",mergeStateStatus,reviewRequests"]) else { return list }
        return Remote.merged(list, fresh: fresh, filter: filter, me: me)
    }
    /// Adds live pull requests missing from a search-backed listing: yours for Created, or
    /// ones requesting your review for the request filters.
    package static func merged(_ list: [Pull], fresh: [Pull], filter: String, me: String) -> [Pull] {
        let known = Set(list.map(\.url))
        let missing = fresh.filter { pull in
            guard !known.contains(pull.url) else { return false }
            if filter == "Created" { return pull.author?.login == me }
            return pull.reviewRequests?.contains { $0.login == me } == true
        }
        return recentFirst(list + missing)
    }
    private static var cachedLogin: String?
    private var login: String? {
        if let cached = Remote.cachedLogin { return cached }
        guard let output = try? gh(["api", "user", "--jq", ".login"]) else { return nil }
        let found = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if !found.isEmpty { Remote.cachedLogin = found }
        return found.isEmpty ? nil : found
    }
    /// Check state and human reviews for open pull requests, keyed by URL.
    package func statuses(_ pulls: [Pull]) throws -> [String: PullStatus] {
        var result: [String: PullStatus] = [:]
        for (repo, list) in Dictionary(grouping: pulls.filter { $0.state == "OPEN" }, by: \.repo) {
            let name = repo.split(separator: "/")
            guard name.count == 2 else { continue }
            for start in stride(from: 0, to: list.count, by: 50) {
                let batch = list[start..<min(start + 50, list.count)]
                let fields = batch.map {
                    "p\($0.number):pullRequest(number:\($0.number)){commits(last:1){nodes{commit{statusCheckRollup{state}}}} latestReviews(first:20){nodes{author{__typename}}}}"
                }.joined(separator: " ")
                let query = "query($owner:String!,$name:String!){repository(owner:$owner,name:$name){\(fields)}}"
                let output = try gh(["api", "graphql", "-f", "query=\(query)", "-f", "owner=\(name[0])", "-f", "name=\(name[1])"])
                let found = Remote.statuses(from: Data(output.utf8))
                for pull in batch { result[pull.url] = found[pull.number] }
            }
        }
        return result
    }

    package static func statuses(from data: Data) -> [Int: PullStatus] {
        struct Response: Decodable {
            struct Entry: Decodable {
                struct Commits: Decodable {
                    struct Node: Decodable {
                        struct Commit: Decodable {
                            struct Rollup: Decodable { let state: String }
                            let statusCheckRollup: Rollup?
                        }
                        let commit: Commit
                    }
                    let nodes: [Node]
                }
                struct Reviews: Decodable {
                    struct Node: Decodable {
                        struct Author: Decodable { let __typename: String }
                        let author: Author?
                    }
                    let nodes: [Node]
                }
                let commits: Commits
                let latestReviews: Reviews
            }
            struct Body: Decodable { let repository: [String: Entry?] }
            let data: Body
        }
        guard let response = try? JSONDecoder().decode(Response.self, from: data) else { return [:] }
        var result: [Int: PullStatus] = [:]
        for (key, entry) in response.data.repository {
            guard let entry, let number = Int(key.dropFirst()) else { continue }
            result[number] = PullStatus(checks: entry.commits.nodes.first?.commit.statusCheckRollup?.state,
                                        reviewed: entry.latestReviews.nodes.contains { $0.author?.__typename == "User" })
        }
        return result
    }

    package func detail(_ number: Int) throws -> Pull {
        try read(["pr", "view", "\(number)", "--json", fields + ",body,headRefOid,baseRefOid,statusCheckRollup,mergeStateStatus,createdAt,comments,reviews"])
    }
    /// A pull request's revision and diff, fetched but not yet written to a session.
    package struct Prepared {
        package let source: Source
        package let patch: String
        package func session(options: Options = Options()) throws -> Session {
            try Session(source: source, options: options, patch: patch)
        }
    }

    package func session(_ number: Int, options: Options = Options(), listing: Pull? = nil, expectedURL: String? = nil) throws -> Session {
        try prepare(number, listing: listing, expectedURL: expectedURL).session(options: options)
    }

    /// Does the slow part of opening a pull request: its details, any missing commits, and the diff.
    /// `latest` skips the saved details, to pick up commits pushed since they were read.
    package func prepare(_ number: Int, listing: Pull? = nil, expectedURL: String? = nil, cache: ReviewCache? = nil,
                         latest: Bool = false) throws -> Prepared {
        let cache = cache ?? ReviewCache(root: root)
        let key = "pr-\(number)"
        let pull: Pull
        if !latest, let cached: Pull = cache?.read(key, maxAge: 120),
           listing == nil || (listing?.url == cached.url && listing?.updatedAt == cached.updatedAt) {
            pull = cached
        } else {
            pull = try detail(number)
            cache?.save(pull, as: key)
        }
        if let expected = expectedURL ?? listing?.url, pull.url != expected {
            throw Failure("Run from the PR's repository")
        }
        guard let base = pull.baseRefOid, let head = pull.headRefOid else { throw Failure("Missing PR revision") }
        var source = Source()
        source.repoRoot = root
        source.workingDirectory = root
        source.range = "\(base)...\(head)"
        source.pull = pull
        for sha in [base, head] where (try? git(["cat-file", "-e", sha], in: root)) == nil {
            let origin = try git(["remote","get-url","origin"], in: root).trimmingCharacters(in: .newlines)
            let matches = ["git@github.com:", "https://github.com/", "ssh://git@github.com/"].contains { prefix in
                origin == prefix + pull.repo || origin == prefix + pull.repo + ".git"
            }
            let url = matches ? "origin" : "https://github.com/\(pull.repo).git"
            _ = try command("git", ["fetch", "--no-tags", "--no-write-fetch-head", url, sha], root: root)
        }
        return Prepared(source: source, patch: try source.diff())
    }
    package func threads(_ pull: Pull) throws -> [ThreadInfo] {
        let query = """
        query($owner:String!,$repo:String!,$number:Int!,$endCursor:String){
          repository(owner:$owner,name:$repo){pullRequest(number:$number){
            reviewThreads(first:100,after:$endCursor){pageInfo{hasNextPage endCursor}
              nodes{id path line originalLine startLine originalStartLine diffSide isResolved isOutdated comments(first:100){nodes{id body createdAt viewerCanDelete author{login} reactionGroups{content viewerHasReacted reactors{totalCount}}}}}
            }
          }}
        }
        """
        let parts = pull.repo.components(separatedBy: "/")
        let result = try gh(["api","graphql","--paginate","-f","query=\(query)","-f","owner=\(parts[0])",
                                        "-f","repo=\(parts[1])","-F","number=\(pull.number)","--jq",".data.repository.pullRequest.reviewThreads.nodes[] | @json"])
        return try result.split(separator: "\n").map { try JSONDecoder().decode(ThreadInfo.self, from: Data($0.utf8)) }
    }
    /// One pull request with the fields the stack list shows. Far quicker than listing the repository.
    package func stackEntry(_ number: Int) throws -> Pull {
        try read(["pr", "view", "\(number)", "--json", fields + ",author,reviews"])
    }
    package func stackCandidates(_ repo: String) throws -> [Pull] {
        try read(["pr", "list", "-R", repo, "--state", "open", "--limit", "5000", "--json", fields + ",author"])
    }
    package func stack(_ pull: Pull) throws -> [Pull] {
        try Self.stack(pull, among: stackCandidates(pull.repo))
    }
    package static func stack(_ pull: Pull, among open: [Pull]) -> [Pull] {
        guard let current = open.first(where: { $0.url == pull.url }), current.isCrossRepository != true else { return [pull] }
        let candidates = open.filter { $0.isCrossRepository != true && $0.repo == pull.repo }.sorted { $0.number < $1.number }
        let parents = Dictionary(grouping: candidates, by: \.headRefName)
        let children = Dictionary(grouping: candidates, by: \.baseRefName)
        var root = current
        var visited = Set<Int>()
        while let matches = parents[root.baseRefName], matches.count == 1, let parent = matches.first {
            guard visited.insert(root.number).inserted else { return [pull] }
            root = parent
        }
        // Traverse from the base so switching to a sibling never renumbers the stack.
        var result = [Pull]()
        var pending = [root]
        visited.removeAll()
        while let node = pending.popLast(), visited.insert(node.number).inserted {
            result.append(node)
            if parents[node.headRefName]?.count == 1 {
                pending.append(contentsOf: (children[node.headRefName] ?? []).reversed())
            }
        }
        return result
    }
    package func graphite() throws -> [String] {
        let log = try command("gt", ["log","--stack","--no-interactive"], root: root)
        return log.matches(of: #/(?m)^[│ ]*[◯◉●] ([^\s]+)/#).map { String($0.1) }
    }
    package func branch(_ name: String, options: Options = Options()) throws -> Session {
        let info = try command("gt", ["info",name,"--no-interactive"], root: root)
        guard let parent = info.firstMatch(of: #/(?m)^Parent: (\S+)/#)?.1 else { throw Failure("No Graphite parent for \(name)") }
        var source = Source()
        source.repoRoot = root
        source.workingDirectory = root
        source.range = "\(parent)...\(name)"
        return try Session(source: source, options: options, patch: source.diff())
    }
}
