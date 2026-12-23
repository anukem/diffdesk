import DiffdeskCore
import DiffdeskDesign
import SwiftUI

struct Specimen: View {
    let component: Component
    @Environment(\.colorScheme) private var scheme
    @State private var tab = "Diff"
    @State private var folded = false
    @State private var reviewed = false
    @State private var expanded = true
    @State private var resolved = false
    @State private var inline = true
    @State private var replies: [String] = []
    @State private var query = ""
    @State private var collapsed: Set<String> = []
    @State private var selected: String?
    @State private var longText = false
    @State private var closed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            switch component {
            case .stack:
                StackTimeline(Fixtures.pulls, current: selected ?? Fixtures.pulls[1].url) { selected = $0.url }
                    .frame(maxWidth: 432)
            case .sidebar:
                VStack(alignment: .leading, spacing: 1) {
                    SidebarSection("Requested from you", icon: "tray", count: Fixtures.pulls.count, collapsed: $folded)
                    if !folded {
                        ForEach(Remote.authorGroups(Fixtures.pulls), id: \.author) { group in
                            AuthorSubtitle(group.author, count: group.pulls.count)
                            ForEach(group.pulls) { pull in
                                PullRow(pull: pull, selected: (selected ?? Fixtures.pulls.first?.url) == pull.url) {
                                    selected = pull.url
                                }
                            }
                        }
                    }
                }.frame(maxWidth: 370)
            case .rules:
                DescriptionText(markdown: Self.rules, size: 13)
            case .typography:
                Text("Inter").uiFont(size: 23, weight: .semibold)
                ForEach([18, 14, 13, 12, 11, 10], id: \.self) { size in
                    HStack(alignment: .firstTextBaseline, spacing: 14) {
                        Text("\(size)").font(.code(10)).foregroundStyle(.secondary)
                        Text("Keep review context across tabs").uiFont(size: CGFloat(size), weight: size == 18 ? .semibold : .regular)
                    }
                }
                Divider()
                Text("Devin Mono").font(.code(16, bold: true))
                ForEach([10, 12, 14], id: \.self) { size in
                    Text("let total = added + removed").codeLine(size: CGFloat(size))
                }
            case .colors:
                ForEach(SyntaxTheme.allCases, id: \.self) { theme in
                    let palette = theme.palette(dark: scheme == .dark)
                    let colors = [palette.keyword, palette.string, palette.type, palette.function, palette.number, palette.comment]
                    VStack(alignment: .leading, spacing: 7) {
                        HStack {
                            Text(theme.rawValue).uiFont(size: 13, weight: .semibold)
                            Spacer()
                            ForEach(colors.indices, id: \.self) { i in
                                Circle().fill(colors[i]).frame(width: 10, height: 10)
                            }
                        }
                        Text(Syntax.paint("val tab = Review(\"Draft\", 42) // local", palette: palette)).codeLine(size: 11)
                    }.padding(12).background(.background, in: RoundedRectangle(cornerRadius: 8))
                }
            case .tabs:
                HStack(spacing: 4) {
                    ForEach(["Overview", "Diff"], id: \.self) { name in
                        Button(name) { tab = name }.buttonStyle(ReviewTabStyle(selected: tab == name))
                    }
                }
            case .delta:
                Delta(added: 12, removed: 4)
                Delta(added: 0, removed: 103)
                Delta(added: 1024, removed: 0)
            case .file:
                FileHeader(file: Fixtures.file, folded: $folded, reviewed: $reviewed)
                    .onChange(of: reviewed) { folded = reviewed }
            case .discussion:
                Toggle("Inline", isOn: $inline).toggleStyle(.switch).controlSize(.small)
                Discussion(thread: Fixtures.thread(resolved: resolved, replies: replies), inline: inline,
                           posting: false, expanded: $expanded, send: { replies.append($0) },
                           resolve: { resolved.toggle(); expanded = !resolved })
                Text("Replies and resolution changes stay in this preview.").foregroundStyle(.secondary)
            case .markdown:
                DescriptionText(markdown: Fixtures.description)
                Divider()
                DescriptionText(markdown: "")
            case .list:
                TextField("Search tickets", text: $query).textFieldStyle(.roundedBorder).controlSize(.small).frame(maxWidth: 240)
                ScrollView {
                    LinearList(tickets: Fixtures.tickets, search: query, unread: ["UI-111"], expanded: $collapsed) {
                        selected = $0.identifier
                    }
                }.frame(height: 430)
                Text(selected.map { "Opened \($0)" } ?? "Click a row to open it.").foregroundStyle(.secondary)
            case .ticket:
                Toggle("Long title", isOn: $longText).toggleStyle(.switch).controlSize(.small)
                if closed {
                    Button("Reopen ticket") { closed = false }
                } else {
                    TicketContent(ticket: Fixtures.tickets[longText ? 1 : 0]) { closed = true }.uiFont(size: 11)
                }
            }
        }.uiFont(size: 11).frame(maxWidth: .infinity, alignment: .leading)
    }

    private static let rules: String = {
        let resources = Bundle.main.url(forResource: "NativeDiffdesk_DesignCatalog", withExtension: "bundle")
            .flatMap(Bundle.init(url:)) ?? Bundle.module
        guard let url = resources.url(forResource: "DesignRules", withExtension: "md"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            return "DesignRules.md is missing. Rebuild the catalog with `make catalog`."
        }
        return text
    }()
}

private enum Fixtures {
    static let pulls: [Pull] = [("avery", "Restore the selected tab", 2), ("sam", "Keep scroll position across reviews", 26),
                                ("avery", "Refresh keyboard shortcuts", 50), ("sam", "Batch comments by thread", 3)].enumerated().map { i, item in
        let (author, title, hours) = item
        return fixture(["number": 804 + i, "title": title, "url": "https://example.com/org/atelier/pull/\(804 + i)", "state": "OPEN",
                 "author": ["login": author], "additions": 483 - i * 210, "deletions": i * 12,
                 "baseRefName": i == 0 ? "main" : "review/ENG-\(709 + i)", "headRefName": "review/ENG-\(710 + i)", "isDraft": i == 2,
                 "reviewDecision": i == 0 ? "REVIEW_REQUIRED" : "APPROVED", "mergeStateStatus": "CLEAN",
                 "updatedAt": Date.now.addingTimeInterval(-hours * 3600).ISO8601Format()])
    }
    static let description = """
    ## Summary
    Restore the selected file when switching between **review tabs**.

    ## Test plan
    - [x] Preserve `fileID` and scroll position.
    - [ ] Check the compact layout.
    """
    static let file = Change.parse("""
    --- a/Sources/Workspace/ReviewState.swift
    +++ b/Sources/Workspace/ReviewState.swift
    @@ -1 +1,2 @@
    -let selected = nil
    +let selected = previous.fileID
    +let offset = previous.offset
    """)[0]

    static func thread(resolved: Bool, replies: [String]) -> ThreadInfo {
        let comments = (["Can we keep the **selection** when switching tabs?", "Yes, `fileID` is stored per review."] + replies)
            .enumerated().map { index, body in
                ["id": String(index), "author": ["login": index == 0 ? "avery" : "sam"], "body": body] as [String: Any]
            }
        return fixture(["id": "discussion", "path": file.path, "startLine": 12, "line": 14, "diffSide": "RIGHT",
                        "isResolved": resolved, "isOutdated": false, "comments": ["nodes": comments]])
    }

    static let tickets: [LinearTicket] = [
        ("In Review", "started", "#e1a01e", "Restore the selected tab"),
        ("In Progress", "started", "#4986ee", "Keep the active file and scroll position when navigating between two related reviews"),
        ("Todo", "unstarted", "#929699", "Improve keyboard navigation"),
        ("Done", "completed", "#56845f", "Add dark mode")
    ].enumerated().map { index, item in
        let comments: [[String: Any]] = [
            ["id": "a", "body": "Does this work with a **split view** too?", "createdAt": "2026-01-01T12:00:00Z", "user": ["displayName": "Avery Lee"]],
            ["id": "b", "body": "Yes, both panels keep their position.", "createdAt": "2026-01-02T12:00:00Z", "user": ["displayName": "Sam Rivera"], "parent": ["id": "a"]]
        ]
        return fixture(["id": String(index), "identifier": "UI-\(110 + index)", "title": item.3,
                        "state": ["name": item.0, "type": item.1, "color": item.2], "description": description,
                        "url": "https://example.com/ticket/UI-\(110 + index)",
                        "assignee": ["displayName": "Sam Rivera"], "priorityLabel": "High", "updatedAt": Date.now.addingTimeInterval(-7200).ISO8601Format(), "comments": ["nodes": comments]])
    }

    private static func fixture<T: Decodable>(_ fields: [String: Any]) -> T {
        do { return try JSONDecoder().decode(T.self, from: JSONSerialization.data(withJSONObject: fields)) }
        catch { preconditionFailure("Invalid catalog fixture for \(T.self): \(error)") }
    }
}
