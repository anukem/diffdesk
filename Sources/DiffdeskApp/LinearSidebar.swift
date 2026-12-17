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
    var collapsed: Set<String> = []
    private var refreshed: Date?
    @ObservationIgnored private var cachedKey: String?

    func credential() throws -> String? {
        if let cachedKey { return cachedKey }
        cachedKey = try LinearKey.read()
        return cachedKey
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

struct LinearSidebar: View {
    @Bindable var inbox: LinearInbox
    @State private var key = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Assigned to me").uiFont(size: 14, weight: .medium)
                if !inbox.connecting {
                    Text("\(inbox.tickets.count)").uiFont(size: 10).foregroundStyle(.secondary)
                        .padding(.horizontal, 5).padding(.vertical, 2).background(.primary.opacity(0.055), in: Capsule())
                }
                Spacer()
                if inbox.loading { ProgressView().controlSize(.small) }
                Button { Task { await inbox.load(force: true) } } label: {
                    Image(systemName: "arrow.clockwise")
                }.help("Refresh Linear tickets").disabled(inbox.loading)
                Menu {
                    Button("Change Linear key…") { inbox.connecting = true; inbox.error = nil }
                } label: { Image(systemName: "ellipsis") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().disabled(inbox.loading)
            }.buttonStyle(.plain).padding(.horizontal, 7).frame(height: 32)
            if let error = inbox.error { Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            if inbox.connecting {
                Text("Use a read-only personal API key from Linear. Diffdesk saves it in macOS Keychain.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Link("Open Linear API settings ↗", destination: URL(string: "https://linear.app/settings/account/security")!)
                SecureField("Linear API key", text: $key).onSubmit(connect)
                Button("Connect Linear", action: connect).disabled(inbox.loading || key.isEmpty)
                Spacer()
            } else {
                LinearList(tickets: inbox.tickets, search: $inbox.search, collapsed: $inbox.collapsed,
                           selected: $inbox.selected, showEmpty: !inbox.loading && inbox.error == nil)
            }
        }.padding(6).controlSize(.small).uiFont(size: 12)
            .task { await inbox.load() }
    }

    private func connect() {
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
    @State private var detail: LinearTicket?
    @State private var error: String?
    @State private var refresh = 0
    @State private var loading = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button { inbox.selected = nil } label: { Label("Review", systemImage: "chevron.left") }
                    .keyboardShortcut("[", modifiers: .command)
                Divider().frame(height: 12)
                Text("Linear").foregroundStyle(.secondary)
                Image(systemName: "chevron.right").uiFont(size: 8).foregroundStyle(.tertiary)
                Text("Ticket").foregroundStyle(.secondary)
                Spacer()
                if loading { ProgressView().controlSize(.small) }
                Button { refresh += 1 } label: { Image(systemName: "arrow.clockwise") }
                    .help("Refresh ticket").disabled(loading)
            }.buttonStyle(.plain).padding(.horizontal, 15).frame(height: 38)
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
                        error = "Connect your account in the Linear sidebar to view this ticket."
                        return
                    }
                    detail = try await Linear.detail(identifier, key: key)
                } catch {
                    if !Task.isCancelled { self.error = error.localizedDescription }
                }
            }
    }
}
