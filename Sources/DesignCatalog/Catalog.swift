import DiffdeskDesign
import SwiftUI

@main
struct DesignCatalog: App {
    init() { registerDiffdeskFonts() }

    var body: some Scene {
        Window("Diffdesk Design", id: "catalog") {
            Catalog().frame(minWidth: 760, minHeight: 530)
        }.defaultSize(width: 1080, height: 760)
    }
}

enum Component: String, CaseIterable, Identifiable {
    case sidebar = "Review sidebar"
    case stack = "Stack timeline"
    case rules = "Design rules"
    case typography = "Typography", colors = "Syntax themes", tabs = "Tab pills"
    case delta = "Change counts", file = "File header", discussion = "Review thread", markdown = "Description"
    case list = "Ticket list", ticket = "Ticket detail"
    var id: String { rawValue }
    var source: String {
        switch self {
        case .sidebar: "Sidebar"
        case .stack: "StackTimeline"
        case .rules: "DesignRules"
        case .typography: "Typography"
        case .colors: "Appearance"
        case .tabs, .delta, .file: "Controls"
        case .discussion: "Discussion"
        case .markdown: "Markdown"
        case .list, .ticket: "Tickets"
        }
    }
}

struct Catalog: View {
    @State private var selected: Component? = .rules
    @State private var query = ""
    @State private var appearance = "Light"
    @State private var width = 0
    @State private var reset = UUID()
    private var component: Component { selected ?? .typography }

    var body: some View {
        NavigationSplitView {
            List(selection: $selected) {
                section("Foundations", [.rules, .typography, .colors])
                section("Review", [.sidebar, .stack, .tabs, .delta, .file, .discussion, .markdown])
                section("Linear", [.list, .ticket])
            }.searchable(text: $query, placement: .sidebar, prompt: "Find a component")
                .navigationSplitViewColumnWidth(min: 170, ideal: 200, max: 260)
        } detail: {
            VStack(spacing: 0) {
                HStack {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(component.rawValue).uiFont(size: 19, weight: .semibold)
                        Text(component == .rules ? "DesignCatalog / DesignRules.md" : "DiffdeskDesign / \(component.source).swift")
                            .font(.code(10)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Picker("Preview width", selection: $width) {
                        Text("Fit").tag(0)
                        Text("256 pt").tag(256)
                        Text("420 pt").tag(420)
                        Text("720 pt").tag(720)
                    }.labelsHidden().fixedSize()
                    Button { reset = UUID() } label: { Image(systemName: "arrow.counterclockwise") }
                        .help("Reset component state")
                }.padding(20)
                Divider()
                GeometryReader { geometry in
                    let modes = appearance == "Both" ? ["Light", "Dark"] : [appearance]
                    let available = geometry.size.width - 48
                    let fit = modes.count == 2 ? max(300, (available - 20) / 2) : available
                    let size = width == 0 ? min(780, fit) : CGFloat(width)
                    let layout = size * 2 + 20 <= available
                        ? AnyLayout(HStackLayout(alignment: .top, spacing: 20))
                        : AnyLayout(VStackLayout(spacing: 24))
                    ScrollView([.horizontal, .vertical]) {
                        layout {
                            ForEach(modes, id: \.self) { mode in
                                VStack(spacing: 9) {
                                    HStack {
                                        Text(mode).uiFont(size: 11, weight: .medium)
                                        Spacer()
                                        Text("\(Int(size)) pt").font(.code(10))
                                    }.foregroundStyle(.secondary)
                                    Specimen(component: component)
                                        .environment(\.interfaceSize, [.rules, .typography].contains(component) ? nil : 8)
                                        .id(component)
                                        .padding(16).frame(width: size, alignment: .leading)
                                        .background(Color(white: mode == "Dark" ? 0.115 : 0.976))
                                        .clipShape(RoundedRectangle(cornerRadius: 12))
                                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.08)))
                                        .environment(\.colorScheme, mode == "Dark" ? .dark : .light)
                                }.frame(width: size)
                            }
                        }.id(reset).padding(24).frame(minWidth: geometry.size.width)
                    }.background(.quaternary.opacity(0.35))
                }
            }
        }.uiFont(size: 12)
            .toolbar {
                Picker("Appearance", selection: $appearance) {
                    ForEach(["Light", "Dark", "Both"], id: \.self) { Text($0) }
                }.pickerStyle(.segmented).labelsHidden()
            }
    }

    @ViewBuilder private func section(_ name: String, _ items: [Component]) -> some View {
        let visible = items.filter { query.isEmpty || $0.rawValue.localizedCaseInsensitiveContains(query) }
        if !visible.isEmpty {
            Section(name) {
                ForEach(visible) { item in Text(item.rawValue).tag(item) }
            }
        }
    }
}
