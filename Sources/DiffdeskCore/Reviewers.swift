import Foundation

package struct Reviewers: Decodable {
    struct Request: Decodable { let login, name, slug: String? }
    struct Response: Decodable {
        let author: ThreadInfo.Comment.Author?
        let state: String
    }
    let reviewRequests: [Request]
    let reviews: [Response]

    package struct Entry: Identifiable, Equatable {
        package let id, name: String
        package let team: Bool
        package let status: Status
    }

    package enum Status: String {
        case requested = "Requested", approved = "Approved", changes = "Changes requested"
        case commented = "Commented", dismissed = "Dismissed"
    }

    package var entries: [Entry] {
        var rows: [String: Entry] = [:]
        for review in reviews {
            guard let login = review.author?.login else { continue }
            let id = login.lowercased()
            let status: Status
            switch review.state {
            case "APPROVED": status = .approved
            case "CHANGES_REQUESTED": status = .changes
            case "DISMISSED": status = .dismissed
            case "COMMENTED" where rows[id] == nil: status = .commented
            default: continue
            }
            rows[id] = Entry(id: id, name: login, team: false, status: status)
        }
        // A fresh request takes precedence over a previous approval.
        for request in reviewRequests {
            guard let name = request.login ?? request.name ?? request.slug else { continue }
            let id = request.login?.lowercased() ?? "team:\(request.slug ?? name)"
            rows[id] = Entry(id: id, name: name, team: request.login == nil, status: .requested)
        }
        return rows.values.sorted {
            if ($0.status == .requested) != ($1.status == .requested) { return $0.status == .requested }
            return $0.id < $1.id
        }
    }
}

extension Remote {
    package func reviewers(_ url: String) throws -> Reviewers {
        try read(["pr", "view", url, "--json", "reviewRequests,reviews"])
    }
}
