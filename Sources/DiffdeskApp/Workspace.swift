import DiffdeskCore
import DiffdeskDesign
import SwiftUI

@MainActor @Observable
final class Workspace {
    static let defaultSize = 8.0
    var textSize = (UserDefaults.standard.object(forKey: "workspaceTextSize") as? Double ?? 10) * Workspace.defaultSize / 10 {
        didSet { UserDefaults.standard.set(textSize * 10 / Workspace.defaultSize, forKey: "workspaceTextSize") }
    }

    func scaled(_ points: Double) -> Double { points * textSize / 10 }

    func zoom(by delta: Double) {
        textSize = min(22, max(6, textSize + delta))
    }

    var tabs: [Review] { didSet { persist() } }
    var current: Review { didSet { updateStack(); persist(); watch(current) } }

    /// Open pull request tabs, remembered per repository so a launch restores them.
    private struct Memory: Codable {
        var tabs: [Item]
        struct Item: Codable { var number: Int, url: String }
    }
    /// Remembered tabs that are still loading. They stay in the saved list, so quitting early keeps them.
    private var restoring: [Memory.Item] = []
    private func persist() {
        if !tabs.isEmpty { UserDefaults.standard.set(current.session.sessionId, forKey: "lastSession") }
        guard let cache else { return }
        let pulls = tabs.compactMap { tab -> Memory.Item? in
            guard let pull = tab.session.source.pull else { return nil }
            return Memory.Item(number: pull.number, url: pull.url)
        }
        cache.save(Memory(tabs: pulls + restoring), as: "workspace")
    }
    /// Reopens remembered tabs behind the current one. Failures are skipped: the pull request
    /// may be merged or deleted, and a dropped tab is easier to reopen than a broken one.
    private func restore(_ items: [Memory.Item]) {
        let remote = remote, cache = cache
        restoring = items
        Task {
            for item in items {
                let session = try? await Task.detached(operation: { try remote.prepare(item.number, cache: cache).session() }).value
                // A tab closed while it was still loading stays closed.
                let wanted = restoring.contains { $0.url == item.url }
                restoring.removeAll { $0.url == item.url }
                if let session, wanted, !tabs.contains(where: { $0.session.source.pull?.url == item.url }),
                   let tab = try? Review(session, cache: cache) {
                    tabs.append(tab)
                } else {
                    persist()
                }
            }
        }
    }
    var sidebar = false
    var back: [Review] = []
    var forward: [Review] = []
    var inspector = false
    var palette: PaletteMode?
    var filter = "To review"
    var reviewFilter = ReviewFilter()
    func filtered(_ pulls: [Pull]) -> [Pull] {
        reviewFilter.apply(pulls, statuses: statuses)
    }
    var inbox: [Pull] = []
    var requests = ReviewQueue(direct: [], combined: []) {
        didSet {
            loadStatuses(requests.direct + requests.teams + requests.reviewed)
            prefetch()
        }
    }
    /// Moves a waiting pull request to Reviewed as soon as you review it here.
    private func watch(_ tab: Review) {
        tab.reviewed = { [weak self] url in
            guard let self else { return }
            requests = requests.reviewing(url)
            cache?.save(requests, as: "To review")
        }
        tab.acted = { [weak self, weak tab] in
            guard let self else { return }
            // The whole repository's list takes a while, so the pull request just acted on shows its
            // new state at once from its own refreshed details.
            if let fresh = tab?.source.pull, let index = candidates.firstIndex(where: { $0.url == fresh.url }) {
                candidates[index] = fresh
            }
            Task { await self.loadStack(force: true) }
        }
    }
    /// Open pull requests you created, once that list has loaded.
    var createdCount: Int?
    var statuses: [String: PullStatus] = [:]

    /// GitHub reports "review required" for every unreviewed PR, so that alone is not "in review".
    func group(_ pull: Pull) -> String {
        let base = pull.group
        guard base == "In review" || base == "Open" else { return base }
        let decided = pull.reviewDecision == "APPROVED" || pull.reviewDecision == "CHANGES_REQUESTED"
        return decided || statuses[pull.url]?.reviewed == true ? "In review" : "Open"
    }
    /// Cached lists reuse cached statuses, unless a pull request has none yet.
    private func show(_ list: [Pull], mode: String, cached: Bool) {
        inbox = list
        if mode == "Created" { createdCount = list.filter { $0.state == "OPEN" }.count }
        if !cached || list.contains(where: { $0.state == "OPEN" && statuses[$0.url] == nil }) { loadStatuses(list) }
        prefetch()
    }
    private func loadStatuses(_ pulls: [Pull]) {
        let remote = remote
        Task {
            guard let found = try? await Task.detached(operation: { try remote.statuses(pulls) }).value,
                  !found.isEmpty else { return }
            let changed = found.contains { statuses[$0.key] != $0.value }
            if changed {
                statuses.merge(found) { $1 }
                cache?.save(statuses, as: "statuses")
            }
        }
    }
    private var candidates: [Pull] = [] { didSet { updateStack() } }
    private var stackDate: Date?
    var stackError: String?
    var loadingStack = false
    private(set) var stack: [Pull] = []
    private func updateStack() {
        stack = current.session.source.pull.map { Remote.stack($0, among: candidates) } ?? []
        prefetch()
    }

    /// Pull requests prepared in the background, by URL, so opening one skips GitHub and Git.
    private(set) var prepared: [String: Remote.Prepared] = [:]
    private var prefetching: Task<Void, Never>?
    private var preparing: Set<String> = []

    /// Prepares the pull requests you are most likely to open next: the current stack, reviews
    /// requested from you, the loaded list, then team requests.
    func prefetch() {
        prefetching?.cancel()
        var seen = Set(tabs.compactMap { $0.session.source.pull?.url })
        let queue = (stack + requests.direct + inbox.filter { !$0.isDraft } + requests.teams).filter {
            $0.state == "OPEN" && seen.insert($0.url).inserted && !preparing.contains($0.url)
                && prepared[$0.url]?.source.pull?.updatedAt != $0.updatedAt
        }.prefix(30)
        guard !queue.isEmpty else { return }
        let remote = remote, cache = cache
        prefetching = Task {
            for pull in queue {
                guard !Task.isCancelled else { return }
                // A restart must not prepare the same pull request twice.
                guard preparing.insert(pull.url).inserted else { continue }
                defer { preparing.remove(pull.url) }
                let ready = await Task.detached(priority: .utility) { () -> Remote.Prepared? in
                    guard let ready = try? remote.prepare(pull.number, listing: pull, cache: cache) else { return nil }
                    // Warm the thread cache too, so comments are there when the review opens.
                    if let cache, let fresh = ready.source.pull, let head = fresh.headRefOid, let threads = try? remote.threads(fresh) {
                        cache.save(threads, as: "threads-\(fresh.number)-\(head)")
                    }
                    return ready
                }.value
                if let ready { prepared[pull.url] = ready }
            }
        }
    }
    /// Rereads the pull requests in the current stack, so approvals and merges show within half a minute.
    /// Listing the whole repository, which finds the stack in the first place, takes far longer.
    func refreshStackStatus() async {
        let members = stack.prefix(12).map(\.number)
        guard stack.count > 1 else { return }
        let remote = remote
        let fresh = await withTaskGroup(of: Pull?.self) { group in
            for number in members { group.addTask { try? remote.stackEntry(number) } }
            var found: [Pull] = []
            for await pull in group { if let pull { found.append(pull) } }
            return found
        }
        var updated = candidates
        for pull in fresh {
            if let index = updated.firstIndex(where: { $0.url == pull.url }) { updated[index] = pull }
        }
        if updated != candidates { candidates = updated }
    }
    /// A forced reload that arrived while one was running. It runs afterwards, since the one in flight may predate the action.
    private var stackReloadQueued = false
    func loadStack(force: Bool = false) async {
        if loadingStack, force { stackReloadQueued = true }
        guard let pull = current.session.source.pull, !loadingStack else { return }
        let key = "stack-candidates-v2"
        if stackDate == nil, let saved: [Pull] = cache?.read(key) {
            candidates = saved
            stackDate = cache?.timestamp(key)
        }
        if !force, let stackDate, -stackDate.timeIntervalSinceNow < 120 { return }
        loadingStack = true
        stackError = nil
        defer { loadingStack = false }
        let remote = remote
        do {
            var list = try await Task.detached { try remote.stackCandidates(pull.repo) }.value
            // The listing has no reviews. Keeping the ones already read stops approved steps going gray until the next status refresh.
            let known = Dictionary(candidates.compactMap { pull in pull.reviews.map { (pull.url, $0) } }, uniquingKeysWith: { $1 })
            for index in list.indices where list[index].reviews == nil { list[index].reviews = known[list[index].url] }
            candidates = list
            stackDate = Date()
            cache?.save(list, as: key)
        } catch {
            stackError = error.localizedDescription
        }
        if stackReloadQueued {
            stackReloadQueued = false
            loadingStack = false
            await loadStack(force: true)
        } else {
            await refreshStackStatus()
        }
    }
    var branches: [String] = []
    var loading = false
    private var opening = false
    var showOpening = false
    private var cache: ReviewCache?
    private var queueDate: Date?
    var failure: String?
    let remote: Remote

    /// One loop keeps everything live. Add an entry to `refreshItems` to refresh something new.
    private var lastRefresh: [String: Date] = [:]
    private func refreshItems() -> [(String, TimeInterval, () async -> Void)] {
        [
            ("threads", 30, {
                if !self.tabs.isEmpty { await self.current.reloadThreads(force: false, quiet: true) }
            }),
            ("pull", 30, {
                if !self.tabs.isEmpty { await self.current.refreshPull() }
            }),
            ("reviewers", 30, {
                if !self.tabs.isEmpty { await self.current.reloadReviewers() }
            }),
            ("stack", 60, {
                if !self.tabs.isEmpty { await self.loadStack() }
            }),
            ("stack status", 30, {
                if !self.tabs.isEmpty { await self.refreshStackStatus() }
            }),
            ("queue", 60, { await self.refresh(quiet: true) }),
        ]
    }
    private func startRefreshLoop() {
        Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                guard let self, !Task.isCancelled else { return }
                for (name, interval, run) in refreshItems()
                where -lastRefresh[name, default: .distantPast].timeIntervalSinceNow >= interval {
                    lastRefresh[name] = Date()
                    await run()
                }
            }
        }
    }

    init(_ review: Review) {
        tabs = [review]
        current = review
        inspector = review.session.source.pull != nil
        remote = Remote(review.source.repoRoot ?? FileManager.default.currentDirectoryPath)
        updateStack()
        watch(review)
        cache = review.cache
        statuses = cache?.read("statuses") ?? [:]
        if let saved: [Pull] = cache?.read("Created") { createdCount = saved.filter { $0.state == "OPEN" }.count }
        if let saved: ReviewQueue = cache?.read(filter) {
            requests = saved
            queueDate = cache?.timestamp(filter)
        }
        startRefreshLoop()
        if cache != nil {
            restoreMemory(launch: review)
        } else {
            let root = remote.root
            Task {
                if cache == nil { cache = await Task.detached { ReviewCache(root: root) }.value }
                restoreMemory(launch: review)
            }
        }
        prefetch()
    }
    private func restoreMemory(launch: Review) {
        guard let memory: Memory = cache?.read("workspace", maxAge: 30 * 86400) else { return persist() }
        let missing = memory.tabs.filter { item in
            item.url != launch.session.source.pull?.url && !item.url.isEmpty
        }
        if !missing.isEmpty { restore(missing) }
        persist()
    }
    func visit(_ tab: Review) {
        guard tab !== current else { return }
        back.append(current)
        forward.removeAll()
        current = tab
        Task {
            await tab.reloadThreads(force: false, quiet: true)
            await tab.refreshPull()
        }
    }
    func navigate(backwards: Bool) {
        if backwards, let tab = back.popLast() {
            forward.append(current)
            current = tab
        } else if !backwards, let tab = forward.popLast() {
            back.append(current)
            current = tab
        }
    }
    /// `quiet` reloads like `force`, but without the progress indicator. The timer uses it.
    func refresh(force: Bool = false, quiet: Bool = false) async {
        let mode = filter, remote = remote
        failure = nil
        loading = false
        if cache == nil {
            cache = await Task.detached { ReviewCache(root: remote.root) }.value
            guard !Task.isCancelled, filter == mode else { return }
            if statuses.isEmpty { statuses = cache?.read("statuses") ?? [:] }
        }
        if mode == "To review" {
            if queueDate == nil, let saved: ReviewQueue = cache?.read(mode) {
                requests = saved
                queueDate = cache?.timestamp(mode)
            }
            if !force, !quiet, let date = queueDate, -date.timeIntervalSinceNow < 120 { return }
            loading = force || queueDate == nil
        } else if ["Created", "All"].contains(mode) {
            let saved: [Pull]? = cache?.read(mode)
            if !force, !quiet, let saved, let date = cache?.timestamp(mode), -date.timeIntervalSinceNow < 120 {
                show(saved, mode: mode, cached: true)
                return
            }
            show(saved ?? [], mode: mode, cached: true)
            loading = force || saved == nil
        } else { loading = !quiet }
        defer { if filter == mode { loading = false } }
        do {
            if mode == "To review" {
                let queue = try await remote.reviewQueue()
                guard !Task.isCancelled, filter == mode else { return }
                requests = queue
                queueDate = Date()
                cache?.save(queue, as: mode)
            } else if mode == "Graphite" {
                let list = try await Task.detached { try remote.graphite() }.value
                if !Task.isCancelled && filter == mode { branches = list }
            } else if mode == "Stack" {
                await loadStack(force: force || quiet)
            } else {
                let list = try await Task.detached { try remote.inbox(mode) }.value
                if !Task.isCancelled && filter == mode {
                    show(list, mode: mode, cached: false)
                    cache?.save(list, as: mode)
                }
            }
        } catch { if !Task.isCancelled && filter == mode { failure = error.localizedDescription } }
    }
    func open(_ pull: Pull) {
        if let existing = tabs.first(where: { $0.session.source.pull?.url == pull.url }) {
            visit(existing)
        } else {
            let remote = remote, cache = cache
            if let ready = prepared[pull.url], ready.source.pull?.updatedAt == pull.updatedAt {
                load { try ready.session() }
            } else {
                load { try remote.prepare(pull.number, listing: pull, cache: cache).session() }
            }
        }
    }
    /// Opens a pull request by number. Failures show as an alert, since the sidebar may be hidden.
    func open(number: Int) {
        if let existing = tabs.first(where: { $0.session.source.pull?.number == number }) { return visit(existing) }
        let remote = remote, cache = cache
        load(alert: true) { try remote.prepare(number, cache: cache).session() }
    }
    func load(alert: Bool = false, _ session: @escaping @Sendable () throws -> Session) {
        guard !opening else { return }
        opening = true
        failure = nil
        Task {
            let indicator = Task {
                try await Task.sleep(for: .milliseconds(350))
                showOpening = true
            }
            defer {
                indicator.cancel()
                opening = false
                showOpening = false
            }
            do {
                let tab = try Review(try await Task.detached(operation: session).value, cache: cache)
                let first = tabs.isEmpty
                tabs.append(tab)
                if first { current = tab } else { visit(tab) }
            } catch {
                if alert { current.error = error.localizedDescription } else { failure = error.localizedDescription }
            }
        }
    }
    /// Replaces a pull request's tab with the same pull request at its newest commit, keeping drafts.
    func reload(_ old: Review) {
        guard let pull = old.source.pull, !old.reloading else { return }
        old.reloading = true
        let remote = remote, cache = cache
        Task {
            defer { old.reloading = false }
            do {
                let session = try await Task.detached { try remote.prepare(pull.number, cache: cache, latest: true).session() }.value
                let fresh = try Review(session, cache: cache)
                fresh.adopt(old)
                guard let index = tabs.firstIndex(where: { $0 === old }) else { return }
                tabs[index] = fresh
                back = back.map { $0 === old ? fresh : $0 }
                forward = forward.map { $0 === old ? fresh : $0 }
                if current === old { current = fresh } else { watch(fresh) }
            } catch {
                old.error = error.localizedDescription
            }
        }
    }
    func close(_ review: Review) {
        if let url = review.session.source.pull?.url { restoring.removeAll { $0.url == url } }
        tabs.removeAll { $0 === review }
        back.removeAll { $0 === review }
        forward.removeAll { $0 === review }
        if tabs.isEmpty { back.removeAll(); forward.removeAll() }
        if current === review, let previous = back.popLast() ?? tabs.last { current = previous }
        if current.source.pull == nil && filter == "Stack" { filter = "To review" }
    }
}

struct WorkspaceView: View {
    @Bindable var space: Workspace
    @AppStorage("night") private var night = false
    @AppStorage("syntaxTheme") private var theme = SyntaxTheme.paper
    @State private var compactSidebar = false
    @State private var showingLinear = false
    @State private var linear = LinearInbox()
    @State private var collapsedGroups: Set<String> = ["Merged", "Closed"]
    private var review: Review { space.current }

    var body: some View {
        GeometryReader { geometry in
            let compact = geometry.size.width < (space.inspector || review.trail.open ? 1110 : 970)
            let visible = compact ? $compactSidebar : $space.sidebar
            VStack(spacing: 0) {
                windowBar(visible)
                HStack(spacing: 0) {
                    rail(visible)
                    HStack(spacing: 6) {
                        if space.sidebar && !compact {
                            sidebar.frame(width: min(370, max(254, geometry.size.width * 0.245)))
                                .frame(maxHeight: .infinity, alignment: .top)
                                .workspacePanel(dark: night)
                        }
                        if space.tabs.isEmpty {
                            reviews.frame(maxWidth: 560, maxHeight: .infinity)
                                .workspacePanel(dark: night)
                                .frame(maxWidth: .infinity).padding(.trailing, 6)
                        } else {
                        ReviewView(review: review, inspector: $space.inspector, showActions: { space.palette = .actions }) { identifier in
                            linear.selected = identifier
                        }
                            .id(review.session.sessionId)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .disabled(linear.selected != nil)
                            .accessibilityHidden(linear.selected != nil)
                            .overlay {
                                if !showingLinear, let identifier = linear.selected {
                                    LinearTicketView(identifier: identifier, inbox: linear)
                                        .id(identifier)
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                    }
                    // The review stays underneath, so its scroll position and drafts survive a visit to Linear.
                    .disabled(showingLinear).accessibilityHidden(showingLinear)
                    .overlay {
                        if showingLinear {
                            LinearPage(inbox: linear) { showingLinear = false }.workspacePanel(dark: night)
                        }
                    }
                }.padding(.bottom, 5).padding(.trailing, 5)
            }
            .onChange(of: compact) { compactSidebar = false }
        }
        .background(night ? Color(white: 0.08) : Color(white: 0.935))
        .overlay {
            if let mode = space.palette {
                QuickActions(space: space, mode: mode).id(mode)
            }
        }
        .onChange(of: linear.selected) { compactSidebar = false }
        .onChange(of: showingLinear) { if !showingLinear { linear.selected = nil } }
        .onChange(of: space.palette) {
            if space.palette != nil { compactSidebar = false; showingLinear = false; linear.selected = nil }
        }
        .uiFont(size: 11)
        .environment(space)
        .task(id: review.session.source.pull?.url) { await space.loadStack() }
        .onChange(of: review.source.pull?.state) { old, new in
            // A merge or close in this window moves the PR to another group.
            if old != nil, new != nil { Task { await space.refresh(force: true) } }
        }
        .ignoresSafeArea(.container, edges: .top)
        .preferredColorScheme(night ? .dark : .light)
        .environment(\.codePalette, theme.palette(dark: night))
        .environment(\.interfaceSize, space.textSize)
        .onChange(of: night, initial: true) { _, dark in
            NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        }
        .onChange(of: review.session.sessionId) {
            showingLinear = false
            linear.selected = nil
            space.palette = nil
            compactSidebar = false
            if review.session.source.pull == nil && space.filter == "Stack" { space.filter = "To review" }
            NSApp.mainWindow?.title = "Diffdesk — \(review.session.source.title)"
        }
    }

    private func windowBar(_ visible: Binding<Bool>) -> some View {
        HStack(spacing: 10) {
            Button { visible.wrappedValue.toggle() } label: { Icon("sidebar.left") }
                .keyboardShortcut("\\").help("Toggle sidebar")
            Button {
                if linear.selected != nil { linear.selected = nil }
                else { space.navigate(backwards: true) }
            } label: { Icon("arrow.left") }
                .disabled(space.back.isEmpty && linear.selected == nil).help(linear.selected == nil ? "Previous review" : "Back to review")
            Button { space.navigate(backwards: false) } label: { Icon("arrow.right") }
                .disabled(space.forward.isEmpty).help("Next review")
            Divider().frame(height: 13)
            tabStrip
            Button { showingLinear = false; space.filter = "All"; visible.wrappedValue = true } label: {
                Icon("plus").frame(width: 22, height: 22)
            }.help("Browse pull requests")
        }.buttonStyle(.hover).uiFont(size: 10.5)
            .padding(.leading, 82).padding(.trailing, 9).frame(height: 40)
    }

    private func rail(_ visible: Binding<Bool>) -> some View {
        let stack = ["Stack", "Graphite"].contains(space.filter)
        return VStack(spacing: 4) {
            ForEach([false, true], id: \.self) { tickets in
                let selected = tickets ? showingLinear : visible.wrappedValue && !showingLinear
                let label = tickets ? "Linear · Assigned to me" : "Home"
                Button {
                    if tickets {
                        showingLinear.toggle()
                    } else if selected && !stack {
                        visible.wrappedValue = false
                    } else {
                        if !tickets && stack { space.filter = "To review" }
                        showingLinear = tickets
                        visible.wrappedValue = true
                    }
                } label: {
                    Group {
                        if tickets {
                            LinearGlyph()
                        } else {
                            Icon("house.fill")
                        }
                    }
                        .iconSized()
                        .foregroundStyle(Color.primary.opacity(selected ? 0.92 : 0.58))
                        .frame(width: 28, height: 27)
                        .background(.primary.opacity(selected ? 0.085 : 0), in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                }.buttonStyle(.hover(radius: 6)).help(label).accessibilityLabel(label)
            }
            Spacer()
        }.padding(.vertical, 4).frame(width: 39)
            .popover(isPresented: $compactSidebar, arrowEdge: .trailing) {
                sidebar.frame(width: 300, height: 440)
            }
    }

    private var tabStrip: some View {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 2) {
                        ForEach(space.tabs, id: \.session.sessionId) { tab in
                            TabCell(tab: tab, current: space.current === tab,
                                    visit: { showingLinear = false; linear.selected = nil; space.visit(tab) },
                                    close: { space.close(tab) })
                        }
                    }
                }.onChange(of: review.session.sessionId) { proxy.scrollTo(review.session.sessionId) }
            }
    }
    private var sidebar: some View { reviews }

    private func tab(_ title: String, count: Int?, filter: String) -> some View {
        let selected = space.filter == filter
        return Button { space.filter = filter } label: {
            HStack(spacing: 5) {
                Text(title).fontWeight(.medium)
                if let count { Text(count > 99 ? "99+" : String(count)).foregroundStyle(.secondary) }
            }.padding(.horizontal, 10).frame(height: 24)
                .background(.primary.opacity(selected ? 0.075 : 0), in: Capsule())
                .overlay(Capsule().strokeBorder(.primary.opacity(selected ? 0 : 0.12)))
                .contentShape(Capsule())
        }.buttonStyle(.hover(radius: 12)).accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var reviews: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                let waiting = space.requests.direct.count + space.requests.teams.count
                tab("To review", count: waiting == 0 && space.loading ? nil : waiting, filter: "To review")
                tab("Created", count: space.createdCount, filter: "Created")
                if !["To review", "Created"].contains(space.filter) {
                    tab(space.filter == "Stack" ? "PR stack" : space.filter, count: nil, filter: space.filter)
                }
                Spacer(minLength: 0)
                if space.loading || space.showOpening { ProgressView().controlSize(.small) }
                Button { Task { await space.refresh(force: true) } } label: { Icon("arrow.clockwise") }
                    .buttonStyle(.hover).foregroundStyle(.secondary).disabled(space.loading).help("Refresh reviews")
                Menu {
                    Button("All pull requests") { space.filter = "All" }
                    Button("Graphite") { space.filter = "Graphite" }
                    if review.session.source.pull != nil { Button("PR stack") { space.filter = "Stack" } }
                } label: { Icon("line.3.horizontal.decrease") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().hoverHighlight().help("More lists")
            }.padding(.horizontal, 2).frame(height: 32)
            if space.filter == "To review" { filterControls }
            if let failure = space.failure { Text(failure).foregroundStyle(.red).textSelection(.enabled) }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    if let pull = review.source.pull, ["Created", "All"].contains(space.filter),
                       !space.inbox.contains(where: { $0.url == pull.url }) {
                        entry(pull)
                        Color.clear.frame(height: 6)
                    }
                    if space.filter == "To review" {
                        authorGroup("Requested from you", space.filtered(space.requests.direct))
                        authorGroup("Your teams", space.filtered(space.requests.teams))
                        if !space.requests.reviewed.isEmpty { authorGroup("Reviewed by you", space.filtered(space.requests.reviewed)) }
                    } else if space.filter == "Graphite" {
                        ForEach(space.branches, id: \.self) { name in
                            Button {
                                let remote = space.remote
                                space.load { try remote.branch(name) }
                            } label: { IconLabel(name, icon: "arrow.triangle.branch").lineLimit(2) }
                        }
                    } else if space.filter == "Stack" {
                        if let error = space.stackError { Text(error).foregroundStyle(.secondary) }
                        if space.loadingStack { ProgressView().controlSize(.small) }
                        StackMap(space: space)
                    } else {
                        if space.inbox.isEmpty && !space.loading { Text("No reviews").foregroundStyle(.secondary).padding(8) }
                        ForEach(["Ready to merge","In review","Open","Draft","Merged","Closed"], id: \.self) { group in
                            let pulls = space.inbox.filter { space.group($0) == group }
                            if !pulls.isEmpty {
                                requestGroup(group, pulls)
                            }
                        }
                    }
                }.buttonStyle(.hover)
            }
        }.padding(6).uiFont(size: 12)
            .task(id: space.filter + (space.filter == "Stack" ? space.current.session.sessionId : "")) { await space.refresh() }
    }
    private func visible(_ member: String, keyPath: WritableKeyPath<ReviewFilter, Set<String>>) -> Binding<Bool> {
        Binding(get: { !space.reviewFilter[keyPath: keyPath].contains(member) }, set: { shown in
            if shown { space.reviewFilter[keyPath: keyPath].remove(member) }
            else { space.reviewFilter[keyPath: keyPath].insert(member) }
        })
    }
    private var filterControls: some View {
        let authors = Set((space.requests.direct + space.requests.teams + space.requests.reviewed).map { $0.author?.login ?? "Unknown author" }).sorted()
        return HStack(spacing: 6) {
            TextField("Filter reviews", text: $space.reviewFilter.search)
                .textFieldStyle(.roundedBorder).controlSize(.small)
            if space.reviewFilter.active {
                Button { space.reviewFilter = ReviewFilter() } label: { Icon("xmark.circle.fill") }
                    .buttonStyle(.hover).foregroundStyle(.secondary).help("Clear filters")
            }
            Menu {
                Toggle("Hide drafts", isOn: $space.reviewFilter.hideDrafts)
                Section("Checks") {
                    Toggle("Passing", isOn: visible("passing", keyPath: \.hiddenChecks))
                    Toggle("Failing", isOn: visible("failing", keyPath: \.hiddenChecks))
                    Toggle("Pending", isOn: visible("pending", keyPath: \.hiddenChecks))
                    Toggle("No checks", isOn: visible("none", keyPath: \.hiddenChecks))
                }
                if !authors.isEmpty {
                    Section("Authors") {
                        ForEach(authors, id: \.self) { author in
                            Toggle(author, isOn: visible(author, keyPath: \.hiddenAuthors))
                        }
                    }
                }
            } label: { Icon("slider.horizontal.3") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().hoverHighlight()
                .foregroundStyle(space.reviewFilter.active ? Color.accentColor : .secondary)
                .help("Filter by checks and authors")
        }.padding(.horizontal, 2)
    }
    @ViewBuilder private func groupHeader(_ title: String, count: Int) -> some View {
        let collapsed = collapsedGroups.contains(title)
        SidebarSection(title, count: count, collapsed: Binding(get: { collapsed }, set: {
            if $0 { collapsedGroups.insert(title) } else { collapsedGroups.remove(title) }
        }))
    }
    @ViewBuilder private func authorGroup(_ title: String, _ pulls: [Pull]) -> some View {
        groupHeader(title, count: pulls.count)
        if !collapsedGroups.contains(title) {
            if pulls.isEmpty && !space.loading && space.failure == nil {
                Text("No pending requests").foregroundStyle(.secondary).padding(8)
            }
            ForEach(Remote.authorGroups(pulls), id: \.author) { group in
                AuthorSubtitle(group.author, count: group.pulls.count)
                ForEach(group.pulls) { pull in entry(pull) }
            }
            Color.clear.frame(height: 6)
        }
    }
    @ViewBuilder private func requestGroup(_ title: String, _ pulls: [Pull]) -> some View {
        groupHeader(title, count: pulls.count)
        if !collapsedGroups.contains(title) {
            if pulls.isEmpty && !space.loading && space.failure == nil {
                Text("No pending requests").foregroundStyle(.secondary).padding(8)
            }
            ForEach(Remote.recentFirst(pulls)) { pull in entry(pull) }
            Color.clear.frame(height: 6)
        }
    }
    private func entry(_ pull: Pull) -> some View {
        PullRow(pull: pull, checks: space.statuses[pull.url]?.checks,
                selected: space.current.session.source.pull?.url == pull.url) { space.open(pull) }
            .contextMenu {
                Button("Copy as link") { CopyLinks.copy([pull]) }
                Button("Copy Graphite URL") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(pull.graphiteURL, forType: .string)
                }
            }
    }
}

extension View {
    func workspacePanel(dark: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return background(Color(white: dark ? 0.13 : 1))
            .clipShape(shape)
            .overlay(shape.strokeBorder(.primary.opacity(0.06)))
            .shadow(color: .black.opacity(0.045), radius: 2, y: 1)
    }
}

/// One tab in the strip. The whole tab tints on hover rather than the label alone,
/// and the close button stays hit-able inside the same region.
private struct TabCell: View {
    let tab: Review
    let current: Bool
    let visit: () -> Void
    let close: () -> Void
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 5) {
            Button(action: visit) {
                let pull = tab.session.source.pull
                IconLabel(pull.map { "\($0.repo.split(separator: "/").last ?? "")#\($0.number)" } ?? tab.session.source.title,
                          icon: "arrow.triangle.branch")
                    .lineLimit(1).frame(maxWidth: 150, alignment: .leading).help(tab.session.source.title)
            }.buttonStyle(.plain)
            Button(action: close) { Icon("xmark") }.buttonStyle(.plain)
        }.padding(.horizontal, 7).frame(minHeight: 22)
            .foregroundStyle(Color.primary.opacity(current || hovered ? 0.92 : 0.63))
            .background(Color.primary.opacity(current ? 0.075 : hovered ? 0.05 : 0), in: RoundedRectangle(cornerRadius: 6))
            .contentShape(RoundedRectangle(cornerRadius: 6))
            .onHover { hovered = $0 }
    }
}
