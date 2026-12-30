import AppKit
import DiffdeskCore
import DiffdeskDesign
import SwiftUI

@MainActor @Observable
package final class FileReader {
    package struct Page: Identifiable {
        package let id = UUID()
        package let path: String
        package var line: Int
    }
    var paths: [String]?
    var history: [Page] = []
    package var current: Page? { history.last }
    var symbol: String?
    /// Whether the side panel shows Chat instead of References.
    var chat = false
    var trail = Trail()
    var info: SymbolInfo?
    var inspecting = false
    private var lookup: Task<Void, Never>?

    package func open(_ path: String, line: Int = 1) {
        clearSymbol()
        history.append(Page(path: path, line: line))
    }
    func close() {
        clearSymbol()
        chat = false
        history.removeAll()
    }
    func clearSymbol() {
        lookup?.cancel()
        trail = Trail()
        info = nil
        symbol = nil
        inspecting = false
    }
    func inspect(_ url: URL, source: Source, server: LanguageServer?) {
        let parts = url.pathComponents
        guard parts.count == 4, let line = Int(parts[1]), let column = Int(parts[2]) else { return }
        clearSymbol()
        chat = false
        symbol = parts[3]
        history[history.count - 1].line = line
        trail.follow(parts[3], source: source)
        guard let server else { return }
        inspecting = true
        lookup = Task {
            let result = try? await server.inspect(line: line, column: column)
            guard !Task.isCancelled else { return }
            info = result
            inspecting = false
        }
    }
}

struct RepositoryViewer: View {
    @Environment(Workspace.self) private var space
    let review: Review
    let reader: FileReader
    @Environment(\.codePalette) private var palette
    @State private var lines: [String] = []
    @State private var server: LanguageServer?
    @State private var error: String?
    @State private var search = ""
    @State private var target: Int?
    @State private var delimiter: DelimiterMatch?
    @State private var selectedDelimiter: DelimiterPosition?

    var body: some View {
        VStack(spacing: 0) {
            if let page = reader.current {
                HStack(spacing: 10) {
                    Button {
                        reader.clearSymbol()
                        reader.history.removeLast()
                    } label: { Icon("chevron.left") }.disabled(reader.history.count < 2)
                    Button { NSApp.sendAction(#selector(Delegate.openSource), to: NSApp.delegate, from: nil) } label: {
                        IconLabel(page.path, icon: "doc.text").lineLimit(1).truncationMode(.head)
                    }.help("Open repository file (⌘O)")
                    Spacer()
                    Text(review.source.pull?.headRefName ?? review.source.rightRevision ?? (review.source.staged ? "Index" : "Working tree"))
                        .lineLimit(1).foregroundStyle(.secondary)
                    TextField("Find or :line", text: $search).frame(width: 120)
                        .onSubmit { find() }
                    Button { find() } label: { Icon("magnifyingglass") }
                    Button { reader.close() } label: { Icon("xmark") }.help("Return to review")
                }.buttonStyle(.hover).padding(.horizontal, 14).frame(height: 38)
                Divider()
                GeometryReader { geometry in
                let panelWidth = max(300, geometry.size.width * 0.47)
                let wide = reader.trail.fullWidth && !reader.chat
                ZStack(alignment: .trailing) {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 0) {
                                if let error { Text(error).foregroundStyle(.secondary).padding() }
                                else if lines.isEmpty { ProgressView().padding() }
                                ForEach(lines.indices, id: \.self) { i in
                                    let rowID = "line-\(i+1)"
                                    HStack(alignment: .top, spacing: 14) {
                                        Text(String(i+1)).foregroundStyle(.tertiary).frame(width: 48, alignment: .trailing)
                                        Text(Syntax.paint(lines[i], palette: palette, links: true, line: i+1, mark: reader.trail.title,
                                                          brackets: delimiter?.ranges(for: rowID) ?? [], delimiters: rowID))
                                            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .padding(.trailing, 10)
                                    }.codeLine(size: space.textSize)
                                        .background(target == i+1 ? Color.blue.opacity(0.11) : .clear).id(i+1)
                                }
                            }.padding(.vertical, 10)
                        }.onChange(of: target) {
                            if let target { proxy.scrollTo(target, anchor: .center) }
                        }
                    }.frame(maxWidth: .infinity).id(page.id)
                        .padding(.trailing, reader.symbol == nil && !reader.chat ? 0 : panelWidth)
                        .opacity(wide ? 0 : 1)
                    if reader.symbol != nil || reader.chat {
                        VStack(spacing: 0) {
                            HStack(spacing: 4) {
                                if reader.symbol != nil {
                                    Button("References") { reader.chat = false }
                                        .buttonStyle(ReviewTabStyle(selected: !reader.chat, bordered: false))
                                }
                                Button("Chat") { reader.chat = true }
                                    .buttonStyle(ReviewTabStyle(selected: reader.chat, bordered: false))
                                Spacer()
                                if reader.chat {
                                    Button { reader.chat = false } label: { Icon("xmark") }
                                        .buttonStyle(.hover).foregroundStyle(.secondary).help("Close chat (Esc)")
                                } else {
                                    ReferenceControls(trail: reader.trail) { reader.clearSymbol() }
                                }
                            }.padding(14)
                            if reader.chat {
                                AssistantView(review: review, assistant: review.assistant, trail: reader.trail)
                            } else {
                                TrailView(review: review, trail: reader.trail, reader: reader)
                            }
                        }.frame(width: wide ? geometry.size.width : panelWidth)
                            .background(.background)
                            .overlay(alignment: .leading) {
                                // A bare Divider is horizontal here and would cut across the panel.
                                if !wide { Color.primary.opacity(0.1).frame(width: 1) }
                            }
                    }
                }.environment(\.openURL, OpenURLAction { url in
                    guard url.scheme == "diffdesk" else { return .discarded }
                    if let selection = Delimiters.selection(in: url) {
                        selectDelimiter(selection.row, column: selection.column)
                        return .handled
                    }
                    reader.inspect(url, source: review.source, server: server)
                    return .handled
                })
                .task(id: page.id) { await load(page) }
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).background(.background)
            .onReceive(NotificationCenter.default.publisher(for: NSTextView.didChangeSelectionNotification)) { notification in
                if let selection = delimiterSelection(notification) {
                    selectDelimiter(selection.row, column: selection.column)
                }
            }
            .onExitCommand {
                if reader.chat { reader.chat = false } else if reader.symbol != nil { reader.clearSymbol() } else { reader.close() }
            }
    }

    private func selectDelimiter(_ rowID: String, column: Int) {
        let position = DelimiterPosition(row: rowID, column: column)
        guard selectedDelimiter != position else { return }
        selectedDelimiter = position
        let rows = lines.enumerated().map { index, line in
            Row(id: "line-\(index + 1)", raw: " " + line, old: nil, new: index + 1)
        }
        delimiter = Delimiters.match(in: rows, row: rowID, column: column)
    }

    private func load(_ page: FileReader.Page) async {
        let source = review.source
        lines = []; server = nil; error = nil; target = nil; search = ""; delimiter = nil; selectedDelimiter = nil
        do {
            let text = try await Task.detached { try source.content(page.path) }.value
            try Task.checkCancellation()
            guard !text.utf8.contains(0) else { throw Failure("Binary file") }
            lines = text.components(separatedBy: "\n")
            server = LanguageServer(source: source, path: page.path, text: text)
            await Task.yield()
            if !Task.isCancelled { target = page.line }
        } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }

    private func find() {
        if search.first == ":", let n = Int(search.dropFirst()), n > 0 && n <= lines.count {
            target = n
        } else if !search.isEmpty {
            let start = min(target ?? 0, lines.count)
            let matches: (String) -> Bool = { $0.localizedCaseInsensitiveContains(search) }
            if let i = lines[start...].firstIndex(where: matches) ?? lines[..<start].firstIndex(where: matches) {
                target = i+1
            } else { NSSound.beep() }
        }
    }

}
