import AppKit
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
    @AppStorage("splitDiff") private var split = false
    @State private var toast: String?
    @State private var headers = HeaderFrames()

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
                    if let selection = Delimiters.selection(in: url) {
                        review.selectDelimiter(selection.row, column: selection.column)
                        return .handled
                    }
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
                IconLabel(toast, icon: "checkmark.circle.fill").uiFont(size: 12, weight: .medium)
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
                    if review.source.pull != nil { reviewMenu }
                    Button { inspector = false } label: { Icon("sidebar.right") }
                        .buttonStyle(.hover).foregroundStyle(.secondary).help("Hide inspector")
                }
            }.padding(16)
            if showingReferences {
                TrailView(review: review, trail: review.trail)
            } else if review.assistant.open {
                AssistantView(review: review, assistant: review.assistant)
            } else {
                ReviewInfo(review: review)
            }
        }
    }

    private var reviewMenu: some View {
        Menu {
            Button { review.overview = true; review.writingReview = true } label: {
                Label("Write review…", systemImage: "square.and.pencil")
            }
            if review.source.pull?.state == "OPEN" {
                Button { review.perform(.review("APPROVE", review.draft)) } label: {
                    Label("Approve", systemImage: "checkmark")
                }.disabled(review.published || ownPull)
                    .help(ownPull ? "You can't approve your own pull request" : "")
                Divider()
                mergeOptions
                Divider()
                if review.source.pull?.isDraft == true {
                    Button { review.perform(.ready(true)) } label: { Label("Mark ready for review", systemImage: "arrow.triangle.pull") }
                } else {
                    Button { review.perform(.ready(false)) } label: { Label("Convert to draft", systemImage: "pencil.circle") }
                }
                Button(role: .destructive) { review.perform(.close(reopen: false)) } label: {
                    Label("Close pull request", systemImage: "xmark.circle")
                }
            } else if review.source.pull?.state == "CLOSED" {
                Divider()
                Button { review.perform(.close(reopen: true)) } label: {
                    Label("Reopen pull request", systemImage: "arrow.uturn.backward.circle")
                }
            }
        } label: {
            Icon("ellipsis").frame(width: 22, height: 22).contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden)
        .fixedSize()
        .foregroundStyle(.secondary)
        .help("Review changes")
        .task {
            if review.viewer == nil, let root = review.source.repoRoot {
                review.viewer = try? await Task.detached {
                    try command("gh", ["config", "get", "user", "--host", "github.com"], root: root)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                }.value
            }
        }
    }

    private var ownPull: Bool {
        guard let viewer = review.viewer, !viewer.isEmpty else { return false }
        return review.source.pull?.author?.login == viewer
    }

    /// A merge is possible when the PR is open, not a draft, and GitHub doesn't report it
    /// blocked or conflicted. A missing status means GitHub hasn't computed it, so stay enabled.
    private var mergeBlockReason: String? {
        guard let pull = review.source.pull else { return "Not a pull request" }
        if pull.state != "OPEN" { return "The pull request is \(pull.state.lowercased())" }
        if pull.isDraft { return "Draft pull requests can't be merged" }
        switch pull.mergeStateStatus {
        case "BLOCKED": return "Blocked by required checks or reviews"
        case "DIRTY": return "Merge conflicts must be resolved first"
        case "DRAFT": return "Draft pull requests can't be merged"
        default: return nil
        }
    }

    private var mergeOptions: some View {
        Group {
            Button { review.perform(.merge(true)) } label: {
                Label("Enable auto-merge", systemImage: "bolt")
            }.disabled(review.source.pull?.isDraft ?? false)
                .help(review.source.pull?.isDraft == true ? "Draft pull requests can't use auto-merge" : "")
            Button { review.perform(.merge(false)) } label: {
                Label("Squash and merge", systemImage: "arrow.triangle.merge")
            }.disabled(mergeBlockReason != nil).help(mergeBlockReason ?? "")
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
                        IconLabel("Stack \(index + 1)/\(space.stack.count)", icon: "square.stack")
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
                if review.outdated || review.reloading {
                    Button { space.reload(review) } label: {
                        IconLabel(review.reloading ? "Refreshing…" : "New commits", icon: "arrow.clockwise")
                            .fontWeight(.medium).foregroundStyle(.white)
                            .padding(.horizontal, 8).frame(minHeight: 20)
                            .background(Color.blue, in: Capsule())
                    }.buttonStyle(.hover(radius: 10, tint: .white, strength: 3)).disabled(review.reloading).fixedSize()
                        .help("Commits were pushed after this diff was loaded. Refresh to see them. Drafts are kept.")
                }
                Button { filesOpen.toggle() } label: {
                    Icon("list.bullet.indent")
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
                    Button { review.search(-1) } label: { Icon("chevron.up") }.keyboardShortcut("g", modifiers: [.command,.shift])
                    Button { review.search(1) } label: { Icon("chevron.down") }.keyboardShortcut("g")
                }
                Button {
                    finding.toggle()
                    if finding { review.overview = false; findFocus = true } else { review.query = "" }
                } label: { Icon(finding ? "xmark" : "magnifyingglass") }.keyboardShortcut("f")
                Button { split.toggle(); review.overview = false } label: {
                    Icon(split ? "rectangle.split.2x1.fill" : "rectangle.split.2x1")
                }.help(split ? "Show unified diff" : "Show old and new side by side")
                Button { notesOpen.toggle() } label: {
                    Icon("bubble.left")
                        .overlay(alignment: .topTrailing) {
                            if !review.draft.comments.isEmpty || review.threads.contains(where: { !$0.isResolved }) {
                                Circle().fill(.blue).frame(width: 5, height: 5).offset(x: 2, y: -2)
                            }
                        }
                }.help("Comments").popover(isPresented: $notesOpen) {
                    ScrollView { comments.padding() }.frame(width: 400, height: 310)
                        .background { (night ? Color(white: 0.13) : Color.white).padding(-80) }
                }
                Button {
                    if review.trail.open { review.trail.dismiss(); inspector = false }
                    else { inspector.toggle() }
                } label: { Icon("sidebar.right") }.help("Info and chat")
                Menu {
                    Button("Quick actions…   ⌘K", action: showActions)
                    if review.source.repoRoot != nil {
                        Button("Open repository file…   ⌘O") { NSApp.sendAction(#selector(Delegate.openSource), to: NSApp.delegate, from: nil) }
                    }
                    Button("Review changes…") { review.writingReview = true; review.overview = true }
                    if review.source.pull?.state == "OPEN" { mergeOptions }
                    if let pull = review.source.pull, let url = URL(string: pull.url) {
                        Link("Open on GitHub", destination: url)
                        if let graphite = URL(string: pull.graphiteURL) { Link("Open in Graphite", destination: graphite) }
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
                // A menu responds only inside its label, so the label is padded out to the highlight
                // and the padding is taken back to keep the toolbar's spacing.
                } label: { Icon("ellipsis").padding(6).contentShape(Rectangle()) }
                    .buttonStyle(.plain).menuIndicator(.hidden).fixedSize().padding(-6).hoverHighlight()
                    .popover(isPresented: $themesOpen, arrowEdge: .bottom) { ThemePicker() }
        }.buttonStyle(.hover).controlSize(.small).uiFont(size: 11)
    }
    private var comments: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Comments").uiFont(size: 13, weight: .semibold)
            ForEach(review.threads) { thread in
                Discussion(review: review, thread: thread, jump: thread.isOutdated ? nil : {
                    notesOpen = false
                    review.jumpToThread(thread)
                })
            }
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
                    }.buttonStyle(.hover)
                    Spacer()
                    Button("Edit") {
                        notesOpen = false
                        if let file = review.files.first(where: { $0.path == note.anchor.path }) {
                            review.jump(file.id, note.anchor.lineId)
                        }
                        review.composer = note
                    }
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
                        Icon(review.viewed.contains(file.id) ? "checkmark.circle.fill" : "doc")
                        Text(file.path).lineLimit(1).truncationMode(.head).help(file.path)
                        Spacer()
                        Delta(added: file.added, removed: file.removed)
                    }.padding(5).contentShape(Rectangle())
                }.buttonStyle(.hover)
            }
        }
    }

    /// Where each file header on screen sits. Not observed: it changes on every scroll frame.
    private final class HeaderFrames { var frames: [String: CGRect] = [:] }
    /// How many file headers stay at the top before the oldest gives way.
    private static let stacked = 4

    /// Works out which file is being read: the last one whose header has reached the bottom of the
    /// stack of headers before it.
    private func dock() {
        let known = review.files.enumerated().compactMap { index, file in headers.frames[file.id].map { (index, $0) } }
        guard let first = known.first else { return }
        let reached = known.last { index, frame in frame.minY <= CGFloat(min(index, Self.stacked - 1)) * frame.height + 0.5 }
        // Headers far above are not laid out. When none on screen has reached the stack, the file before them is being read.
        let index = reached?.0 ?? max(0, first.0 - 1)
        // Guarded: observable writes invalidate even when the value is unchanged,
        // and a write inside layout can feed the next layout pass.
        if review.activeFile != review.files[index].id { review.activeFile = review.files[index].id }
    }

    private func header(_ file: Change, changed: @escaping () -> Void = {}) -> some View {
        FileHeader(file: file, folded: Binding(get: { review.folded.contains(file.id) }, set: {
            if $0 { review.folded.insert(file.id) } else { review.folded.remove(file.id) }
            changed()
        }), reviewed: Binding(get: { review.viewed.contains(file.id) }, set: { _ in
            review.mark(file)
            changed()
        }), code: review.testCases[file.id] == nil ? nil : Binding(get: { review.testCode.contains(file.id) }, set: {
            if $0 { review.testCode.insert(file.id) } else { review.testCode.remove(file.id) }
            review.folded.remove(file.id)
            changed()
        }), changed: review.changedSinceReview.contains(file.id))
    }

    private var diff: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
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
                                header(file)
                                    .id(file.id)
                                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .scrollView) } action: { frame in
                                        headers.frames[file.id] = frame
                                        dock()
                                    }
                                    .onDisappear { headers.frames[file.id] = nil }
                            }
                            if !review.folded.contains(file.id) {
                                Color.clear.frame(height: 6)
                            }
                        }
                    }
                }.coordinateSpace(name: "diffRows").frame(maxWidth: .infinity)
                    .background(VimScroll(enabled: review.reader.current == nil))
            }.overlay(alignment: .top) {
                // The headers of the file on screen and up to three before it stay stacked at the top,
                // so a file can be marked reviewed after scrolling past it.
                if !review.overview, let active = review.files.firstIndex(where: { $0.id == review.activeFile }) {
                    VStack(spacing: 0) {
                        ForEach(review.files[max(0, active - (Self.stacked - 1))...active]) { file in
                            header(file) {
                                // Folding a file above shortens what is above the window, which would move
                                // the place being read. This brings the current file back under the stack.
                                guard file.id != review.activeFile, let current = review.activeFile else { return }
                                Task {
                                    await Task.yield()
                                    proxy.scrollTo(current, anchor: UnitPoint(x: 0, y: 0.12))
                                }
                            }
                        }
                    }.shadow(color: .black.opacity(0.06), radius: 3, y: 2)
                }
            }.onReceive(NotificationCenter.default.publisher(for: NSTextView.didChangeSelectionNotification)) { notification in
                if let selection = delimiterSelection(notification) {
                    review.selectDelimiter(selection.row, column: selection.column)
                }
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

/// Scrolls the enclosing scroll view with j, k, gg and G, unless a text field has focus.
struct VimScroll: NSViewRepresentable {
    let enabled: Bool
    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) { view.enabled = enabled && context.environment.isEnabled }

    final class Probe: NSView {
        var enabled = true
        private var monitor: Any?
        private var lastG = Date.distantPast

        override func viewDidMoveToWindow() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = window == nil ? nil : NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                self?.handle(event) == true ? nil : event
            }
        }

        private func handle(_ event: NSEvent) -> Bool {
            guard enabled, let window, event.window === window, !(window.firstResponder is NSText),
                  event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
                  let scroll = enclosingScrollView, let document = scroll.documentView else { return false }
            let clip = scroll.contentView
            let top = -scroll.contentInsets.top
            let bottom = max(top, document.frame.height - clip.bounds.height + scroll.contentInsets.bottom)
            let key = event.charactersIgnoringModifiers
            let again = -lastG.timeIntervalSinceNow < 0.6
            lastG = .distantPast
            let y: CGFloat
            switch key {
            case "j": y = clip.bounds.minY + 54
            case "k": y = clip.bounds.minY - 54
            case "G": y = bottom
            case "g":
                guard again else { lastG = .now; return true }
                y = top
            default: return false
            }
            clip.scroll(to: NSPoint(x: clip.bounds.minX, y: min(max(y, top), bottom)))
            scroll.reflectScrolledClipView(clip)
            return true
        }
    }
}

/// Composes a comment inline at its anchor row, dressed as the card it will post as.
struct ComposerCard: View {
    let review: Review
    @State var note: Note
    @State private var failure: String?
    @State private var login: String?
    @State private var choosingSeverity = false
    @FocusState private var focused: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.interfaceSize) private var interfaceSize

    var body: some View {
        let blank = note.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let busy = review.posting
        let dark = scheme == .dark
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                Avatar(url: login.flatMap { URL(string: "https://github.com/\($0).png?size=48") },
                       initials: login.map { String($0.prefix(2).uppercased()) } ?? "··")
                Text(login ?? "You").fontWeight(.medium).lineLimit(1)
                // A system menu draws its label at the system size, whatever the text around it is.
                Button { choosingSeverity = true } label: {
                    HStack(spacing: 3) {
                        Text(note.severity.capitalized)
                        Icon("chevron.down")
                    }.foregroundStyle(.secondary).contentShape(Rectangle())
                }.buttonStyle(.hover).help("Severity, for local draft exports")
                    .popover(isPresented: $choosingSeverity, arrowEdge: .bottom) {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(["note","question","suggestion","issue","blocking"], id: \.self) { severity in
                                Button {
                                    note.severity = severity
                                    choosingSeverity = false
                                } label: {
                                    HStack(spacing: 6) {
                                        Icon("checkmark").opacity(note.severity == severity ? 1 : 0)
                                        Text(severity.capitalized)
                                        Spacer(minLength: 12)
                                    }.padding(.horizontal, 8).padding(.vertical, 5).contentShape(Rectangle())
                                }.buttonStyle(.hover(radius: 5))
                            }
                        }.uiFont(size: 11).environment(\.interfaceSize, interfaceSize).padding(6)
                    }
                Spacer(minLength: 0)
                if review.draft.comments.contains(where: { $0.id == note.id }) {
                    Button {
                        review.draft.comments.removeAll { $0.id == note.id }
                        review.save()
                        review.composer = nil
                    } label: { Icon("trash") }
                        .buttonStyle(.hover).foregroundStyle(.secondary).help("Delete draft")
                }
                Button { review.composer = nil } label: { Icon("xmark") }
                    .buttonStyle(.hover).foregroundStyle(.secondary).keyboardShortcut(.cancelAction).help("Cancel (Esc)")
            }.padding(.horizontal, 12).padding(.vertical, 10)
            TextField("Leave a comment…", text: $note.body, axis: .vertical).lineLimit(2...12)
                .textFieldStyle(.plain).focused($focused)
                .padding(.leading, Avatar.indent(text: interfaceSize)).padding(.horizontal, 12).padding(.bottom, 10)
            if let failure {
                Text(failure).foregroundStyle(.red).textSelection(.enabled)
                    .padding(.leading, Avatar.indent(text: interfaceSize)).padding(.horizontal, 12).padding(.bottom, 8).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack(spacing: 10) {
                if busy { ProgressView().controlSize(.small) }
                Spacer(minLength: 0)
                if review.source.pull != nil {
                    Button("Add to review") { review.add(note) }
                        .buttonStyle(.hover).disabled(blank)
                        .help("Keep as a draft and publish it with your review")
                    primary("Comment", disabled: blank || busy, dark: dark) {
                        Task { failure = await review.post(note) }
                    }.help("Post this comment on the pull request now (⌘↩)")
                } else {
                    primary("Save comment", disabled: blank, dark: dark) { review.add(note) }
                }
            }.padding(.horizontal, 12).padding(.vertical, 8)
        }.uiFont(size: 11)
            .frame(maxWidth: (interfaceSize ?? 11) * 45, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(scheme == .light ? Color.white : Color(white: 0.19))
                    .shadow(color: .black.opacity(0.07), radius: 5, y: 2)
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(.primary.opacity(0.12), lineWidth: 0.6)
            }
            .onAppear { focused = true }
            // Opened from the Comment or Add to Chat choice, the popover still holds the keyboard as it
            // closes, so the cursor is placed again once it has gone.
            .task(id: note.id) {
                for delay in [80, 250] {
                    try? await Task.sleep(for: .milliseconds(delay))
                    if Task.isCancelled || focused { break }
                    focused = true
                }
            }
            .task {
                if login == nil, let root = review.source.repoRoot {
                    login = try? await Task.detached {
                        try command("gh", ["config", "get", "user", "--host", "github.com"], root: root)
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                    }.value
                }
            }
    }

    private func primary(_ title: String, disabled: Bool, dark: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).uiFont(size: 11, weight: .medium)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .foregroundStyle(disabled ? Color.secondary : dark ? Color.black : Color.white)
                .background(disabled ? Color.primary.opacity(0.08) : dark ? Color.white : Color(white: 0.13),
                            in: RoundedRectangle(cornerRadius: 6))
        }.buttonStyle(.hover(radius: 6)).keyboardShortcut(.return, modifiers: .command).disabled(disabled)
    }
}
