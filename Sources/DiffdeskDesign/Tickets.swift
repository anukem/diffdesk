import DiffdeskCore
import SwiftUI

/// Assigned tickets as one centred column: a date gutter, the ticket ID, its title and the start of its description.
package struct LinearList: View {
    let tickets: [LinearTicket]
    let search: String
    let unread: Set<String>
    let showEmpty: Bool
    @Binding var expanded: Set<String>
    let open: (LinearTicket) -> Void
    @Environment(\.interfaceSize) private var interfaceSize
    @Environment(\.interfaceFont) private var family

    /// `unread` holds ticket identifiers. `expanded` holds the finished groups that show their tickets.
    package init(tickets: [LinearTicket], search: String = "", unread: Set<String> = [], expanded: Binding<Set<String>>,
                 showEmpty: Bool = true, open: @escaping (LinearTicket) -> Void) {
        self.tickets = tickets
        self.search = search
        self.unread = unread
        self.showEmpty = showEmpty
        _expanded = expanded
        self.open = open
    }

    package var body: some View {
        let type = TicketType(unit: (interfaceSize ?? 8) / 8, family: family)
        let matches = tickets.filter {
            search.isEmpty || "\($0.identifier) \($0.title) \($0.state.name) \($0.groupName)".localizedCaseInsensitiveContains(search)
        }
        let groups = Dictionary(grouping: matches, by: \.groupName)
        let headers = groups.values.compactMap(\.first).sorted { $0.sortKey < $1.sortKey }
        // A search lists finished tickets too, so a match is never hidden in a summary row.
        let active = headers.filter { !search.isEmpty || !$0.finished }
        let finished = search.isEmpty ? headers.filter(\.finished) : []
        LazyVStack(alignment: .leading, spacing: 0) {
            if matches.isEmpty && showEmpty {
                Text(search.isEmpty ? "No tickets assigned to you" : "No matching tickets")
                    .font(type.font(12)).foregroundStyle(.secondary).padding(.leading, 110 * type.unit)
            }
            ForEach(active, id: \.groupName) { header in
                heading(header.groupName, type).padding(.top, (header.id == active.first?.id ? 0 : 26) * type.unit)
                rows(groups[header.groupName] ?? [], type)
            }
            if !finished.isEmpty {
                heading("Finished", type).padding(.top, (active.isEmpty ? 0 : 30) * type.unit)
                ForEach(finished, id: \.groupName) { header in
                    let name = header.groupName, tickets = groups[name] ?? []
                    Button {
                        if !expanded.insert(name).inserted { expanded.remove(name) }
                    } label: {
                        HStack(spacing: 0) {
                            Icon(expanded.contains(name) ? "chevron.down" : "tray", text: 12 * type.unit)
                                .foregroundStyle(.tertiary)
                                .frame(width: 82 * type.unit, alignment: .trailing)
                            Text(name).foregroundStyle(.primary).padding(.leading, 28 * type.unit)
                            Text("\(tickets.count)").foregroundStyle(.tertiary).padding(.leading, 10 * type.unit)
                            Text(tickets.prefix(3).map(\.identifier).joined(separator: ", ") + (tickets.count > 3 ? "…" : ""))
                                .foregroundStyle(.secondary).padding(.leading, 10 * type.unit)
                            Spacer(minLength: 0)
                        }.font(type.font(12)).lineLimit(1).frame(height: 33 * type.unit).contentShape(Rectangle())
                    }.buttonStyle(.hover(radius: 7)).accessibilityValue(expanded.contains(name) ? "Expanded" : "Collapsed")
                    if expanded.contains(name) { rows(tickets, type) }
                }
            }
        }
    }

    private func heading(_ name: String, _ type: TicketType) -> some View {
        Text(name.uppercased()).font(type.font(9, .medium)).kerning(1.6 * type.unit).foregroundStyle(.secondary)
            .padding(.leading, 110 * type.unit).padding(.bottom, 10 * type.unit)
            .accessibilityAddTraits(.isHeader)
    }

    /// Shows the date on the first ticket of each day only.
    private func rows(_ tickets: [LinearTicket], _ type: TicketType) -> some View {
        ForEach(Array(tickets.enumerated()), id: \.element.id) { index, ticket in
            let day = ticket.day
            TicketRow(ticket: ticket, date: index == 0 || tickets[index - 1].day != day ? day : nil,
                      unread: unread.contains(ticket.identifier), type: type) { open(ticket) }
        }
    }
}

/// An unresolved review thread as one compact row: severity dot, title and one short line of its location and detail.
package struct ThreadPreview: View {
    let thread: ThreadInfo
    package init(thread: ThreadInfo) {
        self.thread = thread
    }

    package var body: some View {
        let comment = thread.comments.nodes.first
        let dot = comment.map { DiscussionBody.severity($0.displayBody) } ?? nil
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Circle().fill(dot ?? .secondary).frame(width: 6, height: 6)
            VStack(alignment: .leading, spacing: 2) {
                Text(Self.title(comment)).fontWeight(.medium).lineLimit(1)
                Text("\((thread.path as NSString).lastPathComponent):\(thread.lineLabel) · \(Self.detail(comment))")
                    .foregroundStyle(.secondary).lineLimit(1)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.contentShape(Rectangle())
    }

    /// The bold head of the comment without its markup.
    package static func title(_ comment: ThreadInfo.Comment?) -> String {
        guard let comment else { return "View discussion" }
        let first = comment.displayBody.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init) ?? ""
        return plain(DiscussionBody.droppingMarker(first))
    }

    /// The first words of the comment body, capped so rows stay compact.
    package static func detail(_ comment: ThreadInfo.Comment?) -> String {
        guard let comment else { return "" }
        let lines = comment.displayBody.split(separator: "\n", omittingEmptySubsequences: true)
        guard lines.count > 1 else { return "" }
        let words = plain(String(lines[1])).split(separator: " ")
        let text = words.prefix(6).joined(separator: " ")
        return words.count > 6 ? text + "…" : text
    }

    package static func plain(_ markdown: String) -> String {
        markdown.replacing(#/\*\*([^*]+)\*\*/#) { String($0.1) }
            .replacing(#/`([^`]+)`/#) { String($0.1) }
            .replacing(#/\[([^\]]*)\]\([^)]*\)/#) { String($0.1) }
    }
}

private struct TicketType {
    let unit: CGFloat
    let family: InterfaceFont
    func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { family.font(size: size * unit, weight: weight) }
}

private struct TicketRow: View {
    let ticket: LinearTicket
    let date: String?
    let unread: Bool
    let type: TicketType
    let open: () -> Void
    @State private var hovered = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        let unit = type.unit
        let action = HStack(spacing: 10 * unit) {
            Text("Open in Linear")
            Text("⌘↩").foregroundStyle(.tertiary)
        }.font(type.font(10)).foregroundStyle(.secondary).fixedSize().padding(.horizontal, 14 * unit)
        Button(action: open) {
            HStack(spacing: 0) {
                Text(date ?? "").font(type.font(9.5)).foregroundStyle(.tertiary).lineLimit(1)
                    .frame(width: 82 * unit, alignment: .trailing)
                Circle().fill(unread ? Color(red: 0.45, green: 0.52, blue: 0.95) : .clear)
                    .frame(width: 5 * unit, height: 5 * unit).frame(width: 28 * unit)
                    .accessibilityLabel(unread ? "Updated since you opened it" : "")
                HStack(spacing: 7 * unit) {
                    Circle().strokeBorder(ticket.statusColor, lineWidth: 1.5 * unit).frame(width: 9 * unit, height: 9 * unit)
                    Text(ticket.identifier).font(type.font(12, .semibold)).lineLimit(1)
                }.frame(width: 110 * unit, alignment: .leading)
                // One text, so a long title truncates at the end and never leaves a stub of the preview.
                (Text(ticket.title) + Text("   " + ticket.preview).foregroundStyle(.secondary))
                    .font(type.font(12)).lineLimit(1)
                Spacer(minLength: 8 * unit)
                if hovered && ticket.url != nil { action.hidden() }
            }.frame(height: 33 * unit)
                .background(.primary.opacity(hovered ? 0.045 : 0), in: RoundedRectangle(cornerRadius: 7 * unit, style: .continuous))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help("\(ticket.identifier) \(ticket.title)")
            .overlay(alignment: .trailing) {
                if hovered, let url = ticket.url {
                    Button { openURL(url) } label: { action.contentShape(Rectangle()) }
                        .buttonStyle(.plain).keyboardShortcut(.return, modifiers: .command)
                        .help("Open \(ticket.identifier) in Linear")
                }
            }
            .onHover { hovered = $0 }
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
                Icon(ticket.statusIcon).foregroundStyle(ticket.statusColor)
                Text(ticket.identifier).textSelection(.enabled)
                Spacer()
                Button(action: close) { Icon("xmark").frame(width: 22, height: 22) }
                    .buttonStyle(.hover).uiFont(size: 14, weight: .medium).help("Close ticket")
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
                        .buttonStyle(.hover).foregroundStyle(.blue).uiFont(size: 14)
                }
            }
        }.padding(21).frame(maxWidth: .infinity, alignment: .leading)
            .background(scheme == .dark ? Color(white: 0.16) : .white, in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.primary.opacity(0.09)).allowsHitTesting(false))
    }

    private var properties: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 9) {
                Icon("chart.bar.fill").foregroundStyle(.secondary).frame(width: 18)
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
                    Icon(github ? "arrow.triangle.branch" : "paperclip").foregroundStyle(.indigo)
                    Text((github ? "GitHub linked " : "") + item.title).lineLimit(1)
                    Text("· \(relativeTime(item.createdAt))").fixedSize()
                }.foregroundStyle(.secondary).uiFont(size: 12)
            }.buttonStyle(.hover).help(item.title)
        }
    }

    private func avatar(_ person: LinearTicket.Person?) -> some View {
        let name = person?.displayName ?? "Linear"
        let initials = name.split(separator: " ").prefix(2).compactMap(\.first)
        let colors: [Color] = [.teal, .indigo, .orange, .blue, .pink]
        let color = colors[name.utf8.reduce(0) { $0 + Int($1) } % colors.count]
        return Avatar(url: person?.avatarUrl, initials: String(initials).uppercased(), tint: color)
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
                        IconLabel(String(match.1), icon: "doc.fill")
                            .uiFont(size: 12, weight: .medium).lineLimit(2)
                            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.primary.opacity(0.08)))
                    }.buttonStyle(.hover)
                } else {
                    CommentText(bodyText: paragraph)
                }
            }
        }
    }
}

private extension LinearTicket {
    var groupName: String { archivedAt == nil ? state.name : "Archived" }
    var finished: Bool { archivedAt != nil || ["completed", "canceled"].contains(state.type ?? "") }
    /// The day of the last update: "Today", "Yesterday" or a short date.
    var day: String {
        guard let raw = updatedAt,
              let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: raw.contains(".")).parse(raw) else { return "" }
        if Calendar.current.isDateInToday(date) { return "Today" }
        if Calendar.current.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }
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
