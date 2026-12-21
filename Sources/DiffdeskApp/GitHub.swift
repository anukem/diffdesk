import DiffdeskCore
import DiffdeskDesign
import SwiftUI

extension Discussion {
    init(review: Review, thread: ThreadInfo, inline: Bool = false, jump: (() -> Void)? = nil) {
        let expanded = Binding(
            get: { review.expandedThreads.contains(thread.id) == thread.isResolved },
            set: { value in
                if value == thread.isResolved { review.expandedThreads.insert(thread.id) }
                else { review.expandedThreads.remove(thread.id) }
            })
        self.init(thread: thread, inline: inline, posting: review.posting, expanded: expanded,
                  send: { review.perform(.reply(thread.id, $0)) },
                  resolve: { review.perform(.resolve(thread.id, thread.isResolved)) },
                  delete: { review.perform(.delete($0)) },
                  react: { review.perform(.react($0, $1, $2)) }, jump: jump)
    }
}

enum GitHubAction: Identifiable {
    case review(String, Draft), resolve(String, Bool), reply(String, String), merge(Bool), comment(Note), delete(String), react(String, String, Bool)
    /// A login, or `org/team`.
    case requestReview(String)
    /// Closes the pull request without merging, or reopens a closed one.
    case close(reopen: Bool)
    /// Marks a draft as ready for review, or sends a pull request back to draft.
    case ready(Bool)
    var id: String {
        switch self {
        case .review(let event, let draft):
            let verb = event == "APPROVE" ? "Approve PR" : event == "REQUEST_CHANGES" ? "Request changes" : "Post review"
            let count = draft.comments.count
            return "\(verb) with \(count) inline \(count == 1 ? "comment" : "comments")"
        case .resolve(_, let resolved): return resolved ? "Reopen thread" : "Resolve thread"
        case .requestReview(let who): return "Request review from \(who.components(separatedBy: "/").last ?? who)"
        case .close(let reopen): return reopen ? "Reopen pull request" : "Close pull request without merging"
        case .ready(let ready): return ready ? "Mark ready for review" : "Convert to draft"
        case .reply: return "Post reply"
        case .comment: return "Post comment"
        case .delete: return "Delete comment"
        case .react(_, _, let remove): return remove ? "Remove reaction" : "Add reaction"
        case .merge(let auto): return auto ? "Enable auto-merge (may squash and merge now)" : "Squash and merge"
        }
    }
    func perform(_ pull: Pull, root: String) throws {
        // Deleting your own comment stays possible after the PR moves on.
        if case .delete(let id) = self {
            let query = "mutation($id:ID!){deletePullRequestReviewComment(input:{id:$id}){clientMutationId}}"
            _ = try command("gh", ["api","graphql","-f","query=\(query)","-f","id=\(id)"], root: root)
            return
        }
        // A request is about the pull request, not a commit, so new commits do not block it.
        if case .requestReview(let who) = self {
            _ = try command("gh", ["pr","edit",pull.url,"--add-reviewer",who], root: root)
            return
        }
        if case .ready(let ready) = self {
            _ = try command("gh", ["pr", "ready", pull.url] + (ready ? [] : ["--undo"]), root: root)
            return
        }
        if case .close(let reopen) = self {
            _ = try command("gh", ["pr", reopen ? "reopen" : "close", pull.url], root: root)
            return
        }
        if case .react(let id, let content, let remove) = self {
            let name = remove ? "removeReaction" : "addReaction"
            let query = "mutation($id:ID!,$content:ReactionContent!){\(name)(input:{subjectId:$id,content:$content}){clientMutationId}}"
            _ = try command("gh", ["api","graphql","-f","query=\(query)","-f","id=\(id)","-f","content=\(content)"], root: root)
            return
        }
        guard let sha = pull.headRefOid, try Remote(root).detail(pull.number).headRefOid == sha else {
            throw Failure("New commits were pushed to this pull request. Refresh it with the button in the toolbar, then post again.")
        }
        switch self {
        case .review(let event, let draft):
            let comments = draft.comments.map(\.githubComment)
            let payload: [String: Any] = ["event": event, "body": draft.summary, "commit_id": sha, "comments": comments]
            _ = try command("gh", ["api","repos/\(pull.repo)/pulls/\(pull.number)/reviews","--input","-"], root: root,
                            input: JSONSerialization.data(withJSONObject: payload))
        case .resolve(let id, let resolved):
            let verb = resolved ? "unresolveReviewThread" : "resolveReviewThread"
            let query = "mutation($id:ID!){\(verb)(input:{threadId:$id}){thread{id}}}"
            _ = try command("gh", ["api","graphql","-f","query=\(query)","-f","id=\(id)"], root: root)
        case .reply(let id, let text):
            let query = "mutation($id:ID!,$body:String!){addPullRequestReviewThreadReply(input:{pullRequestReviewThreadId:$id,body:$body}){comment{id}}}"
            _ = try command("gh", ["api","graphql","-f","query=\(query)","-f","id=\(id)","-f","body=\(text)"], root: root)
        case .comment(let note):
            var payload = note.githubComment
            payload["commit_id"] = sha
            _ = try command("gh", ["api","repos/\(pull.repo)/pulls/\(pull.number)/comments","--input","-"], root: root,
                            input: JSONSerialization.data(withJSONObject: payload))
        case .delete, .react, .requestReview, .close, .ready: break
        case .merge(let auto):
            _ = try command("gh", ["pr","merge",pull.url,"--squash","--match-head-commit",sha] + (auto ? ["--auto"] : []), root: root)
        }
    }
}

extension Review {
    /// `quiet` reloads without the throttle and without surfacing failures. The timer uses it.
    func reloadThreads(force: Bool = true, quiet: Bool = false) async {
        guard let pull = source.pull, let root = source.repoRoot else { return }
        if !force, !quiet, let date = threadsLoadedAt, -date.timeIntervalSinceNow < 120 { return }
        guard !fetchingThreads else {
            if force { refreshAfterFetch = true }
            return
        }
        fetchingThreads = true
        do {
            let result = try await Task.detached { try Remote(root).threads(pull) }.value
            if result != pullThreads { pullThreads = result }
            threadsLoadedAt = Date()
            cache?.save(result, as: threadKey)
        } catch {
            if !quiet, force || threadsLoadedAt == nil { self.error = error.localizedDescription }
        }
        fetchingThreads = false
        if refreshAfterFetch {
            refreshAfterFetch = false
            await reloadThreads()
        }
    }
    /// Posts one inline comment. Returns the failure so the composer can keep the text.
    func post(_ note: Note) async -> String? {
        guard let pull = source.pull, let root = source.repoRoot, !posting else { return nil }
        posting = true
        defer { posting = false }
        do {
            try await Task.detached { try GitHubAction.comment(note).perform(pull, root: root) }.value
        } catch {
            // The usual reason is new commits, so check now and offer Refresh without waiting for the next poll.
            Task { await refreshPull() }
            return error.localizedDescription
        }
        if draft.comments.contains(where: { $0.id == note.id }) {
            draft.comments.removeAll { $0.id == note.id }
            save()
        }
        composer = nil
        reviewed?(pull.url)
        receipt = "Post comment succeeded"
        await reloadThreads()
        return nil
    }
    /// Reloads the PR so its state, review decision and checks reflect what just happened.
    /// Reloads state, checks and the review decision. The diff stays pinned to the commit the
    /// review opened at, so posting keeps its "PR changed" guard. Reopen the PR for the new revision.
    func reloadReviewers() async {
        guard let pull = source.pull, let root = source.repoRoot else { return }
        let entries = try? await Task.detached(operation: { try Remote(root).reviewers(pull.url).entries }).value
        if let entries {
            // A quiet refresh often changes nothing, and replacing observed state costs a layout pass.
            if entries != reviewerEntries { reviewerEntries = entries }
            reviewersFailed = false
        }
        else { reviewersFailed = reviewerEntries == nil }
    }

    func refreshPull() async {
        guard let pull = source.pull, let root = source.repoRoot,
              var fresh = try? await Task.detached(operation: { try Remote(root).detail(pull.number) }).value else { return }
        // Saved as GitHub has it, so opening or refreshing the pull request gets the new commits.
        cache?.save(fresh, as: "pr-\(pull.number)")
        latestHead = fresh.headRefOid
        fresh.headRefOid = pull.headRefOid
        fresh.baseRefOid = pull.baseRefOid
        if fresh != pull { source.pull = fresh }
    }
    func perform(_ action: GitHubAction) {
        guard let pull = source.pull, let root = source.repoRoot, !posting else { return }
        posting = true
        Task {
            defer { posting = false }
            do {
                try await Task.detached { try action.perform(pull, root: root) }.value
                if case .review = action { published = true }
                switch action {
                case .review, .reply, .comment: reviewed?(pull.url)
                default: break
                }
                // A reaction shows on the comment itself, so it needs no receipt.
                if case .react = action {} else { receipt = "\(action.id) succeeded" }
                switch action {
                case .merge, .review, .close, .ready: await refreshPull()
                default: break
                }
                await reloadReviewers()
                await reloadThreads()
                acted?()
            } catch {
                self.error = error.localizedDescription
                await refreshPull()
            }
        }
    }
}
