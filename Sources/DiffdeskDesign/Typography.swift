import CoreText
import SwiftUI

package func registerDiffdeskFonts() {
    let resources = Bundle.main.url(forResource: "NativeDiffdesk_DiffdeskDesign", withExtension: "bundle")
        .flatMap(Bundle.init(url:)) ?? Bundle.module
    for url in resources.urls(forResourcesWithExtension: "ttf", subdirectory: "Fonts") ?? [] {
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }
}

/// The one interface typeface. Code uses Geist Mono.
package enum InterfaceFont: String {
    case inter = "Inter"

    package static let defaultFamily = InterfaceFont.inter

    package func font(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .custom(NSFont(name: rawValue, size: 12)?.fontName ?? "Inter-Regular", fixedSize: size).weight(weight)
    }
}

private struct InterfaceFontKey: EnvironmentKey {
    static let defaultValue = InterfaceFont.defaultFamily
}

private struct InterfaceSizeKey: EnvironmentKey {
    static let defaultValue: CGFloat? = nil
}

extension EnvironmentValues {
    package var interfaceSize: CGFloat? {
        get { self[InterfaceSizeKey.self] }
        set { self[InterfaceSizeKey.self] = newValue }
    }

    package var interfaceFont: InterfaceFont {
        get { self[InterfaceFontKey.self] }
        set { self[InterfaceFontKey.self] = newValue }
    }
}

private struct CodeStyle: ViewModifier {
    @Environment(\.interfaceSize) var interfaceSize
    let size: CGFloat
    let bold: Bool

    func body(content: Content) -> some View {
        content.font(.code(interfaceSize ?? size, bold: bold))
    }
}

private struct InterfaceStyle: ViewModifier {
    @Environment(\.interfaceFont) var family
    @Environment(\.interfaceSize) var interfaceSize
    let size: CGFloat
    let weight: Font.Weight
    func body(content: Content) -> some View {
        content.font(family.font(size: interfaceSize ?? size, weight: weight))
    }
}

extension Font {
    private static let regularCodeFace = NSFont(name: "GeistMono-Regular", size: 12)?.fontName ?? "GeistMono-Regular"
    private static let boldCodeFace = NSFont(name: "GeistMono-SemiBold", size: 12)?.fontName ?? "GeistMono-SemiBold"

    package static func code(_ size: CGFloat, bold: Bool = false) -> Font {
        .custom(bold ? boldCodeFace : regularCodeFace, fixedSize: size)
    }
}

extension View {
    package func codeFont(_ size: CGFloat, bold: Bool = false) -> some View {
        modifier(CodeStyle(size: size, bold: bold))
    }

    package func uiFont(size: CGFloat, weight: Font.Weight = .regular) -> some View {
        modifier(InterfaceStyle(size: size, weight: weight))
    }

    package func codeLine(size: CGFloat) -> some View {
        font(.code(size)).lineSpacing(4).frame(minHeight: size + 7)
    }
}
