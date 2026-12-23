import DiffdeskCore
import SwiftUI

package struct SidebarSection: View {
    let title: String
    let icon: String?
    let count: Int
    @Binding var collapsed: Bool
    @State private var hovered = false

    /// Without an icon, the header is a plain label followed by its count and a chevron.
    package init(_ title: String, icon: String? = nil, count: Int, collapsed: Binding<Bool>) {
        self.title = title
        self.icon = icon
        self.count = count
        _collapsed = collapsed
    }

    package var body: some View {
        Button { collapsed.toggle() } label: {
            HStack(spacing: 6) {
                if let icon {
                    Icon(collapsed ? "chevron.right" : hovered ? "chevron.down" : icon)
                        .frame(width: 18)
                }
                Text(title).lineLimit(1)
                Text(String(count)).monospacedDigit().foregroundStyle(.tertiary)
                if icon == nil {
                    Icon(collapsed ? "chevron.right" : "chevron.down")
                        .fontWeight(.bold).foregroundStyle(.tertiary)
                }
                Spacer(minLength: 0)
            }.uiFont(size: 12).foregroundStyle(.secondary)
                .padding(.horizontal, icon == nil ? 8 : 7).frame(height: 26).contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hovered = $0 }
            .accessibilityValue(collapsed ? "Collapsed" : "Expanded")
    }
}

/// The small author heading inside a sidebar section, grouping the pull requests they asked you to review.
package struct AuthorSubtitle: View {
    let author: String
    let count: Int
    package init(_ author: String, count: Int) {
        self.author = author
        self.count = count
    }
    package var body: some View {
        HStack(spacing: 4) {
            Text(author).fontWeight(.medium)
            Text(String(count)).monospacedDigit().foregroundStyle(.tertiary)
        }.uiFont(size: 11).foregroundStyle(.secondary)
            .padding(.leading, 28).padding(.top, 5).padding(.bottom, 1)
    }
}

package struct SidebarRow: View {
    let title, icon, status: String
    let tint: Color
    let detail: String?
    let selected: Bool
    let open: () -> Void
    @State private var hovered = false

    package init(title: String, icon: String, status: String, tint: Color = .secondary,
                 detail: String? = nil, selected: Bool, open: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.status = status
        self.tint = tint
        self.detail = detail
        self.selected = selected
        self.open = open
    }

    package var body: some View {
        Button(action: open) {
            HStack(alignment: .top, spacing: 6) {
                Circle().fill(selected ? Color.blue : .primary.opacity(0.22))
                    .frame(width: selected ? 6 : 3, height: selected ? 6 : 3)
                    .frame(width: 18, height: 15)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).uiFont(size: 13).foregroundStyle(.primary)
                    HStack(spacing: 5) {
                        Icon(icon)
                        Text(status).foregroundStyle(tint)
                        if let detail {
                            Text("·")
                            Text(detail)
                        }
                    }.uiFont(size: 11.5).foregroundStyle(.secondary)
                }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            }.padding(.horizontal, 7).padding(.vertical, 5)
                .background(.primary.opacity(selected ? 0.075 : hovered ? 0.045 : 0), in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help(title).onHover { hovered = $0 }
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// "22m", "21h", "2d", "4w", "5mo" or "2y".
    package static func shortAge(_ raw: String?, now: Date = .now) -> String? {
        guard let raw, let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: raw.contains(".")).parse(raw) else { return nil }
        let minutes = max(0, Int(now.timeIntervalSince(date) / 60))
        if minutes < 60 { return "\(minutes)m" }
        if minutes < 24 * 60 { return "\(minutes / 60)h" }
        let days = minutes / (24 * 60)
        if days < 7 { return "\(days)d" }
        if days < 56 { return "\(days / 7)w" }
        if days < 365 { return "\(days / 30)mo" }
        return "\(days / 365)y"
    }

    package static func age(_ raw: String?) -> String? {
        guard let raw, let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: raw.contains(".")).parse(raw) else { return nil }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: .now)
    }
}

/// A pull request: two nodes on the base branch and one on the head, joined by an arrow.
package struct PullGlyph: Shape {
    package init() {}
    package func path(in rect: CGRect) -> Path {
        let unit = min(rect.width, rect.height) / 16
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * unit, y: rect.minY + y * unit) }
        var path = Path()
        for origin in [point(2, 1.5), point(2, 10.5), point(10, 10.5)] {
            path.addEllipse(in: CGRect(origin: origin, size: CGSize(width: 4 * unit, height: 4 * unit)))
        }
        path.move(to: point(4, 5.5))
        path.addLine(to: point(4, 10.5))
        path.move(to: point(12, 10.5))
        path.addLine(to: point(12, 6))
        path.addQuadCurve(to: point(9.5, 3.5), control: point(12, 3.5))
        path.move(to: point(10.8, 1.7))
        path.addLine(to: point(9, 3.5))
        path.addLine(to: point(10.8, 5.3))
        return path
    }
}

package struct PullRow: View {
    let pull: Pull
    let checks: String?
    let selected: Bool
    let open: () -> Void
    @State private var hovered = false

    package init(pull: Pull, checks: String? = nil, selected: Bool, open: @escaping () -> Void) {
        self.pull = pull
        self.checks = checks
        self.selected = selected
        self.open = open
    }

    package var body: some View {
        let title = pull.title
        let split = title.prefixMatch(of: #/^[a-z]+(?:\([^)]+\))?!?/#).flatMap { match in
            title[match.range.upperBound...].hasPrefix(":") ? match.range.upperBound : nil
        } ?? title.startIndex
        let subject = title[split...].drop { $0 == ":" }
        let tint: Color = pull.state == "MERGED" ? .purple : pull.state == "CLOSED" ? .red : pull.isDraft ? .secondary : .green
        return Button(action: open) {
            HStack(spacing: 7) {
                PullGlyph().stroke(tint, style: StrokeStyle(lineWidth: 1.3, lineCap: .round, lineJoin: .round,
                                                           dash: pull.isDraft && pull.state == "OPEN" ? [1.6, 1.8] : []))
                    .iconSized()
                (Text(title[..<split]).foregroundStyle(.secondary) + Text(subject).foregroundStyle(.primary))
                    .lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 4)
                if hovered { Text(verbatim: "#\(pull.number)").codeFont(10).foregroundStyle(.secondary).fixedSize() }
                Group {
                    switch checks {
                    case "SUCCESS": Icon("checkmark.circle.fill").foregroundStyle(.green).help("Checks passed")
                    case "FAILURE", "ERROR": Icon("xmark.circle.fill").foregroundStyle(.red).help("Checks failed")
                    case .some: Icon("circle.dotted").foregroundStyle(.orange).help("Checks running")
                    case nil: Color.clear
                    }
                }.iconSized()
                Text(SidebarRow.shortAge(pull.updatedAt) ?? "").foregroundStyle(.secondary).monospacedDigit()
                    .frame(minWidth: 24, alignment: .trailing)
            }.uiFont(size: 12).padding(.horizontal, 8).frame(height: 26)
                .background(.primary.opacity(selected ? 0.075 : hovered ? 0.04 : 0), in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help("#\(pull.number) \(pull.title)").onHover { hovered = $0 }
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
