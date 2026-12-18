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

    mutating func add(_ line: Location) {
        if !line.text.isEmpty { commonIndent = min(commonIndent, line.text.prefix(while: { $0 == " " }).count) }
        lines.append(line)
        count += line.matches.count
        if line.definition { hasDefinition = true }
    }
}

extension Source {
    static let sourceGlobs = ["*.kt", "*.kts", "*.java", "*.ts", "*.tsx", "*.js", "*.jsx", "*.swift", "*.rs", "*.go", "*.py", "*.proto", "*.elm"]

    package func lookup(_ symbol: String) throws -> [Location] {
        let hits = try references(symbol).flatMap(\.lines).filter { !$0.matches.isEmpty }
        return hits.filter(\.definition) + hits.filter { !$0.definition }
    }

    package func references(_ symbol: String) throws -> [ReferenceFile] {
        let declaration = try Source.declaration(symbol)
        let identifier = try Source.identifier(symbol)
        var files: [ReferenceFile] = []
        for hit in try grep(symbol, context: true) {
            let range = NSRange(hit.text.startIndex..., in: hit.text)
            let matches = identifier.matches(in: hit.text, range: range).map(\.range)
            let definition = !matches.isEmpty && declaration.firstMatch(in: hit.text, range: range) != nil
            if files.last?.id != hit.path { files.append(ReferenceFile(id: hit.path)) }
            files[files.count - 1].add(Location(path: hit.path, line: hit.line, text: hit.text, definition: definition, matches: matches))
        }
        // `import a.Order.State as OrderState` names something declared as `State`, which the search above cannot find.
        let named = files.flatMap(\.lines).filter { !$0.matches.isEmpty }.map(\.text)
        for target in Source.aliasTargets(of: symbol, in: named) where target.leaf != symbol {
            for lines in (try? definitions(of: target)) ?? [] {
                guard let path = lines.first?.path else { continue }
                if let i = files.firstIndex(where: { $0.id == path }) {
                    let known = Set(files[i].lines.filter { !$0.matches.isEmpty }.map(\.line))
                    let kept = files[i].lines.filter { old in !lines.contains { $0.line == old.line && !known.contains(old.line) } }
                    let added = lines.filter { !known.contains($0.line) }
                    files[i] = ReferenceFile(id: path)
                    for line in (kept + added).sorted(by: { $0.line < $1.line }) { files[i].add(line) }
                } else {
                    files.append(ReferenceFile(id: path))
                    for line in lines { files[files.count - 1].add(line) }
                }
            }
        }
        return files.filter { $0.count > 0 }.sorted { $0.hasDefinition && !$1.hasDefinition }
    }

    /// What an import or type alias renames: `a.b.Order.State` is `State` inside `Order` in package `a.b`.
    package struct AliasTarget: Hashable {
        package var leaf: String
        package var parents: [String] = []
        package var package = ""
        /// Part of the path of the file that declares it, when the import names a module.
        var module = ""

        init?(_ qualified: String, module: String = "") {
            var parts = qualified.replacingOccurrences(of: "::", with: ".").split(separator: ".").map(String.init)
            guard let leaf = parts.popLast() else { return nil }
            self.leaf = leaf
            while let last = parts.last, last.first?.isUppercase == true { parents.insert(parts.removeLast(), at: 0) }
            package = parts.joined(separator: ".")
            self.module = module
        }
    }

    package static func aliasTargets(of symbol: String, in lines: [String]) -> [AliasTarget] {
        let name = NSRegularExpression.escapedPattern(for: symbol)
        // Kotlin, Rust and Python `import a.B as S`; Python `from a import B as S`; TypeScript `B as S` in braces;
        // Kotlin and Swift `typealias S = a.B`.
        let patterns = [
            #"\bfrom\s+([\w.]+)\s+import\b.*?\b(\w+)\s+as\s+"# + name + #"\b"#,
            #"\b(?:import|use)\s+([\w.:]+?)\s+as\s+"# + name + #"\b"#,
            #"\btypealias\s+"# + name + #"\b[^=]*=\s*([\w.]+)"#,
            #"[{,]\s*(\w+)\s+as\s+"# + name + #"\b(?:.*?\bfrom\s+["']([^"']+)["'])?"#,
            #"^\s*(\w+)\s+as\s+"# + name + #"\s*,?\s*$"#,
        ].compactMap { try? NSRegularExpression(pattern: $0) }
        var found: [AliasTarget] = []
        for line in lines {
            let range = NSRange(line.startIndex..., in: line)
            for (i, pattern) in patterns.enumerated() {
                guard let match = pattern.firstMatch(in: line, range: range) else { continue }
                let groups = (1..<match.numberOfRanges).map { Range(match.range(at: $0), in: line).map { String(line[$0]) } ?? "" }
                let target = i == 0 ? AliasTarget(groups[0] + "." + groups[1])
                    : i == 3 ? AliasTarget(groups[0], module: (groups[1] as NSString).lastPathComponent)
                    : AliasTarget(groups[0])
                if let target, !found.contains(target) { found.append(target) }
                break
            }
        }
        return found
    }

    /// Declarations of an alias's target, each with its surrounding lines. Several can share a name,
    /// so the enclosing types must match, and the package or module picks among the rest.
    private func definitions(of target: AliasTarget) throws -> [[Location]] {
        let declares = try Source.declaration(target.leaf), identifier = try Source.identifier(target.leaf)
        let parents = try target.parents.map(Source.declaration)
        func matches(_ expression: NSRegularExpression, _ text: some StringProtocol) -> Bool {
            let text = String(text)
            return expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
        }
        var candidates = try grep(target.leaf, context: false).filter { matches(declares, $0.text) }
        if let parent = parents.last, let name = target.parents.last {
            let owners = Set(try grep(name, context: false).filter { matches(parent, $0.text) }.map(\.path))
            candidates = candidates.filter { owners.contains($0.path) }
        }
        let folder = target.module.isEmpty ? target.package.replacingOccurrences(of: ".", with: "/") : target.module
        let near = { (path: String) in !folder.isEmpty && path.contains(folder) }
        candidates = candidates.filter { near($0.path) } + candidates.filter { !near($0.path) }
        var contents: [String: [Substring]] = [:]
        var found: [(score: Int, lines: [Location])] = []
        for candidate in candidates.prefix(40) {
            if contents[candidate.path] == nil {
                contents[candidate.path] = try content(candidate.path).split(separator: "\n", omittingEmptySubsequences: false)
            }
            guard let lines = contents[candidate.path], lines.indices.contains(candidate.line - 1) else { continue }
            let indent = { (line: Substring) in line.prefix { $0 == " " || $0 == "\t" }.count }
            // Each enclosing type is the nearest line above with a smaller indent.
            var shown = Set(max(1, candidate.line - 2)...min(lines.count, candidate.line + 2))
            var at = candidate.line - 1, nested = true
            for parent in parents.reversed() {
                let depth = indent(lines[at])
                guard let outer = lines[..<at].lastIndex(where: { !$0.allSatisfy(\.isWhitespace) && indent($0) < depth }),
                      matches(parent, lines[outer]) else { nested = false; break }
                shown.insert(outer + 1)
                at = outer
            }
            guard nested else { continue }
            let package = target.package
            let packaged = !package.isEmpty && lines.prefix(80).contains {
                let line = $0.trimmingCharacters(in: .whitespaces)
                return line == "package \(package)" || line == "package \(package);" || line.contains("java_package = \"\(package)\"")
            }
            found.append(((packaged ? 2 : 0) + (near(candidate.path) ? 1 : 0), shown.sorted().map { number in
                let text = String(lines[number - 1])
                let declared = number == candidate.line
                let range = identifier.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))?.range
                return Location(path: candidate.path, line: number, text: text, definition: declared,
                                matches: declared ? [range].compactMap { $0 } : [])
            }))
        }
        let best = found.map(\.score).max()
        return found.filter { $0.score == best }.prefix(3).map(\.lines)
    }

    private static let keywords = "class|object|type|typealias|struct|trait|interface|enum|protocol|message|service|rpc|fun|function|func|def|fn|val|var|let|const"
    private static func declaration(_ name: String) throws -> NSRegularExpression {
        try NSRegularExpression(pattern: #"\b(?:"# + keywords + #")\s+(?:\([^)]*\)\s*)?(?:\w+\.)?"# + NSRegularExpression.escapedPattern(for: name) + #"\b"#)
    }
    private static func identifier(_ name: String) throws -> NSRegularExpression {
        try NSRegularExpression(pattern: #"\b"# + NSRegularExpression.escapedPattern(for: name) + #"\b"#)
    }

    private func grep(_ symbol: String, context: Bool) throws -> [(path: String, line: Int, text: String)] {
        guard let repoRoot else { throw Failure("Open a Git review to follow symbols.") }
        let revision = rightRevision
        let args = ["grep", "-n", "-z", "-I"] + (context ? ["-C2"] : []) + ["-w", "-F", "-e", symbol]
            + (staged ? ["--cached"] : revision.map { [$0] } ?? [])
            + ["--"] + Source.sourceGlobs
        // Git merges overlapping context windows. With -z, context and hits use the same separators.
        return try git(args, in: repoRoot).split(whereSeparator: \.isNewline).compactMap { line in
            let parts = line.split(separator: "\0", maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count == 3, let n = Int(parts[1]), parts[2].count < 1500 else { return nil }
            return (String(parts[0].dropFirst(revision.map { $0.count + 1 } ?? 0)), n, String(parts[2]))
        }
    }
}
