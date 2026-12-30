import DiffdeskAppCore
import DiffdeskCore
import DiffdeskDesign
import Foundation
import SwiftUI

@main
enum DiffTests {
    static func main() async throws {
        try await testLinear()
        try testReviewers()
        try testDiscussion()
        testStatuses()
        try testReactions()
        try testStack()
        try testRecentFirst()
        try testPullLink()
        try testGitHubRetry()
        try testReferenceNavigation()
        try testPatch()
        try testSession()
        try testGit()
        try testAliases()
        testCases()
        testReadingOrder()
        testClaudeStream()
        testPairs()
        testMarkdownTable()
        testMovedNotes()
        testReviewerCandidates()
        try testVerdict()
        testChangeDigest()
        try testDependencies()
        testHighlights()
        testProto()
        testDelimiters()
        testThreadPreviewExtraction()
        print("Passed patch, session, Git, symbol and highlight checks")
        if CommandLine.arguments.count == 3, let number = Int(CommandLine.arguments[2]) {
            let remote = Remote(CommandLine.arguments[1])
            if let prepared = try? remote.prepare(number) {
                let files = Source.readingOrder(Change.parse(prepared.patch))
                for file in files { print((file.isTest ? "test  " : "code  ") + file.path) }
            }
            let pr = try remote.detail(number)
            let threads = try remote.threads(pr)
            let inbox = try remote.inbox("Created")
            let stack = try remote.stack(pr)
            precondition(stack.contains { $0.id == number })
            print("Read \(pr.repo)#\(number): \(threads.count) threads, \(inbox.count) created, \(stack.count) in stack")
        }
    }

    static func testReactions() throws {
        // `gh pr view` and the review thread query describe reactions differently.
        let comments = try JSONDecoder().decode([ThreadInfo.Comment].self, from: Data("""
        [{"id":"a","body":"","reactionGroups":[{"content":"EYES","users":{"totalCount":2}}]},
         {"id":"b","body":"","reactionGroups":[{"content":"HEART","viewerHasReacted":true,"reactors":{"totalCount":1}}]},
         {"id":"c","body":""}]
        """.utf8))
        let groups = comments.map { $0.reactionGroups?.first }
        precondition(groups[0]?.reactors.totalCount == 2 && groups[0]?.viewerHasReacted == false)
        precondition(groups[1]?.reactors.totalCount == 1 && groups[1]?.viewerHasReacted == true && groups[2] == nil)
        let again = try JSONDecoder().decode([ThreadInfo.Comment].self, from: JSONEncoder().encode(comments))
        precondition(again == comments)
        print("Passed reaction decoding checks")
    }

    static func testStatuses() {
        let found = Remote.statuses(from: Data("""
        {"data":{"repository":{
          "p7":{"commits":{"nodes":[{"commit":{"statusCheckRollup":{"state":"FAILURE"}}}]},
                "latestReviews":{"nodes":[{"author":{"__typename":"Bot"}},{"author":{"__typename":"User"}}]}},
          "p8":{"commits":{"nodes":[{"commit":{"statusCheckRollup":null}}]},
                "latestReviews":{"nodes":[{"author":{"__typename":"Bot"}},{"author":null}]}},
          "p9":null
        }}}
        """.utf8))
        precondition(found == [7: PullStatus(checks: "FAILURE", reviewed: true), 8: PullStatus(checks: nil, reviewed: false)])
        precondition(Remote.statuses(from: Data("not json".utf8)).isEmpty)
        print("Passed pull status parsing checks")
    }

    static func testDiscussion() throws {
        let comments = try JSONDecoder().decode([ThreadInfo.Comment].self, from: Data("""
        [
          {"id":"later","author":{"login":"lee"},"body":"See https://linear.app/org/issue/ENG-12 for details","createdAt":"2026-01-03T00:00:00Z"},
          {"id":"stack","author":{"login":"lee"},"body":"This stack of pull requests is managed by https://graphite.dev/"},
          {"id":"automation","author":{"login":"graphite-app[bot]"},"body":"added a label"},
          {"id":"issue","author":{"login":"linear-code"},"body":"<summary><a href='https://linear.app/org/issue/ENG-12/test'>ENG-12 Test</a></summary>"},
          {"id":"earlier","author":{"login":"sam"},"body":"I reviewed this in https://graphite.dev/","createdAt":"2026-01-01T00:00:00Z"}
        ]
        """.utf8))
        let feed = DiscussionFeed(comments)
        precondition(feed.conversation.map(\.id) == ["earlier", "later"])
        precondition(feed.activity.map(\.id) == ["stack", "automation", "issue"])
        precondition(feed.issues.map(\.id) == ["ENG-12"] && feed.issues.first?.title == "Test")
        print("Passed discussion grouping, ordering and linked issue checks")
    }

    static func testStack() throws {
        func pull(_ number: Int, _ base: String, _ head: String, fork: Bool = false) throws -> Pull {
            try JSONDecoder().decode(Pull.self, from: Data("""
            {"number":\(number),"title":"test","url":"https://github.com/org/project/pull/\(number)",
             "headRefName":"\(head)","baseRefName":"\(base)","state":"OPEN","updatedAt":"",
             "isDraft":false,"isCrossRepository":\(fork)}
            """.utf8))
        }
        let stack = try [pull(10,"main","a"), pull(12,"a","b"), pull(15,"b","c"), pull(13,"a","d")]
        let open = try [pull(20,"main","other"), pull(21,"a","fork",fork:true)] + stack.reversed()
        for current in stack {
            precondition(Remote.stack(current, among: open).map(\.number) == [10,12,15,13])
        }
        for single in open.prefix(2) {
            precondition(Remote.stack(single, among: open).count == 1)
        }
        let cyclic = try [pull(1,"a","b"), pull(2,"b","a")]
        precondition(Remote.stack(cyclic[0], among: cyclic).count == 1)
        let queue = try ReviewQueue(direct: [pull(1,"main","a"), pull(2,"main","b")],
                                    combined: [pull(1,"main","a"), pull(3,"main","c"), pull(4,"main","d")],
                                    reviewed: [pull(2,"main","b"), pull(4,"main","d"), pull(5,"main","e")])
        // A direct request outranks an earlier review; a reviewed team request leaves the team list.
        precondition(queue.direct.map(\.number) == [1,2] && queue.teams.map(\.number) == [3] && queue.reviewed.map(\.number) == [4,5])
        let after = queue.reviewing("https://github.com/org/project/pull/1").reviewing("https://github.com/org/project/pull/3")
        precondition(after.direct.map(\.number) == [2] && after.teams.isEmpty && after.reviewed.map(\.number) == [3,1,4,5])
        precondition(after.reviewing("https://github.com/org/project/pull/9").reviewed.count == 4)
        print("Passed stack ordering, sibling, fork and cycle checks")
    }

    static func testRecentFirst() throws {
        func pull(_ number: Int, _ updatedAt: String, author: String, draft: Bool = false) throws -> Pull {
            try JSONDecoder().decode(Pull.self, from: Data("""
            {"number":\(number),"title":"test","url":"https://github.com/org/project/pull/\(number)",
             "headRefName":"head","baseRefName":"main","state":"OPEN","updatedAt":"\(updatedAt)",
             "author":{"login":"\(author)"},"isDraft":\(draft),"isCrossRepository":false}
            """.utf8))
        }
        let pulls = try [
            pull(1, "2026-12-01T10:00:00Z", author: "sam"),
            pull(2, "2026-12-20T10:00:00Z", author: "lee", draft: true),
            pull(3, "2026-12-10T10:00:00Z", author: "sam")
        ]
        precondition(Remote.recentFirst(pulls).map(\.number) == [2,3,1])
        precondition(pulls[0].author?.login == "sam")
        let groups = Remote.authorGroups(pulls)
        precondition(groups.map(\.author) == ["lee", "sam"])
        precondition(groups[1].pulls.map(\.number) == [3, 1])
        precondition(groups[0].pulls.map(\.number) == [2])
        func requesting(_ number: Int, _ updatedAt: String, json: String) throws -> Pull {
            try JSONDecoder().decode(Pull.self, from: Data("""
            {"number":\(number),"title":"test","url":"https://github.com/org/project/pull/\(number)",
             "headRefName":"head","baseRefName":"main","state":"OPEN","updatedAt":"\(updatedAt)",
             "author":{"login":"sam"},"isDraft":false,"isCrossRepository":false,"reviewRequests":\(json)}
            """.utf8))
        }
        // A just-opened pull request missing from the search-backed list arrives through the live listing.
        let own = try pull(4, "2026-12-21T10:00:00Z", author: "me")
        let mine = try requesting(5, "2026-12-21T09:00:00Z", json: #"[{"login":"me"}]"#)
        let teams = try requesting(6, "2026-12-21T08:00:00Z", json: #"[{"slug":"org/core","name":"Core"}]"#)
        let other = try requesting(7, "2026-12-21T07:00:00Z", json: #"[{"login":"lee"}]"#)
        let fresh = [own, mine, teams, other, pulls[1]]
        precondition(Remote.merged(pulls, fresh: fresh, filter: "Created", me: "me").map(\.number) == [4, 2, 3, 1])
        precondition(Remote.merged(pulls, fresh: fresh, filter: "Direct", me: "me").map(\.number) == [5, 2, 3, 1])
        precondition(Remote.merged(pulls, fresh: fresh, filter: "To review", me: "me").map(\.number) == [5, 2, 3, 1])
        var filter = ReviewFilter()
        precondition(!filter.active)
        precondition(filter.apply(pulls, statuses: [:]).map(\.number) == [1, 2, 3])
        filter.hiddenAuthors = ["sam"]
        precondition(filter.apply(pulls, statuses: [:]).map(\.number) == [2])
        filter.hiddenAuthors = []
        filter.search = "test 3"
        precondition(filter.apply(pulls, statuses: [:]).map(\.number) == [3])
        filter.search = "lee"
        precondition(filter.apply(pulls, statuses: [:]).map(\.number) == [2])
        filter.search = ""
        filter.hiddenChecks = ["failing"]
        let statuses = [pulls[0].url: PullStatus(checks: "FAILURE", reviewed: false),
                        pulls[1].url: PullStatus(checks: "SUCCESS", reviewed: false),
                        pulls[2].url: PullStatus(checks: "PENDING", reviewed: false)]
        precondition(filter.apply(pulls, statuses: statuses).map(\.number) == [2, 3])
        filter.hiddenChecks = ["none"]
        precondition(ReviewFilter.checkCategory(nil) == "none")
        precondition(ReviewFilter.checkCategory("EXPECTED") == "pending")
        filter.hideDrafts = true
        filter.hiddenChecks = []
        precondition(filter.apply(pulls, statuses: statuses).map(\.number) == [1, 3])
        print("Passed inbox sort, author grouping, live merge and review filter checks")
    }

    static func testReviewers() throws {
        let data = Data("""
        {"reviewRequests":[{"login":"Sam"},{"name":"Core","slug":"org/core"}],"reviews":[
          {"author":{"login":"sam"},"state":"APPROVED"},
          {"author":{"login":"jo"},"state":"CHANGES_REQUESTED"},
          {"author":{"login":"jo"},"state":"APPROVED"},
          {"author":{"login":"jo"},"state":"COMMENTED"},
          {"author":{"login":"lee"},"state":"DISMISSED"},
          {"author":{"login":"max"},"state":"CHANGES_REQUESTED"}]}
        """.utf8)
        let rows = try JSONDecoder().decode(Reviewers.self, from: data).entries
        precondition(rows.map(\.name) == ["Sam", "Core", "jo", "lee", "max"])
        precondition(rows[1].team && rows.map(\.status) == [.requested, .requested, .approved, .dismissed, .changes])
        print("Passed reviewer status checks")
    }

    static func testLinear() async throws {
        let tickets = try await Linear.pages { cursor in
            let first = #"{"id":"a","identifier":"A-1","title":"First","url":"https://linear.app/a","state":{"name":"Started"}}"#
            let second = #"{"id":"b","identifier":"A-2","title":"Second","url":"https://linear.app/b","state":{"name":"Done"},"archivedAt":"2026-01-01"}"#
            precondition(cursor == nil || cursor == "next")
            let nodes = cursor == nil ? first : first + "," + second
            return Data("""
            {"data":{"viewer":{"assignedIssues":{"nodes":[\(nodes)],"pageInfo":{"hasNextPage":\(cursor == nil),"endCursor":"next"}}}}}
            """.utf8)
        }
        precondition(tickets.map(\.id) == ["a", "b"] && tickets.last?.archivedAt != nil)
        let ticket = try JSONDecoder().decode(LinearTicket.self, from: Data("""
        {"id":"1","identifier":"A-1","title":"First","state":{"name":"Started"},"comments":{"nodes":[
          {"id":"reply","createdAt":"2026-01-04","body":"Reply","parent":{"id":"first"}},
          {"id":"other","createdAt":"2026-01-02","body":"Separate discussion"},
          {"id":"first","createdAt":"2026-01-01","body":"First post"},
          {"id":"orphan","createdAt":"2026-01-05","body":"Earlier parent","parent":{"id":"missing"}}
        ]}}
        """.utf8))
        precondition(ticket.threads.map { $0.comments.map(\.id) } == [["first", "reply"], ["other"], ["orphan"]])
        let described = try JSONDecoder().decode(LinearTicket.self, from: Data(#"""
        {"id":"c","identifier":"A-3","title":"Third","state":{"name":"Todo"},
         "description":"## Summary\n\nKeep the **selected** tab. See [the doc](https://example.com/doc).\n\n- `fileID` stays"}
        """#.utf8))
        precondition(described.preview == "Keep the selected tab. See the doc. fileID stays", described.preview)
        precondition(ticket.preview.isEmpty || !ticket.preview.contains("\n"))
        print("Passed Linear pagination, duplicate and thread checks")
    }

    static func testHighlights() {
        let files = Change.parse("""
        --- a/main.swift
        +++ b/main.swift
        @@ -1,2 +1 @@
        -performReview()
        -let café = "old"
        +let café = "new"
        @@ -10 +9,2 @@
         context
        +performReview()
        """)
        let highlights = Highlights(files)
        let rows = files[0].hunks[0].rows
        precondition(highlights.moves[rows[0].id]?.new == 10)
        let changed = highlights.words[rows[2].id] ?? []
        precondition(changed.map { (rows[2].text as NSString).substring(with: $0) } == ["new"])
    }

    static func testProto() {
        let palette = SyntaxTheme.classic.palette(dark: false)
        func color(_ line: String, _ token: String, after: Int = 0) -> Color? {
            let painted = Syntax.paint(line, palette: palette)
            guard let found = line.range(of: token) else { return nil }
            let offset = line.distance(from: line.startIndex, to: found.lowerBound)
            let position = painted.characters.index(painted.startIndex, offsetBy: offset)
            for run in painted.runs where run.range.contains(position) { return run.foregroundColor }
            return nil
        }
        precondition(color("message GetWalletResponse {", "message") == palette.keyword)
        precondition(color("service WalletService {", "service") == palette.keyword)
        precondition(color("  repeated string names = 1;", "repeated") == palette.keyword)
        precondition(color("  repeated string names = 1;", "string") == palette.type)
        precondition(color("  int32 count = 2;", "int32") == palette.type)
        precondition(color("  map<string, int32> entries = 3;", "map") == palette.keyword)
        precondition(color("  rpc GetWallet(GetWalletRequest) returns (GetWalletResponse);", "rpc") == palette.keyword)
        precondition(color("  rpc GetWallet(GetWalletRequest) returns (GetWalletResponse);", "returns") == palette.keyword)
        precondition(color("  option java_package = \"com.example\";", "option") == palette.keyword)
        precondition(color("// a comment", "// a comment") == palette.comment)
        // Shared spellings without the proto shape stay uncolored in other languages.
        precondition(color("val total = map(transform)", "map") == palette.function)
        precondition(color("let sizes = map + count", "map") == nil)
        precondition(color("let message = text", "message") == nil)
        precondition(color("let option = fallback", "option") == nil)
        print("Passed proto syntax highlighting checks")
    }

    static func testDelimiters() {
        let file = Change.parse("""
        --- a/main.swift
        +++ b/main.swift
        @@ -1,9 +1,9 @@
         func demo() {
        +let text = "(ignored)"
        +// )
        +let multi = call(
        +  inner(
        +    value
        +  )
        +)
         end
        """)[0]
        let rows = file.hunks[0].rows
        let open = rows.first { $0.text == "let multi = call(" }!
        let close = rows.first { $0.text == ")" }!
        let expected = [
            DelimiterPosition(row: open.id, column: 16),
            DelimiterPosition(row: close.id, column: 0)
        ]
        precondition(Delimiters.match(in: rows, row: open.id, column: 16)?.positions == expected)
        precondition(Delimiters.match(in: rows, row: close.id, column: 0)?.positions == expected)
        precondition(Delimiters.match(in: rows, row: rows[0].id, column: 0) == nil)
        precondition(rows[1].text.contains("(ignored)"))
        for ignored in ["// (", "let text = \"(\"", "/* ( */"] {
            let closeOnly = Row(id: "close", raw: "+let unmatched = )", old: nil, new: 2)
            let utf16 = closeOnly.text.utf16
            let column = utf16.distance(from: utf16.startIndex, to: utf16.firstIndex(of: 41)!)
            let ignoredRow = Row(id: "ignored", raw: "+" + ignored, old: nil, new: 1)
            precondition(Delimiters.match(in: [ignoredRow, closeOnly], row: closeOnly.id, column: column) == nil)
        }
        let unicode = Row(id: "unicode", raw: "+let 😀 = ()", old: nil, new: 1)
        let units = unicode.text.utf16
        let column = units.distance(from: units.startIndex, to: units.firstIndex(of: 40)!)
        precondition(Delimiters.match(in: [unicode], row: unicode.id, column: column)?.positions == [
            DelimiterPosition(row: unicode.id, column: column),
            DelimiterPosition(row: unicode.id, column: column + 1)
        ])
        var link = URLComponents()
        link.scheme = "diffdesk"
        link.host = "delimiter"
        link.queryItems = [URLQueryItem(name: "row", value: "file-0:hunk-0:line-1"), URLQueryItem(name: "column", value: "16")]
        let selection = link.url.flatMap { Delimiters.selection(in: $0) }
        precondition(selection?.row == "file-0:hunk-0:line-1" && selection?.column == 16)
    }

    static func testPullLink() throws {
        func pull(_ number: Int, _ title: String, added: Int?, removed: Int?) throws -> Pull {
            let counts = added.map { "\"additions\":\($0),\"deletions\":\(removed ?? 0)," } ?? ""
            return try JSONDecoder().decode(Pull.self, from: Data("""
            {"number":\(number),"title":"\(title)","url":"https://github.com/org/project/pull/\(number)",
             \(counts)"headRefName":"head","baseRefName":"main","state":"OPEN","updatedAt":"2026-12-20T10:00:00Z",
             "author":{"login":"sam"},"isDraft":false,"isCrossRepository":false}
            """.utf8))
        }
        let pulls = try [pull(101, "fix: handle lost luggage", added: 128, removed: 37),
                         pull(102, "feat: add retry button", added: 96, removed: 4)]
        precondition(PullLink.markdown(pulls) == """
            [#101 fix: handle lost luggage](https://github.com/org/project/pull/101) `+128/-37`
            [#102 feat: add retry button](https://github.com/org/project/pull/102) `+96/-4`
            """)
        precondition(PullLink.html(pulls) == """
            <a href="https://github.com/org/project/pull/101">#101 fix: handle lost luggage</a> <code>+128/-37</code><br><a href="https://github.com/org/project/pull/102">#102 feat: add retry button</a> <code>+96/-4</code>
            """)
        // Missing counts leave no code suffix; ampersands in a title are escaped in HTML only.
        let uncounted = try [pull(9, "this & that", added: nil, removed: nil)]
        precondition(PullLink.markdown(uncounted) == "[#9 this & that](https://github.com/org/project/pull/9)")
        precondition(PullLink.html(uncounted) == #"<a href="https://github.com/org/project/pull/9">#9 this &amp; that</a>"#)
        print("Passed pull link checks")
    }

    /// A line number in References opens the repository viewer even when the file is part of the diff,
    /// where symbol navigation jumps inside the diff. Regression: routing line numbers through `navigate`
    /// leaves the viewer closed for diff rows, so the file can not be explored.
    @MainActor static func testReferenceNavigation() throws {
        let patch = "diff --git a/foo b/foo\n--- a/foo\n+++ b/foo\n@@ -1,3 +1,3 @@\n first\n-old\n+new\n third\n"
        func review() throws -> Review {
            let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            return try Review(Session(source: Source(), options: Options(), patch: patch, home: dir))
        }
        // Line 2 is visible in the diff, so navigation stays inside it: the viewer never opens.
        let jumped = try review()
        precondition(jumped.files.contains { $0.path == "foo" })
        jumped.navigate("foo", line: 2)
        precondition(jumped.target != nil && jumped.reader.current == nil)
        // A line number click opens the whole file at that line in the same situation.
        let explored = try review()
        explored.explore("foo", line: 2)
        precondition(explored.reader.current?.path == "foo" && explored.reader.current?.line == 2)
        print("Passed reference navigation checks")
    }

    /// A gh query retried once after a 5xx answer succeeds when the failure is transient.
    static func testGitHubRetry() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let script = """
        #!/bin/sh
        count=$(cat \"\(dir.path)/count\" 2>/dev/null || echo 0)
        echo $((count + 1)) > \"\(dir.path)/count\"
        if [ "$count" -lt 1 ]; then
            echo "HTTP 502: 502 Bad Gateway (https://api.github.com/graphql)" >&2
            exit 1
        fi
        echo '[{"number":1}]'
        """
        try script.write(to: dir.appending(path: "gh"), atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.appending(path: "gh").path)
        setenv("PATH", dir.path + ":" + (ProcessInfo.processInfo.environment["PATH"] ?? ""), 1)
        struct Row: Decodable { let number: Int }
        let rows: [Row] = try Remote(dir.path).read(["pr", "list"])
        precondition(rows[0].number == 1)
        let attempts = try String(contentsOf: dir.appending(path: "count"), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        precondition(attempts == "2")
        print("Passed GitHub retry checks")
    }

    static func testPatch() throws {
        let changes = Change.parse("""
        --- a/one
        +++ b/one
        @@ -12,2 +12,2 @@ func run()
        --- old
        +++ new
         end
        --- /dev/null
        +++ b/NewTest.kt
        @@ -0,0 +1 @@
        +test
        """)
        precondition(changes.map(\.path) == ["one", "NewTest.kt"])
        let changed = Change.parse("""
        --- a/lines
        +++ b/lines
        @@ -2,3 +2,3 @@
         two
        -old
        +new
         four
        """)[0]
        precondition(changed.oldLines(from: ["one", "two", "new", "four", "five", "six"]) == ["one", "two", "old", "four", "five", "six"])
        let shifted = Change.parse("""
        --- a/lines
        +++ b/lines
        @@ -1,3 +1,5 @@
         a
         b
        +X1
        +X2
         c
        @@ -4,3 +6,3 @@
         d
        -e
        +Y
         f
        """)[0]
        precondition(shifted.oldLines(from: ["a", "b", "X1", "X2", "c", "d", "Y", "f"]) == ["a", "b", "c", "d", "e", "f"])
        let h = changes[0].hunks[0]
        precondition(h.rows.map(\.new) == [nil,12,13])
        precondition(changes[1].isTest)
        precondition(changes[1].status == "added")
        let note = Note(file: changes[0], hunk: h, row: h.rows[0], start: h.rows[1])
        precondition(note.anchor.kind == "range")
        precondition(note.context.line == "-- old\n++ new")
        precondition(note.anchor.newLineNumber == 12)
        precondition(note.githubComment["start_side"] as? String == "LEFT")
        precondition(note.githubComment["side"] as? String == "RIGHT")
        let added = Note(file: changes[0], hunk: h, row: h.rows[1], start: h.rows[2])
        precondition(added.githubComment["start_line"] as? Int == 12)
        precondition(added.githubComment["line"] as? Int == 13)
        precondition(added.anchor.label == "12–13")
        let deleted = Change.parse("--- a/a\n+++ b/a\n@@ -30,3 +20,1 @@\n-old\n-more\n end\n")[0]
        let block = deleted.hunks[0]
        let old = Note(file: deleted, hunk: block, row: block.rows[2], start: block.rows[0])
        precondition(old.githubComment["line"] as? Int == 32 && old.githubComment["side"] as? String == "LEFT")
        precondition(old.anchor.label == "30–32")
    }

    static func testSession() throws {
        let patch = "diff --git a/foo b/foo\n--- a/foo\n+++ b/foo\n@@ -1 +1 @@\n-old\n+new\n"
        let file = Change.parse(patch)[0]
        precondition(file.fingerprint == "2d863989")
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        var options = Options()
        options.outputFormat = "json"
        let session = try Session(source: Source(), options: options, patch: patch, home: dir)
        var draft = try Draft(session)
        draft.comments = [Note(file: file, hunk: file.hunks[0], row: file.hunks[0].rows[0])]
        draft.comments[0].body = "Keep this"
        draft.comments.append(Note(file: file, hunk: file.hunks[0], row: file.hunks[0].rows[1], start: file.hunks[0].rows[0]))
        draft.comments[1].body = "First line\nSecond line"
        try session.save(draft, "drafts.json")
        try session.finish(Draft(session))
        let data = try Data(contentsOf: session.directory.appending(path: "review.json"))
        let payload = try JSONDecoder().decode(Draft.self, from: data)
        precondition(payload.comments[0].anchor.side == "old" && payload.comments[0].body == "Keep this")
        precondition(payload.comments[0].githubComment["start_line"] == nil)
        precondition(payload.comments[1].anchor.startLine == 1 && payload.comments[1].body == "First line\nSecond line")
        precondition(payload.markdown.contains("foo:old 1 → new 1"))
        precondition(FileManager.default.fileExists(atPath: session.directory.appending(path: "result.json").path))
    }

    static func testDependencies() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        func write(_ name: String, _ text: String) throws {
            try text.write(to: dir.appending(path: name), atomically: true, encoding: .utf8)
        }
        try write("Change.kt", "package app\n\nfun changed() {\n    old()\n}\n")
        try write("Helper.kt", "fun helper() {\n    deep()\n}\nfun old() {}\n")
        try write("Deep.kt", "fun deep() {}\nfun unused() {\n    unrelated()\n}\n")
        try write("Outer.kt", "fun top() {\n    other()\n}\n")
        try write("Widget.kt", "import app.Unrelated\n\nclass Widget(\n    val total: Int,\n)\n")
        try write("Caller.kt", "fun other() {\n    changed()\n}\n")
        try write("ChangeTest.kt", "fun check() {\n    changed()\n}\n")
        try write("Unrelated.kt", "fun unrelated() {\n    val count = 1\n    val label = \"helper Widget\"\n}\n")
        for i in 1...4 { try write("Common\(i).kt", "fun render() {}\n") }
        _ = try git(["init", "-q"], in: dir.path)
        _ = try git(["add", "."], in: dir.path)
        _ = try git(["-c","user.name=Test","-c","user.email=test@example.com","commit","--no-gpg-sign","-qm","base"], in: dir.path)
        try write("Change.kt", "package app\n\nimport app.Widget\n\nfun changed() {\n    helper()\n    render()\n    val count = Widget(1).total // unrelated\n}\n")
        var source = Source()
        source.repoRoot = dir.path
        let all = try source.dependencies(of: Change.parse(try source.diff()))
        let found = try source.dependencies(of: Change.parse(try source.diff()), depth: 1)
        precondition(all.map(\.path) == found.map(\.path) + ["Deep.kt", "Outer.kt"], "\(all)")
        precondition(all[4].depth == 2 && all[4].reason == "defines deep · via helper")
        precondition(all[5].depth == 2 && all[5].reason == "uses other · via changed" && all[5].line == 2)
        precondition(found.map(\.path) == ["Helper.kt", "Widget.kt", "Caller.kt", "ChangeTest.kt"], "\(found)")
        precondition(found[0].defines == ["helper", "old"] && found[0].reason == "defines helper, old")
        precondition(found[1].defines == ["Widget", "total"] && found[1].line == 3 && found[1].references.isEmpty)
        precondition(found[2].references == ["changed"] && found[2].reason == "uses changed" && found[2].line == 2)
        precondition(found[3].references == ["changed"])
        print("Passed direct and indirect dependency, ambiguity, local and test-ordering checks")
    }

    static func testCases() {
        let patch = """
            diff --git a/src/test/OrderTest.kt b/src/test/OrderTest.kt
            --- a/src/test/OrderTest.kt
            +++ b/src/test/OrderTest.kt
            @@ -10,6 +10,7 @@ class OrderTest {
                 @Test
                 fun `keeps the fill price`() {
                     val order = order()
            +        order.fill()
                     check(order)
                 }
             
            @@ -30,9 +31,18 @@ class OrderTest {
            +    @Test
            +    fun `rejects an empty order`() {
            +        reject()
            +    }
            +
            +    @Test
            +    fun cancelsOpenOrders() {
            +    }
            +
            -    @Test
            -    fun testOldBehaviour() {
            -    }
                 private fun order() = Order()
            -    private val unused = 1
            @@ -80,3 +90,3 @@ fun `rounds half up`() {
                     val a = 1
            -        val b = 2
            +        val b = 3
            diff --git a/web/money.test.ts b/web/money.test.ts
            --- a/web/money.test.ts
            +++ b/web/money.test.ts
            @@ -1,3 +1,4 @@
             describe("money", () => {
            -  it("adds cents", () => {});
            +  it("adds cents", async () => {});
            +  test.each(cases)('formats %s', () => {});
             });
            """
        let files = Change.parse(patch)
        let kotlin = files[0].tests
        precondition(kotlin.map(\.name) == ["Keeps the fill price", "Rejects an empty order", "Cancels open orders", "Old behaviour", "Rounds half up"])
        precondition(kotlin.map(\.status) == [.changed, .added, .added, .removed, .changed])
        let jump = files[0].hunks[0].rows.first { $0.kind == "addition" }?.id
        precondition(kotlin[0].id == jump)
        let web = files[1].tests
        precondition(web.map(\.name) == ["Adds cents", "Formats %s"] && web.map(\.status) == [.changed, .added])
        print("Passed test case summary checks")
    }

    static func testReadingOrder() {
        func file(_ path: String, _ lines: [String]) -> String {
            "diff --git a/\(path) b/\(path)\n--- a/\(path)\n+++ b/\(path)\n@@ -1,0 +1,\(lines.count) @@\n" + lines.map { "+" + $0 }.joined(separator: "\n") + "\n"
        }
        let patch = [
            file("app/Screen.kt", ["class Screen(val check: OrderCheck) {", "    fun show() = check.run()", "}"]),
            file("app/checks/OrderCheck.kt", ["class OrderCheck {", "    fun run() = Violation(Kind.UNFILLED_ORDER, limit())", "}"]),
            file("app/checks/OrderCheckTest.kt", ["class OrderCheckTest {", "    fun testRun() = OrderCheck().run()", "}"]),
            file("app/checks/limits.kt", ["fun limit() = 3"]),
            file("docs/notes.md", ["OrderCheck and Screen"]),
            file("proto/model.proto", ["message Violation {}", "enum Kind {", "  UNFILLED_ORDER = 1;", "}"]),
            file("test/ScreenTest.kt", ["class ScreenTest {", "    fun testShow() = Screen(OrderCheck()).show()", "}"]),
            file("web/kind.ts", ["export const Violation = 1;"]),
            file("web/view.tsx", ["const shown = Violation;"]),
            file("zz/LimitsTest.kt", ["class LimitsTest {", "    fun testLimit() = limit()", "}"]),
        ].joined()
        let order = Source.readingOrder(Change.parse(patch)).map(\.name)
        precondition(order == [
            "limits.kt", "notes.md", "model.proto", "OrderCheck.kt", "Screen.kt", "kind.ts", "view.tsx",
            "LimitsTest.kt", "OrderCheckTest.kt", "ScreenTest.kt",
        ], "\(order)")
        let loop = [file("A.kt", ["class A(val b: B)"]), file("B.kt", ["class B(val a: A)"]), file("C.kt", ["class C(val a: A)"])].joined()
        let cycle = Source.readingOrder(Change.parse(loop)).map(\.name)
        precondition(cycle == ["A.kt", "B.kt", "C.kt"], "\(cycle)")
        print("Passed reading order checks")
    }

    static func testPairs() {
        let patch = """
            diff --git a/a.kt b/a.kt
            --- a/a.kt
            +++ b/a.kt
            @@ -1,7 +1,7 @@
             keep
            -old one
            -old two
            -old three
            +new one
             middle
            +added
            -gone
            +back
            +extra
             end
            """
        let pairs = Change.parse(patch)[0].hunks[0].pairs.map { "\($0.old?.text ?? "·")|\($0.new?.text ?? "·")" }
        precondition(pairs == ["keep|keep", "old one|new one", "old two|·", "old three|·", "middle|middle",
                               "·|added", "gone|back", "·|extra", "end|end"], "\(pairs)")
        print("Passed side-by-side pairing checks")
    }

    static func testChangeDigest() {
        func file(_ header: String, _ lines: [String]) -> Change {
            Change.parse("diff --git a/a.kt b/a.kt\n--- a/a.kt\n+++ b/a.kt\n\(header)\n" + lines.joined(separator: "\n") + "\n")[0]
        }
        let first = file("@@ -10,3 +10,3 @@ fun a()", [" keep", "-old", "+new", " end"])
        let moved = file("@@ -40,4 +42,4 @@ fun b()", [" other", " keep", "-old", "+new"])
        let edited = file("@@ -10,3 +10,3 @@ fun a()", [" keep", "-old", "+newer", " end"])
        precondition(first.changeDigest != nil && first.changeDigest == moved.changeDigest && first.fingerprint != moved.fingerprint)
        precondition(first.changeDigest != edited.changeDigest)
        let binary = Change.parse("diff --git a/a.png b/a.png\nBinary files a/a.png and b/a.png differ\n")[0]
        precondition(binary.changeDigest == nil)
        print("Passed change digest checks")
    }

    static func testVerdict() throws {
        func pull(_ decision: String, _ reviews: String) throws -> Pull {
            try JSONDecoder().decode(Pull.self, from: Data(#"{"number":1,"title":"t","url":"https://github.com/o/r/pull/1","state":"OPEN","headRefName":"h","baseRefName":"b","updatedAt":"","isDraft":true,"reviewDecision":"\#(decision)","reviews":[\#(reviews)]}"#.utf8))
        }
        func review(_ who: String, _ state: String, _ at: String) -> String {
            #"{"id":"\#(who)\#(at)","body":"","state":"\#(state)","submittedAt":"\#(at)","author":{"login":"\#(who)"}}"#
        }
        let found = [
            try pull("", ""),
            try pull("APPROVED", ""),
            try pull("", review("ada", "COMMENTED", "1") + "," + review("ada", "APPROVED", "2")),
            try pull("REVIEW_REQUIRED", review("ada", "APPROVED", "1") + "," + review("bob", "CHANGES_REQUESTED", "2")),
            try pull("", review("bob", "CHANGES_REQUESTED", "1") + "," + review("bob", "APPROVED", "2")),
            try pull("", review("ada", "APPROVED", "1") + "," + review("ada", "DISMISSED", "2")),
        ].map(\.verdict)
        precondition(found == [nil, "APPROVED", "APPROVED", "CHANGES_REQUESTED", "APPROVED", nil], "\(found)")
        print("Passed review verdict checks")
    }

    static func testReviewerCandidates() {
        let people = Data(#"{"data":{"repository":{"assignableUsers":{"nodes":[{"login":"ada","name":"Ada L"},{"login":"bob","name":""},{"login":"cy","name":null}]}}}}"#.utf8)
        let teams = Data(#"{"data":{"organization":{"teams":{"nodes":[{"slug":"code-review","name":"Code Review"}]}}}}"#.utf8)
        let found = ReviewerCandidate.parse(people: people, teams: teams, owner: "acme")
        precondition(found.map(\.id) == ["ada", "bob", "cy", "acme/code-review"] && found.map(\.team) == [false, false, false, true])
        precondition(found.map(\.name) == ["Ada L", nil, nil, "Code Review"])
        let personal = ReviewerCandidate.parse(people: people, teams: Data(#"{"data":{"organization":null}}"#.utf8), owner: "ada")
        precondition(personal.count == 3 && ReviewerCandidate.parse(people: nil, teams: nil, owner: "x").isEmpty)
        print("Passed reviewer candidate checks")
    }

    static func testMovedNotes() {
        func patch(_ lines: [String]) -> [Change] {
            Change.parse("diff --git a/a.kt b/a.kt\n--- a/a.kt\n+++ b/a.kt\n@@ -1,3 +1,\(lines.count) @@\n" + lines.joined(separator: "\n") + "\n")
        }
        let before = patch([" keep", "-gone", "+val a = 1", "+val b = 2", " end"])
        let hunk = before[0].hunks[0]
        let added = Note(file: before[0], hunk: hunk, row: hunk.rows[3])
        let removed = Note(file: before[0], hunk: hunk, row: hunk.rows[1])
        let range = Note(file: before[0], hunk: hunk, row: hunk.rows[3], start: hunk.rows[2])
        precondition(added.anchor.newLineNumber == 3 && removed.anchor.side == "old" && range.anchor.startLine == 2)

        let after = patch([" keep", "-gone", "+// new", "+val a = 1", "+val b = 2", "+val b = 2", " end"])
        let moved = added.moved(to: after)!
        precondition(moved.anchor.newLineNumber == 4 && moved.anchor.lineId == after[0].hunks[0].rows[4].id && moved.id == added.id)
        let stayed = removed.moved(to: after)!
        precondition(stayed.anchor.oldLineNumber == 2 && stayed.anchor.side == "old" && stayed.anchor.newLineNumber == nil)
        let shifted = range.moved(to: after)!
        precondition(shifted.anchor.startLine == 3 && shifted.anchor.newLineNumber == 4)
        precondition(added.moved(to: patch([" keep", "+val a = 1", " end"])) == nil)
        precondition(added.moved(to: Change.parse("diff --git a/b.kt b/b.kt\n--- a/b.kt\n+++ b/b.kt\n@@ -1 +1 @@\n+val b = 2\n")) == nil)
        print("Passed draft re-anchoring checks")
    }

    static func testMarkdownTable() {
        let table = MarkdownTable("| Window | Start | Result |\n|---|:--:|--:|\n| A | `a | b` | Kept |\n| B \\| C | 1997 |\nD | x | y | z")!
        precondition(table.header == ["Window", "Start", "Result"] && table.sides == [.leading, .center, .trailing])
        precondition(table.rows == [["A", "`a | b`", "Kept"], ["B | C", "1997", ""], ["D", "x", "y"]], "\(table.rows)")
        precondition(MarkdownTable.isRule("|---|---|") && MarkdownTable.isRule(":-- | --:") && !MarkdownTable.isRule("| a | b |"))
        precondition(!MarkdownTable.isRule("a | b") && !MarkdownTable.isRule("||") && MarkdownTable("| a |\n| b |") == nil)
        print("Passed Markdown table checks")
    }

    static func testClaudeStream() {
        func event(_ json: String) -> ClaudeStream.Event? { ClaudeStream.event(Data(json.utf8)) }
        let piece = event(#"{"type":"stream_event","event":{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"Hello, \"you\""}}}"#)
        precondition(piece == .text("Hello, \"you\""))
        precondition(event(#"{"type":"stream_event","event":{"type":"message_start","message":{}}}"#) == nil)
        precondition(event(#"{"type":"system","subtype":"init","tools":[]}"#) == nil)
        precondition(event(#"{"type":"assistant","message":{"content":[{"type":"text","text":"Hello"}]}}"#) == nil)
        precondition(event(#"{"type":"result","subtype":"success","is_error":false,"result":"Hello"}"#) == .done("Hello"))
        precondition(event(#"{"type":"result","subtype":"error","is_error":true,"result":"Not logged in"}"#) == .failed("Not logged in"))
        precondition(event(#"{"type":"result","subtype":"error_max_turns","is_error":true}"#) == .failed("error_max_turns"))
        precondition(event("Invalid API key") == nil)
        print("Passed Claude stream parsing checks")
    }

    static func testAliases() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        func write(_ path: String, _ text: String) throws {
            let url = dir.appending(path: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        try write("proto/trading/model.proto", """
            package com.example.trading;

            message Fill {
              enum State {
                STATE_UNSPECIFIED = 0;
              }
            }

            message Order {
              string id = 1;
              enum State {
                STATE_UNSPECIFIED = 0;
              }
            }
            """)
        try write("proto/billing/model.proto", "package com.example.billing;\n\nmessage Order {\n  enum State {\n    OPEN = 0;\n  }\n}\n")
        try write("src/Use.kt", "import com.example.trading.Order.State as OrderState\n\nfun open(state: OrderState) = state\n")
        try write("src/Other.kt", "import com.example.trading.Order.State as OrderState\n\nval other: OrderState? = null\n")
        try write("web/money.ts", "export type Cents = number;\n")
        try write("web/other.ts", "export type Cents = string;\n")
        try write("web/use.ts", "import { Cents as Amount } from \"./money\";\nconst total: Amount = 1;\n")
        _ = try git(["init", "-q"], in: dir.path)
        _ = try git(["add", "-A"], in: dir.path)
        var source = Source()
        source.repoRoot = dir.path

        let files = try source.references("OrderState")
        precondition(files.map(\.id) == ["proto/trading/model.proto", "src/Other.kt", "src/Use.kt"])
        let definition = files[0].lines.filter(\.definition)
        precondition(definition.map(\.line) == [11] && files[0].count == 1)
        precondition(files[0].lines.map(\.line) == [9, 10, 11, 12, 13])
        let name = definition[0].matches.map { (definition[0].text as NSString).substring(with: $0) }
        precondition(name == ["State"])
        let first = try source.lookup("OrderState").first
        precondition(first?.path == "proto/trading/model.proto")

        let module = try source.references("Amount")
        precondition(module.first?.id == "web/money.ts" && module.first?.hasDefinition == true)
        precondition(!module.contains { $0.id == "web/other.ts" })

        let targets = Source.aliasTargets(of: "S", in: [
            "from pkg.mod import A, B as S", "use crate::a::B as S;", "typealias S = a.b.C.D", "  B as S,", "let x = y as S",
        ])
        precondition(targets.map(\.leaf) == ["B", "B", "D", "B"] && targets[2].parents == ["C"] && targets[2].package == "a.b")
        precondition(targets.map(\.package) == ["pkg.mod", "crate.a", "a.b", ""])
        print("Passed import alias and type alias definition checks")
    }

    static func testGit() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appending(path: "a file.swift")
        var source = Source()
        source.repoRoot = dir.path
        _ = try git(["init", "-q"], in: dir.path)
        for text in ["one","two","three","four"] {
            try text.write(to: url, atomically: true, encoding: .utf8)
            if text == "four" { break }
            _ = try git(["add", "."], in: dir.path)
            if text != "three" {
                _ = try git(["-c","user.name=Test","-c","user.email=test@example.com","commit","--no-gpg-sign","-qm",text], in: dir.path)
            }
        }
        func check(_ before: String, _ after: String) throws {
            let file = Change.parse(try source.diff())[0]
            let content = try source.content(file.path)
            precondition(file.hunks[0].rows.first?.text == before && content == after)
        }
        try check("three","four")
        source.staged = true
        try check("two","three")
        source.staged = false
        source.all = true
        try check("two","four")
        source.all = false
        source.range = "HEAD^...HEAD"
        try check("one","two")
        let history = try source.commits()
        precondition(history.count == 1)
        let extra = dir.appending(path: "extra.swift")
        try "let staged = true".write(to: extra, atomically: true, encoding: .utf8)
        _ = try git(["add", "extra.swift"], in: dir.path)
        try "let staged = false".write(to: extra, atomically: true, encoding: .utf8)
        let tree = try source.repositoryFiles()
        precondition(tree == ["a file.swift"])
        try "func reviewed() {}\nreviewed()".write(to: url, atomically: true, encoding: .utf8)
        let historical = try source.lookup("reviewed")
        precondition(historical.isEmpty)
        let original = try source.lookup("two")
        precondition(original.first?.path == "a file.swift")
        source.range = nil
        let checkout = try source.repositoryFiles()
        let current = try source.content("extra.swift")
        precondition(checkout.contains("extra.swift") && current == "let staged = false")
        let hits = try source.lookup("reviewed")
        precondition(hits.map(\.definition) == [true,false])
        source.staged = true
        let indexed = try source.content("extra.swift")
        precondition(indexed == "let staged = true")
        let staged = try source.lookup("three")
        precondition(staged.first?.line == 1)
        source.staged = false
        try "intro\n\nreviewed() + reviewed()\nreviewedLater()\nreviewed()\nend\nlast\noutside".write(to: url, atomically: true, encoding: .utf8)
        let groups = try source.references("reviewed")
        precondition(groups.count == 1 && groups[0].count == 3)
        precondition(groups[0].lines.map(\.line) == Array(1...7))
        precondition(groups[0].lines.map { $0.matches.count } == [0,0,2,0,1,0,0])
    }
}
