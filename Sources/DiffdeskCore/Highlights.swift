import Foundation

package struct Highlights {
    package var moves: [String: Row] = [:]
    package var words: [String: [NSRange]] = [:]

    package init(_ files: [Change]) {
        for file in files {
            let rows = file.hunks.flatMap(\.rows)
            let candidates = rows.filter { ($0.kind == "addition" || $0.kind == "deletion") && $0.text.trimmingCharacters(in: .whitespaces).count >= 10 }
            for pair in Dictionary(grouping: candidates, by: { $0.text.trimmingCharacters(in: .whitespaces) }).values {
                guard pair.count == 2, pair[0].kind != pair[1].kind,
                      abs(pair[0].number - pair[1].number) > 2 else { continue }
                moves[pair[0].id] = pair[1]
                moves[pair[1].id] = pair[0]
            }
            for h in file.hunks {
                var deleted: [Row] = []
                var offset = 0
                for row in h.rows where moves[row.id] == nil {
                    switch row.kind {
                    case "deletion":
                        if offset > 0 { deleted = []; offset = 0 }
                        deleted.append(row)
                    case "addition":
                        defer { offset += 1 }
                        guard offset < deleted.count else { continue }
                        compare(deleted[offset], row)
                    default: deleted = []; offset = 0
                    }
                }
            }
        }
    }

    private mutating func compare(_ old: Row, _ new: Row) {
        guard old.raw.utf8.count + new.raw.utf8.count < 2048 else { return }
        func tokens(_ row: Row) -> [Substring] {
            row.text.matches(of: #/\w+|\s+|[^\w\s]/#).map(\.output)
        }
        let a = tokens(old), b = tokens(new)
        let changes = b.difference(from: a)
        guard changes.count < max(a.count, b.count) else { return }
        for change in changes {
            switch change {
            case .remove(let i, _, _): words[old.id, default: []].append(NSRange(a[i].startIndex..<a[i].endIndex, in: old.text))
            case .insert(let i, _, _): words[new.id, default: []].append(NSRange(b[i].startIndex..<b[i].endIndex, in: new.text))
            }
        }
    }
}
