import AppKit
import DiffdeskDesign
import SwiftUI

// `--snapshot <component-raw-name> <output.png>` renders a specimen offscreen and exits,
// so component screenshots need no screen recording permission.
if let flag = CommandLine.arguments.firstIndex(of: "--snapshot"), CommandLine.arguments.count > flag + 2 {
    let name = CommandLine.arguments[flag + 1], output = CommandLine.arguments[flag + 2]
    guard let component = Component(rawValue: name) else {
        print("Unknown component \(name). Use one of: \(Component.allCases.map(\.rawValue).joined(separator: ", "))")
        exit(1)
    }
    Task { @MainActor in snapshot(component, output: output) }
    dispatchMain()
} else {
    DesignCatalog.main()
}

@MainActor func snapshot(_ component: Component, output: String) -> Never {
    _ = NSApplication.shared
    registerDiffdeskFonts()
    let content = Specimen(component: component).padding(12).frame(width: 394)
        .background(.white).environment(\.colorScheme, .light)
    let renderer = ImageRenderer(content: content)
    renderer.scale = 2
    guard let image = renderer.nsImage,
          let tiff = image.tiffRepresentation,
          let bitmap = NSBitmapImageRep(data: tiff),
          let png = bitmap.representation(using: .png, properties: [:]) else {
        print("Failed to render \(component.rawValue)")
        exit(1)
    }
    do {
        try png.write(to: URL(filePath: output))
        print("Wrote \(output)")
        exit(0)
    } catch {
        print("Failed to write \(output): \(error.localizedDescription)")
        exit(1)
    }
}
