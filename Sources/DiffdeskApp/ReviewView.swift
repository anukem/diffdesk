import DiffdeskCore
import DiffdeskDesign
import SwiftUI

private enum ReviewTab: String, CaseIterable {
    case overview = "Overview", diff = "Diff"
}

struct ReviewView: View {
    @Environment(Workspace.self) private var space
    @State private var stackOpen = false
    @Bindable var review: Review
    @Binding var inspector: Bool
    let showActions: () -> Void
    let openTicket: (String) -> Void
    @State private var filesOpen = false
    @State private var notesOpen = false
    @State private var finding = false
    @State private var themesOpen = false
    @FocusState private var findFocus: Bool
    @AppStorage("night") private var night = false
    @State private var toast: String?

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let expanded = showingReferences && review.trail.fullWidth
            let panelWidth = showingReferences ? max(300, width * 0.47) :
                review.assistant.open ? max(320, width * 0.38) : min(266, max(232, width * 0.25))
            ZStack(alignment: .trailing) {
                VStack(spacing: 0) {
                    toolbar.padding(.horizontal, 12).frame(height: 32)
                    Divider().opacity(0.6)
                    diff.id(review.overview).frame(maxWidth: .infinity)
                }.workspacePanel(dark: night)
                    .padding(.trailing, inspector || showingReferences ? panelWidth + 6 : 0)
                    .disabled(expanded).opacity(expanded ? 0 : 1)
                if inspector || showingReferences {
                    inspectorPanel.frame(width: expanded ? width : panelWidth)
                        .workspacePanel(dark: night)
                }
            }.frame(width: width, height: geometry.size.height)
                .environment(\.openURL, OpenURLAction { url in
                    guard url.scheme == "diffdesk" else { return .systemAction }
                    review.trail.follow(url.lastPathComponent, source: review.source)
                    return .handled
                })
        }
        .disabled(review.reader.current != nil)
        .overlay {
            if review.reader.current != nil {
                RepositoryViewer(review: review, reader: review.reader)
            }
        }
        .overlay(alignment: .bottom) {
            if let toast {
                Label(toast, systemImage: "checkmark.circle.fill").uiFont(size: 12, weight: .medium)
                    .foregroundStyle(night ? Color.black : .white)
                    .padding(.horizontal, 12).frame(height: 30)
                    .background(night ? Color.white : Color(white: 0.13), in: Capsule())
                    .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
                    .padding(.bottom, 18).transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.2), value: toast)
        .task(id: review.receipts) {
            guard review.receipts > 0, !review.receipt.isEmpty else { return }
            toast = review.receipt
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { toast = nil }
        }
        .task(id: review.source.pull?.url) { await review.reloadThreads(force: false) }
        .alert(item: $review.pending) { action in
            let summary: String
            if case .review(_, let draft) = action { summary = draft.summary } else { summary = "" }
            return Alert(title: Text("\(action.id)?"), message: Text([review.source.pull?.url ?? "", summary].filter { !$0.isEmpty }.joined(separator: "\n\n")),
                  primaryButton: .default(Text("Confirm")) { review.perform(action) }, secondaryButton: .cancel())
        }
        .sheet(item: $review.composer) { note in Composer(review: review, note: note) }
        .alert("Diffdesk", isPresented: Binding(get: { review.error != nil }, set: { if !$0 { review.error = nil } })) {
            Button("OK") { review.error = nil }
        } message: { Text(review.error ?? "") }
    }

    private var showingReferences: Bool { review.trail.open && !review.overview }

    private var inspectorPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Button("Info") { review.trail.dismiss(); inspector = true; review.assistant.open = false }
                    .buttonStyle(ReviewTabStyle(selected: !showingReferences && !review.assistant.open, bordered: false))
                Button("Chat") { review.trail.dismiss(); inspector = true; review.assistant.open = true }
                    .buttonStyle(ReviewTabStyle(selected: !showingReferences && review.assistant.open, bordered: false))
                if !review.overview && !review.trail.history.isEmpty {
                    Button("References") { review.trail.open = true }
                        .buttonStyle(ReviewTabStyle(selected: showingReferences, bordered: false))
                }
                Spacer()
                if showingReferences {
                    ReferenceControls(trail: review.trail) { review.trail.dismiss() }
                } else {
                    Button { inspector = false } label: { Image(systemName: "sidebar.right") }
                        .buttonStyle(.plain).foregroundStyle(.secondary).help("Hide inspector")
                }
            }.padding(16)
            if showingReferences {
                TrailView(review: review, trail: review.trail)
            } else if review.assistant.open {
                AssistantView(review: review, assistant: review.assistant)
            } else {
                ReviewInfo(review: review)
                Menu {
                    Button("Write review…") { review.overview = true; review.writingReview = true }
                    if review.source.pull?.state == "OPEN" {
                        Button("Approve…") { review.pending = .review("APPROVE", review.draft) }
                            .disabled(review.published)
                        Divider()
                        mergeOptions
                    }
                } label: { Text("Review changes") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden)
                .frame(maxWidth: .infinity, minHeight: 32)
                .overlay {
                    HStack {
                        Text(review.posting ? "Submitting…" : "Review changes")
                        Image(systemName: "chevron.down")
                    }.uiFont(size: 12, weight: .medium).environment(\.interfaceSize, space.scaled(12))
                        .frame(maxWidth: .infinity, minHeight: 32)
                        .foregroundStyle(night ? Color.black : .white)
                        .background(night ? Color.white : Color(white: 0.13), in: RoundedRectangle(cornerRadius: 7))
                        .allowsHitTesting(false).accessibilityHidden(true)
                }.disabled(review.posting).padding(16)
            }
        }
    }

    private var mergeOptions: some View {
        Group {
            Button("Enable auto-merge…") { review.pending = .merge(true) }
            Button("Squash and merge…") { review.pending = .merge(false) }
        }
    }

    private var toolbar: some View {
        HStack(spacing: 13) {
                if let pull = review.source.pull, let url = URL(string: pull.url) {
                    HStack(spacing: 7) {
                        Text(pull.repo.replacingOccurrences(of: "/", with: "  /  ")).fontWeight(.medium)
                            .lineLimit(1).truncationMode(.middle)
                        Link("#" + String(pull.number), destination: url).foregroundStyle(.secondary)
                    }.help(pull.title)
                } else {
                    Text(review.source.title).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 8)
                if !finding, space.stack.count > 1,
                   let index = space.stack.firstIndex(where: { $0.url == review.session.source.pull?.url }) {
                    Button { stackOpen.toggle() } label: {
                        Label("Stack \(index + 1)/\(space.stack.count)", systemImage: "square.stack")
                            .codeFont(11).fixedSize()
                    }.help("Browse PR stack").popover(isPresented: $stackOpen) {
                        ViewThatFits(in: .vertical) {
                            StackMap(space: space) { stackOpen = false }.padding(12)
                            ScrollViewReader { proxy in
                                ScrollView {
                                    StackMap(space: space) { stackOpen = false }.padding(12)
                                }.onAppear {
                                    if let url = review.session.source.pull?.url { proxy.scrollTo(url, anchor: .center) }
                                }
                            }
                        }.frame(width: 456).frame(maxHeight: 520)
                            .background(night ? Color(white: 0.13) : Color.white)
                    }
                }
                if !finding {
                HStack(spacing: 5) {
                    let current: ReviewTab = review.overview ? .overview : .diff
                    ForEach(ReviewTab.allCases, id: \.self) { tab in
                        Button(tab.rawValue) {
                            review.overview = tab == .overview
                        }
                        .buttonStyle(ReviewTabStyle(selected: current == tab, bordered: false))
                        .accessibilityAddTraits(current == tab ? .isSelected : [])
                    }
                }.fixedSize()
                }
                Button { filesOpen.toggle() } label: {
                    Image(systemName: "list.bullet.indent")
                }.help("Changed files").popover(isPresented: $filesOpen) {
                    HStack {
                        Text("\(review.viewed.count)/\(review.files.count) reviewed")
                        Spacer()
                        Delta(added: review.files.reduce(0) { $0 + $1.added }, removed: review.files.reduce(0) { $0 + $1.removed })
                    }.padding(12)
                    Divider()
                    ScrollView { fileList.padding(10) }.frame(width: 430, height: 330)
                }
                if finding {
                    TextField("Find in diff", text: $review.query)
                        .focused($findFocus).frame(maxWidth: 205)
                        .onChange(of: review.query) { review.search() }
                        .onSubmit { review.search(1) }
                        .onExitCommand { finding = false; review.query = "" }
                    Text(review.hits.isEmpty ? "0" : "\(review.index + 1)/\(review.hits.count)").monospacedDigit()
                    Button { review.search(-1) } label: { Image(systemName: "chevron.up") }.keyboardShortcut("g", modifiers: [.command,.shift])
                    Button { review.search(1) } label: { Image(systemName: "chevron.down") }.keyboardShortcut("g")
                }
                Button {
                    finding.toggle()
                    if finding { review.overview = false; findFocus = true } else { review.query = "" }
                } label: { Image(systemName: finding ? "xmark" : "magnifyingglass") }.keyboardShortcut("f")
                Button { notesOpen.toggle() } label: {
                    Image(systemName: "bubble.left")
                        .overlay(alignment: .topTrailing) {
                            if !review.draft.comments.isEmpty || review.threads.contains(where: { !$0.isResolved }) {
                                Circle().fill(.blue).frame(width: 5, height: 5).offset(x: 2, y: -2)
                            }
                        }
                }.help("Comments").popover(isPresented: $notesOpen) {
                    ScrollView { comments.padding() }.frame(width: 400, height: 310)
                }
                Button {
                    if review.trail.open { review.trail.dismiss(); inspector = false }
                    else { inspector.toggle() }
                } label: { Image(systemName: "sidebar.right") }.help("Info and chat")
                Menu {
                    Button("Quick actions…   ⌘K", action: showActions)
                    if review.source.repoRoot != nil {
                        Button("Open repository file…   ⌘O") { NSApp.sendAction(#selector(Delegate.openSource), to: NSApp.delegate, from: nil) }
                    }
                    Button("Review changes…") { review.writingReview = true; review.overview = true }
                    if review.source.pull?.state == "OPEN" { mergeOptions }
                    if let pull = review.source.pull, let url = URL(string: pull.url) {
                        Link("Open on GitHub", destination: url)
                        if let issue = pull.issue {
                            Button(issue) { openTicket(issue) }
                        }
                        Button("Refresh comments") { Task { await review.reloadThreads() } }
                    }
                    if !review.commits.isEmpty {
                        Menu("Commits (\(review.commits.count))") {
                            Button("Combined diff") { review.select(nil) }
                            ForEach(review.commits, id: \.self) { line in
                                Button(String(line.dropFirst(41))) { review.select(String(line.prefix(40))) }
                            }
                        }
                    }
                    Divider()
                    Button("Expand all files") { review.folded = [] }
                    Button("Collapse all files") { review.folded = Set(review.files.map(\.id)) }
                    Divider()
                    Button("Syntax themes…") { themesOpen = true }
                    Toggle("Dark mode", isOn: $night)
                } label: { Image(systemName: "ellipsis") }.menuIndicator(.hidden).fixedSize()
                    .popover(isPresented: $themesOpen, arrowEdge: .bottom) { ThemePicker() }
        }.buttonStyle(.plain).controlSize(.small).uiFont(size: 11)
    }
    private var comments: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Comments").uiFont(size: 13, weight: .semibold)
            ForEach(review.threads) { thread in Discussion(review: review, thread: thread) }
            if review.draft.comments.isEmpty && review.threads.isEmpty { Text("Click a line number to comment. Drag across line numbers for a range.").foregroundStyle(.secondary) }
            drafts
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var drafts: some View {
        ForEach(review.draft.comments) { note in
                HStack {
                    Button {
                        notesOpen = false
                        if review.commit != nil { review.select(nil) }
                        if let file = review.files.first(where: { $0.path == note.anchor.path }) {
                            review.jump(file.id, note.anchor.lineId)
                        }
                    } label: {
                        VStack(alignment: .leading) {
                            Text("\(note.anchor.path):\(note.anchor.label)").uiFont(size: 10).foregroundStyle(.secondary)
                            Text(note.body).multilineTextAlignment(.leading)
                        }
                    }.buttonStyle(.plain)
                    Spacer()
                    Button("Edit") { notesOpen = false; review.composer = note }
                }
        }
    }
    private var fileList: some View {
        LazyVStack(alignment: .leading) {
            ForEach(review.files) { file in
                Button {
                    filesOpen = false
                    review.jump(file.id)
                } label: {
                    HStack {
                        Image(systemName: review.viewed.contains(file.id) ? "checkmark.circle.fill" : "doc")
                        Text(file.path).lineLimit(1).truncationMode(.head).help(file.path)
                        Spacer()
                        Delta(added: file.added, removed: file.removed)
                    }.padding(5).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
    }

    private var diff: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                    if review.overview {
                        Overview(review: review, drafts: drafts, openTicket: openTicket)
                            .frame(maxWidth: 604).padding(.horizontal, 20).padding(.vertical, 34)
                            .id("overview")
                    } else if review.files.isEmpty {
                        ContentUnavailableView("No changes", systemImage: "checkmark.circle", description: Text(review.source.title))
                    } else {
                        ForEach(review.files) { file in
                            Section {
                                FileBody(review: review, file: file, size: space.textSize)
                            } header: {
                                FileHeader(file: file, folded: Binding(get: { review.folded.contains(file.id) }, set: {
                                    if $0 { review.folded.insert(file.id) } else { review.folded.remove(file.id) }
                                }), reviewed: Binding(get: { review.viewed.contains(file.id) }, set: { _ in review.mark(file) }))
                                    .id(file.id)
                                    .onGeometryChange(for: Bool.self) { abs($0.frame(in: .scrollView).minY) < 1 } action: { pinned in
                                        if pinned { review.activeFile = file.id }
                                    }
                            }
                            if !review.folded.contains(file.id) {
                                Color.clear.frame(height: 6)
                            }
                        }
                    }
                }.coordinateSpace(name: "diffRows").frame(maxWidth: .infinity)
            }.task(id: review.target) {
                guard let target = review.target else { return }
                await Task.yield()
                proxy.scrollTo(target, anchor: .center)
                review.target = nil
            }
            .onChange(of: review.writingReview) {
                if review.overview && review.writingReview { proxy.scrollTo("overview", anchor: .top) }
            }
        }
    }
}

struct Composer: View {
    let review: Review
    @State var note: Note
    @State private var failure: String?
    var body: some View {
        let blank = note.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        VStack(alignment: .leading, spacing: 14) {
            Text("\(note.anchor.path):\(note.anchor.label)").uiFont(size: 13, weight: .semibold).lineLimit(1).truncationMode(.head)
            ScrollView {
                Text(note.context.line).codeFont(12).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }.frame(maxHeight: 150).fixedSize(horizontal: false, vertical: true)
            TextEditor(text: $note.body).uiFont(size: 13).frame(height: 100)
            if let failure { Text(failure).foregroundStyle(.red).textSelection(.enabled) }
            HStack {
                Picker("Severity", selection: $note.severity) {
                    ForEach(["note","question","suggestion","issue","blocking"], id: \.self) { Text($0.capitalized).tag($0) }
                }.labelsHidden().fixedSize()
                if review.draft.comments.contains(where: { $0.id == note.id }) {
                    Button("Delete", role: .destructive) {
                        review.draft.comments.removeAll { $0.id == note.id }
                        review.save()
                        review.composer = nil
                    }
                }
                Spacer()
                Button("Cancel") { review.composer = nil }.keyboardShortcut(.cancelAction)
                if review.posting { ProgressView().controlSize(.small) }
                if review.source.pull != nil {
                    Button("Add to review") { review.add(note) }.disabled(blank)
                        .help("Keep as a draft and publish it with your review")
                    Button("Comment") { Task { failure = await review.post(note) } }
                        .keyboardShortcut(.return, modifiers: .command)
                        .disabled(blank || review.posting).help("Post this comment on the pull request now (⌘↩)")
                } else {
                    Button("Save comment") { review.add(note) }.keyboardShortcut(.return, modifiers: .command)
                        .disabled(blank)
                }
            }
        }.padding(20).frame(width: 560)
    }
}
