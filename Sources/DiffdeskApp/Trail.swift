import DiffdeskCore
import DiffdeskDesign
import SwiftUI

@MainActor @Observable
final class Trail {
    var history: [String] = []
    var index = -1
    var title: String { history.indices.contains(index) ? history[index] : "" }
    var files: [ReferenceFile] = []
    var tests: [ReferenceFile] = []
    var occurrences: [(line: Location, range: NSRange)] = []
    var position = 0
    var selected: Location? { occurrences.indices.contains(position) ? occurrences[position].line : nil }
    var preview: [Location] {
        guard let selected, let file = (files + tests).first(where: { $0.id == selected.path }) else { return [] }
        return file.lines.filter { abs($0.line - selected.line) <= 2 }
    }
    /// The matches as text for a question to Claude, capped so a common name stays a small part of the prompt.
    var summary: String {
        occurrences.prefix(150).map { "\($0.line.path):\($0.line.line): \($0.line.text.trimmingCharacters(in: .whitespaces))" }
            .reduce(into: [String]()) { if $0.last != $1 { $0.append($1) } }.joined(separator: "\n")
    }
    var folded: Set<String> = []
    var showTests = false
    var fullWidth = false
    var message = ""
    var open = false
    private var lookup: Task<Void, Never>?

    func follow(_ symbol: String, source: Source) {
        if title == symbol { open = true; return }
        history = Array(history.prefix(index + 1)) + [symbol]
        show(history.count - 1, source: source)
    }

    func show(_ entry: Int, source: Source) {
        guard history.indices.contains(entry) else { return }
        index = entry
        open = true
        files = []
        tests = []
        occurrences = []
        folded = []
        showTests = false
        position = 0
        message = "Looking up \(title)…"
        let symbol = title
        lookup?.cancel()
        lookup = Task {
            do {
                let result = try await Task.detached { try source.references(symbol) }.value
                guard !Task.isCancelled else { return }
                for file in result {
                    if file.id.isTestPath { tests.append(file) } else { files.append(file) }
                }
                occurrences = (files + tests).flatMap { file in
                    file.lines.flatMap { line in line.matches.map { (line, $0) } }
                }
                message = result.isEmpty ? "No matches in tracked source files" : ""
            } catch { if !Task.isCancelled { message = error.localizedDescription } }
        }
    }

    func move(_ step: Int) {
        guard !occurrences.isEmpty else { return }
        position = (position + step + occurrences.count) % occurrences.count
        let path = occurrences[position].line.path
        folded.remove(path)
        if path.isTestPath { showTests = true }
    }

    func dismiss() {
        fullWidth = false
        open = false
    }
}

struct ReferenceControls: View {
    let trail: Trail
    let close: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Button { trail.fullWidth.toggle() } label: {
                Icon(trail.fullWidth ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
            }.help(trail.fullWidth ? "Restore split view" : "Expand references")
            Button(action: close) { Icon("xmark") }
                .keyboardShortcut(.cancelAction).help("Close references (Esc)")
        }.buttonStyle(.hover).foregroundStyle(.secondary)
    }
}

struct TrailView: View {
    @Environment(Workspace.self) private var space
    @Environment(\.codePalette) private var palette
    let review: Review
    let trail: Trail
    var reader: FileReader?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                if trail.history.count > 1 {
                    Button { trail.show(trail.index - 1, source: review.source) } label: { Icon("chevron.left") }
                        .disabled(trail.index == 0).keyboardShortcut("[")
                    Button { trail.show(trail.index + 1, source: review.source) } label: { Icon("chevron.right") }
                        .disabled(trail.index + 1 == trail.history.count).keyboardShortcut("]")
                }
                Text(trail.title).font(.code(space.scaled(13), bold: true)).lineLimit(1)
                    .truncationMode(.middle).help(trail.title)
                Spacer(minLength: 0)
                if reader?.inspecting == true { ProgressView().controlSize(.small) }
                if !trail.occurrences.isEmpty {
                    Text("\(trail.position + 1) / \(trail.occurrences.count)").monospacedDigit()
                        .foregroundStyle(.secondary).fixedSize().help("\(trail.files.count + trail.tests.count) files")
                    Button { trail.move(-1) } label: { Icon("chevron.up") }
                        .keyboardShortcut("g", modifiers: [.command, .shift]).help("Previous match")
                    Button { trail.move(1) } label: { Icon("chevron.down") }
                        .keyboardShortcut("g").help("Next match")
                }
            }.buttonStyle(.hover).padding(.horizontal, 14).padding(.bottom, 12)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                        if let reader, reader.symbol == trail.title, let info = reader.info {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(info.server).foregroundStyle(.secondary)
                                if !info.hover.isEmpty { Text(info.hover).codeFont(11).textSelection(.enabled) }
                                if let path = info.path {
                                    Button("Definition · \((path as NSString).lastPathComponent):\(info.line)") {
                                        review.navigate(path, line: info.line)
                                    }.buttonStyle(.link)
                                }
                            }.padding(12)
                        }
                        if !trail.message.isEmpty { Text(trail.message).foregroundStyle(.secondary).padding(14) }
                        ForEach(trail.files) { file in section(file) }
                        if !trail.tests.isEmpty {
                            header("Tests", detail: trail.tests.count == 1 ? "1 file" : "\(trail.tests.count) files", count: trail.tests.reduce(0) { $0 + $1.count },
                                   expanded: trail.showTests) { trail.showTests.toggle() }
                            if trail.showTests { ForEach(trail.tests) { file in section(file) } }
                        }
                    }
                }.onChange(of: trail.position) {
                    if let line = trail.selected { proxy.scrollTo(line.id, anchor: .center) }
                }
            }.id(trail.title)
        }
    }

    private func header(_ title: String, detail: String, count: Int, expanded: Bool, toggle: @escaping () -> Void) -> some View {
        Button(action: toggle) {
            HStack(spacing: 8) {
                Icon(expanded ? "chevron.down" : "chevron.right")
                Text(title).fontWeight(.semibold).truncationMode(.middle).layoutPriority(1)
                Text(detail).foregroundStyle(.secondary).truncationMode(.middle)
                Spacer(minLength: 0)
                Text(count == 1 ? "1 match" : "\(count) matches").foregroundStyle(.secondary).fixedSize()
            }.lineLimit(1).padding(.horizontal, 12).frame(minHeight: 29).contentShape(Rectangle())
        }.buttonStyle(.hover(radius: 0)).background(.primary.opacity(0.045)).background(.background)
    }

    private func section(_ file: ReferenceFile) -> some View {
        let path = file.id as NSString
        let folded = trail.folded.contains(file.id)
        return Section {
            if !folded {
                ForEach(file.lines.indices, id: \.self) { i in
                    let line = file.lines[i]
                    let gap = i > 0 && line.line > file.lines[i-1].line + 1
                    row(line, indent: trail.fullWidth ? 0 : file.commonIndent).padding(.top, gap || i == 0 ? 5 : 0)
                        .overlay(alignment: .top) { if gap { Divider() } }
                        .id(line.id)
                }
            }
        } header: {
            header(path.lastPathComponent, detail: path.deletingLastPathComponent, count: file.count, expanded: !folded) {
                if folded { trail.folded.remove(file.id) } else { trail.folded.insert(file.id) }
            }.help(file.id)
        }
    }

    private func row(_ line: Location, indent: Int) -> some View {
        let current = trail.selected?.id == line.id
        var code = Syntax.paint(line.text, palette: palette, changes: line.matches, tint: .yellow, links: true)
        if current, let range = Range(trail.occurrences[trail.position].range, in: code) {
            code[range].backgroundColor = Color.yellow.opacity(0.65)
        }
        let trimmed = String(line.text.dropFirst(indent))
        if indent > 0 { code.removeSubrange(code.startIndex..<code.characters.dropFirst(indent).startIndex) }
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Button(String(line.line)) { review.reader.open(line.path, line: line.line) }
                .buttonStyle(.hover).foregroundStyle(current ? Color.primary : .secondary)
                .frame(minWidth: 35, alignment: .trailing).fixedSize()
                .help("Open \(line.path) at line \(line.line)")
            Text(code).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    if palette.paper && trimmed.hasPrefix("    ") {
                        IndentGuides(text: trimmed, size: space.textSize)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { review.navigate(line.path, line: line.line) }
                .environment(\.openURL, OpenURLAction { url in
                    guard url.scheme == "diffdesk" else { return .discarded }
                    if url.lastPathComponent == trail.title {
                        review.navigate(line.path, line: line.line)
                    } else {
                        trail.follow(url.lastPathComponent, source: review.source)
                    }
                    return .handled
                })
        }.codeLine(size: space.textSize).padding(.trailing, 8)
            .overlay(alignment: .leading) { if current { Color.orange.frame(width: 2) } }
            .help("Open \(line.id)")
    }
}
