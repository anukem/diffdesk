import DiffdeskCore
import DiffdeskDesign
import SwiftUI

private final class LineFrames {
    var bounds: [String: CGRect] = [:]

    /// Side by side, a removed line and an added line share a height, so a drag stays on the side it began.
    func rows(to y: CGFloat, in hunk: Hunk, from fallback: Row, split: Bool) -> [Row] {
        var nearest = fallback
        var distance = CGFloat.infinity
        let other = fallback.kind == "deletion" ? "addition" : "deletion"
        let allowed = { (row: Row) in !split || row.kind != other }
        for row in hunk.rows where row.number > 0 && allowed(row) {
            guard let frame = bounds[row.id] else { continue }
            if frame.minY <= y && y < frame.maxY { nearest = row; break }
            let gap = min(abs(y - frame.minY), abs(y - frame.maxY))
            if gap < distance { distance = gap; nearest = row }
        }
        guard let a = hunk.rows.firstIndex(where: { $0.id == fallback.id }),
              let b = hunk.rows.firstIndex(where: { $0.id == nearest.id }) else { return [fallback] }
        return hunk.rows[min(a,b)...max(a,b)].filter(allowed)
    }
}

struct FileBody: View {
    @Environment(Workspace.self) private var space
    @Environment(\.codePalette) private var palette
    @Bindable var review: Review
    let file: Change
    let size: Double
    @State private var frames = LineFrames()
    @State private var hovered: String?
    @GestureState private var selection = Drag()
    @State private var gutterHover: String?

    private struct Drag {
        var ids: Set<String> = []
        var ends: Set<String> = []
    }
    @State private var pendingRows: [Row] = []
    @AppStorage("splitDiff") private var split = false
    /// A file that is all new or all removed has nothing to put on the other side.
    private var sideBySide: Bool { split && file.before != nil && file.after != nil }

    var body: some View {
        if review.folded.contains(file.id) {
            if file.isTest && !review.viewed.contains(file.id) {
                Button("Test file hidden · Show changes") { review.folded.remove(file.id) }
                    .buttonStyle(.hover).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(10).background(.background)
            }
        } else if let tests = review.testCases[file.id], !review.testCode.contains(file.id) {
            TestSummary(tests: tests) { review.jump(file.id, $0.id) }
        } else if file.hunks.isEmpty {
            Text(file.binary ? "Binary file" : "File metadata changed").foregroundStyle(.secondary).padding()
        } else {
            ForEach(Array(file.hunks.enumerated()), id: \.element.id) { i, hunk in
                let from = i == 0 ? 1 : file.hunks[i-1].start + file.hunks[i-1].count
                // The label repeats the function definition, so expansion can make it redundant.
                let shown = review.expanded[hunk.id].map { context in
                    (context.top + context.bottom).contains {
                        $0.text.trimmingCharacters(in: .whitespaces).hasPrefix(hunk.scope.trimmingCharacters(in: .whitespaces))
                    }
                } ?? false
                let scope = hunk.scope.isEmpty || shown ? nil : hunk.scope
                if from < hunk.start {
                    gap(hunk.id, from, hunk.start, scope: scope, shift: hunk.start - hunk.oldStart)
                } else if let scope {
                    scopeLabel(scope)
                }
                if sideBySide {
                    ForEach(hunk.pairs) { pair in
                        HStack(alignment: .top, spacing: 0) {
                            if let old = pair.old {
                                // An unchanged line is live on the right only, so its handle and anchor exist once.
                                if pair.new?.id == old.id { half(line(old, nil, number: old.old)) } else { half(tracked(old, hunk)) }
                            } else {
                                blank
                            }
                            Color.primary.opacity(0.1).frame(width: 1)
                            if let new = pair.new { half(tracked(new, hunk)) } else { blank }
                        }.fixedSize(horizontal: false, vertical: true)
                        if let old = pair.old, pair.new?.id != old.id { attachments(old) }
                        if let new = pair.new { attachments(new) }
                    }
                } else {
                    ForEach(hunk.rows) { row in
                        if !row.raw.isEmpty {
                            tracked(row, hunk)
                            attachments(row)
                        }
                    }
                }
            }
            if let last = file.hunks.last, file.after != nil, file.before != nil, review.source.repoRoot != nil {
                gap(file.id + "-end", last.start + last.count, nil, shift: last.start + last.count - last.oldStart - last.oldCount)
            }
        }
    }
    private func half(_ content: some View) -> some View {
        content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).background(.background)
    }
    private var blank: some View {
        Color.primary.opacity(0.035).frame(maxWidth: .infinity, minHeight: size + 7, maxHeight: .infinity).background(.background)
    }
    /// A diff row that scrolling and drag selection can find.
    private func tracked(_ row: Row, _ hunk: Hunk) -> some View {
        line(row, hunk)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("diffRows")) } action: {
                frames.bounds[row.id] = $0
            }
            .onDisappear { frames.bounds[row.id] = nil }
            .id(row.id)
    }
    /// Threads, the composer and drafts anchored to a row.
    @ViewBuilder private func attachments(_ row: Row) -> some View {
                        if review.commit == nil {
                            ForEach(review.threads.filter { $0.path == file.path && $0.matches(row) }) { thread in
                                Discussion(review: review, thread: thread, inline: true)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.leading, 55).padding(.trailing, 12).padding(.vertical, 7)
                                    .background(.background)
                            }
                            if let note = review.composer, note.anchor.fileId == file.id, note.anchor.lineId == row.id {
                                ComposerCard(review: review, note: note)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.leading, 55).padding(.trailing, 12).padding(.vertical, 7)
                                    .background(.background)
                            }
                            ForEach(review.draft.comments.filter { $0.anchor.path == file.path && $0.anchor.lineId == row.id && $0.id != review.composer?.id }) { note in
                                Button { review.composer = note } label: {
                                    HStack {
                                        Icon("bubble.left")
                                        Text(note.severity.capitalized).bold()
                                        Text(note.anchor.label).codeFont(11).foregroundStyle(.secondary)
                                        Text(note.body).multilineTextAlignment(.leading)
                                        Spacer()
                                    }.padding(12).background(.blue.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                                }.buttonStyle(.hover(radius: 8)).padding(8).background(.background)
                            }
                        }
    }
    private func scopeLabel(_ scope: String) -> some View {
        Text(scope).codeFont(10).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 54).padding(.vertical, 2).background(.background)
    }
    /// `scope` names the function around the lines below the bar. It sits above the lines expanded
    /// toward the next change, because those lines are inside that function too.
    /// `shift` is how far new line numbers run ahead of old ones here, for the old side of a side-by-side view.
    @ViewBuilder func gap(_ key: String, _ from: Int, _ until: Int?, scope: String? = nil, shift: Int = 0) -> some View {
        let context = review.expanded[key]
        // Unknown until the file is read, when the gap runs to the end of the file.
        let hidden = context?.hidden ?? until.map { $0 - from }
        let first = max(1, from)
        if let rows = context?.top { ForEach(rows) { row in unchanged(row, shift) } }
        HStack(spacing: 14) {
            // Nothing sits above the first gap or below the last one to continue from.
            if hidden != 0, from > 1 { steps(key, first, until, hidden, above: false) }
            if hidden != 0 {
                Button { review.showContext(file, key: key, from: first, until: until) } label: {
                    HStack {
                        Icon("arrow.up.and.down")
                        Text(hidden.map { "\($0) unchanged lines" } ?? "Show remaining context")
                    }.contentShape(Rectangle())
                }.help("Show all unchanged lines")
            }
            if hidden != 0, until != nil { steps(key, first, until, hidden, above: true) }
            if context != nil {
                Button { review.expanded[key] = nil } label: {
                    HStack {
                        Icon("arrow.down.and.line.horizontal.and.arrow.up")
                        Text("Hide context")
                    }.contentShape(Rectangle())
                }
            }
        }.uiFont(size: 10).frame(maxWidth: .infinity).padding(.vertical, 2)
            .buttonStyle(.hover(radius: 4)).disabled(review.source.repoRoot == nil || file.after == nil)
            .foregroundStyle(.secondary).background(.background)
        if let scope { scopeLabel(scope) }
        if let rows = context?.bottom { ForEach(rows) { row in unchanged(row, shift) } }
    }
    /// A line shown from outside the diff: once in a unified view, on both sides side by side.
    @ViewBuilder private func unchanged(_ row: Row, _ shift: Int) -> some View {
        if sideBySide {
            HStack(alignment: .top, spacing: 0) {
                half(line(row, nil, number: row.number - shift))
                Color.primary.opacity(0.1).frame(width: 1)
                half(line(row, nil))
            }.fixedSize(horizontal: false, vertical: true)
        } else {
            line(row, nil)
        }
    }
    /// Buttons that show 5, 10 or 20 more lines: below the hunk above, or above the hunk below.
    @ViewBuilder private func steps(_ key: String, _ from: Int, _ until: Int?, _ hidden: Int?, above: Bool) -> some View {
        let sizes = [5, 10, 20].filter { size in hidden.map { size < $0 } ?? true }
        if !sizes.isEmpty {
            HStack(spacing: 2) {
                ForEach(sizes, id: \.self) { size in
                    Button { review.showContext(file, key: key, from: from, until: until, count: size, above: above) } label: {
                        HStack(spacing: 1) {
                            Icon(above ? "arrow.up" : "arrow.down")
                            Text(String(size))
                        }.padding(.horizontal, 3).padding(.vertical, 1).contentShape(Rectangle())
                    }.help(above ? "Show \(size) lines above the change below" : "Show \(size) more lines below the change above")
                }
            }
        }
    }
    private func comment(_ row: Row, in hunk: Hunk, end: Row) {
        if row.id == end.id && review.rangeStart == nil && NSEvent.modifierFlags.contains(.shift) {
            review.rangeStart = row
            return
        }
        let start = row.id == end.id ? review.rangeStart : row
        review.rangeStart = nil
        if let start, !hunk.rows.contains(where: { $0.id == start.id }) {
            review.error = "Select lines within one diff hunk."
            return
        }
        review.composer = Note(file: file, hunk: hunk, row: end, start: start)
    }

    private func attach(_ rows: [Row]) {
        pendingRows = []
        review.rangeStart = nil
        review.trail.dismiss()
        space.inspector = true
        review.assistant.attach(path: file.path, rows: rows)
    }

    @ViewBuilder private func gutter(_ row: Row, _ hunk: Hunk?, tint: Color, number shown: Int? = nil) -> some View {
        let interactive = hunk != nil && row.number > 0
        let handle = interactive && (gutterHover == row.id || selection.ends.contains(row.id) || review.rangeStart?.id == row.id
            || pendingRows.first?.id == row.id || pendingRows.last?.id == row.id)
        let side = min(size + 5, 16)
        let number = HStack(spacing: 0) {
            Text(row.number == 0 ? "" : String(shown ?? row.number)).frame(width: 38, alignment: .trailing)
                .foregroundStyle(handle ? Color.blue : palette.paper ? Color.primary.opacity(0.32) : Color.secondary)
            ZStack {
                if handle {
                    Image(systemName: "plus").font(.system(size: side * 0.55, weight: .bold)).foregroundStyle(.white)
                        .frame(width: side, height: side).background(Color.blue, in: RoundedRectangle(cornerRadius: 4))
                } else {
                    Text(row.kind == "deletion" ? "−" : row.kind == "addition" ? "+" : " ").foregroundStyle(tint)
                }
            }.frame(width: 17)
        }.contentShape(Rectangle())
        if let hunk, interactive {
            number.onHover { inside in
                    if inside { gutterHover = row.id } else if gutterHover == row.id { gutterHover = nil }
                }
                .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("diffRows"))
                .updating($selection) { value, selected, _ in
                    var rows = frames.rows(to: value.location.y, in: hunk, from: row, split: sideBySide)
                    if abs(value.location.y - value.startLocation.y) < 5 { rows = [row] }
                    selected = Drag(ids: Set(rows.map(\.id)), ends: Set([rows.first?.id, rows.last?.id].compactMap { $0 }))
                }
                .onEnded { value in
                    var rows = frames.rows(to: value.location.y, in: hunk, from: row, split: sideBySide)
                    // A click can drift a few pixels. Threads and composers are dead zones no row owns, where
                    // the nearest-row lookup can jump past them, so small movements stay on the pressed row.
                    if abs(value.location.y - value.startLocation.y) < 5 { rows = [row] }
                    if NSEvent.modifierFlags.contains(.option) || review.commit != nil {
                        attach(rows)
                    } else if rows.count == 1, NSEvent.modifierFlags.contains(.shift) || review.rangeStart != nil {
                        // Shift-click marks or closes a range, which only a comment uses.
                        comment(row, in: hunk, end: row)
                    } else {
                        pendingRows = rows
                    }
                })
                .popover(isPresented: Binding(get: { pendingRows.last?.id == row.id }, set: {
                    if !$0 { pendingRows = [] }
                })) {
                    HStack(spacing: 14) {
                        Button {
                            attach(pendingRows)
                        } label: { IconLabel("Add to Chat", icon: "bubble.left") }
                        Button {
                            guard let first = pendingRows.first else { return }
                            pendingRows = []
                            comment(first, in: hunk, end: row)
                        } label: { IconLabel("Comment", icon: "plus.bubble") }
                    }.buttonStyle(.hover).padding(12)
                }
                .accessibilityAddTraits(.isButton)
                .accessibilityAction {
                    if review.commit == nil { comment(row, in: hunk, end: row) } else { attach([row]) }
                }
                .help(review.commit == nil ? "Click or drag to comment or add to Chat. Option-click adds to Chat directly." : "Click or drag to add to Chat.")
        } else { number }
    }

    /// `number` replaces the line number, for the old side's copy of an unchanged line.
    private func line(_ row: Row, _ hunk: Hunk?, number: Int? = nil) -> some View {
        let tint: Color = row.kind == "addition" ? Color(red: 0.03, green: 0.82, blue: 0.44) : row.kind == "deletion" ? .red : .clear
        let focused = review.currentHit == row.id
        let selected = selection.ids.contains(row.id) || review.rangeStart?.id == row.id || pendingRows.contains { $0.id == row.id }
        let editable = review.source.editable && row.new != nil && hunk != nil
        return HStack(alignment: .top, spacing: 0) {
            HStack(spacing: 0) {
                gutter(row, hunk, tint: tint, number: number)
            }.frame(minHeight: size + 7).background {
                if file.status == "added" {
                    Color.green.opacity(0.08)
                        .overlay(alignment: .leading) { Color.green.opacity(0.5).frame(width: 2) }
                }
            }.padding(.trailing, 10)
                .contextMenu {
                    if row.number > 0 {
                        Button("Add Line to Chat") { attach([row]) }
                    }
                }
            if review.edit?.id == row.id, hunk != nil {
                TextField("Code", text: $review.replacement, axis: .vertical).textFieldStyle(.plain)
                Button("Cancel") { review.edit = nil }
                Button("Save") { review.saveEdit(file, row) }.keyboardShortcut("s")
            } else {
                Text(Syntax.paint(row.text, palette: palette, changes: review.highlights.words[row.id] ?? [], tint: tint,
                                  links: review.source.repoRoot != nil, mark: review.trail.open ? review.trail.title : nil,
                                  brackets: review.delimiter?.ranges(for: row.id) ?? [], delimiters: row.id))
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background {
                        if palette.paper && row.text.hasPrefix("    ") {
                            IndentGuides(text: row.text, size: size).padding(.vertical, -2)
                        }
                    }
                if editable {
                    Button {
                        review.replacement = row.text
                        review.edit = row
                    } label: { Icon("pencil").foregroundStyle(.secondary) }
                        .buttonStyle(.hover).help("Edit line").opacity(hovered == row.id ? 1 : 0)
                }
            }
        }.codeLine(size: size).padding(.trailing, 8)
            .onHover { inside in
                guard editable else { return }
                if inside { hovered = row.id } else if hovered == row.id { hovered = nil }
            }
            .background(selected ? Color.blue.opacity(0.22) : .clear)
            .background(focused ? Color.yellow.opacity(0.32) : file.status == "added" ? .clear : tint.opacity(review.highlights.words[row.id] == nil ? 0.09 : 0.05))
            .background(.background)
    }
}

/// The tests a test file's diff touches, shown in place of its code until you ask for the code.
private struct TestSummary: View {
    let tests: [TestCase]
    let open: (TestCase) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(tests.enumerated()), id: \.element.id) { index, test in
                Button { open(test) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(test.status == .added ? "+" : test.status == .removed ? "−" : "~").codeFont(11)
                            .foregroundStyle(test.status == .added ? Color.green : test.status == .removed ? .red : .orange)
                            .frame(width: 10)
                        Text("Test \(index + 1)").foregroundStyle(.secondary)
                        Text(test.name).fontWeight(.medium).strikethrough(test.status == .removed)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }.padding(.horizontal, 12).padding(.vertical, 5).contentShape(Rectangle())
                }.buttonStyle(.hover(radius: 0))
                    .help(test.status == .added ? "Added test. Click to show its code" : test.status == .removed ? "Removed test. Click to show its code" : "Changed test. Click to show its code")
            }
        }.uiFont(size: 11).padding(.vertical, 4).frame(maxWidth: .infinity, alignment: .leading).background(.background)
    }
}
