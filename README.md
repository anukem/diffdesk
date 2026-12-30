# Diffdesk Native

## Setup

Clone the repository, then build and link the command:

```sh
git clone https://github.com/anukem/diffdesk.git
cd diffdesk
make build
mkdir -p ~/.local/bin
ln -sf "$PWD/.build/Diffdesk.app/Contents/MacOS/diffdesk" ~/.local/bin/diffdesk
```

Then run `diffdesk` in any Git checkout. You need macOS 14 or later and the Xcode Command
Line Tools (`xcode-select --install`). Pull requests also need the GitHub CLI, signed in with
`gh auth login`.

If you use a coding agent, open the clone in it and ask it to "set up Diffdesk". `AGENTS.md`
has the steps it follows, including the checks and the optional tools.

## Building

Build on macOS 14+ with Swift 5.10 or later. `make build` assembles and signs
`.build/Diffdesk.app` without installing it. `make test` runs the core checks
with the Command Line Tools, without XCTest.

For a standalone design audit, run `make catalog && open ".build/Diffdesk Design.app"`
or `swift run DesignCatalog`. The catalog and review app import the same
`DiffdeskDesign` SwiftUI components and bundled fonts. The interface uses
Inter and code uses Devin Mono. Both are bundled.
The catalog uses local fixtures only. Choose a width and Light, Dark, or Both
to compare states. The reset button clears the preview's interactions.

Use [Design rules](Sources/DesignCatalog/DesignRules.md) to review changes.
The catalog displays this same document under Foundations > Design rules.

```sh
cd ~/code/diffdesk
make build
native="$PWD/.build/Diffdesk.app/Contents/MacOS/diffdesk"
cd /path/to/repository
"$native" HEAD^..HEAD
"$native" pr 92
"$native" stack
```

Launch through the CLI, not Finder. Use no arguments for unstaged changes,
`--staged` for the index, `--all` for tracked changes against HEAD, a Git
range, a patch path, or `-` for stdin. `--no-wait` detaches the launcher.

Click an identifier in the diff or file viewer to open References. Matches
show two lines of surrounding code, grouped by file, with tests collapsed.
When the name is an import alias or type alias, such as
`import a.Order.State as OrderState`, the list also includes the declaration
it renames.
Use Cmd-G and Shift-Cmd-G to step through matches, click a line number to
open the file, or press Escape to dismiss the panel. Follow other
identifiers in the preview recursively and use Cmd-[ and Cmd-] to retrace
the trail. Lookup uses `git grep` on the right side (working tree, index or
reviewed commit), not an LSP. Results can include unrelated names or miss
overloads. Word highlights compare adjacent edits; move links match unique
unchanged lines within a file.

The split button in the toolbar, or Side-by-side diff in Quick Actions, puts the
old code on the left and the new code on the right. Files that are entirely
new or deleted stay in one column. The choice is remembered.

While you scroll, the header of the file you are reading stays at the top with
the headers of up to three files before it, so you can mark a file reviewed
after you have scrolled past it.

Files appear in reading order, not path order: a file comes after the changed
files it uses, and test files come last. The order is worked out from names in
the diff, so files that do not mention each other keep Git's order.

A test file opens as a list of the tests its diff adds (`+`), removes (`−`) or
changes (`~`). Use Tests and Code in the file header to switch to the diff, or
click a test to jump to its code. Test names come from the declarations in the
diff, so a test file with no recognizable tests stays collapsed.

Between changes, the bar of unchanged lines shows 5, 10 or 20 more lines at a time, above or
below the neighboring change. Click the line count to show them all.

Hover a line number to show its + handle. Click it, or drag across line numbers
within a hunk, then choose Comment or Add to Chat. You can also
Shift-click the first line and click the last. In a PR, Comment posts the
comment to GitHub right away (Cmd-Return) and Add to review keeps it as a draft for your
review. Local reviews save comments as notes.
Use the pencil to edit working-tree lines. Cmd-F searches
diff rows. Overview opens the summary and submits a local Markdown or `--json`
export. Drafts and receipts use `~/.diffdesk/sessions`; reviewed files share
`~/.diffdesk/review-state.json` with the original app.

## Connected reviews

Run `pr <number|url>` in the corresponding checkout with `gh` authenticated.
Missing commits are fetched without checking out the branch. Cmd-\\ toggles
the inbox. Pick a review to open another tab. Open PR tabs are
remembered per checkout and reopen on the next launch. Opening the app from the Dock
or Finder, with no review named, reopens the review that was in front last time. The lists reload every
minute while the sidebar is open. Reviewed by you holds open PRs you have already reviewed. To review lists personal
requests first, then team requests, with no duplicates. Each of the three sections groups its pull requests under
their authors. Every list is newest activity first. GitHub returns up
to 100 results per search (direct and combined). Filtered listings read GitHub's search index, which lags
minutes behind creation, so each reload also scans the live listing for your new pull requests and
review requests the index has not caught up with. PR stack follows base/head
branch names among up to 500 open PRs.

The inbox shows one line per pull request: state icon, title, check state
and age. Hover a row for its number. Right-click copies the Graphite URL, or the
pull request as a link for Slack.
"In review" means a person, not a bot,
has reviewed. Merged and Closed start collapsed. All pull requests, Graphite
and PR stack are in the filter menu. To review has its own filters:
a text search over titles, branches, authors and numbers, plus a menu that
hides drafts, check states and authors.

Diffdesk prepares up to 30 pull requests in the background so they open
quickly: the current stack first, then reviews requested from you, the
loaded list, and team requests. Preparing fetches details, missing commits,
the diff and threads. After a merge or review, the PR's status reloads and a
short confirmation appears at the bottom of the review.

Diffdesk caches inbox results, PR details and threads under the current
user's macOS Caches directory, scoped to the checkout and GitHub account.
It reuses results for two minutes. Older inbox and thread snapshots (up to
one day old) stay visible while refreshing. Refresh in Reviews or Refresh
comments in the ellipsis menu bypasses the timer. GitHub writes always
verify the live PR head. Disk caching is disabled for environment tokens.
Graphite uses `gt log --stack` and `gt info`; `stack` starts on a tracked
branch with a parent. Tabs retain drafts. Local export closes the whole app;
the CLI waits for the original review.

Click the Linear icon below Home to open your assigned tickets as a full
page. The first time, enter a read-only personal API key from Linear's
Settings > Security & access. Diffdesk saves the key in macOS Keychain.
Each row shows the day of the last update, the ticket ID, its title and the
start of its description. A blue dot marks a ticket updated since you last
opened it in Diffdesk. Done, Cancelled and Archived tickets collapse to one
row each; click a row to list them. Hover a ticket and press Cmd-Return to
open it in Linear. Cmd-F searches by ID, title or status, including finished
tickets. Click a ticket to read its description and up to 100 comments in
place, then Tickets to go back. The review keeps its scroll position and
drafts while the page is open. Click Home or the Linear icon again to return.

Diffdesk reads the Linear key once per app process and never writes it to
the review cache. On a trusted build, choose **Always Allow** in the macOS
Keychain prompt to remember access. Ad-hoc signatures change after rebuilds.
For a stable local signature, use Keychain Access > Certificate Assistant >
Create a Certificate, name it `Diffdesk Local`, and choose Self Signed Root
and Code Signing. `make build` uses that identity when valid, otherwise it
signs ad hoc. To select an existing identity, use `make build SIGN_IDENTITY="name or SHA-1"`.

Icons take their size from the text beside them, so they scale with the text size.

The ellipsis menu offers five syntax themes and dark mode. Use Shift-Cmd-D
to switch between dark and light. Both settings persist.

Cmd-+ (or Cmd-=) and Cmd-- resize text across the workspace and all tabs.
Cmd-0 resets to the 8 pt baseline. Diffdesk remembers the zoom level between launches.

In the diff, `j` and `k` scroll down and up, `gg` jumps to the top and `G`
to the bottom. The keys are ignored while a text field has focus.

Cmd-K opens quick actions, including approval and copying a branch name or
Graphite PR link. Copy PR as link and Copy stack as links put linked titles with
line counts on the clipboard, which paste into Slack with their formatting. Type a pull request number there, such as `123` or `#123`,
and press Return to open that PR in a new tab. Cmd-P searches changed files. Use arrows and Return to
select a result, or Escape to dismiss.

Cmd-O searches Git-tracked files, including unchanged files. The read-only
viewer uses the PR head, selected commit, index, or working tree. Click a
symbol for definitions and references. Enter `:42` in Find to jump to line 42.
Cmd-P lists the changed files and their dependencies: files that declare a
name the changed lines use, and files that use a function or type the change
touches. It then repeats that one more level: what those declarations use,
and what uses the callers. Indirect files are listed after direct ones and
name the symbol that led to them. Other files do not appear, so use Cmd-O
for those. Diffdesk traces dependencies in the background when a review
opens and caches the result per PR revision. The trace matches names with
`git grep`. It skips names declared in more than three files, so it can miss
overloads and include an unrelated file that declares the same name.

The viewer requests type information and definitions from installed language
servers on PATH (SourceKit-LSP, clangd, rust-analyzer, kotlin-lsp or
kotlin-language-server, typescript-language-server, gopls, pyright-langserver).
Servers receive the displayed file but index dependencies from the checkout.
Without a server, the viewer shows Git-based symbol matches only.

Overview shows the description, discussion and commits above the diff.
Choose Review to write a summary, publish or export. Comments and replies
post immediately. Use the trash icon on your own comment to delete it.
Click a reaction to toggle yours, or the face icon to add one.
Every action runs as soon as you choose it, with no confirmation prompt. New range
notes publish both endpoints. Resolved
threads start collapsed. Thread history loads up to 100 comments per thread.
The + beside Reviewers in the Info panel requests a review from a person or a
team you find by name.
The review menu and Quick Actions can close a PR without merging, or reopen a
closed one.
The Overview shows whether an open PR is a draft, with a button to mark it ready
for review and a menu to send it back to draft.

When commits are pushed to a PR you have open, a New commits button appears in
the toolbar. It reloads the diff at the newest commit and keeps your drafts on
their lines; a draft whose line changed moves into the review summary.
A file you marked reviewed stays reviewed when its own change is the same after
new commits or a rebase. One whose change differs is unmarked and labelled
Changed since review. Commit filters are read-only. Edit
before annotating: local notes do not follow edits.

Click a line number, or drag across several within a hunk, and choose Add to
Chat or Comment.
Option-click or Option-drag attaches lines directly. Expand a selection to
preview it or remove it with the x before sending.

Chat uses `claude` on PATH. Press Return to send and Option-Return for a new line. Answers stream in as
Claude writes them, and the send button becomes Stop while one is arriving. Asking a question includes the diff (including
folded files), prior messages and the references you last looked up, which you
can remove from the question. Chat is also in the file viewer's side panel and
in Quick Actions (Cmd-K). It never runs automatically.

## License

MIT. See `LICENSE`. The bundled fonts are under the SIL Open Font License; their
license texts are in `Sources/DiffdeskDesign/Fonts`.
