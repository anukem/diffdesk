import AppKit
import DiffdeskCore
import Observation

func delimiterSelection(_ notification: Notification) -> (row: String, column: Int)? {
    guard let textView = notification.object as? NSTextView, let storage = textView.textStorage else { return nil }
    let range = textView.selectedRange()
    let locations: [Int]
    if range.length == 1 {
        locations = [range.location]
    } else if range.length == 0 {
        locations = [range.location - 1, range.location].filter { $0 >= 0 && $0 < storage.length }
    } else {
        return nil
    }
    for location in locations {
        guard let value = storage.attribute(.link, at: location, effectiveRange: nil) else { continue }
        let url = value as? URL ?? (value as? String).flatMap(URL.init)
        if let url, let selection = Delimiters.selection(in: url) { return selection }
    }
    return nil
}

@MainActor @Observable
package final class Review {
    let session: Session
    let commits: [String]
    var source: Source
    package var files: [Change] = []
    var highlights = Highlights([])
    var trail = Trail()
    package var reader = FileReader()
    var assistant = Assistant()
    /// Files outside the change that it uses or that use it. Nil while tracing.
    var dependencies: [Dependency]?
    var dependencyError: String?
    private var tracing: Task<Void, Never>?
    /// The last trace started by any review. Traces run one at a time, because each uses every core.
    private static var lastTrace: Task<Void, Never>?
    var threads: [ThreadInfo] { commit == nil ? pullThreads : [] }
    var pullThreads: [ThreadInfo] = []
    var threadKey: String { "threads-\(session.source.pull?.number ?? 0)-\(session.source.pull?.headRefOid ?? "unknown")" }
    var cache: ReviewCache?
    var threadsLoadedAt: Date?
    var fetchingThreads = false
    var refreshAfterFetch = false
    var expandedThreads: Set<String> = []
    /// The pull request's newest commit on GitHub, as of the last status refresh.
    var latestHead: String?
    /// Whether commits were pushed after the diff on screen. Posting fails until it is refreshed.
    var outdated: Bool { latestHead != nil && latestHead != source.pull?.headRefOid }
    var reloading = false
    /// Your GitHub login, once read from `gh config`. Drives own-PR restrictions.
    var viewer: String?
    /// Latest reviewer states, loaded on appear, after actions, and by the refresh loop.
    var reviewerEntries: [Reviewers.Entry]?
    var reviewersFailed = false
    var posting = false
    var published = false
    /// Called with the pull request's URL after you review, comment or reply.
    var reviewed: ((String) -> Void)?
    /// Called after any successful GitHub action, so dependent views (stack, queue) can reload.
    var acted: (() -> Void)?
    var receipt = "" { didSet { receipts += 1 } }
    /// Counts receipts, so the same message twice in a row still shows.
    var receipts = 0
    var viewed: Set<String> = []
    var folded: Set<String> = []
    /// Files you marked reviewed at earlier commits whose change is different now.
    var changedSinceReview: Set<String> = []
    /// Tests each test file's diff touches, and the test files showing code instead of that summary.
    var testCases: [String: [TestCase]] = [:]
    var testCode: Set<String> = []
    /// Unchanged lines shown in a gap: `top` continues the hunk above, `bottom` leads into the hunk below.
    struct Context {
        var top: [Row] = [], bottom: [Row] = []
        var hidden = 0
    }
    var expanded: [String: Context] = [:]
    var draft: Draft
    var composer: Note?
    var rangeStart: Row?
    var delimiter: DelimiterMatch?
    private var selectedDelimiter: DelimiterPosition?
    private var delimiterContent: [String: [String]] = [:]
    var edit: Row?
    var replacement = ""
    var submitted = false
    var error: String?
    var commit: String?
    var overview = false
    var writingReview = false

    var query = ""
    var hits: [(file: String, row: String)] = []
    var index = 0
    package var target: String?
    var activeFile: String?
    var currentHit: String? { hits.isEmpty ? nil : hits[index].row }

    package init(_ session: Session, cache: ReviewCache? = nil) throws {
        self.session = session
        source = session.source
        draft = try Draft(session)
        commits = (try? session.source.commits()) ?? []
        if session.source.pull != nil {
            self.cache = cache ?? session.source.repoRoot.flatMap { ReviewCache(root: $0) }
            if let saved: [ThreadInfo] = self.cache?.read(threadKey) {
                pullThreads = saved
                threadsLoadedAt = self.cache?.timestamp(threadKey)
            }
        }
        // Last, because creating the cache runs a subprocess, which lets queued tasks start early.
        try display(String(contentsOfFile: session.inputDiffPath, encoding: .utf8))
    }
    func traceDependencies() {
        tracing?.cancel()
        dependencies = nil
        dependencyError = nil
        guard source.repoRoot != nil else { dependencies = []; return }
        let source = source, files = files
        var key: String?
        if commit == nil, let pull = source.pull, let head = pull.headRefOid, let base = pull.baseRefOid {
            key = "deps-v3-\(pull.number)-\(base)-\(head)"
        }
        let previous = Review.lastTrace
        tracing = Task {
            if let key, let saved: [Dependency] = cache?.read(key, maxAge: 30 * 86400) {
                dependencies = saved
                return
            }
            await previous?.value
            guard !Task.isCancelled else { return }
            do {
                let found = try await Task.detached(priority: .utility) { try source.dependencies(of: files) }.value
                guard !Task.isCancelled else { return }
                dependencies = found
                if let key { cache?.save(found, as: key) }
            } catch {
                if !Task.isCancelled { dependencyError = error.localizedDescription }
            }
        }
        Review.lastTrace = tracing
    }
    func attempt(_ operation: () throws -> Void) {
        do { try operation() } catch { self.error = error.localizedDescription }
    }
    func display(_ patch: String) throws {
        let marks = try Reviews.load()
        files = Source.readingOrder(Change.parse(patch))
        highlights = Highlights(files)
        trail = Trail()
        reader = FileReader()
        assistant = Assistant()
        assistant.context = files.flatMap { file in
            file.hunks.map { h in
                "\(file.path) [\(h.id)] \(h.header)\n" + h.rows.map(\.raw).joined(separator: "\n")
            }
        }.joined(separator: "\n")
        viewed = Set(files.filter { marks.contains($0, source: source) }.map(\.id))
        changedSinceReview = Set(files.filter { marks.changedSinceReview($0, source: source) }.map(\.id))
        testCases = Dictionary(uniqueKeysWithValues: files.filter(\.isTest).map { ($0.id, $0.tests) }).filter { !$0.value.isEmpty }
        testCode = []
        // A test file with no recognizable tests has no summary to show, so it stays hidden as before.
        folded = viewed.union(files.filter { $0.isTest && testCases[$0.id] == nil || $0.added + $0.removed > 2000 }.map(\.id))
        expanded.removeAll()
        edit = nil
        rangeStart = nil
        delimiter = nil
        selectedDelimiter = nil
        delimiterContent = [:]
        query = ""
        hits = []
        traceDependencies()
    }
    func select(_ sha: String?) {
        attempt {
            var next = session.source
            if let sha { next.range = "\(sha)^..\(sha)"; next.pull = nil }
            let patch = try sha == nil ? String(contentsOfFile: session.inputDiffPath, encoding: .utf8) : next.diff()
            source = next
            commit = sha
            try display(patch)
            overview = false
        }
    }
    func mark(_ file: Change) {
        attempt {
            let value = !viewed.contains(file.id)
            try Reviews.mark(file, source: source, reviewed: value)
            changedSinceReview.remove(file.id)
            if value { viewed.insert(file.id); folded.insert(file.id) }
            else { viewed.remove(file.id); folded.remove(file.id) }
        }
    }
    func jump(_ file: String, _ row: String? = nil) {
        reader.close()
        overview = false
        folded.remove(file)
        if row != nil { testCode.insert(file) }
        activeFile = file
        target = row ?? file
    }
    /// Navigates to a symbol's line: inside the diff when the file is part of the change and the line is
    /// visible there, so references in changed files never hide the diff. Everything else opens in the
    /// repository viewer.
    package func navigate(_ path: String, line: Int) {
        if let file = files.first(where: { $0.path == path }),
           let row = (file.hunks.flatMap(\.rows) + contextRows(file)).first(where: { $0.new == line }) {
            jump(file.id, row.id)
        } else {
            reader.open(path, line: line)
        }
    }
    /// Opens a file in the repository viewer even when it is part of the diff. Reference line numbers use
    /// this, so exploring code always shows the whole file, where `navigate` would jump inside the diff.
    package func explore(_ path: String, line: Int) {
        reader.open(path, line: line)
    }
    func search(_ direction: Int = 0) {
        if direction == 0 {
            hits = []
            index = 0
            guard !query.isEmpty else { return }
            for file in files {
                for hunk in file.hunks {
                    for row in hunk.rows where row.text.localizedCaseInsensitiveContains(query) {
                        hits.append((file.id, row.id))
                    }
                }
            }
        }
        guard !hits.isEmpty else { return }
        index = (index + direction + hits.count) % hits.count
        jump(hits[index].file, hits[index].row)
    }
    /// Shows `count` more unchanged lines at one end of a gap, or every hidden line when `count` is nil.
    func showContext(_ file: Change, key: String, from: Int, until: Int?, count: Int? = nil, above: Bool = false) {
        attempt {
            let lines = try source.content(file.path).split(separator: "\n", omittingEmptySubsequences: false)
            let end = until ?? (lines.count + (lines.last == "" ? 0 : 1))
            guard from < end, end <= lines.count + 1 else { throw Failure("No more context available") }
            var context = expanded[key] ?? Context()
            let start = from + context.top.count, stop = end - context.bottom.count
            func rows(_ range: Range<Int>) -> [Row] {
                range.map { Row(id: "\(key)-context-\($0)", raw: " " + lines[$0-1], old: nil, new: $0) }
            }
            if let count, count < stop - start {
                if above { context.bottom = rows(stop - count..<stop) + context.bottom } else { context.top += rows(start..<start + count) }
            } else if start < stop {
                context.top += rows(start..<stop)
            }
            context.hidden = end - from - context.top.count - context.bottom.count
            expanded[key] = context
        }
    }
    private func contextRows(_ file: Change) -> [Row] {
        var rows: [Row] = []
        for (key, context) in expanded where key == file.id + "-end" || key.hasPrefix(file.id + ":") {
            rows += context.top + context.bottom
        }
        return rows
    }
    private func delimiterRows(_ file: Change, oldSide: Bool) -> [Row] {
        let numbered = (file.hunks.flatMap(\.rows) + contextRows(file)).compactMap { row -> (Int, Row)? in
            guard let number = oldSide ? row.old : row.new else { return nil }
            return (number, row)
        }
        var seen: Set<Int> = []
        var rows: [Row] = []
        for (number, row) in numbered.sorted(by: { $0.0 < $1.0 }) where !seen.contains(number) {
            seen.insert(number)
            rows.append(row)
        }
        return rows
    }
    private func sourceLines(for file: Change) -> [String]? {
        if let cached = delimiterContent[file.id] { return cached }
        guard let text = try? source.content(file.path), text.utf8.count < 1_000_000 else { return nil }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        delimiterContent[file.id] = lines
        return lines
    }
    private func delimiterMatch(in file: Change, row: Row, column: Int) -> DelimiterMatch? {
        let oldSide = row.new == nil
        let visible = delimiterRows(file, oldSide: oldSide)
        guard let number = oldSide ? row.old : row.new, let newLines = sourceLines(for: file) else {
            return Delimiters.match(in: visible, row: row.id, column: column)
        }
        let lines = oldSide ? file.oldLines(from: newLines) : newLines
        let synthetic = lines.enumerated().map { index, line in
            Row(id: String(index + 1), raw: " " + line, old: nil, new: index + 1)
        }
        guard let match = Delimiters.match(in: synthetic, row: String(number), column: column) else { return nil }
        var visibleByNumber: [Int: Row] = [:]
        for row in visible {
            if let line = oldSide ? row.old : row.new, visibleByNumber[line] == nil { visibleByNumber[line] = row }
        }
        var positions: [DelimiterPosition] = []
        for position in match.positions {
            guard let line = Int(position.row), let row = visibleByNumber[line] else { return nil }
            positions.append(DelimiterPosition(row: row.id, column: position.column))
        }
        return DelimiterMatch(positions: positions)
    }
    func selectDelimiter(_ rowID: String, column: Int) {
        let position = DelimiterPosition(row: rowID, column: column)
        guard selectedDelimiter != position else { return }
        selectedDelimiter = position
        delimiter = nil
        for file in files {
            guard let row = (file.hunks.flatMap(\.rows) + contextRows(file)).first(where: { $0.id == rowID }) else { continue }
            delimiter = delimiterMatch(in: file, row: row, column: column)
            return
        }
    }
    func saveEdit(_ file: Change, _ row: Row) {
        attempt {
            guard let n = row.new else { return }
            let url = try source.file(file.path)
            var lines = try String(contentsOf: url, encoding: .utf8).components(separatedBy: "\n")
            guard lines.indices.contains(n-1), lines[n-1] == row.text,
                  try source.diff() == String(contentsOfFile: session.inputDiffPath, encoding: .utf8) else {
                throw Failure("The working tree changed. Start a fresh review before editing.")
            }
            lines[n-1] = replacement
            try lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
            let patch = try source.diff()
            try patch.write(toFile: session.inputDiffPath, atomically: true, encoding: .utf8)
            try display(patch)
        }
    }
    func save() {
        attempt {
            draft.savedAt = Date.now.ISO8601Format()
            try session.save(draft, "drafts.json")
        }
    }
    /// Takes over from the same pull request at an older commit: drafts move to their lines in the new
    /// diff, and a draft whose line is gone keeps its text in the review summary.
    func adopt(_ old: Review) {
        overview = old.overview
        assistant.messages = old.assistant.messages
        viewer = old.viewer
        var notes = old.draft.comments
        // Marks made before a pull request's reviews were kept by its URL are only under the old commits.
        for file in files where !viewed.contains(file.id) && !changedSinceReview.contains(file.id) {
            guard let digest = file.changeDigest,
                  let before = old.files.first(where: { $0.path == file.path }), old.viewed.contains(before.id) else { continue }
            if before.changeDigest == digest {
                try? Reviews.mark(file, source: source, reviewed: true)
                viewed.insert(file.id)
                folded.insert(file.id)
            } else {
                changedSinceReview.insert(file.id)
            }
        }
        if let open = old.composer, !open.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           !notes.contains(where: { $0.id == open.id }) {
            notes.append(open)
        }
        var lost: [Note] = []
        draft.summary = old.draft.summary
        draft.comments = notes.compactMap { note in
            let moved = note.moved(to: files)
            if moved == nil { lost.append(note) }
            return moved
        }
        if !lost.isEmpty {
            let kept = lost.map { "- \($0.anchor.path):\($0.anchor.label): \($0.body)" }.joined(separator: "\n")
            draft.summary += (draft.summary.isEmpty ? "" : "\n\n") + "Drafts whose lines changed:\n" + kept
        }
        save()
        var report = ["Showing the latest commits"]
        if !old.viewed.isEmpty {
            report.append(changedSinceReview.isEmpty ? "Your reviewed files are unchanged"
                : "\(changedSinceReview.count) reviewed \(changedSinceReview.count == 1 ? "file" : "files") changed")
        }
        if !lost.isEmpty { report.append("\(lost.count) \(lost.count == 1 ? "draft" : "drafts") moved to the review summary") }
        receipt = report.joined(separator: ". ")
    }
    func add(_ note: Note) {
        var updated = note
        updated.updatedAt = Date.now.ISO8601Format()
        if let i = draft.comments.firstIndex(where: { $0.id == note.id }) {
            draft.comments[i] = updated
        } else { draft.comments.append(updated) }
        composer = nil
        save()
    }
    func submit() {
        attempt {
            try session.save(draft, "drafts.json")
            try session.finish(draft)
            if session.options.copyToClipboard {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(draft.markdown, forType: .string)
            }
            submitted = true
            NSApp.terminate(nil)
        }
    }
}
