# Diffdesk

A native macOS code review app in SwiftUI. See `README.md` for usage.

## Commands

- `swift build` compiles every target in debug.
- `make test` runs the core checks (`swift run CoreTests`). They use `precondition`, not XCTest.
- `make build` assembles and ad-hoc signs `.build/Diffdesk.app`.
- `make catalog` assembles `.build/Diffdesk Design.app`, the component catalog.

Launch the app through its CLI from a Git checkout, for example
`.build/Diffdesk.app/Contents/MacOS/diffdesk pr 123 --no-wait`.

## Layout

- `Sources/DiffdeskCore`: Git, GitHub (`gh`), Linear, diff parsing and dependency tracing. No UI.
- `Sources/DiffdeskDesign`: shared SwiftUI components and the bundled fonts (Inter, Geist Mono).
- `Sources/DiffdeskApp`: the review app.
- `Sources/DesignCatalog`: the catalog app, which uses local fixtures only.
- `Sources/Launcher`: the `diffdesk` command-line launcher.

## Conventions

- GitHub writes go through `GitHubAction` in `Sources/DiffdeskApp/GitHub.swift`. Test them against a
  fake `gh` on `PATH`. Do not post to a real pull request to test.
- Text sizes scale with the workspace zoom. Use `uiFont` and `codeFont`, not fixed system fonts.
