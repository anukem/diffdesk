import DiffdeskCore
import SwiftUI

package struct LinearList: View {
    let tickets: [LinearTicket]
    let showEmpty: Bool
    @Binding var search: String
    @Binding var collapsedGroups: Set<String>
    @Binding var selected: String?
    @State private var searchCollapsed: Set<String> = []

    package init(tickets: [LinearTicket], search: Binding<String>, collapsed: Binding<Set<String>>,
                 selected: Binding<String?>, showEmpty: Bool = true) {
        self.tickets = tickets
        self.showEmpty = showEmpty
        _search = search
        _collapsedGroups = collapsed
        _selected = selected
    }

    package var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search tickets", text: $search).textFieldStyle(.plain)
            if !search.isEmpty {
                Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help("Clear search")
            }
        }.padding(.horizontal, 8).frame(height: 25)
            .background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))

        let matches = tickets.filter {
            search.isEmpty || "\($0.identifier) \($0.title) \($0.state.name) \($0.groupName)".localizedCaseInsensitiveContains(search)
        }
        let groups = Dictionary(grouping: matches, by: \.groupName)
        let hidden = search.isEmpty ? $collapsedGroups : $searchCollapsed
        let headers = groups.values.compactMap(\.first).sorted { $0.sortKey < $1.sortKey }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 1) {
                if matches.isEmpty && showEmpty {
                    Text(search.isEmpty ? "No tickets assigned to you" : "No matching tickets")
                        .foregroundStyle(.secondary).padding(6)
                }
                ForEach(headers, id: \.groupName) { header in
                    let name = header.groupName
                    let tickets = groups[name] ?? []
                    let collapsed = hidden.wrappedValue.contains(name)
                    SidebarSection(name, icon: header.statusIcon, count: tickets.count,
                                   collapsed: Binding(get: { collapsed }, set: {
                        if $0 { hidden.wrappedValue.insert(name) } else { hidden.wrappedValue.remove(name) }
                    })).padding(.top, header.id == headers.first?.id ? 0 : 10)
                    if !collapsed {
                        ForEach(tickets) { ticket in
                            SidebarRow(title: "[\(ticket.identifier)] \(ticket.title)", icon: ticket.statusIcon,
                                       status: ticket.groupName, tint: ticket.statusColor, detail: SidebarRow.age(ticket.updatedAt),
                                       selected: selected == ticket.identifier) { selected = ticket.identifier }
                        }
                    }
                }
            }
        }.onChange(of: search) { searchCollapsed.removeAll() }
    }
}

package struct TicketContent: View {
    let ticket: LinearTicket
    let close: () -> Void
    @State private var showAll = false
    package init(ticket: LinearTicket, close: @escaping () -> Void) {
        self.ticket = ticket
        self.close = close
    }
    @Environment(\.colorScheme) private var scheme

    package var body: some View {
        let threads = ticket.threads
        VStack(alignment: .leading, spacing: 21) {
            HStack(spacing: 10) {
                Image(systemName: ticket.statusIcon).foregroundStyle(ticket.statusColor)
                Text(ticket.identifier).textSelection(.enabled)
                Spacer()
                Button(action: close) { Image(systemName: "xmark").frame(width: 22, height: 22) }
                    .buttonStyle(.plain).uiFont(size: 14, weight: .medium).help("Close ticket")
            }.uiFont(size: 17, weight: .semibold)
            Text(ticket.title).uiFont(size: 21, weight: .semibold)
                .tracking(-0.35).lineSpacing(2).textSelection(.enabled)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) {
                    properties.fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 0)
                    if let updated = ticket.updatedAt {
                        Divider()
                        VStack(spacing: 3) {
                            Text("Updated").foregroundStyle(.secondary).uiFont(size: 11)
                            Text(relativeTime(updated)).uiFont(size: 14)
                        }.frame(minWidth: 64)
                    }
                }.fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 10) {
                    properties
                    if let updated = ticket.updatedAt {
                        Text("Updated \(relativeTime(updated))").foregroundStyle(.secondary)
                    }
                }
            }
            if let description = ticket.description, !description.isEmpty {
                DescriptionText(markdown: description, size: 14)
            }
            ForEach(ticket.attachments?.nodes ?? []) { attachment in
                attachmentRow(attachment)
            }
            if !threads.isEmpty {
                Divider()
                LazyVStack(alignment: .leading, spacing: 16) {
                    ForEach(threads.suffix(showAll ? threads.count : 3)) { thread in
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach(thread.comments) { comment in
                                let reply = thread.id != comment.id
                                VStack(alignment: .leading, spacing: 7) {
                                    HStack(spacing: 9) {
                                        avatar(comment.user)
                                        Text(comment.user?.displayName ?? "Linear").uiFont(size: 14, weight: .semibold)
                                        Text(relativeTime(comment.createdAt)).foregroundStyle(.secondary).uiFont(size: 12)
                                    }
                                    TicketCommentBody(bodyText: comment.body)
                                        .uiFont(size: 13).textSelection(.enabled)
                                }.padding(.leading, reply ? 27 : 0)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                if threads.count > 3 {
                    Button(showAll ? "Show less" : "Show more (\(threads.count - 3))") { showAll.toggle() }
                        .buttonStyle(.plain).foregroundStyle(.blue).uiFont(size: 14)
                }
            }
        }.padding(21).frame(maxWidth: .infinity, alignment: .leading)
            .background(scheme == .dark ? Color(white: 0.16) : .white, in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.primary.opacity(0.09)).allowsHitTesting(false))
    }

    private var properties: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 9) {
                Image(systemName: "chart.bar.fill").foregroundStyle(.secondary).frame(width: 18)
                Text(ticket.groupName).uiFont(size: 14, weight: .semibold)
                if let priority = ticket.priorityLabel { Text(priority).foregroundStyle(.secondary) }
            }
            if let person = ticket.assignee {
                HStack(spacing: 9) {
                    avatar(person)
                    Text(person.displayName).uiFont(size: 14, weight: .semibold)
                    Text("Assignee").foregroundStyle(.secondary)
                }
            }
        }.uiFont(size: 12)
    }

    @ViewBuilder private func attachmentRow(_ item: LinearTicket.Attachment) -> some View {
        let github = item.url.host == "github.com"
        if item.url.scheme == "https" && item.url.host != "linear.app" {
            Link(destination: item.url) {
                HStack(spacing: 9) {
                    Image(systemName: github ? "arrow.triangle.branch" : "paperclip").foregroundStyle(.indigo)
                    Text((github ? "GitHub linked " : "") + item.title).lineLimit(1)
                    Text("· \(relativeTime(item.createdAt))").fixedSize()
                }.foregroundStyle(.secondary).uiFont(size: 12)
            }.buttonStyle(.plain).help(item.title)
        }
    }

    private func avatar(_ person: LinearTicket.Person?) -> some View {
        let name = person?.displayName ?? "Linear"
        let initials = name.split(separator: " ").prefix(2).compactMap(\.first)
        let colors: [Color] = [.teal, .indigo, .orange, .blue, .pink]
        let color = colors[name.utf8.reduce(0) { $0 + Int($1) } % colors.count]
        return AsyncImage(url: person?.avatarUrl) { phase in
            if let image = phase.image {
                image.resizable().scaledToFill()
            } else {
                Text(String(initials).uppercased()).uiFont(size: 8, weight: .semibold)
                    .foregroundStyle(.white).frame(width: 18, height: 18).background(color)
            }
        }.frame(width: 18, height: 18).clipShape(Circle())
    }

    private func relativeTime(_ raw: String) -> String {
        let format = Date.ISO8601FormatStyle(includingFractionalSeconds: raw.contains("."))
        guard let date = try? format.parse(raw) else { return String(raw.prefix(10)) }
        let seconds = max(0, Int(-date.timeIntervalSinceNow))
        for (unit, label) in [(31536000, "y"), (2592000, "mo"), (604800, "w"), (86400, "d"), (3600, "h"), (60, "m")] where seconds >= unit {
            return "\(seconds / unit)\(label) ago"
        }
        return "just now"
    }
}

private struct TicketCommentBody: View {
    let bodyText: String

    var body: some View {
        let paragraphs = bodyText.components(separatedBy: "\n\n")
        VStack(alignment: .leading, spacing: 12) {
            ForEach(paragraphs.indices, id: \.self) { index in
                let paragraph = paragraphs[index]
                if let match = paragraph.firstMatch(of: #/^!?\[([^\]]+)\]\((https:\/\/uploads\.linear\.app\/[^\s]+)\)$/#),
                   let url = URL(string: String(match.2)) {
                    Link(destination: url) {
                        Label(String(match.1), systemImage: "doc.fill")
                            .uiFont(size: 12, weight: .medium).lineLimit(2)
                            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.primary.opacity(0.08)))
                    }.buttonStyle(.plain)
                } else {
                    CommentText(bodyText: paragraph)
                }
            }
        }
    }
}

private extension LinearTicket {
    var groupName: String { archivedAt == nil ? state.name : "Archived" }
    var sortKey: (Int, String) {
        let order = ["started", "unstarted", "triage", "backlog", "completed", "canceled"]
        return (archivedAt == nil ? order.firstIndex(of: state.type ?? "") ?? order.count : order.count + 1, groupName)
    }
    var statusIcon: String {
        if archivedAt != nil { return "archivebox" }
        switch state.type {
        case "started": return "circle.lefthalf.filled"
        case "completed": return "checkmark.circle.fill"
        case "canceled": return "xmark.circle.fill"
        case "backlog": return "circle.dashed"
        default: return "circle"
        }
    }
    var statusColor: Color {
        guard archivedAt == nil, let color = state.color, let rgb = Int(color.dropFirst(), radix: 16) else { return .secondary }
        return Color(red: Double(rgb >> 16) / 255, green: Double(rgb >> 8 & 255) / 255, blue: Double(rgb & 255) / 255)
    }
}
