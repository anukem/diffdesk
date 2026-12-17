import AppKit
import DiffdeskCore
import DiffdeskDesign
import SwiftUI

@main
enum Diffdesk {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = Delegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class Delegate: NSObject, NSApplicationDelegate {
    var window: NSWindow?
    var review: Review?

    var workspace: Workspace?
    @objc private func quickActions() { showPalette(.actions) }
    @objc private func goToFile() { showPalette(.files) }
    @objc func openSource() { showPalette(.repository) }
    private func showPalette(_ mode: PaletteMode) {
        guard let workspace, window?.attachedSheet == nil, workspace.current.pending == nil else { return }
        workspace.palette = workspace.palette == mode ? nil : mode
    }
    @objc private func zoomIn() { workspace?.zoom(by: 1) }
    @objc private func zoomOut() { workspace?.zoom(by: -1) }
    @objc private func resetZoom() { workspace?.textSize = Workspace.defaultSize }
    @objc private func toggleAppearance() {
        let defaults = UserDefaults.standard
        defaults.set(!defaults.bool(forKey: "night"), forKey: "night")
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            registerDiffdeskFonts()
            guard let id = CommandLine.arguments.dropFirst().last else { throw Failure("Launch with the native diffdesk CLI") }
            let model = try Review(Session.load(id))
            model.overview = CommandLine.arguments.contains("--overview")
            review = model
            let menu = NSMenu()
            func submenu(_ title: String) -> NSMenu {
                let item = menu.addItem(withTitle: title, action: nil, keyEquivalent: "")
                let sub = NSMenu(title: title)
                item.submenu = sub
                return sub
            }
            submenu("Diffdesk").addItem(withTitle: "Quit Diffdesk", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
            let edit = submenu("Edit")
            for (name, key) in [("Undo","z"),("Cut","x"),("Copy","c"),("Paste","v"),("Select All","a")] {
                let action = name == "Select All" ? "selectAll:" : name.lowercased() + ":"
                edit.addItem(withTitle: name, action: Selector(action), keyEquivalent: key)
            }
            let view = submenu("View")
            view.addItem(withTitle: "Quick Actions…", action: #selector(quickActions), keyEquivalent: "k").target = self
            view.addItem(withTitle: "Go to File…", action: #selector(goToFile), keyEquivalent: "p").target = self
            view.addItem(withTitle: "Open Repository File…", action: #selector(openSource), keyEquivalent: "o").target = self
            view.addItem(.separator())
            view.addItem(withTitle: "Zoom In", action: #selector(zoomIn), keyEquivalent: "=").target = self
            let plus = view.addItem(withTitle: "Zoom In", action: #selector(zoomIn), keyEquivalent: "+")
            plus.target = self
            plus.isHidden = true
            plus.allowsKeyEquivalentWhenHidden = true
            view.addItem(withTitle: "Zoom Out", action: #selector(zoomOut), keyEquivalent: "-").target = self
            view.addItem(withTitle: "Actual Size", action: #selector(resetZoom), keyEquivalent: "0").target = self
            let appearance = view.addItem(withTitle: "Toggle Dark Mode", action: #selector(toggleAppearance), keyEquivalent: "d")
            appearance.target = self
            appearance.keyEquivalentModifierMask = [.command, .shift]
            NSApp.mainMenu = menu
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 820),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.title = "Diffdesk — \(model.source.title)"
            window.minSize = NSSize(width: 740, height: 480)
            window.isReleasedWhenClosed = false
            let space = Workspace(model)
            workspace = space
            let host = NSHostingView(rootView: WorkspaceView(space: space))
            host.sizingOptions = []
            window.contentView = host
            window.center()
            window.setFrameAutosaveName("NativeDiffdesk")
            self.window = window
            window.makeKeyAndOrderFront(nil)
            NSApp.activate()
        } catch {
            fputs("\(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) {
        guard let review, !review.submitted else { return }
        try? review.session.save(["sessionId": review.session.sessionId, "status": "canceled",
                                  "canceledAt": Date.now.ISO8601Format()], "canceled.json")
    }
}
