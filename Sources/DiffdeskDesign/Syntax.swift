import SwiftUI

package enum Syntax {
    // One bag of keywords covers every language the app shows. Proto declarations that share a spelling
    // with common identifiers (`message Foo`, `map<`) need a lookahead, so plain code does not recolor.
    static let pattern = try! NSRegularExpression(pattern: #"//.*|# .*|"(?:\\.|[^"\\])*"|'[^']*'|\b(?:as|is|override|suspend|fun|val|var|func|let|fn|pub|async|await|private|public|const|def|class|struct|enum|type|import|from|package|return|if|else|when|switch|case|for|in|try|throw|throws|new|function|export|true|false|nil|null|self|syntax|rpc|returns|oneof|repeated|optional|required|reserved|extend)\b|\b(?:message|service)(?=\s+[A-Z])|\bmap(?=\s*<)|\boption(?=\s+[\w.]+\s*=)|\b(?:string|boolean|bool|bytes|double|float|int32|int64|uint32|uint64|sint32|sint64|fixed32|fixed64|sfixed32|sfixed64)\b|\b[A-Z]\w*|\b\w+(?=\()|\b\d+\b"#)
    static let scalars: Set<String> = [
        "string", "boolean", "bool", "bytes", "double", "float",
        "int32", "int64", "uint32", "uint64", "sint32", "sint64", "fixed32", "fixed64", "sfixed32", "sfixed64"
    ]
    static let paperPattern = try! NSRegularExpression(pattern: pattern.pattern + #"|\b(?:internal|external|protected|sealed|abstract|data(?=\s+(?:class|object))|object|interface|companion|inline|lateinit|open(?=\s+(?:class|fun|val|var)))\b|[.=<>!+*%&|?:-]+"#)
    static let builtins: Set<String> = [
        "String", "Char", "Int", "Long", "Short", "Byte", "Float", "Double", "Boolean", "Unit", "Any", "Nothing",
        "Array", "List", "Map", "Set", "Pair", "Triple", "MutableList", "MutableMap", "MutableSet"
    ]
    static let identifiers = try! NSRegularExpression(pattern: #"\b[a-zA-Z_]\w*\b"#)
    static let delimiterPattern = try! NSRegularExpression(pattern: #"[()\[\]{}]"#)
    package static func paint(_ text: String, palette: CodePalette, changes: [NSRange] = [], tint: Color = .clear, links: Bool = false, line: Int? = nil, mark: String? = nil, brackets: [NSRange] = [], delimiters row: String? = nil) -> AttributedString {
        var result = AttributedString(text)
        let ink: Color = palette.paper ? palette.type : .primary
        if palette.paper { result.foregroundColor = ink }
        if let row, text.utf8.count < 4096 {
            let full = NSRange(text.startIndex..., in: text)
            for match in delimiterPattern.matches(in: text, range: full) {
                guard let range = Range(match.range, in: text), let indices = Range(range, in: result) else { continue }
                var url = URLComponents()
                url.scheme = "diffdesk"
                url.host = "delimiter"
                url.queryItems = [URLQueryItem(name: "row", value: row), URLQueryItem(name: "column", value: String(match.range.location))]
                result[indices].link = url.url
                result[indices].foregroundColor = ink
                result[indices].underlineStyle = []
            }
        }
        guard text.utf8.count < 4096 else { return result }
        for change in changes {
            if let range = Range(change, in: text), let indices = Range(range, in: result) {
                result[indices].backgroundColor = tint.opacity(0.22)
            }
        }
        let full = NSRange(text.startIndex..., in: text)
        let matches = (palette.paper ? paperPattern : pattern).matches(in: text, range: full)
        if links || mark != nil {
            for m in identifiers.matches(in: text, range: full) {
                guard let range = Range(m.range, in: text), let indices = Range(range, in: result) else { continue }
                let token = text[range]
                if let mark, token == mark { result[indices].backgroundColor = .yellow.opacity(0.45) }
                guard links, !matches.contains(where: { NSLocationInRange(m.range.location, $0.range) && $0.range != m.range }) else { continue }
                if matches.contains(where: { $0.range == m.range }), token.first?.isUppercase != true, text[range.upperBound...].first != "(" { continue }
                let position = line.map { "\($0)/\(m.range.location)/" } ?? ""
                result[indices].link = URL(string: "diffdesk://symbol/\(position)\(token)")
                result[indices].foregroundColor = ink
                result[indices].underlineStyle = []
            }
        }
        for m in matches {
            guard let range = Range(m.range, in: text), let indices = Range(range, in: result) else { continue }
            let token = text[range]
            let color: Color
            switch token.first {
            case "/", "#": color = palette.comment
            case "\"", "'": color = palette.string
            default:
                if token.first?.isNumber == true || (palette.paper && builtins.contains(String(token))) { color = palette.number }
                else if scalars.contains(String(token)) || token.first?.isUppercase == true { color = palette.type }
                else if token.first?.isLetter == true && text[range.upperBound...].first == "(" { color = palette.function }
                else { color = palette.keyword }
            }
            result[indices].foregroundColor = color
        }
        for bracket in brackets {
            if let range = Range(bracket, in: text), let indices = Range(range, in: result) {
                result[indices].backgroundColor = Color.accentColor.opacity(0.32)
            }
        }
        return result
    }
}
