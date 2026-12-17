import DiffdeskCore
import Foundation

func run() throws {
    var args = CommandLine.arguments.dropFirst()
    var source = Source(), options = Options()
    var target, id, app: String?
    var pr: String?
    var stack = false
    let cwd = FileManager.default.currentDirectoryPath
    while let arg = args.popFirst() {
        func value() throws -> String {
            guard let next = args.popFirst() else { throw Failure("Missing value for \(arg)") }
            return next
        }
        switch arg {
        case "pr": pr = try value()
        case "stack": stack = true
        case "-h", "--help":
            print("diffdesk [--staged | --all | range | patch | - | pr <number|url> | stack] [--no-wait] [--output path] [--json] [--copy] [--session id]")
            return
        case "--staged", "--cached": source.staged = true
        case "--all": source.all = true
        case "--wait": options.wait = true
        case "--no-wait": options.wait = false
        case "--output", "-o": options.outputPath = URL(filePath: try value()).path
        case "--json": options.outputFormat = "json"
        case "--markdown": options.outputFormat = "markdown"
        case "--format": options.outputFormat = try value().lowercased()
        case "--copy": options.copyToClipboard = true
        case "--send-to-ai": options.aiCommand = try value()
        case "--session": id = try value()
        case "--app-command": app = try value()
        default:
            guard target == nil, arg == "-" || !arg.hasPrefix("-") else { throw Failure("Unexpected argument: \(arg)") }
            target = arg
        }
    }
    if options.outputFormat == "md" { options.outputFormat = "markdown" }
    guard ["markdown", "json"].contains(options.outputFormat) else { throw Failure("Expected markdown or json") }
    let session: Session
    if let id {
        session = try Session.load(id)
    } else if pr != nil || stack {
        let root = try git(["rev-parse","--show-toplevel"], in: cwd).trimmingCharacters(in: .newlines)
        let remote = Remote(root)
        if let pr {
            let value = pr.split(separator: "/")
            guard let number = Int(value.last ?? "") else { throw Failure("Expected PR number or URL") }
            session = try remote.session(number, options: options, expectedURL: value.count > 1 ? pr : nil)
        } else {
            let name = try git(["branch","--show-current"], in: root).trimmingCharacters(in: .newlines)
            session = try remote.branch(name, options: options)
        }
    } else {
        let patch: String
        if target == "-" {
            source.kind = "stdin"
            patch = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
        } else if let target, FileManager.default.fileExists(atPath: target) {
            source.kind = "patch-file"
            source.path = URL(filePath: target).path
            patch = try String(contentsOfFile: target, encoding: .utf8)
        } else {
            source.repoRoot = try git(["rev-parse", "--show-toplevel"], in: cwd).trimmingCharacters(in: .newlines)
            source.workingDirectory = cwd
            source.range = target
            patch = try source.diff()
        }
        session = try Session(source: source, options: options, patch: patch)
    }
    print("Session dir: \(session.sessionDir)")
    fflush(stdout)
    let child = Process()
    let sibling = URL(filePath: CommandLine.arguments[0]).resolvingSymlinksInPath().deletingLastPathComponent()
    child.executableURL = (app ?? ProcessInfo.processInfo.environment["DIFFDESK_APP"]).map { URL(filePath: $0) }
        ?? sibling.appending(path: "DiffdeskApp")
    child.arguments = ["--session", session.sessionId]
    try child.run()
    if options.wait {
        child.waitUntilExit()
        let result = session.directory.appending(path: "result.json")
        guard child.terminationStatus == 0, FileManager.default.fileExists(atPath: result.path) else {
            throw Failure("Review canceled or app exited without submission")
        }
        print(try String(contentsOf: result, encoding: .utf8))
    }
}

do { try run() } catch {
    fputs("diffdesk: \(error.localizedDescription)\n", stderr)
    exit(2)
}
