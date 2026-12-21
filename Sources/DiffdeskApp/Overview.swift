import DiffdeskCore
import DiffdeskDesign
import SwiftUI

struct Overview<DiscussionContent: View>: View {
    @Environment(\.interfaceFont) private var family
    @Environment(Workspace.self) private var space
    @Bindable var review: Review
    let drafts: DiscussionContent
    let openTicket: (String) -> Void
    @State private var showResolved = false
    @State private var tab = "Description"
    @State private var choosingState = false
    @Environment(\.colorScheme) private var scheme
    @FocusState private var editing: Bool
    private var pull: Pull? { review.source.pull }

    var body: some View {
        let feed = DiscussionFeed(pull?.comments ?? [], reviews: pull?.reviews)
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 9) {
                    if let pull {
                        let tint: Color = pull.state == "OPEN" && !pull.isDraft ? .green : .secondary
                        IconLabel(pull.isDraft ? "Draft" : pull.state.capitalized, icon: "arrow.triangle.branch")
                            .foregroundStyle(tint).padding(.horizontal, 7).padding(.vertical, 3)
                            .background(tint.opacity(0.1), in: Capsule())
                        if let author = pull.author { Text(author.login).foregroundStyle(.primary).fontWeight(.medium) }
                        if let raw = pull.createdAt, let date = ISO8601DateFormatter().date(from: raw) {
                            Text("opened \(date.formatted(.dateTime.month().day()))")
                        }
                    }
                    Button(review.files.count == 1 ? "1 file" : "\(review.files.count) files") { review.overview = false }
                    Delta(added: review.files.reduce(0) { $0 + $1.added }, removed: review.files.reduce(0) { $0 + $1.removed })
                }.buttonStyle(.hover).foregroundStyle(.secondary).lineLimit(1).font(family.font(size: space.scaled(11)))
                Text(pull?.displayTitle ?? review.source.title)
                    .font(family.font(size: space.scaled(22), weight: .bold))
                    .tracking(-0.35).textSelection(.enabled).help(pull?.title ?? review.source.title)
                if let pull {
                    HStack(spacing: 6) {
                        branch(pull.baseRefName)
                        Icon("arrow.left").foregroundStyle(.secondary)
                        branch(pull.headRefName, copyIcon: true)
                    }.foregroundStyle(.secondary).environment(\.interfaceSize, space.scaled(11))
                }
            }
            if let pull, pull.state == "OPEN" { status(pull) }
            if review.writingReview { editor }
            if !review.receipt.isEmpty { Text(review.receipt).foregroundStyle(.secondary) }
            HStack(spacing: 16) {
                if pull != nil { section("Description") }
                section("Discussion", count: review.threads.count + review.draft.comments.count + feed.conversation.count)
                if !review.commits.isEmpty { section("Commits", count: review.commits.count) }
                Spacer(minLength: 0)
                Button { review.overview = false } label: {
                    IconLabel("View diff", icon: "arrow.right", text: space.scaled(12))
                }.buttonStyle(.hover).fontWeight(.medium)
            }.font(family.font(size: space.scaled(12))).lineLimit(1)
                .overlay(alignment: .bottom) { Divider() }
            if tab == "Commits" {
                commits
            } else if tab == "Discussion" || pull == nil {
                discussion(feed)
            } else {
                let description = pull?.descriptionMarkdown ?? ""
                Group {
                    // A description can hold HTML and comments, which the discussion renderer turns into Markdown.
                    if description.isEmpty { DescriptionText(markdown: "", size: 13) } else { DiscussionBody(description) }
                }.environment(\.interfaceSize, space.scaled(13))
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func discussion(_ feed: DiscussionFeed) -> some View {
        let active = review.threads.filter { !$0.isResolved }
        let resolved = review.threads.filter(\.isResolved)
        return VStack(alignment: .leading, spacing: 20) {
            if !review.threads.isEmpty {
                HStack {
                    Text("Unresolved").fontWeight(.semibold)
                    Text("\(active.count)").foregroundStyle(.secondary)
                    Spacer()
                    if !resolved.isEmpty {
                        Toggle("Show resolved (\(resolved.count))", isOn: $showResolved)
                            .toggleStyle(.switch).controlSize(.mini)
                    }
                }
                ForEach(active + (showResolved ? resolved : [])) { thread in
                    Discussion(review: review, thread: thread, jump: thread.isOutdated ? nil : {
                        review.jumpToThread(thread)
                    })
                }
            }
            if !review.draft.comments.isEmpty {
                Text("Drafts").fontWeight(.semibold)
                drafts
            }
            if !feed.conversation.isEmpty {
                Text("Conversation").fontWeight(.semibold)
                ForEach(feed.conversation) { comment in post(comment) }
            } else if review.threads.isEmpty && review.draft.comments.isEmpty {
                Text("No conversations yet.").foregroundStyle(.secondary)
            }
            if !feed.issues.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Linked issues").fontWeight(.semibold)
                    ForEach(feed.issues) { issue in
                        Button { openTicket(issue.id) } label: {
                            HStack(spacing: 8) {
                                Icon("circle.lefthalf.filled").foregroundStyle(.secondary)
                                Text(issue.id).codeFont(11).fixedSize()
                                Text(issue.title).lineLimit(1).truncationMode(.tail)
                                Spacer()
                                Icon("arrow.up.right").foregroundStyle(.secondary)
                            }.frame(minHeight: 24).contentShape(Rectangle())
                        }.buttonStyle(.hover).help("Open \(issue.id) in Diffdesk")
                    }
                }
            }
            if !feed.activity.isEmpty {
                DisclosureGroup {
                    ForEach(feed.activity) { comment in
                        post(comment).padding(.vertical, 8)
                    }
                } label: {
                    Text("Activity  \(feed.activity.count)").foregroundStyle(.secondary)
                }
            }
        }.uiFont(size: 13).environment(\.interfaceSize, space.scaled(13))
    }

    private func post(_ comment: ThreadInfo.Comment) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                CommentHeader(comment)
                if let state = comment.reviewState, state != "COMMENTED" {
                    Text(state == "APPROVED" ? "approved" : state == "CHANGES_REQUESTED" ? "requested changes" : state.lowercased())
                        .foregroundStyle(state == "APPROVED" ? Color.green : state == "CHANGES_REQUESTED" ? Color.orange : .secondary)
                }
            }
            DiscussionBody(comment.displayBody)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The pull request's state, with the way out of it: a draft can be marked ready, and an open one sent back.
    private func status(_ pull: Pull) -> some View {
        let dark = scheme == .dark
        return HStack(spacing: 10) {
            Button { choosingState = true } label: {
                HStack(spacing: 6) {
                    Icon("arrow.triangle.branch").foregroundStyle(pull.isDraft ? Color.secondary : .green)
                    Text(pull.isDraft ? "Draft" : "Open").fontWeight(.medium)
                    Icon("chevron.down").foregroundStyle(.secondary)
                }.contentShape(Rectangle())
            }.buttonStyle(.hover).disabled(review.posting)
                .popover(isPresented: $choosingState, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 2) {
                        choice(pull.isDraft ? "Mark ready for review" : "Convert to draft",
                               pull.isDraft ? "arrow.triangle.pull" : "pencil.circle") { review.perform(.ready(pull.isDraft)) }
                        choice("Close pull request", "xmark.circle") { review.perform(.close(reopen: false)) }
                    }.font(family.font(size: space.scaled(12))).environment(\.interfaceSize, space.scaled(12)).padding(6)
                }
            Spacer(minLength: 0)
            if review.posting { ProgressView().controlSize(.small) }
            if pull.isDraft {
                Button { review.perform(.ready(true)) } label: {
                    Text("Mark ready for review").fontWeight(.medium)
                        .padding(.horizontal, 11).padding(.vertical, 5)
                        .foregroundStyle(dark ? Color.black : .white)
                        .background(dark ? Color.white : Color(white: 0.13), in: RoundedRectangle(cornerRadius: 6))
                }.buttonStyle(.hover(radius: 6, tint: dark ? .black : .white, strength: 2.5)).disabled(review.posting)
                    .help("Ask for reviews on this pull request")
            }
        }.font(family.font(size: space.scaled(12))).environment(\.interfaceSize, space.scaled(12))
            .padding(.leading, 12).padding(.trailing, 6).padding(.vertical, 6)
            .background(dark ? Color(white: 0.17) : .white, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(.primary.opacity(0.1), lineWidth: 0.8))
    }

    private func choice(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button {
            choosingState = false
            action()
        } label: {
            HStack(spacing: 7) {
                Icon(icon).foregroundStyle(.secondary)
                Text(title)
                Spacer(minLength: 16)
            }.padding(.horizontal, 8).padding(.vertical, 5).contentShape(Rectangle())
        }.buttonStyle(.hover(radius: 5))
    }

    private func branch(_ name: String, copyIcon: Bool = false) -> some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(name, forType: .string)
        } label: {
            HStack(spacing: 6) {
                Text(name).codeFont(11).lineLimit(1).truncationMode(.middle)
                if copyIcon { Icon("doc.on.doc") }
            }
        }.buttonStyle(.hover).help("Copy \(name)")
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 9) {
            TextField("Review summary", text: $review.draft.summary, axis: .vertical)
                .lineLimit(3...9).textFieldStyle(.plain).focused($editing)
                .padding(10).background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 7))
                .onChange(of: review.draft.summary) { review.save() }
                .onAppear { editing = true }
            HStack {
                Button("Export & close") { review.submit() }
                    .disabled(review.draft.comments.isEmpty && review.draft.summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Spacer()
                Button("Close") { review.writingReview = false }
                if pull?.state == "OPEN" {
                    Menu("Publish on GitHub") {
                        Button("Comment") { review.perform(.review("COMMENT", review.draft)) }
                        Button("Approve") { review.perform(.review("APPROVE", review.draft)) }
                        Button("Request changes") { review.perform(.review("REQUEST_CHANGES", review.draft)) }
                    }.fixedSize().disabled(review.published)
                }
            }.controlSize(.small).disabled(review.posting)
        }
    }

    private func section(_ title: String, count: Int? = nil) -> some View {
        let selected = tab == title || (pull == nil && tab == "Description" && title == "Discussion")
        return Button { tab = title } label: {
            HStack(spacing: 5) {
                Text(title)
                if let count { Text("\(count)").foregroundStyle(.secondary) }
            }.foregroundStyle(Color.primary.opacity(selected ? 1 : 0.65))
                .fontWeight(selected ? .medium : .regular)
                .frame(minHeight: 36)
                .overlay(alignment: .bottom) { if selected { Rectangle().frame(height: 1.5) } }
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
            // The underline already shows which tab is selected, so hovering only changes the pointer.
            .onHover { inside in
                if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
            }
    }

    private var commits: some View {
        VStack(alignment: .leading, spacing: 10) {
            if review.commit != nil { Button("Combined diff") { review.select(nil) } }
            ForEach(review.commits, id: \.self) { line in
                Button { review.select(String(line.prefix(40))) } label: {
                    HStack {
                        Text(String(line.dropFirst(41))).lineLimit(2)
                        Spacer()
                        Text(String(line.prefix(7))).codeFont(10).foregroundStyle(.secondary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.hover)
            }
        }
    }
}
