import DiffdeskCore
import SwiftUI

package struct StackTimeline: View {
    let pulls: [Pull]
    let current: String?
    let refresh: (() -> Void)?
    let copy: (() -> Void)?
    let open: (Pull) -> Void

    package init(_ pulls: [Pull], current: String?, refresh: (() -> Void)? = nil, copy: (() -> Void)? = nil, open: @escaping (Pull) -> Void) {
        self.pulls = pulls
        self.current = current
        self.refresh = refresh
        self.copy = copy
        self.open = open
    }

    package var body: some View {
        let authors = Set(pulls.map { $0.author?.login })
        let sharedAuthor = authors.count == 1 ? pulls.first?.author?.login : nil
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Stack").codeFont(13, bold: true)
                Spacer()
                if let index = pulls.firstIndex(where: { $0.url == current }) {
                    Text(verbatim: "\(index + 1) of \(pulls.count)").foregroundStyle(.secondary)
                }
                if let copy {
                    Button(action: copy) { Icon("link") }
                        .buttonStyle(.hover).help("Copy stack as links")
                }
                if let refresh {
                    Button(action: refresh) { Icon("arrow.clockwise") }
                        .buttonStyle(.hover).help("Refresh stack")
                }
            }.padding(.horizontal, 8)
            if let base = pulls.first {
                Text([base.repo.split(separator: "/").last.map(String.init), sharedAuthor, base.baseRefName]
                    .compactMap { $0 }.joined(separator: " · "))
                    .foregroundStyle(.secondary).lineLimit(1).padding(.horizontal, 8).padding(.top, 4).padding(.bottom, 10)
            }
            ForEach(Array(pulls.enumerated()), id: \.element.url) { index, pull in
                let parent = pulls.firstIndex { $0.headRefName == pull.baseRefName }
                let connected = index > 0 && parent == index - 1
                if let parent, !connected {
                    Text(verbatim: "Based on #\(pulls[parent].number)")
                        .foregroundStyle(.secondary).padding(.leading, 28).padding(.vertical, 5)
                }
                StackStep(pull: pull, active: pull.url == current, showAuthor: sharedAuthor == nil,
                          above: connected, below: index + 1 < pulls.count && pulls[index + 1].baseRefName == pull.headRefName) {
                    open(pull)
                }.id(pull.url).accessibilityHint("Go to PR \(index + 1) in the stack")
            }
        }.codeFont(11)
    }
}

private struct StackStep: View {
    let pull: Pull
    let active, showAuthor, above, below: Bool
    let open: () -> Void
    @State private var hovered = false

    /// The review state. The pull request on screen shows it too, as a filled dot, and so does a draft,
    /// so an approval is visible wherever it lands.
    private var color: Color {
        switch pull.verdict {
        case "APPROVED": return .green
        case "CHANGES_REQUESTED": return .orange
        default: return active ? .primary : .secondary
        }
    }

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 4) {
                Text(pull.displayTitle).codeFont(12, bold: active).lineLimit(2).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 4) {
                    Text(verbatim: "#\(pull.number)").fixedSize().padding(.trailing, 4)
                    if let added = pull.additions, let removed = pull.deletions {
                        Text(verbatim: "+\(added)").foregroundStyle(.green).fixedSize()
                        Text(verbatim: "−\(removed)").foregroundStyle(.red).fixedSize()
                    }
                    if showAuthor, let author = pull.author?.login { Text("· \(author)") }
                }.lineLimit(1).codeFont(10.5).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 28).padding(.trailing, 8).padding(.vertical, 7)
                .overlay(alignment: .leading) {
                    VStack(spacing: 0) {
                        Rectangle().fill(above ? Color.secondary.opacity(0.35) : .clear).frame(width: 1, height: 10)
                        Circle().fill(active ? color : .clear).overlay(Circle().strokeBorder(color, lineWidth: 1.3))
                            .frame(width: 9, height: 9)
                        Rectangle().fill(below ? Color.secondary.opacity(0.35) : .clear).frame(width: 1)
                    }.frame(width: 28)
                }
                .background(.primary.opacity(hovered ? 0.05 : 0), in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hovered = $0 }
            .accessibilityAddTraits(active ? .isSelected : [])
            .help("#\(pull.number) \(pull.title)\n\(pull.group) · \(pull.headRefName) → \(pull.baseRefName)")
    }
}
