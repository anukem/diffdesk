import Foundation

package struct Failure: LocalizedError {
    package let errorDescription: String?
    package init(_ message: String) { errorDescription = message }
}

package func git(_ args: [String], in directory: String) throws -> String {
    let task = Process(), pipe = Pipe()
    task.executableURL = URL(filePath: "/usr/bin/git")
    task.arguments = ["-C", directory, "-c", "core.quotePath=false"] + args
    task.standardOutput = pipe
    try task.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    task.waitUntilExit()
    if task.terminationStatus == 1 && args.first == "grep" { return "" }
    guard task.terminationStatus == 0 else { throw Failure("Git failed: git \(args.joined(separator: " "))") }
    return String(decoding: data, as: UTF8.self)
}

package struct Source: Codable {
    package var kind = "git"
    package var repoRoot, workingDirectory, range, path, label: String?
    package var pull: Pull?
    package var staged = false, all = false
    package init() {}

    enum CodingKeys: String, CodingKey { case kind, repoRoot, workingDirectory, range, path, label, staged, all, pull }
    package init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(String.self, forKey: .kind)
        pull = try c.decodeIfPresent(Pull.self, forKey: .pull)
        repoRoot = try c.decodeIfPresent(String.self, forKey: .repoRoot)
        workingDirectory = try c.decodeIfPresent(String.self, forKey: .workingDirectory)
        range = try c.decodeIfPresent(String.self, forKey: .range)
        path = try c.decodeIfPresent(String.self, forKey: .path)
        label = try c.decodeIfPresent(String.self, forKey: .label)
        staged = try c.decodeIfPresent(Bool.self, forKey: .staged) ?? false
        all = try c.decodeIfPresent(Bool.self, forKey: .all) ?? false
    }
    package var editable: Bool { repoRoot != nil && !staged && range == nil }
    package var title: String {
        if let pull { return "#\(pull.number) \(pull.title)" }
        return range ?? path ?? label ?? (kind == "stdin" ? "Standard input" : staged ? "Staged changes" : all ? "All changes" : "Working tree")
    }
    package func diff() throws -> String {
        guard let root = repoRoot else { throw Failure("No Git repository") }
        var args = ["diff", "--no-ext-diff", "--no-color", "--src-prefix=a/", "--dst-prefix=b/"]
        if staged { args.append("--cached") }
        if all { args.append("HEAD") }
        if let range { args.append(range) }
        return try git(args + ["--"], in: root)
    }
    package func file(_ path: String) throws -> URL {
        guard editable, let repoRoot else { throw Failure("Read-only source") }
        let root = URL(filePath: repoRoot).resolvingSymlinksInPath()
        let url = root.appending(path: path).standardizedFileURL
        guard url.resolvingSymlinksInPath().path.hasPrefix(root.path + "/"),
              try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw Failure("Not a regular file inside the checkout")
        }
        return url
    }
    package var rightRevision: String? {
        guard let range, range.contains(".."), let end = range.components(separatedBy: "..").last else { return nil }
        let ref = end.drop(while: { $0 == "." })
        return ref.isEmpty ? "HEAD" : String(ref)
    }
    package func repositoryFiles() throws -> [String] {
        guard let repoRoot else { throw Failure("This review has no Git repository.") }
        let args = rightRevision.map { ["ls-tree", "-rz", "--name-only", $0] } ?? ["ls-files", "-z", "--cached", "--deduplicate"]
        return try git(args, in: repoRoot).split(separator: "\0").map(String.init)
    }
    package func content(_ path: String) throws -> String {
        guard let repoRoot else { throw Failure("Patch does not include surrounding source") }
        if staged { return try git(["show", ":\(path)"], in: repoRoot) }
        if let ref = rightRevision {
            return try git(["show", "\(ref):\(path)"], in: repoRoot)
        }
        var tree = self
        tree.range = nil
        return try String(contentsOf: tree.file(path), encoding: .utf8)
    }
    package func commits() throws -> [String] {
        guard let range, range.contains(".."), let repoRoot else { return [] }
        var revision = range
        if range.contains("...") {
            let refs = range.components(separatedBy: "...")
            revision = "\(refs[0])..\(refs[1])"
        }
        return try git(["log", "--reverse", "--format=%H %s", revision, "--"], in: repoRoot)
            .split(separator: "\n").map(String.init)
    }
}

package struct Options: Codable {
    package var wait = true, copyToClipboard = false
    package var outputFormat = "markdown"
    package var outputPath, aiCommand: String?
    package init() {}
}

package struct Session: Codable {
    package var schemaVersion = "1.0"
    package var sessionId, sessionDir, inputDiffPath, createdAt: String
    package var source: Source
    package var options: Options
    package static var home: URL { FileManager.default.homeDirectoryForCurrentUser.appending(path: ".diffdesk") }
    package var directory: URL { URL(filePath: sessionDir) }
    package static func load(_ id: String) throws -> Self {
        guard id.hasPrefix("rev_"), !id.contains("/") else { throw Failure("Invalid session ID") }
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: home.appending(path: "sessions/\(id)/session.json")))
    }
    package init(source: Source, options: Options, patch: String, home: URL = Self.home) throws {
        sessionId = "rev_" + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        let url = home.appending(path: "sessions/\(sessionId)")
        sessionDir = url.path
        inputDiffPath = url.appending(path: "input.diff").path
        createdAt = Date.now.ISO8601Format()
        self.source = source
        self.options = options
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try patch.write(toFile: inputDiffPath, atomically: true, encoding: .utf8)
        try save(self, "session.json")
    }
    package func save(_ object: some Encodable, _ name: String) throws {
        try JSONEncoder().encode(object).write(to: directory.appending(path: name), options: .atomic)
    }
    package func finish(_ draft: Draft) throws {
        let json = options.outputFormat == "json"
        let url = options.outputPath.map { URL(filePath: $0) } ?? directory.appending(path: json ? "review.json" : "review.md")
        var payload = draft
        payload.format = options.outputFormat
        let data = try json ? JSONEncoder().encode(payload) : Data(payload.markdown.utf8)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        try save(["schemaVersion": schemaVersion, "sessionId": sessionId, "status": "submitted",
                  "submittedAt": Date.now.ISO8601Format(), "outputPath": url.path,
                  "resultPath": directory.appending(path: "result.json").path], "result.json")
    }
}
