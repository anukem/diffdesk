import Darwin
import Foundation

package struct SymbolInfo {
    package let server, hover: String
    package let path: String?
    package let line: Int
}

package actor LanguageServer {
    private typealias JSON = [String: Any]
    private let root: URL
    private let document: URL
    private let executable: URL
    private let language, text: String
    private let source: Source
    private let process = Process(), input = Pipe(), output = Pipe()
    private var buffer = Data()
    private var sequence = 0

    package init?(source: Source, path: String, text: String) {
        guard let directory = source.repoRoot else { return nil }
        let tool: String
        switch (path as NSString).pathExtension.lowercased() {
        case "swift": (tool, language) = ("sourcekit-lsp", "swift")
        case "c": (tool, language) = ("clangd", "c")
        case "h", "cpp", "cc", "hpp": (tool, language) = ("clangd", "cpp")
        case "rs": (tool, language) = ("rust-analyzer", "rust")
        case "kt", "kts": (tool, language) = ("kotlin-language-server", "kotlin")
        case "ts": (tool, language) = ("typescript-language-server", "typescript")
        case "tsx": (tool, language) = ("typescript-language-server", "typescriptreact")
        case "js", "jsx": (tool, language) = ("typescript-language-server", "javascriptreact")
        case "go": (tool, language) = ("gopls", "go")
        case "py": (tool, language) = ("pyright-langserver", "python")
        default: return nil
        }
        let dirs = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
        let tools = tool == "kotlin-language-server" ? ["kotlin-lsp", tool] : [tool]
        let candidates = tools.flatMap { name in
            (dirs + ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"]).filter { $0.hasPrefix("/") }
                .map { URL(filePath: $0).appending(path: name) }
        }
        guard let binary = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0.path) }) else { return nil }
        executable = binary
        self.source = source
        root = URL(filePath: directory, directoryHint: .isDirectory).resolvingSymlinksInPath()
        document = root.appending(path: path).standardizedFileURL
        guard document.resolvingSymlinksInPath().path.hasPrefix(root.path + "/") else { return nil }
        self.text = text
    }

    deinit {
        if process.isRunning { process.terminate() }
    }

    package func inspect(line: Int, column: Int) throws -> SymbolInfo? {
        try Task.checkCancellation()
        if sequence == 0 { try start() }
        let params: JSON = ["textDocument": ["uri": document.absoluteString],
                            "position": ["line": line - 1, "character": column]]
        let hover = try request("textDocument/hover", params) as? JSON
        let description = Self.describe(hover?["contents"])
        try Task.checkCancellation()
        let result = try request("textDocument/definition", params)
        let location = (result as? [JSON])?.first ?? result as? JSON
        var path: String?
        var number = 1
        if let uri = (location?["uri"] ?? location?["targetUri"]) as? String,
           let url = URL(string: uri)?.standardizedFileURL, url.isFileURL, url.path.hasPrefix(root.path + "/"),
           let range = (location?["range"] ?? location?["targetSelectionRange"]) as? JSON,
           let start = range["start"] as? JSON, let line = start["line"] as? Int {
            let relative = String(url.path.dropFirst(root.path.count + 1))
            // The server indexes the checkout. Don't jump to stale coordinates in a PR.
            if url.path == document.path || matchesRevision(relative, url: url) {
                path = relative
                number = line + 1
            }
        }
        guard !description.isEmpty || path != nil else { return nil }
        return SymbolInfo(server: executable.lastPathComponent, hover: description, path: path, line: number)
    }

    private func matchesRevision(_ relative: String, url: URL) -> Bool {
        guard url.resolvingSymlinksInPath().path.hasPrefix(root.path + "/"),
              let reviewed = try? source.content(relative) else { return false }
        return reviewed == (try? String(contentsOf: url, encoding: .utf8))
    }

    private static func describe(_ value: Any?) -> String {
        if let entries = value as? [Any] { return entries.map(describe).joined(separator: "\n") }
        let text = value as? String ?? (value as? JSON)?["value"] as? String ?? ""
        return text.components(separatedBy: "\n").filter { !$0.hasPrefix("```") }.joined(separator: "\n")
    }

    private func start() throws {
        process.executableURL = executable
        process.currentDirectoryURL = root
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        if ["typescript-language-server", "pyright-langserver", "kotlin-lsp"].contains(executable.lastPathComponent) {
            process.arguments = ["--stdio"]
        }
        try process.run()
        _ = try request("initialize", ["processId": ProcessInfo.processInfo.processIdentifier,
            "rootUri": root.absoluteString, "capabilities": ["textDocument": ["hover": ["contentFormat": ["plaintext"]]]]])
        try send(["method": "initialized", "params": JSON()])
        let item: JSON = ["languageId": language, "uri": document.absoluteString, "version": 1, "text": text]
        try send(["method": "textDocument/didOpen", "params": ["textDocument": item]])
    }

    private func send(_ message: JSON) throws {
        guard process.isRunning else { throw Failure("Language server closed") }
        var message = message
        message["jsonrpc"] = "2.0"
        let data = try JSONSerialization.data(withJSONObject: message)
        try input.fileHandleForWriting.write(contentsOf: Data("Content-Length: \(data.count)\r\n\r\n".utf8) + data)
    }

    private func request(_ method: String, _ params: JSON) throws -> Any? {
        sequence += 1
        try send(["id": sequence, "method": method, "params": params])
        let deadline = Date().addingTimeInterval(12)
        while true {
            let message = try receive(deadline)
            if message["method"] != nil {
                if let id = message["id"] {
                    try send(["id": id, "error": ["code": -32601, "message": "Unsupported client request"]])
                }
            } else if message["id"] as? Int == sequence { return message["result"] }
        }
    }

    private func receive(_ deadline: Date) throws -> JSON {
        let handle = output.fileHandleForReading
        var fd = pollfd(fd: handle.fileDescriptor, events: Int16(POLLIN), revents: 0)
        while Date() < deadline {
            if let separator = buffer.range(of: Data("\r\n\r\n".utf8)) {
                let headers = String(decoding: buffer[..<separator.lowerBound], as: UTF8.self)
                guard let size = headers.firstMatch(of: #/(?i)content-length:\s*(\d+)/#).flatMap({ Int($0.1) }),
                      size <= 16_777_216 else { throw Failure("Invalid language server response") }
                let end = separator.upperBound + size
                if end <= buffer.endIndex {
                    let data = buffer[separator.upperBound..<end]
                    buffer.removeSubrange(..<end)
                    return try JSONSerialization.jsonObject(with: data) as? JSON ?? [:]
                }
            }
            if poll(&fd, 1, 200) > 0 {
                let bytes = handle.availableData
                guard !bytes.isEmpty else { throw Failure("Language server exited") }
                buffer.append(bytes)
            }
        }
        process.terminate()
        throw Failure("Language server timed out")
    }
}
