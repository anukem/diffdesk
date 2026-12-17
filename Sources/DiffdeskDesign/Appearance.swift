import SwiftUI

package enum SyntaxTheme: String, CaseIterable {
    case paper = "Paper"
    case classic = "Classic"
    case tide = "Tide"
    case ember = "Ember"
    case graphite = "Graphite"

    package func palette(dark: Bool) -> CodePalette {
        switch (self, dark) {
        case (.paper, false): CodePalette(0xff181e, 0x153f84, 0x232323, 0x232323, 0x0066e6, 0x787878, paper: true)
        case (.paper, true): CodePalette(0xff8188, 0x9ebff5, 0xe7e7e7, 0xe7e7e7, 0x75b6ff, 0xa1a1a1, paper: true)
        case (.classic, false): CodePalette(0x9635b8, 0xb4373d, 0x1662ba, 0x087d83, 0x99600a, 0x697381)
        case (.classic, true): CodePalette(0xe7a0ff, 0xffac99, 0x94bcff, 0x73ded9, 0xffca7b, 0x9da7b4)
        case (.tide, false): CodePalette(0x075ba4, 0x15754f, 0x6149ad, 0x007583, 0xaf4b12, 0x647c80)
        case (.tide, true): CodePalette(0x84caff, 0x9adfa2, 0xc6aeff, 0x67e5df, 0xffbc87, 0x95afba)
        case (.ember, false): CodePalette(0xb23819, 0x786011, 0x9a3067, 0x6448a3, 0x096864, 0x806d65)
        case (.ember, true): CodePalette(0xff986b, 0xf6d282, 0xffa9ce, 0xcab4ff, 0x8ae2c8, 0xb5a39a)
        case (.graphite, false): CodePalette(0x23262d, 0x555c6a, 0x3b4351, 0x272f3e, 0x4d5666, 0x717888)
        case (.graphite, true): CodePalette(0xffffff, 0xc7ced9, 0xe2e7ef, 0xeaeef6, 0xbdc5d0, 0x99a1af)
        }
    }
}

package struct CodePalette {
    package let keyword, string, type, function, number, comment: Color
    package let paper: Bool

    init(_ keyword: Int, _ string: Int, _ type: Int, _ function: Int, _ number: Int, _ comment: Int, paper: Bool = false) {
        self.paper = paper
        func rgb(_ hex: Int) -> Color {
            Color(red: Double(hex >> 16) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255)
        }
        self.keyword = rgb(keyword)
        self.string = rgb(string)
        self.type = rgb(type)
        self.function = rgb(function)
        self.number = rgb(number)
        self.comment = rgb(comment)
    }
}

package struct IndentGuides: View {
    let text: String
    let size: CGFloat
    package init(text: String, size: CGFloat) {
        self.text = text
        self.size = size
    }
    package var body: some View {
        Canvas { context, bounds in
            let levels = min(40, text.prefix(while: { $0 == " " }).count / 4)
            for level in 0..<levels {
                let x = CGFloat(level) * size * 2.4
                context.fill(Path(CGRect(x: x, y: 0, width: 0.75, height: bounds.height)),
                             with: .color(.primary.opacity(0.1)))
            }
        }.allowsHitTesting(false)
    }
}

private enum PaletteKey: EnvironmentKey {
    static let defaultValue = SyntaxTheme.paper.palette(dark: false)
}

extension EnvironmentValues {
    package var codePalette: CodePalette {
        get { self[PaletteKey.self] }
        set { self[PaletteKey.self] = newValue }
    }
}

package struct ThemePicker: View {
    package init() {}
    @AppStorage("syntaxTheme") private var theme = SyntaxTheme.paper
    @AppStorage("night") private var night = false

    package var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Dark mode", isOn: $night).toggleStyle(.switch).controlSize(.small)
            Divider()
            Text("Syntax highlighting").uiFont(size: 13, weight: .semibold)
            ForEach(SyntaxTheme.allCases, id: \.self) { option in
                Button {
                    theme = option
                } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(option.rawValue).fontWeight(.medium)
                            Spacer()
                            if theme == option { Image(systemName: "checkmark").foregroundStyle(.blue) }
                        }
                        Text(Syntax.paint("let user = User(\"Alex\", 42)", palette: option.palette(dark: night)))
                            .codeFont(12)
                    }.padding(9).background(.background, in: RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(theme == option ? Color.blue : .primary.opacity(0.12)))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(theme == option ? .isSelected : [])
            }
        }.padding(14).frame(width: 268)
    }
}
