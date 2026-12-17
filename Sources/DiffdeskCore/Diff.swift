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
}

package struct Change: Identifiable {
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
