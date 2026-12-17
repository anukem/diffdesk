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
    }
}

package struct FileHeader: View {
    let file: Change
    @Binding var folded: Bool
    @Binding var reviewed: Bool

    package init(file: Change, folded: Binding<Bool>, reviewed: Binding<Bool>) {
        self.file = file
        _folded = folded
        _reviewed = reviewed
    }
    package var body: some View {
        HStack(spacing: 10) {
            Button {
                folded.toggle()
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: folded ? "chevron.right" : "chevron.down")
                    Text(file.name).fontWeight(.semibold).layoutPriority(1)
                    Text((file.path as NSString).deletingLastPathComponent).foregroundStyle(.secondary).truncationMode(.middle)
                    if file.status == "added" {
                        Text("New file").padding(.horizontal, 6).padding(.vertical, 3)
                            .background(.primary.opacity(0.05), in: Capsule())
                    }
                    if file.status == "renamed" { Text("from \(file.before ?? "")").foregroundStyle(.secondary) }
                    Spacer()
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).lineLimit(1).help(file.path)
            Delta(added: file.added, removed: file.removed)
            Toggle("Reviewed", isOn: $reviewed)
                .toggleStyle(.checkbox).controlSize(.small)
        }.uiFont(size: 11).padding(.horizontal, 12).frame(minHeight: 26)
            .background(.primary.opacity(0.018)).background(.background)
            .overlay(alignment: .bottom) { Divider().opacity(0.55) }
    }
}
