import DiffdeskCore
import DiffdeskDesign
import SwiftUI

struct ReviewInfo: View {
    @Environment(Workspace.self) private var space
    @Environment(\.interfaceFont) private var family
    @State private var filesOpen = true
    @State private var checksOpen = false
    let review: Review

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if let pull = review.source.pull, let author = pull.author {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Author").font(family.font(size: space.scaled(12), weight: .semibold))
                            .frame(minHeight: 22).padding(.bottom, 4)
                        HStack(spacing: 8) {
                            Avatar(url: URL(string: "https://github.com/\(author.login).png?size=48"),
                                   initials: String(author.login.prefix(2).uppercased()), text: space.scaled(11),
                                   tint: author.login.utf8.count.isMultiple(of: 2) ? .indigo : .teal)
                            Text(author.login).fontWeight(.medium).lineLimit(1).help(author.login)
                            Spacer(minLength: 2)
                        }.frame(minHeight: 28)
                    }
                }
                if review.source.pull != nil {
                    ReviewerList(review: review)
                }
                if let pull = review.source.pull {
                    let active = review.threads.filter { !$0.isResolved }
                    let resolved = review.threads.filter(\.isResolved)
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Review").font(family.font(size: space.scaled(12), weight: .semibold))
                            .frame(minHeight: 22).padding(.bottom, 4)
                        property("Status", "circle.lefthalf.filled", pull.group, pull.group == "Ready to merge" ? .green : .secondary)
                            .help(pull.reviewDecision?.replacingOccurrences(of: "_", with: " ").capitalized ?? pull.group)
                        property("Branch", "arrow.triangle.branch", pull.headRefName)
                        property("Base", "arrow.turn.down.right", pull.baseRefName)
                        property("Threads", "bubble.left", "\(active.count) unresolved", active.isEmpty ? .secondary : .orange)
                        ForEach(active) { thread in
                            Button {
                                review.jumpToThread(thread)
                            } label: {
                                ThreadPreview(thread: thread)
                            }.buttonStyle(.hover(radius: 5)).padding(.vertical, 5).help(thread.comments.nodes.first?.displayBody ?? "")
                        }
                        if !resolved.isEmpty {
                            DisclosureGroup("Resolved · \(resolved.count)") {
                                ForEach(resolved) { thread in Discussion(review: review, thread: thread) }
                            }
                        }
                        let checks = pull.statusCheckRollup ?? []
                        let passed = checks.filter { ($0.conclusion ?? $0.state) == "SUCCESS" }.count
                        Button { checksOpen.toggle() } label: {
                            HStack(spacing: 6) {
                                key("Checks")
                                if !checks.isEmpty {
                                    ProgressView(value: Double(passed), total: Double(checks.count))
                                        .tint(.green).frame(width: 52).controlSize(.small)
                                }
                                Text(checks.isEmpty ? "None" : "\(passed) / \(checks.count)").foregroundStyle(.secondary)
                                Spacer(minLength: 0)
                                if !checks.isEmpty { chevron(checksOpen) }
                            }.frame(minHeight: 25).contentShape(Rectangle())
                        }.buttonStyle(.hover).disabled(checks.isEmpty)
                        if checksOpen {
                            ForEach(checks.indices, id: \.self) { i in
                                Text(checks[i].label).padding(.vertical, 3)
                            }
                        }
                    }
                }
                if space.stack.count > 1 { StackMap(space: space) }
                VStack(alignment: .leading, spacing: 0) {
                    Button { filesOpen.toggle() } label: {
                        HStack(spacing: 6) {
                            Text("Files reviewed").font(family.font(size: space.scaled(12), weight: .semibold))
                            Text("\(review.viewed.count) / \(review.files.count)").uiFont(size: 10).foregroundStyle(.secondary)
                            Spacer()
                            chevron(filesOpen)
                        }.frame(minHeight: 22).contentShape(Rectangle())
                    }.buttonStyle(.hover).padding(.bottom, 4)
                    if filesOpen {
                        ForEach(review.files) { file in
                            Button { review.jump(file.id) } label: {
                                HStack(spacing: 6) {
                                    Icon(review.viewed.contains(file.id) ? "checkmark.circle.fill" : "doc", text: space.scaled(11))
                                        .foregroundStyle(.secondary)
                                    Text(file.name).lineLimit(1).truncationMode(.middle)
                                    Spacer(minLength: 2)
                                    Delta(added: file.added, removed: file.removed).fixedSize()
                                }.padding(.horizontal, 6).frame(minHeight: 25)
                                    .background(.primary.opacity(!review.overview && review.activeFile == file.id ? 0.055 : 0), in: RoundedRectangle(cornerRadius: 5))
                                    .contentShape(Rectangle())
                            }.buttonStyle(.hover(radius: 5)).help(file.path).padding(.vertical, 1.5)
                        }
                    }
                }
            }.font(family.font(size: space.scaled(11))).padding(.horizontal, 16).padding(.bottom, 16)
        }
    }

    private func chevron(_ open: Bool) -> some View {
        Icon(open ? "chevron.down" : "chevron.right").foregroundStyle(.secondary)
    }

    private func key(_ title: String) -> some View {
        Text(title).foregroundStyle(.secondary).frame(width: max(64, space.textSize * 6.4), alignment: .leading)
    }

    private func property(_ title: String, _ icon: String, _ value: String, _ tint: Color = .secondary) -> some View {
        HStack(spacing: 6) {
            key(title)
            Icon(icon, text: space.scaled(11)).foregroundStyle(tint).frame(width: 13)
            Text(value).lineLimit(1).truncationMode(.middle).textSelection(.enabled).help(value)
        }.frame(minHeight: 25)
    }
}

private struct ReviewerList: View {
    @Environment(Workspace.self) private var space
    @Environment(\.interfaceFont) private var family
    let review: Review

    var body: some View {
        let entries = review.reviewerEntries
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text("Reviewers").font(family.font(size: space.scaled(12), weight: .semibold))
                if let entries { Text("\(entries.count)").uiFont(size: 10).foregroundStyle(.secondary) }
                Spacer()
                Button { Task { await review.reloadReviewers() } } label: { Icon("arrow.clockwise", text: space.scaled(12)) }
                    .buttonStyle(.hover).help("Refresh reviewers")
            }.frame(minHeight: 22).padding(.bottom, 4)
            if review.reviewersFailed {
                Text("Couldn’t refresh reviewers.").foregroundStyle(.secondary)
            } else if entries == nil {
                ProgressView().controlSize(.small)
            }
            if let entries {
                if entries.isEmpty { Text("No reviewers").foregroundStyle(.secondary) }
                ForEach(entries) { entry in
                    HStack(spacing: 8) {
                        let tint: Color = entry.team ? .secondary : entry.name.utf8.count.isMultiple(of: 2) ? .indigo : .teal
                        Group {
                            if entry.team {
                                Icon("person.2.fill", text: space.scaled(11)).foregroundStyle(.secondary)
                            } else {
                                Avatar(url: URL(string: "https://github.com/\(entry.name).png?size=48"),
                                       initials: String(entry.name.prefix(2).uppercased()), text: space.scaled(11), tint: tint)
                            }
                        }.accessibilityHidden(true)
                        Text(entry.name).fontWeight(.medium).lineLimit(1).help(entry.name)
                        Spacer(minLength: 2)
                        Icon(icon(entry.status), text: space.scaled(11))
                            .foregroundStyle(entry.status == .approved ? Color.green : entry.status == .changes ? .orange : .secondary)
                            .frame(width: 14).help(entry.status.rawValue).accessibilityLabel(entry.status.rawValue)
                    }.frame(minHeight: 28).accessibilityElement(children: .combine)
                }
            }
        }.task(id: review.receipts) {
            await review.reloadReviewers()
        }
    }

    private func icon(_ status: Reviewers.Status) -> String {
        switch status {
        case .approved: "checkmark.circle.fill"
        case .requested: "clock"
        case .changes: "exclamationmark.circle.fill"
        case .commented: "bubble.left"
        case .dismissed: "minus.circle"
        }
    }
}

extension Review {
    func jumpToThread(_ thread: ThreadInfo) {
        if let file = files.first(where: { $0.path == thread.path }),
           let row = file.hunks.lazy.flatMap(\.rows).first(where: thread.matches) {
            expandedThreads.remove(thread.id)
            jump(file.id, row.id)
        } else {
            overview = true
        }
    }
}
