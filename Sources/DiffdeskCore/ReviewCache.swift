import CryptoKit
import Foundation

package struct ReviewCache {
    private let directory: URL

    package init?(root: String) {
        let env = ProcessInfo.processInfo.environment
        // Environment credentials can override the locally configured account.
        guard env["GH_TOKEN"] == nil, env["GITHUB_TOKEN"] == nil,
              let login = try? command("gh", ["config", "get", "user", "--host", "github.com"], root: root),
              !login.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let origin = try? git(["remote", "get-url", "origin"], in: root) else { return nil }
        let scope = [root, origin, login, env["GH_REPO"] ?? ""].joined(separator: "\n")
        let key = SHA256.hash(data: Data(scope.utf8)).map { String(format: "%02x", $0) }.joined()
        directory = URL.cachesDirectory.appending(path: "dev.atelier.diffdesk.native/\(key)")
    }

    package func timestamp(_ key: String) -> Date? {
        try? directory.appending(path: key).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    package func read<T: Decodable>(_ key: String, maxAge: TimeInterval = 86400) -> T? {
        let file = directory.appending(path: key)
        guard let date = timestamp(key),
              -date.timeIntervalSinceNow < maxAge, let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    package func save<T: Encodable>(_ value: T, as key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? data.write(to: directory.appending(path: key), options: .atomic)
    }
}
