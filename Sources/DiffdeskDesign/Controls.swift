import DiffdeskCore
import SwiftUI

package struct Delta: View {
    let added, removed: Int
    package init(added: Int, removed: Int) {
        self.added = added
        self.removed = removed
    }
    package var body: some View {
        HStack(spacing: 5) {
            if added > 0 || removed == 0 { Text(verbatim: "+\(added)").foregroundStyle(.green) }
            if removed > 0 { Text(verbatim: "−\(removed)").foregroundStyle(.red) }
        }.codeFont(10)
    }
}

package struct ReviewTabStyle: ButtonStyle {
    let selected: Bool
    let bordered: Bool
    package init(selected: Bool, bordered: Bool = true) {
        self.selected = selected
        self.bordered = bordered
    }

    package func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .uiFont(size: 10, weight: .medium)
            .foregroundStyle(Color.primary.opacity(selected ? 0.92 : 0.68))
            .padding(.horizontal, 7)
            .frame(minHeight: 20)
            .background {
                Capsule()
                    .fill(bordered ? Color(nsColor: .textBackgroundColor) : .clear)
                    .overlay(Capsule().fill(Color.primary.opacity(configuration.isPressed ? 0.13 : selected ? 0.075 : 0)))
                    .overlay {
                        if bordered { Capsule().strokeBorder(Color.primary.opacity(selected ? 0.08 : 0.16), lineWidth: 0.8) }
                    }
            }
            .contentShape(Capsule())
            .hoverHighlight(radius: 10, inset: 0)
    }
}

package struct FileHeader: View {
    let file: Change
    @Binding var folded: Bool
    @Binding var reviewed: Bool
    /// For a test file with a test summary: whether it shows code instead.
    let code: Binding<Bool>?
    /// Whether the file's change is different from the one you marked reviewed.
    let changed: Bool

    package init(file: Change, folded: Binding<Bool>, reviewed: Binding<Bool>, code: Binding<Bool>? = nil, changed: Bool = false) {
        self.file = file
        _folded = folded
        _reviewed = reviewed
        self.code = code
        self.changed = changed
    }
    package var body: some View {
        HStack(spacing: 10) {
            Button {
                folded.toggle()
            } label: {
                HStack(spacing: 7) {
                    Icon(folded ? "chevron.right" : "chevron.down")
                    Text(file.name).fontWeight(.semibold).layoutPriority(1)
                    Text((file.path as NSString).deletingLastPathComponent).foregroundStyle(.secondary).truncationMode(.middle)
                    if file.status == "added" {
                        Text("New file").padding(.horizontal, 6).padding(.vertical, 3)
                            .background(.primary.opacity(0.05), in: Capsule())
                    }
                    if file.status == "renamed" { Text("from \(file.before ?? "")").foregroundStyle(.secondary) }
                    if changed {
                        Text("Changed since review").foregroundStyle(.orange).padding(.horizontal, 6).padding(.vertical, 3)
                            .background(.orange.opacity(0.12), in: Capsule())
                            .help("You marked this file reviewed at earlier commits. Its change is different now.")
                    }
                    Spacer()
                }.contentShape(Rectangle())
            }.buttonStyle(.hover).lineLimit(1).help(file.path)
            Delta(added: file.added, removed: file.removed)
            if let code {
                HStack(spacing: 0) {
                    ForEach([false, true], id: \.self) { value in
                        let selected = code.wrappedValue == value && !folded
                        Button(value ? "Code" : "Tests") { code.wrappedValue = value }
                            .buttonStyle(.plain).fontWeight(selected ? .medium : .regular)
                            .foregroundStyle(Color.primary.opacity(selected ? 0.92 : 0.6))
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(.background.opacity(selected ? 1 : 0), in: RoundedRectangle(cornerRadius: 4))
                            .shadow(color: .black.opacity(selected ? 0.1 : 0), radius: 1, y: 0.5)
                            .contentShape(Rectangle())
                            .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }.padding(1.5).background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 5))
            }
            CompactToggle("Reviewed", isOn: $reviewed)
        }.uiFont(size: 11).padding(.horizontal, 12).frame(minHeight: 26)
            .background(.primary.opacity(0.018)).background(.background)
            .overlay(alignment: .bottom) { Divider().opacity(0.55) }
    }
}

/// Tints a control while the pointer is over it, so it reads as clickable.
package struct HoverHighlight: ViewModifier {
    var radius: CGFloat = 5
    var inset: CGFloat = 4
    var tint = Color.primary
    var strength = 1.0
    var pressed = false
    var dimsDisabled = false
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled

    package func body(content: Content) -> some View {
        content
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(tint.opacity(!enabled ? 0 : strength * (pressed ? 0.13 : hovered ? 0.07 : 0)))
                    .padding(-inset).allowsHitTesting(false)
            }
            .opacity(dimsDisabled && !enabled ? 0.4 : 1)
            .onHover { hovered = $0 }
            .animation(.easeOut(duration: 0.1), value: hovered)
    }
}

/// A plain button that highlights on hover and darkens while pressed.
package struct HoverButtonStyle: ButtonStyle {
    var radius: CGFloat = 5
    var inset: CGFloat = 4
    var tint = Color.primary
    var strength = 1.0

    package func makeBody(configuration: Configuration) -> some View {
        // The highlight reaches past the label, so the click target does too. Without this, a small icon
        // lights up a pill that mostly does not respond.
        configuration.label.contentShape(Rectangle().inset(by: -inset))
            .modifier(HoverHighlight(radius: radius, inset: inset, tint: tint, strength: strength,
                                                    pressed: configuration.isPressed, dimsDisabled: true))
    }
}

package extension ButtonStyle where Self == HoverButtonStyle {
    static var hover: Self { .init() }
    /// For labels that draw their own shape: the highlight matches it instead of extending past it.
    static func hover(radius: CGFloat, tint: Color = .primary, strength: Double = 1) -> Self {
        .init(radius: radius, inset: 0, tint: tint, strength: strength)
    }
}

package extension View {
    func hoverHighlight(radius: CGFloat = 5, inset: CGFloat = 4, tint: Color = .primary, strength: Double = 1) -> some View {
        modifier(HoverHighlight(radius: radius, inset: inset, tint: tint, strength: strength))
    }
}

/// Sizes a square just under the size of the text beside it, so an icon is never bigger than its label.
/// Text here is drawn at `interfaceSize`; pass `text` where the neighbouring text sets its own size.
private struct IconSize: ViewModifier {
    let text: CGFloat?
    @Environment(\.interfaceSize) private var interfaceSize
    func body(content: Content) -> some View {
        let side = (text ?? interfaceSize ?? 11) * 0.95
        content.frame(width: side, height: side)
    }
}

package extension View {
    /// Gives a custom glyph the same box as an `Icon`.
    func iconSized(text: CGFloat? = nil) -> some View { modifier(IconSize(text: text)) }
}

/// A symbol scaled to the text beside it. Every icon in the app uses it, so icons near the same text match.
package struct Icon: View {
    let name: String
    let text: CGFloat?
    package init(_ name: String, text: CGFloat? = nil) {
        self.name = name
        self.text = text
    }
    package var body: some View {
        // Plain strokes fill their whole box and read larger than outlined symbols, so they are drawn smaller.
        let strokes = ["xmark", "plus", "checkmark"].contains(name) || name.hasPrefix("chevron")
        Image(systemName: name).resizable().scaledToFit().scaleEffect(strokes ? 0.75 : 1).iconSized(text: text)
    }
}

/// A checkbox sized to the text beside it. The system checkbox only comes in fixed sizes,
/// which dwarf the app's small text.
package struct CompactToggle: View {
    let title: String
    @Binding var isOn: Bool
    @Environment(\.interfaceSize) private var interfaceSize

    package init(_ title: String, isOn: Binding<Bool>) {
        self.title = title
        _isOn = isOn
    }

    package var body: some View {
        let side = (interfaceSize ?? 11) * 0.95
        Button { isOn.toggle() } label: {
            HStack(spacing: 5) {
                ZStack {
                    if isOn {
                        RoundedRectangle(cornerRadius: side * 0.28, style: .continuous).fill(Color.accentColor)
                        Image(systemName: "checkmark").resizable().scaledToFit()
                            .foregroundStyle(.white).frame(width: side * 0.55, height: side * 0.55)
                    } else {
                        RoundedRectangle(cornerRadius: side * 0.28, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.35), lineWidth: 1)
                    }
                }.frame(width: side, height: side)
                Text(title)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(isOn ? [.isSelected] : [])
    }
}

/// A face in a circle, or initials when the image is missing. Sized relative to the text beside it, like an icon but larger so faces stay recognizable.
package struct Avatar: View {
    @Environment(\.interfaceSize) private var interfaceSize
    let url: URL?
    let initials: String
    let text: CGFloat?
    let tint: Color?
    package init(url: URL? = nil, initials: String, text: CGFloat? = nil, tint: Color? = nil) {
        self.url = url
        self.initials = initials
        self.text = text
        self.tint = tint
    }
    /// How far text under an avatar and name indents to line up with the name, given the usual 7 pt gap.
    package static func indent(text: CGFloat?) -> CGFloat { (text ?? 11) * 1.6 + 7 }

    package var body: some View {
        let side = (text ?? interfaceSize ?? 11) * 1.6
        AsyncImage(url: url) { phase in
            if let image = phase.image {
                image.resizable().scaledToFill()
            } else {
                Text(initials).font(.system(size: max(4, side * 0.42), weight: .medium))
                    .foregroundStyle(tint == nil ? Color.secondary : Color.white)
            }
        }
        .frame(width: side, height: side)
        .background(tint != nil ? AnyShapeStyle(tint!) : AnyShapeStyle(.quaternary), in: Circle())
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(.primary.opacity(0.1), lineWidth: 0.5))
        .accessibilityHidden(true)
    }
}

/// An icon followed by its title.
package struct IconLabel: View {
    let title: String
    let icon: String
    let text: CGFloat?
    package init(_ title: some StringProtocol, icon: String, text: CGFloat? = nil) {
        self.title = String(title)
        self.icon = icon
        self.text = text
    }
    package var body: some View {
        HStack(spacing: 5) {
            Icon(icon, text: text)
            Text(verbatim: title)
        }
    }
}
