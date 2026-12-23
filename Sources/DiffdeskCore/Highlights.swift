import Foundation

package struct DelimiterPosition: Equatable {
    package var row: String
    package var column: Int
    package init(row: String, column: Int) {
        self.row = row
        self.column = column
    }
}

package struct DelimiterMatch: Equatable {
    package var positions: [DelimiterPosition]
    package init(positions: [DelimiterPosition]) {
        self.positions = positions
    }

    package func ranges(for row: String) -> [NSRange] {
        positions.filter { $0.row == row }.map { NSRange(location: $0.column, length: 1) }
    }
}

package enum Delimiters {
    package static func selection(in url: URL) -> (row: String, column: Int)? {
        guard url.scheme == "diffdesk", url.host == "delimiter",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let row = items.first(where: { $0.name == "row" })?.value,
              let columnText = items.first(where: { $0.name == "column" })?.value,
              let column = Int(columnText) else { return nil }
        return (row, column)
    }

    private struct Token {
        var row: String
        var column: Int
        var family: UInt16
        var open: Bool
    }

    package static func match(in rows: [Row], row selectedRow: String, column selectedColumn: Int) -> DelimiterMatch? {
        var tokens: [Token] = []
        var blockComment = false
        for row in rows {
            tokens += scan(row.text, row: row.id, blockComment: &blockComment)
        }
        guard let at = tokens.firstIndex(where: { $0.row == selectedRow && $0.column == selectedColumn }) else { return nil }
        let selected = tokens[at]
        if selected.open {
            var depth = 0
            for candidate in tokens[at...] where candidate.family == selected.family {
                depth += candidate.open ? 1 : -1
                if depth == 0 { return DelimiterMatch(positions: [position(selected), position(candidate)]) }
            }
        } else {
            var depth = 0
            var index = at
            while index >= 0 {
                let candidate = tokens[index]
                if candidate.family == selected.family {
                    depth += candidate.open ? -1 : 1
                    if depth == 0 { return DelimiterMatch(positions: [position(candidate), position(selected)]) }
                }
                index -= 1
            }
        }
        return nil
    }

    private static func position(_ token: Token) -> DelimiterPosition {
        DelimiterPosition(row: token.row, column: token.column)
    }

    private static func scan(_ text: String, row: String, blockComment: inout Bool) -> [Token] {
        let units = Array(text.utf16)
        var result: [Token] = []
        var quote: UInt16?
        var escaped = false
        var index = 0
        while index < units.count {
            let unit = units[index]
            let next = index + 1 < units.count ? units[index + 1] : nil
            if blockComment {
                if unit == 42, next == 47 { blockComment = false; index += 1 }
                index += 1
                continue
            }
            if let active = quote {
                if escaped { escaped = false }
                else if unit == 92 { escaped = true }
                else if unit == active { quote = nil }
                index += 1
                continue
            }
            switch unit {
            case 34, 39, 96: quote = unit
            case 35: return result
            case 47 where next == 47: return result
            case 47 where next == 42: blockComment = true; index += 1
            case 40, 91, 123: result.append(Token(row: row, column: index, family: unit, open: true))
            case 41: result.append(Token(row: row, column: index, family: 40, open: false))
            case 93: result.append(Token(row: row, column: index, family: 91, open: false))
            case 125: result.append(Token(row: row, column: index, family: 123, open: false))
            default: break
            }
            index += 1
        }
        return result
    }
}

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
