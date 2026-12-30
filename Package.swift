// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "NativeDiffdesk",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "diffdesk", targets: ["Launcher"])],
    targets: [
        .target(name: "DiffdeskCore"),
        .executableTarget(name: "Launcher", dependencies: ["DiffdeskCore"]),
        .target(name: "DiffdeskDesign", dependencies: ["DiffdeskCore"], resources: [.copy("Fonts")]),
        .target(name: "DiffdeskAppCore", dependencies: ["DiffdeskCore", "DiffdeskDesign"], path: "Sources/DiffdeskApp"),
        .executableTarget(name: "DiffdeskApp", dependencies: ["DiffdeskAppCore"], path: "Sources/DiffdeskAppMain"),
        .executableTarget(name: "DesignCatalog", dependencies: ["DiffdeskCore", "DiffdeskDesign"],
                          resources: [.copy("DesignRules.md")]),
        .executableTarget(name: "CoreTests", dependencies: ["DiffdeskCore", "DiffdeskDesign", "DiffdeskAppCore"], path: "Tests/CoreTests")
    ]
)
