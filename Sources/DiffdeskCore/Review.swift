import Foundation

package struct Note: Codable, Identifiable {
    package struct Anchor: Codable {
        package var kind, fileId, path, side, lineId: String
        package var oldLineNumber, newLineNumber: Int?
        package var startLine: Int?
        package var startSide: String?

        package var label: String {
            let end = newLineNumber ?? oldLineNumber ?? 0
            guard let startLine else { return "\(end)" }
            if let startSide, startSide != side { return "\(startSide) \(startLine) → \(side) \(end)" }
            return "\(startLine)–\(end)"
        }
    }
    package struct Context: Codable {
        package var line, hunkHeader: String
    }
    package var id = "cmt_" + UUID().uuidString
    package var createdAt = Date.now.ISO8601Format(), updatedAt = Date.now.ISO8601Format()
    package var severity = "note", body = ""
    package var anchor: Anchor
    package var context: Context
    package var githubComment: [String: Any] {
        var fields: [String: Any] = ["path": anchor.path, "line": anchor.newLineNumber ?? anchor.oldLineNumber ?? 0,
                                     "side": anchor.side == "old" ? "LEFT" : "RIGHT", "body": body]
        if let start = anchor.startLine, let side = anchor.startSide {
            fields["start_line"] = start
            fields["start_side"] = side == "old" ? "LEFT" : "RIGHT"
        }
        return fields
    }
    package init(file: Change, hunk: Hunk, row: Row, start: Row? = nil) {
        let first = start.flatMap { start in hunk.rows.firstIndex { $0.id == start.id } }
        let last = hunk.rows.firstIndex { $0.id == row.id }
        let rows: ArraySlice<Row>
        if let first, let last, first != last {
            rows = hunk.rows[min(first,last)...max(first,last)]
        } else {
            rows = [row]
        }
        let end = rows.last ?? row
        let begin = rows.first ?? row
        let range = rows.count > 1
        // Context lines have both numbers. Prefer the side of the adjacent change.
        let oldOnly = rows.contains { $0.kind == "deletion" } && !rows.contains { $0.kind == "addition" }
        let left = end.new == nil || (oldOnly && end.old != nil)
        let startLeft = begin.new == nil || (oldOnly && begin.old != nil)
        anchor = Anchor(kind: range ? "range" : "line", fileId: file.id,
                        path: file.path, side: left ? "old" : "new", lineId: end.id,
                        oldLineNumber: end.old, newLineNumber: left ? nil : end.new,
                        startLine: range ? (startLeft ? begin.old : begin.new) : nil,
                        startSide: range ? (startLeft ? "old" : "new") : nil)
        context = Context(line: rows.map(\.text).joined(separator: "\n"), hunkHeader: hunk.header)
    }
}

extension Note {
    /// The note on a newer diff of the same pull request, or nil when its line is no longer there.
    /// It lands on the nearest line of the same file and side with the same text.
    package func moved(to files: [Change]) -> Note? {
        let text = context.line.split(separator: "\n", omittingEmptySubsequences: false).last.map(String.init) ?? ""
        let old = anchor.side == "old"
        let was = (old ? anchor.oldLineNumber : anchor.newLineNumber) ?? 0
        var best: (file: Change, hunk: Hunk, row: Row, distance: Int)?
        for file in files where file.path == anchor.path {
            for hunk in file.hunks {
                for row in hunk.rows where row.text == text && row.kind != (old ? "addition" : "deletion") {
                    guard let number = old ? row.old : row.new else { continue }
                    if best == nil || abs(number - was) < best!.distance { best = (file, hunk, row, abs(number - was)) }
                }
            }
        }
        guard let best else { return nil }
        var note = self
        let now = (old ? best.row.old : best.row.new) ?? was
        note.anchor.fileId = best.file.id
        note.anchor.lineId = best.row.id
        note.anchor.oldLineNumber = best.row.old
        note.anchor.newLineNumber = old ? nil : best.row.new
        // A range keeps its length. Its first line is not checked against the new diff.
        if let start = anchor.startLine { note.anchor.startLine = start + now - was }
        note.context.hunkHeader = best.hunk.header
        return note
    }
}

package struct Draft: Codable {
    package var schemaVersion = "1.0", sessionId: String, savedAt = Date.now.ISO8601Format()
    package var summary = "", comments: [Note] = []
    package var format: String?
    package init(_ session: Session) throws {
        sessionId = session.sessionId
        let url = session.directory.appending(path: "drafts.json")
        if FileManager.default.fileExists(atPath: url.path) {
            self = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
        }
    }
    package var markdown: String {
        ([summary] + comments.map { note in
            let a = note.anchor
            return "### \(note.severity) · \(a.path):\(a.label) (\(a.side))\n\n\(note.body)\n\n```\n\(note.context.hunkHeader)\n\(note.context.line)\n```"
        }).joined(separator: "\n\n")
    }
}

package struct Reviews: Codable {
    struct Mark: Codable { var fingerprint, reviewedAt: String }
    var schemaVersion = 1
    var sources: [String: [String: Mark]] = [:]

    static func key(_ parts: [Any?]) -> String {
        let data = try! JSONSerialization.data(withJSONObject: parts.map { $0 ?? NSNull() }, options: .withoutEscapingSlashes)
        return String(decoding: data, as: UTF8.self)
    }
    static func key(_ s: Source) -> String {
        switch s.kind {
        case "git": key([s.kind, s.repoRoot, s.range, s.staged, s.all])
        case "stdin": key([s.kind])
        default: key([s.kind, s.path ?? s.label])
        }
    }
    package static func load() throws -> Self {
        let url = Session.home.appending(path: "review-state.json")
        guard FileManager.default.fileExists(atPath: url.path) else { return Self() }
        let data = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
        guard data.schemaVersion == 1 else { throw Failure("Unknown review state version") }
        return data
    }
    /// A pull request's marks are also kept under its URL, by what each file's change does. Marks kept under
    /// the commit range are lost on every push, since the range names the commits.
    private static func pullKey(_ source: Source) -> String? {
        source.pull.map { key(["pull", $0.url]) }
    }
    package func contains(_ file: Change, source: Source) -> Bool {
        let name = Self.key([file.before, file.after])
        if sources[Self.key(source)]?[name]?.fingerprint == file.fingerprint { return true }
        guard let pull = Self.pullKey(source), let digest = file.changeDigest else { return false }
        return sources[pull]?[name]?.fingerprint == digest
    }
    /// Whether you reviewed this file at earlier commits and its change is different now.
    package func changedSinceReview(_ file: Change, source: Source) -> Bool {
        guard let pull = Self.pullKey(source), let mark = sources[pull]?[Self.key([file.before, file.after])] else { return false }
        return mark.fingerprint != file.changeDigest
    }
    package static func mark(_ file: Change, source: Source, reviewed: Bool) throws {
        var state = try load()
        let mark = Mark(fingerprint: file.fingerprint, reviewedAt: Date.now.ISO8601Format())
        if let pull = pullKey(source) {
            let kept = file.changeDigest.map { Mark(fingerprint: $0, reviewedAt: mark.reviewedAt) }
            state.sources[pull, default: [:]][key([file.before, file.after])] = reviewed ? kept : nil
        }
        state.sources[key(source), default: [:]][key([file.before, file.after])] = reviewed ? mark : nil
        try JSONEncoder().encode(state).write(to: Session.home.appending(path: "review-state.json"), options: .atomic)
    }
}
