import Foundation

package struct LinearTicket: Decodable, Identifiable {
    package struct State: Decodable {
        package let name: String
        package let type, color: String?
    }
    package let id, identifier, title: String
    package let state: State
    package let archivedAt: String?
    package struct Person: Decodable {
        package let displayName: String
        package let avatarUrl: URL?
    }
    package struct Comment: Decodable, Identifiable {
        package struct Parent: Decodable { let id: String }
        package let id, body, createdAt: String
        package let user: Person?
        let parent: Parent?
    }
    package struct Attachment: Decodable, Identifiable {
        package let id, title, createdAt: String
        package let url: URL
    }
    package struct Connection<Node: Decodable>: Decodable {
        package let nodes: [Node]
    }
    package struct Thread: Identifiable {
        package let id: String
        package let comments: [Comment]
    }
    package var threads: [Thread] {
        let ordered = (comments?.nodes ?? []).sorted { $0.createdAt < $1.createdAt }
        let grouped = Dictionary(grouping: ordered) { $0.parent?.id ?? $0.id }
        return grouped.map { id, entries in
            Thread(id: id, comments: entries)
        }.sorted { $0.comments[0].createdAt < $1.comments[0].createdAt }
    }
    package let priorityLabel, description, updatedAt: String?
    package let url: URL?
    /// The start of the description as one plain line, for list rows.
    package var preview: String {
        let lines = (description ?? "").split(whereSeparator: \.isNewline).compactMap { raw -> String? in
            let line = raw.trimmingCharacters(in: .whitespaces)
            // Headings such as "## Summary" say nothing about the ticket.
            guard !line.isEmpty, !line.hasPrefix("#") else { return nil }
            return line.replacing(#/^(?:[-+*]|\d+\.)\s+(?:\[[ xX]\]\s+)?/#, with: "")
                .replacing(#/!?\[([^\]]*)\]\([^)]*\)/#) { String($0.1) }
                .replacing(#/[*`>]+/#, with: "")
        }
        return String(lines.prefix(2).joined(separator: " ").prefix(200))
    }
    package let assignee: Person?
    package let comments: Connection<Comment>?
    package let attachments: Connection<Attachment>?
}

package enum Linear {
    private struct Response: Decodable {
        struct Payload: Decodable {
            struct Viewer: Decodable {
                let assignedIssues: Page
            }
            let viewer: Viewer?
            let issue: LinearTicket?
        }
        struct Problem: Decodable {}
        let data: Payload?
        let errors: [Problem]?
    }
    private struct Page: Decodable {
        struct Info: Decodable {
            let hasNextPage: Bool
            let endCursor: String?
        }
        let nodes: [LinearTicket]
        let pageInfo: Info
    }

    package static func assigned(key: String) async throws -> [LinearTicket] {
        let query = """
        query Assigned($cursor: String) {
          viewer {
            assignedIssues(first: 100, after: $cursor, includeArchived: true, orderBy: updatedAt) {
              nodes { id identifier title description url archivedAt updatedAt state { name type color } }
              pageInfo { hasNextPage endCursor }
            }
          }
        }
        """
        return try await pages { cursor in
            try await request(query, variables: cursor.map { ["cursor": $0] } ?? [:], key: key)
        }
    }

    package static func detail(_ identifier: String, key: String) async throws -> LinearTicket {
        let query = """
        query Ticket($id: String!) {
          issue(id: $id) {
            id identifier title description url priorityLabel archivedAt updatedAt
            state { name type color } assignee { displayName avatarUrl }
            attachments(first: 50) { nodes { id title url createdAt } }
            comments(first: 100) { nodes { id body createdAt parent { id } user { displayName avatarUrl } } }
          }
        }
        """
        let data = try await request(query, variables: ["id": identifier], key: key)
        let response = try JSONDecoder().decode(Response.self, from: data)
        guard let issue = response.data?.issue, response.errors?.isEmpty != false else {
            throw Failure("Couldn’t load \(identifier). Check your Linear workspace and access.")
        }
        return issue
    }

    private static func request(_ query: String, variables: [String: String], key: String) async throws -> Data {
        var request = URLRequest(url: URL(string: "https://api.linear.app/graphql")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(key, forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["query": query, "variables": variables])
        let (data, response) = try await URLSession.shared.data(for: request)
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: return data
        case 401, 403: throw Failure("Linear rejected the key. Check its read permissions.")
        case 429: throw Failure("Linear rate limit reached. Try again later.")
        default: throw Failure("Could not load Linear tickets. Try again.")
        }
    }

    package static func pages(fetch: (String?) async throws -> Data) async throws -> [LinearTicket] {
        var cursor: String?
        var seen = Set<String>(), cursors = Set<String>()
        var tickets: [LinearTicket] = []
        repeat {
            try Task.checkCancellation()
            let response = try JSONDecoder().decode(Response.self, from: await fetch(cursor))
            guard response.errors?.isEmpty != false, let page = response.data?.viewer?.assignedIssues else {
                throw Failure("Linear couldn’t return your tickets. Check the API key and try again.")
            }
            tickets += page.nodes.filter { seen.insert($0.id).inserted }
            if !page.pageInfo.hasNextPage { break }
            guard let next = page.pageInfo.endCursor, cursors.insert(next).inserted else {
                throw Failure("Linear returned an incomplete list. Refresh to retry.")
            }
            cursor = next
        } while true
        return tickets
    }
}
