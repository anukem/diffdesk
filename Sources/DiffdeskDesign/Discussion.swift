import DiffdeskCore
import SwiftUI

package struct CommentHeader: View {
    let comment: ThreadInfo.Comment
    package init(_ comment: ThreadInfo.Comment) { self.comment = comment }

    package var body: some View {
        let login = comment.author?.login ?? "GitHub"
        HStack(spacing: 7) {
            AsyncImage(url: comment.author == nil ? nil : URL(string: "https://github.com/\(login).png?size=48")) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFill()
                } else {
                    Text(comment.isDevin ? "DE" : login.prefix(2).uppercased())
                        .font(.system(size: 9, weight: .medium)).foregroundStyle(.secondary)
                }
            }.frame(width: 18, height: 18).background(.quaternary).clipShape(Circle())
                .overlay(Circle().strokeBorder(.primary.opacity(0.1), lineWidth: 0.5))
            Text(comment.isDevin ? "Devin" : login).fontWeight(.medium).lineLimit(1).help(login)
            if let raw = comment.createdAt, let date = ISO8601DateFormatter().date(from: raw) {
                Text(ago(date)).foregroundStyle(.secondary).lineLimit(1).help(date.formatted())
            }
        }
    }

    private func ago(_ date: Date) -> String {
        let seconds = -date.timeIntervalSinceNow
        if seconds < 90 { return "just now" }
        if seconds < 3600 { return "\(Int(seconds / 60))m ago" }
        if seconds < 86400 { return "\(Int(seconds / 3600))h ago" }
        if seconds < 86400 * 7 { return "\(Int(seconds / 86400))d ago" }
        return date.formatted(date: .abbreviated, time: .omitted)
    }
}

package struct Discussion: View {
    @Environment(\.colorScheme) private var scheme
    let thread: ThreadInfo
    let inline, posting: Bool
    @Binding var expanded: Bool
    let send: (String) -> Void
    let resolve: () -> Void
    let delete: ((String) -> Void)?
    /// Comment id, reaction content, and whether to remove it.
    let react: ((String, String, Bool) -> Void)?
    let jump: (() -> Void)?
    @Environment(\.interfaceSize) private var interfaceSize
    @State private var reply = ""
    /// The comment whose reaction picker is open.
    @State private var picking: String?

    package init(thread: ThreadInfo, inline: Bool, posting: Bool, expanded: Binding<Bool>,
                 send: @escaping (String) -> Void, resolve: @escaping () -> Void,
                 delete: ((String) -> Void)? = nil, react: ((String, String, Bool) -> Void)? = nil,
                 jump: (() -> Void)? = nil) {
        self.thread = thread
        self.inline = inline
        self.posting = posting
        _expanded = expanded
        self.send = send
        self.resolve = resolve
        self.delete = delete
        self.react = react
        self.jump = jump
    }

    package var body: some View {
        let comments = thread.comments.nodes
        let blank = reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        // Sections carry the side padding, so dividers run the full width of the card.
        let side: CGFloat = inline ? 12 : 0
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Button { expanded.toggle() } label: {
                    HStack(spacing: 8) {
                        if let first = comments.first { CommentHeader(first) }
                        Spacer(minLength: 0)
                        if thread.isOutdated { Text("Outdated").foregroundStyle(.secondary) }
                        if !expanded {
                            if comments.count > 1 {
                                Label("\(comments.count)", systemImage: "bubble.left").foregroundStyle(.secondary)
                            }
                            Image(systemName: "chevron.down").font(.caption2).foregroundStyle(.secondary)
                        }
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                if expanded, let first = comments.first { controls(first) }
                Button(action: resolve) {
                    Image(systemName: thread.isResolved ? "checkmark.circle.fill" : "checkmark.circle")
                        .foregroundStyle(thread.isResolved ? Color.green : .secondary)
                }.buttonStyle(.plain).disabled(posting).help(thread.isResolved ? "Reopen thread" : "Resolve thread")
            }.padding(.horizontal, side).padding(.vertical, inline ? 10 : 0)
            if expanded {
                ForEach(comments) { comment in
                    if comment.id != comments.first?.id {
                        Divider()
                        HStack(spacing: 10) {
                            CommentHeader(comment)
                            Spacer(minLength: 0)
                            controls(comment)
                        }.padding(.horizontal, side).padding(.vertical, 10)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        if !inline, comment.id == comments.first?.id { location }
                        DiscussionBody(comment.displayBody).fixedSize(horizontal: false, vertical: true)
                        reactions(comment)
                    }.padding(.leading, 25).padding(.horizontal, side).padding(.bottom, 12)
                        .padding(.top, inline || comment.id != comments.first?.id ? 0 : 8)
                }
                Divider()
                HStack(alignment: .center, spacing: 8) {
                    TextField("Leave a reply…", text: $reply, axis: .vertical).lineLimit(1...8).textFieldStyle(.plain)
                        .onSubmit { if !blank { send(reply) } }
                    Button { send(reply) } label: {
                        Image(systemName: "arrow.up").font(.system(size: 9, weight: .bold))
                            .foregroundStyle(blank ? Color.secondary : Color.white)
                            .frame(width: 18, height: 18)
                            .background(blank ? Color.primary.opacity(0.06) : Color.blue, in: Circle())
                    }.buttonStyle(.plain).disabled(blank).help("Send reply (Return)")
                }.padding(.horizontal, side).padding(.vertical, 9).disabled(posting)
            }
        }.uiFont(size: 11)
            .frame(maxWidth: inline ? (interfaceSize ?? 11) * 45 : .infinity, alignment: .leading)
            .background {
                if inline {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(scheme == .light ? Color.white : Color(white: 0.19))
                        .shadow(color: .black.opacity(0.07), radius: 5, y: 2)
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(.primary.opacity(0.12), lineWidth: 0.6)
                }
            }
            .onChange(of: comments.last?.id) {
                if comments.last?.body == reply { reply = "" }
            }
    }

    /// Reactions people have left, each a toggle for your own.
    @ViewBuilder private func reactions(_ comment: ThreadInfo.Comment) -> some View {
        let groups = (comment.reactionGroups ?? []).filter { $0.reactors.totalCount > 0 }
        if !groups.isEmpty {
            HStack(spacing: 6) {
                ForEach(groups, id: \.content) { group in
                    HStack(spacing: 4) {
                        Text(ThreadInfo.Comment.Reaction.emoji[group.content] ?? group.content)
                        Text("\(group.reactors.totalCount)").monospacedDigit()
                    }.padding(.horizontal, 8).frame(height: 22)
                        .background(group.viewerHasReacted ? Color.blue.opacity(0.1) : .clear, in: Capsule())
                        .overlay(Capsule().strokeBorder(group.viewerHasReacted ? Color.blue.opacity(0.45) : Color.primary.opacity(0.14)))
                        .contentShape(Capsule())
                        .onTapGesture { if !posting { react?(comment.id, group.content, group.viewerHasReacted) } }
                        .accessibilityAddTraits(.isButton)
                        .help(group.viewerHasReacted ? "Remove your reaction" : "React")
                }
            }
        }
    }

    /// Add a reaction to, or delete, one comment.
    @ViewBuilder private func controls(_ comment: ThreadInfo.Comment) -> some View {
        if let react {
            Button { picking = comment.id } label: { Image(systemName: "face.smiling") }
                .buttonStyle(.plain).foregroundStyle(.secondary).disabled(posting).help("Add reaction")
                .popover(isPresented: Binding(get: { picking == comment.id }, set: { if !$0 { picking = nil } }), arrowEdge: .bottom) {
                    HStack(spacing: 2) {
                        ForEach(ThreadInfo.Comment.Reaction.order, id: \.self) { content in
                            let mine = comment.reactionGroups?.first { $0.content == content }?.viewerHasReacted == true
                            Button {
                                picking = nil
                                react(comment.id, content, mine)
                            } label: {
                                Text(ThreadInfo.Comment.Reaction.emoji[content] ?? content).font(.system(size: 16))
                                    .frame(width: 30, height: 30)
                                    .background(mine ? Color.blue.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 6))
                            }.buttonStyle(.plain).help(mine ? "Remove your reaction" : "React")
                        }
                    }.padding(6)
                }
        }
        trash(comment)
    }

    @ViewBuilder private func trash(_ comment: ThreadInfo.Comment) -> some View {
        if let delete, comment.viewerCanDelete == true {
            Button { delete(comment.id) } label: { Image(systemName: "trash") }
                .buttonStyle(.plain).foregroundStyle(.secondary).disabled(posting).help("Delete comment")
        }
    }

    private var location: some View {
        let label = HStack(spacing: 6) {
            if !inline {
                Text((thread.path as NSString).lastPathComponent).lineLimit(1).truncationMode(.middle)
                Text("·")
            }
            Text("L\(thread.lineLabel)")
            if jump != nil { Image(systemName: "arrow.up.right") }
        }.codeFont(10).foregroundStyle(.secondary)
        return Group {
            if let jump {
                Button(action: jump) { label }.buttonStyle(.plain).help("View \(thread.path) in diff")
            } else { label.help(thread.path) }
        }
    }
}
