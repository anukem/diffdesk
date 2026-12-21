# Diffdesk

A native macOS code review app in SwiftUI. See `README.md` for usage.

## Setup from a clone

Follow these steps when a user asks you to install or set up Diffdesk. Run them from the
clone's root.

1. Check the requirements. Stop and tell the user if one is missing.
   - macOS 14 or later: `sw_vers -productVersion`
   - Swift 5.10 or later: `swift --version`. If it is missing, the user runs
     `xcode-select --install`. Xcode itself is not needed.
   - Git: `git --version`
2. Build the app: `make build`. The first build takes about a minute and needs no network
   access, because the package has no dependencies. It writes `.build/Diffdesk.app` and signs
   it ad hoc.
3. Check the build: `.build/Diffdesk.app/Contents/MacOS/diffdesk --help` prints the usage line.
   Optionally run `make test`, which prints a `Passed` line for each group of checks and no error.
4. Put the command on `PATH` with a symlink. Do not copy or move the `diffdesk` binary, because
   it starts the `DiffdeskApp` binary next to it.

   ```sh
   mkdir -p ~/.local/bin
   ln -sf "$PWD/.build/Diffdesk.app/Contents/MacOS/diffdesk" ~/.local/bin/diffdesk
   ```

   If `~/.local/bin` is not on the user's `PATH`, tell them to add it. Do not edit their shell
   profile without asking.
5. Open a first review. Run `diffdesk` inside any Git checkout, not inside this clone unless it
   has changes to show.
   - `diffdesk --no-wait` shows unstaged changes. It fails with a message if there are none.
   - `diffdesk HEAD^..HEAD --no-wait` shows the last commit.
   - `diffdesk pr <number> --no-wait` opens a pull request.

   Without `--no-wait` the command blocks until the user submits or closes the review, then
   prints the result. Use that form when you want the user's comments back.

Optional tools. The app works without them, and each feature reports its own error:

- **Pull requests** need the GitHub CLI, signed in: `gh auth status`. The user runs
  `gh auth login` if it fails. Never sign in for them.
- **Chat** needs `claude` on `PATH`.
- **The Graphite stack list** needs `gt`.
- **Linear tickets** need a Linear API key, which the user pastes into the app. It is stored in
  the macOS Keychain. Never ask the user to give you the key.

To update, run `git pull` and `make build` again. The symlink keeps working. Each ad-hoc rebuild
changes the signature, so macOS asks for Keychain access to the Linear key again. `README.md`
explains how to create a stable `Diffdesk Local` signing identity.

## Commands

- `swift build` compiles every target in debug.
- `make test` runs the core checks (`swift run CoreTests`). They use `precondition`, not XCTest.
- `make build` assembles and ad-hoc signs `.build/Diffdesk.app`.
- `make catalog` assembles `.build/Diffdesk Design.app`, the component catalog.

Launch the app through its CLI from a Git checkout, for example
`.build/Diffdesk.app/Contents/MacOS/diffdesk pr 123 --no-wait`.

## Layout

- `Sources/DiffdeskCore`: Git, GitHub (`gh`), Linear, diff parsing and dependency tracing. No UI.
- `Sources/DiffdeskDesign`: shared SwiftUI components and the bundled fonts (Inter, Devin Mono).
- `Sources/DiffdeskApp`: the review app.
- `Sources/DesignCatalog`: the catalog app, which uses local fixtures only.
- `Sources/Launcher`: the `diffdesk` command-line launcher.

## Conventions

- GitHub writes go through `GitHubAction` in `Sources/DiffdeskApp/GitHub.swift`. Test them against a
  fake `gh` on `PATH`. Do not post to a real pull request to test.
- Text sizes scale with the workspace zoom. Use `uiFont` and `codeFont`, not fixed system fonts.

- Commits are authored as `anukem <14210022+anukem@users.noreply.github.com>` with no
  AI-generated-by or co-author trailers.
