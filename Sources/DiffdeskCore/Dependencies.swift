import Foundation

/// A file outside the change that the change depends on, or that depends on the change.
package struct Dependency: Codable, Identifiable, Equatable {
    package let path: String
    /// Symbols used by changed lines that this file declares.
    package var defines: [String] = []
    /// Declarations touched by the change that this file references.
    package var references: [String] = []
    package var line = 1
    /// 1 for a direct dependency of the change, 2 for a dependency of one of those.
    package var depth = 1
    /// The direct symbol that led here, for indirect dependencies.
    package var via: String?
    package var id: String { path }
    package var reason: String {
        var parts: [String] = []
        if !defines.isEmpty { parts.append("defines " + defines.prefix(3).joined(separator: ", ")) }
        if !references.isEmpty { parts.append("uses " + references.prefix(3).joined(separator: ", ")) }
        if let via { parts.append("via " + via) }
        return parts.joined(separator: " · ")
    }
}

extension Source {
    private static let ignored: Set<String> = [
        "abstract", "async", "await", "break", "case", "catch", "class", "companion", "const", "continue", "data", "def",
        "default", "else", "enum", "export", "extends", "false", "final", "for", "from", "fun", "func", "function",
        "implements", "import", "inline", "interface", "internal", "let", "new", "nil", "null", "object", "open",
        "override", "package", "private", "protected", "pub", "public", "return", "sealed", "self", "static", "struct",
        "super", "suspend", "switch", "this", "throw", "throws", "true", "try", "type", "val", "var", "void", "when",
        "while", "with",
        "Any", "Array", "BigDecimal", "Boolean", "Byte", "Double", "Float", "Instant", "Int", "List", "LocalDate", "Long",
        "Map", "MutableList", "MutableMap", "MutableSet", "Nothing", "Optional", "Pair", "Set", "Short", "String",
        "Triple", "UUID", "Unit"
    ]
    private static let families = [["kt", "kts", "java"], ["ts", "tsx", "js", "jsx"]]
    private static let noise = try! NSRegularExpression(pattern: #"//.*|#\s.*|"(?:\\.|[^"\\])*"|'[^']*'|`[^`]*`"#)
    private static let identifier = try! NSRegularExpression(pattern: #"\b[A-Za-z_]\w{2,}\b"#)
    private static let prefix = #"(?:\([^)]*\)\s*)?(?:<[^>]*>\s*)?(?:\w+\.)?"#
    /// Types and functions. A match is a declaration wherever it appears.
    private static let declaration = try! NSRegularExpression(
        pattern: #"\b(?:class|object|interface|struct|trait|enum|protocol|message|service|rpc|fun|function|func|def|fn|type|typealias)\s+"# + prefix + #"([A-Za-z_]\w*)"#)
    /// Properties and constants. Untyped, indented ones are usually locals, which say nothing about other files.
    private static let property = try! NSRegularExpression(pattern: #"^(\s*).*?\b(?:val|var|let|const)\s+(?:\w+\.)?([A-Za-z_]\w*)(\s*:)?"#)

    private func grep(_ patterns: [String]) throws -> [(path: String, line: Int, text: String)] {
        guard let repoRoot else { throw Failure("Open a Git review to trace dependencies.") }
        let revision = rightRevision
        let args = ["grep", "-n", "-z", "-I"] + patterns
            + (staged ? ["--cached"] : revision.map { [$0] } ?? []) + ["--"] + Source.sourceGlobs
        return try git(args, in: repoRoot).split(whereSeparator: \.isNewline).compactMap { line in
            let parts = line.split(separator: "\0", maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count == 3, let n = Int(parts[1]), parts[2].count < 1500 else { return nil }
            return (String(parts[0].dropFirst(revision.map { $0.count + 1 } ?? 0)), n, String(parts[2]))
        }
    }

    private static func captures(_ regex: NSRegularExpression, _ group: Int, in text: String) -> [String] {
        regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            Range($0.range(at: group), in: text).map { String(text[$0]) }
        }
    }

    /// Names that `text` declares, and whether each is a type or function. Local variables do not count.
    private static func declared(in text: String) -> [(name: String, strong: Bool)] {
        var names = captures(declaration, 1, in: text).map { ($0, true) }
        if let match = property.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           match.range(at: 1).length == 0 || match.range(at: 3).location != NSNotFound,
           let range = Range(match.range(at: 2), in: text) {
            names.append((String(text[range]), false))
        }
        return names
    }

    /// The identifiers on a line of code. Comments, strings and package lines have none.
    private static func names(in text: String) -> [String] {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("*") || trimmed.hasPrefix("/*") || trimmed.hasPrefix("package ") { return [] }
        let code = noise.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: " ")
        let found = captures(identifier, 0, in: code)
        // An import names one symbol. Its package segments are not uses.
        if trimmed.hasPrefix("import "), !trimmed.contains("{") { return Array(found.suffix(1)) }
        return found
    }

    private static func indent(_ line: String) -> Int { line.prefix(while: { $0 == " " || $0 == "\t" }).count }

    /// Names used by the declaration that starts on `line`, read up to the end of its block.
    private static func bodyNames(_ lines: [String], from line: Int) -> Set<String> {
        guard lines.indices.contains(line - 1) else { return [] }
        let depth = indent(lines[line - 1])
        var names: Set<String> = []
        for (offset, text) in lines[(line - 1)...].prefix(120).enumerated() {
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            if offset > 0, !trimmed.isEmpty, indent(text) <= depth, !trimmed.hasPrefix(")"), !trimmed.hasPrefix("}") { break }
            names.formUnion(Source.names(in: text))
            if offset > 0, indent(text) <= depth, trimmed.hasPrefix("}") { break }
        }
        return names
    }

    /// The function or type that contains `line`.
    private static func enclosing(_ lines: [String], line: Int) -> String? {
        guard lines.indices.contains(line - 1) else { return nil }
        var depth = indent(lines[line - 1])
        for text in lines[..<(line - 1)].reversed().prefix(400) where !text.trimmingCharacters(in: .whitespaces).isEmpty {
            guard indent(text) < depth else { continue }
            if let name = captures(declaration, 1, in: text).first { return name }
            depth = indent(text)
        }
        return nil
    }

    private static let constant = try! NSRegularExpression(pattern: #"^\s*([A-Z][A-Z0-9_]{2,})\s*(?:=|,|\(|;|$)"#)

    /// Names a changed file offers to the other files in the change: its types, functions, top-level
    /// constants and enum values that the diff shows, plus the name the file itself goes by.
    private static func offered(by file: Change) -> Set<String> {
        var names: Set<String> = []
        let stem = file.name.prefix { $0 != "." }
        if stem.count > 2 {
            let words = stem.split { $0 == "-" || $0 == "_" }
            let pascal = words.map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined()
            names.formUnion(words.count > 1 ? [pascal, pascal.prefix(1).lowercased() + pascal.dropFirst()] : [String(stem)])
        }
        for hunk in file.hunks {
            names.formUnion(captures(declaration, 1, in: hunk.scope))
            for row in hunk.rows where row.kind == "addition" || row.kind == "context" {
                let text = row.text
                names.formUnion(captures(declaration, 1, in: text))
                if row.kind == "addition" { names.formUnion(captures(constant, 1, in: text)) }
                if let match = property.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                   match.range(at: 1).length == 0, let range = Range(match.range(at: 2), in: text) {
                    names.insert(String(text[range]))
                }
            }
        }
        return names.subtracting(ignored)
    }

    /// Puts a change in reading order: a file comes after the changed files it uses, and tests come last,
    /// in the order of the code they exercise. Files that say nothing about each other keep the order
    /// Git gave them. It reads only the diff, so it misses a use of something the diff does not show.
    package static func readingOrder(_ files: [Change]) -> [Change] {
        let offers = files.map(offered)
        var owners: [String: [Int]] = [:]
        for (i, names) in offers.enumerated() { for name in names { owners[name, default: []].append(i) } }
        let languages = files.map { file -> [String] in
            let ext = (file.path as NSString).pathExtension
            return families.first { $0.contains(ext) } ?? [ext]
        }
        // needs[i] holds the files i uses.
        var needs = files.map { _ in Set<Int>() }
        for (i, file) in files.enumerated() where !file.binary {
            var used: Set<String> = []
            for hunk in file.hunks { for row in hunk.rows where row.kind == "addition" { used.formUnion(names(in: row.text)) } }
            for name in used.subtracting(offers[i]) {
                // A name several files declare says little about which one is meant.
                guard let found = owners[name], found.count <= 3 else { continue }
                for owner in found where owner != i && (languages[owner] == ["proto"] || languages[owner] == languages[i]) {
                    needs[i].insert(owner)
                }
            }
        }
        var position: [Int: Int] = [:]
        /// Takes a file once the files it needs are placed. In a cycle, the file needing the fewest goes first.
        func place(_ group: [Int], rank: (Int) -> Int) {
            var left = group
            while !left.isEmpty {
                let pending = { (i: Int) in needs[i].filter { left.contains($0) && $0 != i }.count }
                let next = left.min { (pending($0), rank($0), $0) < (pending($1), rank($1), $1) }!
                position[next] = position.count
                left.removeAll { $0 == next }
            }
        }
        let tests = files.indices.filter { files[$0].isTest }
        place(files.indices.filter { !files[$0].isTest }) { _ in 0 }
        let code = position
        place(tests) { test in needs[test].compactMap { code[$0] }.max() ?? Int.max }
        return files.indices.sorted { position[$0]! < position[$1]! }.map { files[$0] }
    }

    /// Traces dependencies with `git grep`, so it matches names, not resolved symbols.
    /// Depth 1 is what the changed lines use and what uses them. Each further level repeats
    /// that from the declarations found. Names declared in more than three files are skipped.
    package func dependencies(of files: [Change], depth: Int = 2) throws -> [Dependency] {
        let changed = Set(files.flatMap { [$0.before, $0.after].compactMap { $0 } })
        // Name to the name that led to it. Empty for the change itself.
        var uses: [String: String] = [:], touched: [String: String] = [:]
        for file in files where !file.binary {
            for hunk in file.hunks {
                // The hunk header or a context line names the declaration that encloses the edit.
                var outer = Source.captures(Source.declaration, 1, in: hunk.scope)
                for row in hunk.rows {
                    guard row.kind == "addition" || row.kind == "deletion" else {
                        let names = Source.captures(Source.declaration, 1, in: row.text)
                        if !names.isEmpty || row.text.hasPrefix("}") { outer = names }
                        continue
                    }
                    for name in Source.names(in: row.text) { uses[name] = "" }
                    for name in outer + Source.captures(Source.declaration, 1, in: row.text) { touched[name] = "" }
                }
            }
        }

        // A Kotlin change does not depend on a TypeScript type of the same name. Protos generate code for every language.
        var languages: Set<String> = ["proto"]
        for path in changed {
            let ext = (path as NSString).pathExtension
            languages.formUnion(Source.families.first { $0.contains(ext) } ?? [ext])
        }
        // One pass lists every declaration in the repository. A search per batch of names took minutes on large changes.
        var definitions: [String: [String: (line: Int, strong: Bool)]] = [:], crowded: Set<String> = []
        let keywords = "class|object|interface|struct|trait|enum|protocol|message|service|rpc|fun|function|func|def|fn|type|typealias|val|var|let|const"
        // POSIX classes, because Apple Git has no PCRE and its ERE lacks \b and \w.
        for hit in try grep(["-E", "-e", "(^|[^[:alnum:]_])(\(keywords))[[:space:]]+[[:alnum:]_(<]"])
        where languages.contains((hit.path as NSString).pathExtension) {
            for found in Source.declared(in: hit.text) where !crowded.contains(found.name) {
                let earlier = definitions[found.name]?[hit.path]
                definitions[found.name, default: [:]][hit.path] =
                    (min(hit.line, earlier?.line ?? .max), found.strong || earlier?.strong == true)
                if definitions[found.name]!.count > 3 {
                    definitions[found.name] = nil
                    crowded.insert(found.name)
                }
            }
        }
        var seen = Set(uses.keys)
        var contents: [String: [String]] = [:]
        var result: [String: Dependency] = [:]
        func lines(_ path: String) -> [String]? {
            if let saved = contents[path] { return saved }
            guard contents.count < 100, let text = try? content(path) else { return nil }
            contents[path] = text.components(separatedBy: "\n")
            return contents[path]
        }
        func known(_ name: String) -> [String: (line: Int, strong: Bool)]? {
            Source.ignored.contains(name) ? nil : definitions[name]
        }
        func add(_ path: String, line: Int, level: Int, via: String, update: (inout Dependency) -> Void) {
            guard !changed.contains(path) else { return }
            if let existing = result[path], existing.depth < level { return }
            var entry = result[path] ?? Dependency(path: path, line: line, depth: level, via: via.isEmpty ? nil : via)
            update(&entry)
            result[path] = entry
        }
        for level in 1...max(1, depth) {
            var nextUses: [String: String] = [:], nextTouched: [String: String] = [:]
            for (name, via) in uses.sorted(by: { $0.key < $1.key }) {
                // Past the first level, property names are too common to trust.
                for (path, found) in (known(name) ?? [:]).sorted(by: { $0.key < $1.key }) where level == 1 || found.strong {
                    add(path, line: found.line, level: level, via: via) { $0.defines.append(name) }
                    guard level < depth, let text = lines(path) else { continue }
                    for used in Source.bodyNames(text, from: found.line) where seen.insert(used).inserted {
                        nextUses[used] = name
                    }
                }
            }

            let targets = touched.keys.filter { known($0) != nil }.sorted().prefix(60)
            if !targets.isEmpty {
                var users: [String: [String: Int]] = [:]
                // -o prints only the matched name. A regex, because -F with -w takes minutes on many names.
                for hit in try grep(["-o", "-w", "-E", "-e", "(" + targets.joined(separator: "|") + ")"]) {
                    users[hit.text, default: [:]][hit.path] = min(hit.line, users[hit.text]?[hit.path] ?? .max)
                }
                for (name, paths) in users.sorted(by: { $0.key < $1.key }) where paths.keys.filter({ !changed.contains($0) }).count <= 80 {
                    for (path, line) in paths.sorted(by: { $0.key < $1.key }) where known(name)?[path] == nil {
                        add(path, line: line, level: level, via: touched[name] ?? "") { $0.references.append(name) }
                        guard level < depth, !changed.contains(path), let text = lines(path),
                              let outer = Source.enclosing(text, line: line), outer != name, nextTouched[outer] == nil else { continue }
                        nextTouched[outer] = name
                    }
                }
            }
            uses = nextUses
            touched = nextTouched
            if uses.isEmpty && touched.isEmpty { break }
        }
        return result.values.sorted {
            ($0.depth, $0.path.isTestPath ? 1 : 0, -($0.defines.count + $0.references.count), $0.path)
                < ($1.depth, $1.path.isTestPath ? 1 : 0, -($1.defines.count + $1.references.count), $1.path)
        }
    }
}
