import Foundation

package struct Location: Identifiable {
    package let path: String
    package let line: Int
    package let text: String
    package let definition: Bool
    package var matches: [NSRange] = []
    package var id: String { "\(path):\(line)" }
}

package struct ReferenceFile: Identifiable {
    package let id: String
    package var lines: [Location] = []
    package var count = 0
    package var hasDefinition = false
    package var commonIndent = Int.max
}

extension Source {
    static let sourceGlobs = ["*.kt", "*.kts", "*.java", "*.ts", "*.tsx", "*.js", "*.jsx", "*.swift", "*.rs", "*.go", "*.py", "*.proto", "*.elm"]

    package func lookup(_ symbol: String) throws -> [Location] {
        let hits = try references(symbol).flatMap(\.lines).filter { !$0.matches.isEmpty }
        return hits.filter(\.definition) + hits.filter { !$0.definition }
    }

    package func references(_ symbol: String) throws -> [ReferenceFile] {
        guard let repoRoot else { throw Failure("Open a Git review to follow symbols.") }
        let revision = rightRevision
        let args = ["grep", "-n", "-z", "-I", "-C2", "-w", "-F", "-e", symbol]
            + (staged ? ["--cached"] : revision.map { [$0] } ?? [])
            + ["--"] + Source.sourceGlobs
        let output = try git(args, in: repoRoot)
        let name = NSRegularExpression.escapedPattern(for: symbol)
        let declaration = try NSRegularExpression(pattern: #"\b(?:class|object|type|struct|trait|interface|enum|protocol|message|service|rpc|fun|function|func|def|fn|val|var|let|const)\s+(?:\([^)]*\)\s*)?(?:\w+\.)?"# + name + #"\b"#)
        // Git merges overlapping context windows. With -z, context and hits use the same separators.
        let identifier = try NSRegularExpression(pattern: #"\b"# + name + #"\b"#)
        var files: [ReferenceFile] = []
        for line in output.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "\0", maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count == 3, let n = Int(parts[1]), parts[2].count < 1500 else { continue }
            let path = String(parts[0].dropFirst(revision.map { $0.count + 1 } ?? 0))
            let text = String(parts[2])
            let range = NSRange(text.startIndex..., in: text)
            let matches = identifier.matches(in: text, range: range).map(\.range)
            let definition = !matches.isEmpty && declaration.firstMatch(in: text, range: range) != nil
            if files.last?.id != path { files.append(ReferenceFile(id: path)) }
            let i = files.count - 1
            if !text.isEmpty {
                let indent = text.prefix(while: { $0 == " " }).count
                files[i].commonIndent = min(files[i].commonIndent, indent)
            }
            files[i].lines.append(Location(path: path, line: n, text: text, definition: definition, matches: matches))
            files[i].count += matches.count
            if definition { files[i].hasDefinition = true }
        }
        return files.filter { $0.count > 0 }.sorted { $0.hasDefinition && !$1.hasDefinition }
    }
}
