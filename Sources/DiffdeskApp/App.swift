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
            adoptShellPath()
            // The Dock and Finder pass no session, so reopen the review that was in front last time.
            guard let id = CommandLine.arguments.dropFirst().last ?? UserDefaults.standard.string(forKey: "lastSession") else {
                throw Failure("No review to reopen yet. Open one from a Git checkout with `diffdesk pr <number>` or `diffdesk`.")
            }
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
            // A launch from the Dock has no terminal to show the reason in.
            if isatty(STDERR_FILENO) == 0 {
                let alert = NSAlert()
                alert.messageText = "Diffdesk couldn’t open"
                alert.informativeText = error.localizedDescription
                NSApp.activate()
                alert.runModal()
            }
            exit(1)
        }
    }
    /// The Dock starts apps with a bare PATH, where `gh`, `claude` and `gt` are missing.
    /// This takes the PATH your login shell would have, as a terminal launch does.
    private func adoptShellPath() {
        let environment = ProcessInfo.processInfo.environment
        guard environment["SHLVL"] == nil else { return }
        let home = NSHomeDirectory()
        var path = (environment["PATH"] ?? "/usr/bin:/bin") + ":/opt/homebrew/bin:/usr/local/bin:\(home)/.local/bin"
        let shell = Process(), output = Pipe()
        shell.executableURL = URL(filePath: environment["SHELL"] ?? "/bin/zsh")
        shell.arguments = ["-ilc", "printf '<path>%s</path>' \"$PATH\""]
        shell.standardOutput = output
        shell.standardError = FileHandle.nullDevice
        shell.standardInput = FileHandle.nullDevice
        if (try? shell.run()) != nil {
            let done = DispatchSemaphore(value: 0)
            var text = ""
            DispatchQueue.global().async {
                text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                done.signal()
            }
            if done.wait(timeout: .now() + 3) == .success,
               let found = text.firstMatch(of: #/<path>(.+)<\/path>/#), !found.1.isEmpty {
                path = String(found.1)
            } else {
                shell.terminate()
            }
        }
        setenv("PATH", path, 1)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) {
        guard let review, !review.submitted else { return }
        try? review.session.save(["sessionId": review.session.sessionId, "status": "canceled",
                                  "canceledAt": Date.now.ISO8601Format()], "canceled.json")
    }
}
