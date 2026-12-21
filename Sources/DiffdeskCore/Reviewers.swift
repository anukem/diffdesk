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

/// Someone, or a team, whose review can be requested on a pull request.
package struct ReviewerCandidate: Identifiable, Equatable {
    /// What `gh pr edit --add-reviewer` takes: a login, or `org/team` for a team.
    package let id: String
    package let login: String
    package let name: String?
    package let team: Bool

    /// Reads the answers to the people and teams searches. Either can be missing: a personal repository has no teams.
    package static func parse(people: Data?, teams: Data?, owner: String) -> [ReviewerCandidate] {
        struct People: Decodable {
            struct Body: Decodable { let repository: Repository }
            struct Repository: Decodable { let assignableUsers: Nodes }
            struct Nodes: Decodable { let nodes: [Node] }
            struct Node: Decodable { let login: String; let name: String? }
            let data: Body
        }
        struct Teams: Decodable {
            struct Body: Decodable { let organization: Organization? }
            struct Organization: Decodable { let teams: Nodes }
            struct Nodes: Decodable { let nodes: [Node] }
            struct Node: Decodable { let slug: String; let name: String? }
            let data: Body
        }
        let users = people.flatMap { try? JSONDecoder().decode(People.self, from: $0) }?.data.repository.assignableUsers.nodes ?? []
        let groups = teams.flatMap { try? JSONDecoder().decode(Teams.self, from: $0) }?.data.organization?.teams.nodes ?? []
        return users.map { ReviewerCandidate(id: $0.login, login: $0.login, name: $0.name?.isEmpty == false ? $0.name : nil, team: false) }
            + groups.map { ReviewerCandidate(id: "\(owner)/\($0.slug)", login: $0.slug, name: $0.name, team: true) }
    }
}

extension Remote {
    /// People who can be assigned in `repo` and teams in its organization whose names match `text`.
    package func reviewerCandidates(_ repo: String, matching text: String) throws -> [ReviewerCandidate] {
        let parts = repo.components(separatedBy: "/")
        guard parts.count == 2 else { return [] }
        let people = "query($owner:String!,$name:String!,$q:String!){repository(owner:$owner,name:$name){assignableUsers(first:30,query:$q){nodes{login name}}}}"
        let teams = "query($owner:String!,$q:String!){organization(login:$owner){teams(first:10,query:$q){nodes{slug name}}}}"
        let found = try command("gh", ["api","graphql","-f","query=\(people)","-f","owner=\(parts[0])","-f","name=\(parts[1])","-f","q=\(text)"], root: root)
        let groups = try? command("gh", ["api","graphql","-f","query=\(teams)","-f","owner=\(parts[0])","-f","q=\(text)"], root: root)
        return ReviewerCandidate.parse(people: Data(found.utf8), teams: groups.map { Data($0.utf8) }, owner: parts[0])
    }

    package func reviewers(_ url: String) throws -> Reviewers {
        try read(["pr", "view", url, "--json", "reviewRequests,reviews"])
    }
}
