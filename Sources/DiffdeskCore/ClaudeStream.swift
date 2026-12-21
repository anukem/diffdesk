import Foundation

/// Reads an answer from the `claude` CLI as it is written, using its `stream-json` output.
package enum ClaudeStream {
    package enum Event: Equatable {
        /// The next piece of the answer.
        case text(String)
        /// The whole answer, sent once at the end.
        case done(String)
        case failed(String)
    }

    /// The event one line of output carries. Most lines are session bookkeeping and carry none.
    package static func event(_ line: Data) -> Event? {
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return nil }
        switch object["type"] as? String {
        case "stream_event":
            guard let event = object["event"] as? [String: Any], event["type"] as? String == "content_block_delta",
                  let delta = event["delta"] as? [String: Any], delta["type"] as? String == "text_delta",
                  let text = delta["text"] as? String else { return nil }
            return .text(text)
        case "result":
            let text = object["result"] as? String ?? ""
            if object["is_error"] as? Bool == true { return .failed(text.isEmpty ? object["subtype"] as? String ?? "Claude failed" : text) }
            return .done(text)
        default:
            return nil
        }
    }

    private final class Running: @unchecked Sendable {
        let process = Process()
    }

    /// Sends `input` to Claude with no tools and calls `receive` with each piece of the answer.
    /// Returns the whole answer. Cancelling the task stops Claude.
    package static func ask(_ input: Data, receive: @escaping @Sendable (String) -> Void) async throws -> String {
        let running = Running()
        return try await withTaskCancellationHandler {
            do {
                return try await Task.detached { try run(running.process, input, receive) }.value
            } catch {
                // Stopping Claude makes it exit with an error, which is not a failure to report.
                if Task.isCancelled { throw CancellationError() }
                throw error
            }
        } onCancel: {
            if running.process.isRunning { running.process.terminate() }
        }
    }

    private static func run(_ task: Process, _ input: Data, _ receive: (String) -> Void) throws -> String {
        let output = Pipe()
        let temp = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: temp) }
        let question = temp.appending(path: "input"), log = temp.appending(path: "error")
        try input.write(to: question)
        try Data().write(to: log)
        task.executableURL = URL(filePath: "/usr/bin/env")
        task.arguments = ["claude", "-p", "--tools", "", "--no-session-persistence",
                          "--output-format", "stream-json", "--verbose", "--include-partial-messages"]
        task.currentDirectoryURL = FileManager.default.temporaryDirectory
        task.standardInput = try FileHandle(forReadingFrom: question)
        task.standardOutput = output
        task.standardError = try FileHandle(forWritingTo: log)
        try task.run()

        var pending = Data(), answer = "", result: Event?, stray = ""
        func read(_ line: Data) {
            switch event(line) {
            case .text(let piece):
                answer += piece
                receive(piece)
            case let last?: result = last
            case nil:
                // Anything that is not JSON is Claude saying why it could not start.
                if (try? JSONSerialization.jsonObject(with: line)) == nil { stray += String(decoding: line, as: UTF8.self) + "\n" }
            }
        }
        while true {
            let chunk = output.fileHandleForReading.availableData
            if chunk.isEmpty { break }
            pending.append(chunk)
            while let end = pending.firstIndex(of: 10) {
                read(pending[pending.startIndex..<end])
                pending.removeSubrange(pending.startIndex...end)
            }
        }
        if !pending.isEmpty { read(pending) }
        task.waitUntilExit()
        if case .failed(let reason) = result { throw Failure(reason) }
        if case .done(let text) = result { return text.isEmpty ? answer : text }
        if task.terminationStatus == 0, !answer.isEmpty { return answer }
        let detail = ((try? String(contentsOf: log, encoding: .utf8)) ?? "") + stray
        let reason = detail.trimmingCharacters(in: .whitespacesAndNewlines)
        throw Failure(reason.isEmpty ? "claude failed (\(task.terminationStatus))" : reason)
    }
}
