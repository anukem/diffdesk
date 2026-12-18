import DiffdeskCore
import DiffdeskDesign
import Security
import SwiftUI

private enum LinearKey {
    static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "dev.atelier.diffdesk.native.linear",
        kSecAttrAccount as String: "personal-api-key"
    ]

    static func read() throws -> String? {
        var request = query
        request[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw Failure("Can’t read the Linear key from Keychain.") }
        return String(data: data, encoding: .utf8)
    }

    static func save(_ key: String) throws {
        let value = [kSecValueData as String: Data(key.utf8)]
        var status = SecItemUpdate(query as CFDictionary, value as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query.merging(value) { _, new in new } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Failure("Can’t save the Linear key in Keychain.") }
    }
}

@MainActor @Observable
final class LinearInbox {
    var selected: String?
    var tickets: [LinearTicket] = []
    var loading = false
    var connecting = false
    var error: String?
    var search = ""
    /// Finished groups that show their tickets.
    var expanded: Set<String> = []
    /// Ticket identifier to the `updatedAt` it had when last opened here.
    private var seen = UserDefaults.standard.dictionary(forKey: "linearSeen") as? [String: String] ?? [:]
    /// Tickets never opened here count as unread only if updated after Diffdesk first listed tickets.
    @ObservationIgnored private let baseline: String = {
        if let saved = UserDefaults.standard.string(forKey: "linearBaseline") { return saved }
        let now = Date.now.ISO8601Format()
        UserDefaults.standard.set(now, forKey: "linearBaseline")
        return now
    }()
    private var refreshed: Date?
    @ObservationIgnored private var cachedKey: String?

    func credential() throws -> String? {
        if let cachedKey { return cachedKey }
        cachedKey = try LinearKey.read()
        return cachedKey
    }

    var unread: Set<String> {
        Set(tickets.filter { ($0.updatedAt ?? "") > (seen[$0.identifier] ?? baseline) }.map(\.identifier))
    }

    func open(_ ticket: LinearTicket) {
        seen[ticket.identifier] = ticket.updatedAt ?? Date.now.ISO8601Format()
        UserDefaults.standard.set(seen, forKey: "linearSeen")
        selected = ticket.identifier
    }

    func load(key: String? = nil, force: Bool = false) async {
        guard !loading else { return }
        if !force, key == nil, let refreshed, -refreshed.timeIntervalSinceNow < 120 { return }
        loading = true
        error = nil
        defer { loading = false }
        do {
            guard let token = try key ?? credential() else { connecting = true; return }
            let results = try await Linear.assigned(key: token)
            if let key {
                try LinearKey.save(key)
                cachedKey = key
                selected = nil
            }
            tickets = results
            refreshed = Date()
            connecting = false
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }
}

/// The Linear mark: a striped circle.
struct LinearGlyph: View {
    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let spacing = side * 0.047
            let first = side * 0.28
            let rest = (side - first - spacing * 3) / 3
            VStack(spacing: spacing) {
                Rectangle().frame(height: first)
                Rectangle().frame(height: rest)
                Rectangle().frame(height: rest)
                Rectangle().frame(height: rest)
            }
                .frame(width: side, height: side)
                .clipShape(Circle())
                .rotationEffect(.degrees(45))
                .frame(width: geo.size.width, height: geo.size.height)
        }
    }
}

/// Assigned tickets as a full-width page. A ticket opens in place.
struct LinearPage: View {
    @Bindable var inbox: LinearInbox
    let home: () -> Void
    @Environment(Workspace.self) private var space
    @State private var key = ""
    @State private var searching = false
    @FocusState private var searchFocus: Bool

    var body: some View {
        let unit = space.textSize / Workspace.defaultSize
        VStack(spacing: 0) {
            if let identifier = inbox.selected {
                LinearTicketView(identifier: identifier, inbox: inbox, back: "Tickets").id(identifier)
            } else {
                bar
                if searching {
                    HStack(spacing: 8) {
                        Icon("magnifyingglass").foregroundStyle(.secondary)
                        TextField("Search by ID, title or status", text: $inbox.search).textFieldStyle(.plain)
                            .focused($searchFocus).onExitCommand(perform: closeSearch)
                        Button("esc", action: closeSearch).buttonStyle(.hover).foregroundStyle(.secondary)
                    }.padding(.horizontal, 12).frame(width: 420 * unit, height: 30 * unit)
                        .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8))
                        .padding(.top, 6).uiFont(size: 12).environment(\.interfaceSize, space.scaled(15))
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if let error = inbox.error {
                            Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                                .padding(.leading, 110 * unit).uiFont(size: 12).environment(\.interfaceSize, space.scaled(15))
                        }
                        if inbox.connecting {
                            connect.frame(maxWidth: 380 * unit, alignment: .leading).padding(.leading, 110 * unit)
                                .uiFont(size: 12).environment(\.interfaceSize, space.scaled(15))
                        } else {
                            LinearList(tickets: inbox.tickets, search: inbox.search, unread: inbox.unread, expanded: $inbox.expanded,
                                       showEmpty: !inbox.loading && inbox.error == nil) { inbox.open($0) }
                        }
                    }.frame(maxWidth: 760 * unit, alignment: .leading).padding(.top, 42 * unit).padding(.bottom, 40)
                        .padding(.horizontal, 16).frame(maxWidth: .infinity)
                        .background(VimScroll(enabled: true))
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
            .task { await inbox.load() }
    }

    private var bar: some View {
        ZStack {
            HStack(spacing: 6) {
                tab("Home", selected: false, action: home) { Icon("house") }
                tab("Linear · Assigned to me", selected: !searching, action: closeSearch) { LinearGlyph().iconSized() }
                tab("Search tickets", selected: searching) {
                    searching = true
                    searchFocus = true
                } icon: { Icon("magnifyingglass") }
                    .keyboardShortcut("f")
            }
            HStack(spacing: 8) {
                Spacer()
                if !inbox.connecting {
                    Text("Assigned to me · \(inbox.tickets.count)").foregroundStyle(.secondary)
                }
                if inbox.loading { ProgressView().controlSize(.small) }
                Button { Task { await inbox.load(force: true) } } label: { Icon("arrow.clockwise") }
                    .buttonStyle(.hover).foregroundStyle(.secondary).help("Refresh Linear tickets").disabled(inbox.loading)
                Menu {
                    Button("Change Linear key…") { inbox.connecting = true; inbox.error = nil }
                } label: { Icon("ellipsis") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().hoverHighlight().disabled(inbox.loading)
            }.uiFont(size: 10.5).environment(\.interfaceSize, space.scaled(13)).padding(.trailing, 14)
        }.frame(height: 44)
    }

    private func tab(_ label: String, selected: Bool, action: @escaping () -> Void, @ViewBuilder icon: () -> some View) -> some View {
        Button(action: action) {
            icon().environment(\.interfaceSize, space.scaled(13)).foregroundStyle(Color.primary.opacity(selected ? 0.9 : 0.6))
                .frame(width: 38, height: 26)
                .background(.primary.opacity(selected ? 0.07 : 0), in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
        }.buttonStyle(.hover(radius: 7)).help(label).accessibilityLabel(label)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var connect: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Connect Linear").fontWeight(.semibold)
            Text("Use a read-only personal API key from Linear. Diffdesk saves it in macOS Keychain.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Link("Open Linear API settings ↗", destination: URL(string: "https://linear.app/settings/account/security")!)
            SecureField("Linear API key", text: $key).onSubmit(submit)
            Button("Connect Linear", action: submit).disabled(inbox.loading || key.isEmpty)
        }
    }

    private func closeSearch() {
        searching = false
        inbox.search = ""
    }

    private func submit() {
        let value = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, !inbox.loading else { return }
        key = ""
        Task { await inbox.load(key: value) }
    }
}

struct LinearTicketView: View {
    @Environment(\.colorScheme) private var scheme
    let identifier: String
    let inbox: LinearInbox
    var back = "Review"
    @State private var detail: LinearTicket?
    @State private var error: String?
    @State private var refresh = 0
    @State private var loading = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button { inbox.selected = nil } label: { IconLabel(back, icon: "chevron.left") }
                    .keyboardShortcut("[", modifiers: .command)
                Divider().frame(height: 12)
                Text("Linear").foregroundStyle(.secondary)
                Icon("chevron.right").foregroundStyle(.tertiary)
                Text("Ticket").foregroundStyle(.secondary)
                Spacer()
                if loading { ProgressView().controlSize(.small) }
                Button { refresh += 1 } label: { Icon("arrow.clockwise") }
                    .help("Refresh ticket").disabled(loading)
            }.buttonStyle(.hover).padding(.horizontal, 15).frame(height: 38)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let error { Text(error).foregroundStyle(.secondary) }
                    if let ticket = detail ?? inbox.tickets.first(where: { $0.identifier == identifier }) {
                        TicketContent(ticket: ticket) { inbox.selected = nil }
                    }
                }.frame(maxWidth: 670, alignment: .leading).padding(22)
                    .frame(maxWidth: .infinity)
            }.background(Color(white: scheme == .dark ? 0.115 : 0.976))
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.background).contentShape(Rectangle())
            .task(id: refresh) {
                loading = true
                error = nil
                defer { loading = false }
                do {
                    guard let key = try inbox.credential() else {
                        inbox.connecting = true
                        error = "Connect your account on the Linear page to view this ticket."
                        return
                    }
                    detail = try await Linear.detail(identifier, key: key)
                } catch {
                    if !Task.isCancelled { self.error = error.localizedDescription }
                }
            }
    }
}
