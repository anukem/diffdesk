import DiffdeskCore
import DiffdeskDesign
import SwiftUI

enum PaletteMode { case actions, files, repository }

struct QuickActions: View {
    let space: Workspace
    let mode: PaletteMode
    @State private var query = ""
    @State private var index = 0
    @State private var loadError: String?
    @FocusState private var focused: Bool
    @AppStorage("night") private var night = false
    @AppStorage("splitDiff") private var split = false

    private struct Item: Identifiable {
        let title: String
        let icon: String
        let detail: String
        let run: () -> Void
        let id: String

        init(_ title: String, _ icon: String, _ detail: String = "", id: String? = nil, run: @escaping () -> Void) {
            self.title = title
            self.icon = icon
            self.detail = detail
            self.id = id ?? title + detail
            self.run = run
        }
    }

    private var review: Review { space.current }

    private func copy(_ value: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
    }

    private var items: [Item] {
        let words = query.split(whereSeparator: \.isWhitespace)
        func matches(_ value: String) -> Bool {
            words.allSatisfy { value.localizedCaseInsensitiveContains(String($0)) }
        }
        if mode == .repository {
            let paths = review.reader.paths ?? []
            let terms = words.map { $0.lowercased() }
            var names: [String] = [], others: [String] = []
            for path in paths {
                let lower = path.lowercased()
                guard terms.allSatisfy({ lower.contains($0) }) else { continue }
                if let last = terms.last, lower.hasSuffix(last) { names.append(path) }
                else if others.count < 100 { others.append(path) }
                if names.count == 100 || (terms.isEmpty && others.count == 100) { break }
            }
            return (names + others).prefix(100).map { path in
                Item((path as NSString).lastPathComponent, "doc.text", (path as NSString).deletingLastPathComponent) {
                    review.reader.open(path)
                }
            }
        }
        if mode == .files {
            let changed = review.files.filter { matches($0.path) }.map { file in
                Item(file.name, "doc", (file.path as NSString).deletingLastPathComponent) {
                    review.jump(file.id)
                }
            }
            let related = (review.dependencies ?? []).lazy.filter { matches($0.path) }.prefix(300).map { file in
                Item((file.path as NSString).lastPathComponent, file.depth == 1 ? "link" : "arrow.turn.down.right", file.reason, id: file.path) {
                    review.reader.open(file.path, line: file.line)
                }
            }
            return changed + related
        }
        var actions = [Item("Go to file", "doc.text.magnifyingglass", "⌘P") { space.palette = .files }]
        actions.append(Item("Chat", "bubble.left", "Ask Claude about this diff") {
            // The file viewer has its own side panel. In the diff, Chat takes the inspector from References.
            if review.reader.current != nil {
                review.reader.chat = true
            } else {
                review.trail.dismiss()
                review.overview = false
                space.inspector = true
                review.assistant.open = true
            }
            review.assistant.focusRequests += 1
        })
        if review.source.repoRoot != nil {
            actions.append(Item("Open repository file", "folder", "⌘O") { space.palette = .repository })
        }
        if let pull = review.source.pull {
            actions.append(Item("Refresh pull request", "arrow.clockwise", review.outdated ? "New commits" : "Load the latest commits") {
                review.reader.close()
                space.reload(review)
            })
            if pull.state == "OPEN", !review.posting {
                actions.append(pull.isDraft
                    ? Item("Mark ready for review", "arrow.triangle.pull", "Draft · #\(pull.number)") { review.perform(.ready(true)) }
                    : Item("Convert to draft", "pencil.circle", "#\(pull.number)") { review.perform(.ready(false)) })
                actions.append(Item("Close pull request", "xmark.circle", "Without merging · #\(pull.number)") { review.perform(.close(reopen: false)) })
            } else if pull.state == "CLOSED", !review.posting {
                actions.append(Item("Reopen pull request", "arrow.uturn.backward.circle", "#\(pull.number)") { review.perform(.close(reopen: true)) })
            }
            if pull.state == "OPEN", review.commit == nil, !review.posting, !review.published {
                actions.append(Item("Approve PR", "checkmark.circle", "#\(pull.number)") {
                    review.perform(.review("APPROVE", review.draft))
                })
            }
            actions.append(Item("Copy PR as link", "link", "Paste links into Slack · #\(pull.number)") {
                CopyLinks.copy([pull])
            })
            if space.stack.count > 1 {
                actions.append(Item("Copy stack as links", "square.stack", "\(space.stack.count) pull requests") {
                    CopyLinks.copy(space.stack)
                })
            }
            actions.append(Item("Copy branch name", "arrow.triangle.branch", pull.headRefName) {
                copy(pull.headRefName)
            })
            actions.append(Item("Copy Graphite PR link", "link") {
                copy(pull.graphiteURL)
            })
            actions.append(Item("Copy GitHub PR link", "link") { copy(pull.url) })
            if review.commit != nil {
                actions.append(Item("Show combined diff", "square.stack") { review.select(nil) })
            }
        }
        actions.append(Item("Review summary", "square.and.pencil") { review.reader.close(); review.writingReview = true; review.overview = true })
        actions.append(Item("Show diff", "arrow.left.arrow.right") { review.reader.close(); review.overview = false })
        actions.append(Item("Expand all files", "arrow.up.left.and.arrow.down.right") { review.folded = [] })
        actions.append(Item("Collapse all files", "arrow.down.right.and.arrow.up.left") { review.folded = Set(review.files.map(\.id)) })
        actions.append(Item(split ? "Unified diff" : "Side-by-side diff", "rectangle.split.2x1", split ? "One column" : "Old on the left, new on the right") {
            split.toggle()
            review.reader.close()
            review.overview = false
        })
        actions.append(Item("Toggle dark mode", "moon", "⇧⌘D") { night.toggle() })
        for (index, target) in space.stack.enumerated() where target.url != review.session.source.pull?.url {
            actions.append(Item("Go to PR #\(index + 1)", "square.stack", "Stack · #\(target.number) · \(target.title)") {
                space.open(target)
            })
        }
        let found = actions.filter { matches($0.title + " " + $0.detail) }
        guard review.source.pull != nil || review.source.repoRoot != nil else { return found }
        // "123", "#123" and "open pr 123" all offer that pull request first.
        let typed = words.map { $0.lowercased() }
        if let last = typed.last, let number = Int(last.drop { $0 == "#" }), number > 0,
           typed.dropLast().allSatisfy({ ["open", "pr"].contains($0) }) {
            return [Item("Open PR #\(number)", "arrow.triangle.pull", "↩") { space.open(number: number) }] + found
        }
        let hint = Item("Open PR…", "arrow.triangle.pull", "Type a number") {
            space.palette = .actions
            query = "#"
        }
        return found + (matches(hint.title + " " + hint.detail) || typed == ["#"] ? [hint] : [])
    }

    private func choose(_ item: Item) {
        space.palette = nil
        item.run()
    }

    var body: some View {
        let results = items
        ZStack(alignment: .top) {
            Color.black.opacity(0.18).onTapGesture { space.palette = nil }
            VStack(spacing: 0) {
                HStack {
                    Icon("magnifyingglass").foregroundStyle(.secondary)
                    TextField(mode == .repository ? "Search repository files…" : mode == .files ? "Go to a changed file or dependency…" : "Search actions…", text: $query)
                        .textFieldStyle(.plain).uiFont(size: 14).focused($focused)
                        .onChange(of: query) { index = 0 }
                        .onSubmit { if results.indices.contains(index) { choose(results[index]) } }
                        .onExitCommand { space.palette = nil }
                        .onKeyPress(keys: [.downArrow, .upArrow]) { event in
                            guard !results.isEmpty else { return .ignored }
                            let delta = event.key == .downArrow ? 1 : -1
                            index = (index + results.count + delta) % results.count
                            return .handled
                        }
                    Button("esc") { space.palette = nil }.buttonStyle(.hover).foregroundStyle(.secondary)
                }.padding(14)
                Divider()
                if results.isEmpty {
                    Text(loadError ?? (mode == .repository && review.reader.paths == nil ? "Reading repository…" :
                        mode == .actions && space.loadingStack ? "Checking PR stack…" :
                        mode == .files && review.dependencies != nil && review.source.repoRoot != nil
                            ? "Not in this change or its dependencies. Press ⌘O to search every file." : "No matches"))
                        .foregroundStyle(.secondary).multilineTextAlignment(.center).padding(20)
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(spacing: 0) {
                                ForEach(Array(results.enumerated()), id: \.element.id) { offset, item in
                                    Button { choose(item) } label: {
                                        HStack(spacing: 10) {
                                            Icon(item.icon).frame(width: 18)
                                            Text(item.title).lineLimit(1).layoutPriority(1)
                                            Spacer(minLength: 4)
                                            Text(item.detail).lineLimit(1).truncationMode(["square.stack", "link", "arrow.turn.down.right"].contains(item.icon) ? .tail : .head).foregroundStyle(.secondary)
                                        }.padding(.horizontal, 9).frame(height: 34)
                                            .background(Color.blue.opacity(offset == index ? 0.13 : 0), in: RoundedRectangle(cornerRadius: 6))
                                            .contentShape(Rectangle())
                                    }.buttonStyle(.hover(radius: 6))
                                }
                            }
                        }.frame(height: CGFloat(min(8, results.count)) * 34)
                            // Rows are identified by item, not position, so a filtered row never reuses a stale view.
                            .onChange(of: index) { if results.indices.contains(index) { proxy.scrollTo(results[index].id) } }
                            .onChange(of: query) { if let first = results.first { proxy.scrollTo(first.id) } }
                    }.padding(6)
                }
                if mode == .files, review.source.repoRoot != nil {
                    Divider()
                    HStack(spacing: 6) {
                        if review.dependencies == nil && review.dependencyError == nil { ProgressView().controlSize(.mini) }
                        Text(review.dependencyError ?? review.dependencies.map { found in
                            let direct = found.filter { $0.depth == 1 }.count
                            return "\(review.files.count) changed · \(direct) direct · \(found.count - direct) indirect"
                        } ?? "Tracing dependencies…")
                        Spacer()
                        Text("⌘O for every file")
                    }.uiFont(size: 10).foregroundStyle(.secondary).padding(.horizontal, 14).padding(.vertical, 7)
                }
            }.uiFont(size: 12).frame(width: 500)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 13))
                .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(.primary.opacity(0.1)))
                .shadow(color: .black.opacity(0.2), radius: 24, y: 10)
                .padding(.top, 78)
        }.task {
            await Task.yield()
            focused = true
            if mode == .repository, review.reader.paths == nil {
                let source = review.source, reader = review.reader
                do { reader.paths = try await Task.detached { try source.repositoryFiles() }.value }
                catch { loadError = error.localizedDescription }
            }
        }
    }
}
