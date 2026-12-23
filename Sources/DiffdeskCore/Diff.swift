import Foundation

package extension String {
    var isTestPath: Bool {
        range(of: #"(^|/)(__tests__|tests?|[^/]*Tests?)(/|\.|$)|[._](test|spec)\."#, options: .regularExpression) != nil
    }
}

package struct Row: Identifiable {
    package let id: String
    package let raw: String
    package let old, new: Int?
    package var number: Int { new ?? old ?? 0 }
    package var text: String { number == 0 ? raw : String(raw.dropFirst()) }
    package var kind: String {
        switch raw.first {
        case "+": "addition"
        case "-": "deletion"
        case " ": "context"
        default: "metadata"
        }
    }
    package init(id: String, raw: String, old: Int?, new: Int?) {
        self.id = id
        self.raw = raw
        self.old = old
        self.new = new
    }
}

package struct Hunk: Identifiable {
    package let id, header: String
    package let oldStart, oldCount, start, count: Int
    package var rows: [Row] = []
    package var scope: String { header.components(separatedBy: "@@").last?.trimmingCharacters(in: .whitespaces) ?? "" }

    /// One line of a side-by-side diff: the old row, the new row, or the same unchanged row on both sides.
    package struct Pair: Identifiable {
        package let old, new: Row?
        package var id: String { "\(old?.id ?? "")|\(new?.id ?? "")" }
    }

    /// Rows lined up for a side-by-side view. A run of removed lines sits beside the added lines
    /// that follow it, first with first, and the longer run continues beside blanks.
    package var pairs: [Pair] {
        var result: [Pair] = [], removed: [Row] = [], added: [Row] = []
        func flush() {
            for i in 0..<max(removed.count, added.count) {
                result.append(Pair(old: i < removed.count ? removed[i] : nil, new: i < added.count ? added[i] : nil))
            }
            removed = []
            added = []
        }
        for row in rows {
            switch row.kind {
            case "deletion":
                // Removed lines after added ones start a new change.
                if !added.isEmpty { flush() }
                removed.append(row)
            case "addition": added.append(row)
            case "context":
                flush()
                result.append(Pair(old: row, new: row))
            default: break
            }
        }
        flush()
        return result
    }
}

/// A test that a change adds, removes or edits, for summarizing a test file without its code.
package struct TestCase: Identifiable, Equatable {
    package enum Status: String { case added, removed, changed }
    /// The row to jump to: the declaration, or the first changed line when the declaration is outside the diff.
    package let id: String
    package let name: String
    package var status: Status

    private static let quoted = try! NSRegularExpression(pattern: #"\b(?:it|test|scenario)(?:\.\w+)*(?:\([^)]*\))?\s*\(\s*(["'`])(.+?)\1"#)
    private static let backticked = try! NSRegularExpression(pattern: #"\bfun\s+`([^`]+)`"#)
    private static let function = try! NSRegularExpression(pattern: #"\b(?:fun|func|def|fn|void)\s+(\w+)\s*[(<]"#)
    private static let annotation = try! NSRegularExpression(pattern: #"^\s*(?:@(?:\w+\.)*(?:Test|ParameterizedTest|RepeatedTest|TestFactory)\b|#\[(?:\w+::)*test\b)"#)

    /// The test a line declares. `annotated` says the line before marked it as a test, as `@Test` and `#[test]` do.
    static func name(in line: String, annotated: Bool = false) -> String? {
        let range = NSRange(line.startIndex..., in: line)
        func group(_ expression: NSRegularExpression, _ index: Int) -> String? {
            expression.firstMatch(in: line, range: range).flatMap { Range($0.range(at: index), in: line) }.map { String(line[$0]) }
        }
        if let name = group(backticked, 1) ?? group(quoted, 2) { return name.prefix(1).uppercased() + name.dropFirst() }
        guard let name = group(function, 1) else { return nil }
        let inline = annotation.firstMatch(in: line, range: range) != nil
        guard annotated || inline || name.range(of: #"^(test|Test)(_|[A-Z0-9]|$)"#, options: .regularExpression) != nil else { return nil }
        let words = name.replacing(#/^(test|Test)_?/#, with: "").replacing("_", with: " ")
            .replacing(#/([a-z0-9])([A-Z])/#) { "\($0.1) \($0.2)" }.lowercased()
        return words.isEmpty ? name : words.prefix(1).uppercased() + words.dropFirst()
    }

    static func declaresFunction(_ line: String) -> Bool {
        function.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil
    }

    static func annotates(_ line: String) -> Bool {
        annotation.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil
    }
}

package struct Change: Identifiable {
    /// Tests the diff touches, in file order. A test whose declaration is unchanged counts as changed
    /// when lines inside it are, and a test removed and added again under one name is changed too.
    package var tests: [TestCase] {
        var found: [TestCase] = []
        for hunk in hunks {
            // Until a declaration appears, changed lines belong to the function the hunk header names.
            var open = TestCase.name(in: hunk.scope)
            var annotated = false
            for row in hunk.rows where row.number > 0 {
                let text = row.text
                if let name = TestCase.name(in: text, annotated: annotated) {
                    open = name
                    let status: TestCase.Status = row.kind == "addition" ? .added : .removed
                    if row.kind == "context" {
                    } else if let i = found.firstIndex(where: { $0.name == name }) {
                        if found[i].status != status { found[i].status = .changed }
                    } else {
                        found.append(TestCase(id: row.id, name: name, status: status))
                    }
                } else if TestCase.declaresFunction(text) {
                    open = nil
                } else if row.kind != "context", let open, !found.contains(where: { $0.name == open }) {
                    found.append(TestCase(id: row.id, name: open, status: .changed))
                }
                if !text.allSatisfy(\.isWhitespace) { annotated = TestCase.annotates(text) }
            }
        }
        return found
    }

    package let id: String
    package var before, after: String?
    package var binary = false
    package var hunks: [Hunk] = []
    package var added = 0, removed = 0
    package var path: String { after ?? before ?? "unknown" }
    package var name: String { (path as NSString).lastPathComponent }
    package var isTest: Bool { path.isTestPath }
    package var status: String {
        if binary { return "binary" }
        if before == nil { return "added" }
        if after == nil { return "deleted" }
        return before == after ? "modified" : "renamed"
    }

    /// Identifies what the file's change does, not where it sits: the added and removed lines in order.
    /// It survives new commits and rebases that leave this file's change alone. Nil for a file with no
    /// lines to compare, such as a binary, whose change cannot be told apart.
    package var changeDigest: String? {
        let changed = hunks.flatMap(\.rows).filter { $0.kind == "addition" || $0.kind == "deletion" }.map(\.raw)
        guard !changed.isEmpty else { return nil }
        let hash = changed.joined(separator: "\n").utf8.reduce(UInt64(14695981039346656037)) { ($0 ^ UInt64($1)) &* 1099511628211 }
        return "lines-" + String(hash, radix: 16)
    }

    package func oldLines(from newLines: [String]) -> [String] {
        var result: [String] = []
        var nextNew = 1
        for hunk in hunks {
            while nextNew < hunk.start, nextNew <= newLines.count {
                result.append(newLines[nextNew - 1])
                nextNew += 1
            }
            for row in hunk.rows {
                switch row.kind {
                case "deletion": result.append(row.text)
                case "context":
                    result.append(row.text)
                    nextNew += 1
                case "addition": nextNew += 1
                default: break
                }
            }
        }
        while nextNew <= newLines.count {
            result.append(newLines[nextNew - 1])
            nextNew += 1
        }
        return result
    }

    // Match src/lib/reviewState.ts, including JavaScript's UTF-16 hash input.
    package var fingerprint: String {
        var fields = [before ?? "null", after ?? "null", path, status, String(added),
                      String(removed), String(binary), String(added + removed > 2000)]
        for h in hunks {
            fields += [h.header, "\(h.oldStart)", "\(h.oldCount)", "\(h.start)", "\(h.count)"]
            for r in h.rows {
                fields += [r.kind, r.old.map(String.init) ?? "null", r.new.map(String.init) ?? "null", r.text, r.raw]
            }
        }
        let hash = fields.joined(separator: "\0").utf16.reduce(UInt32(2166136261)) { ($0 ^ UInt32($1)) &* 16777619 }
        return String(format: "%08x", hash)
    }

    package static func parse(_ patch: String) -> [Change] {
        var files: [Change] = []
        var old = 0, new = 0, left = 0, right = 0
        var hasHeader = false
        func path(_ value: String) -> String? {
            let name = value.components(separatedBy: "\t")[0]
            if name == "/dev/null" { return nil }
            return name.hasPrefix("a/") || name.hasPrefix("b/") ? String(name.dropFirst(2)) : name
        }
        for line in patch.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            if line.hasPrefix("diff --git ") {
                let pair = line.dropFirst(11).components(separatedBy: " b/")
                files.append(Change(id: "file-\(files.count)", before: path(pair[0]), after: pair.dropFirst().first))
                hasHeader = false
                left = 0
                right = 0
                continue
            }
            if line.hasPrefix("--- "), left == 0, right == 0 {
                if files.isEmpty || hasHeader { files.append(Change(id: "file-\(files.count)")) }
                files[files.count - 1].before = path(String(line.dropFirst(4)))
                hasHeader = true
                continue
            }
            guard let i = files.indices.last else { continue }
            if let m = line.firstMatch(of: #/^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@/#),
               let a = Int(m.1), let b = Int(m.3) {
                old = a
                new = b
                left = m.2.flatMap { Int($0) } ?? 1
                right = m.4.flatMap { Int($0) } ?? 1
                files[i].hunks.append(Hunk(id: "\(files[i].id):hunk-\(files[i].hunks.count)", header: line,
                                           oldStart: old, oldCount: left, start: new, count: right))
            } else if let j = files[i].hunks.indices.last {
                let minus = line.first == "-", plus = line.first == "+"
                let hasOld = minus || line.first == " ", hasNew = plus || line.first == " "
                let id = "\(files[i].hunks[j].id):line-\(files[i].hunks[j].rows.count)"
                files[i].hunks[j].rows.append(Row(id: id, raw: line, old: hasOld ? old : nil, new: hasNew ? new : nil))
                if hasOld { old += 1; left -= 1 }
                if hasNew { new += 1; right -= 1 }
                if minus { files[i].removed += 1 }
                if plus { files[i].added += 1 }
            } else if line.hasPrefix("+++ ") { files[i].after = path(String(line.dropFirst(4))) }
            else if line.hasPrefix("rename from ") { files[i].before = String(line.dropFirst(12)) }
            else if line.hasPrefix("rename to ") { files[i].after = String(line.dropFirst(10)) }
            else if line.hasPrefix("Binary files ") || line == "GIT binary patch" { files[i].binary = true }
        }
        return files
    }
}
