# MacExplorer — rules for any coding agent

Shared by every agent working on this repo: Claude Code (also reads `CLAUDE.md`), and local-model clients in VS Code (Continue, Cline, Roo Code, Kilo Code, Codex-style tools) running e.g. Qwen3-Coder. Keep it short: local models have small context windows.

**Start every session by reading `docs/HANDOFF.md`** (current branch, task in progress, next step). **End every session by updating it** and committing.

## What this is

MacExplorer: a Windows 11 Explorer–style file manager for macOS that replaces Finder for daily use. Finder look, Explorer layout and Windows-style keys. Pure AppKit, Swift 6, no third-party dependencies. Public repo: github.com/EdwardSkrobala/MacExplorer (MIT). Homebrew tap: github.com/EdwardSkrobala/homebrew-tap.

- Spec (binding): `docs/superpowers/specs/2026-12-30-explorer-design.md`
- Plans, one per milestone: `docs/superpowers/plans/*.md`. Tasks are done in order, and each plan's **Global Constraints** bind every task.
- Decisions and deferred items: `docs/superpowers/notes/m*-carryover.md`

## Toolchain (Command Line Tools only, no Xcode)

| Command | What it does |
|---|---|
| `make test` | Unit tests plus the 6 performance tests. **Never use plain `swift test`**: it fails without the -F/rpath flags. |
| `make app` / `make run` | Build `build/MacExplorer.app` (ad-hoc signed) / build and launch |
| `make ui-check` | Drives the real app through Accessibility: `UITests/scenarios/*.json` run by `Sources/axdrive`. Needs an unlocked screen; hands off mouse and keyboard while it runs. One scenario: `make ui-check SCENARIO=69-spring-load` |
| `make bench` | Budgets: launch < 300 ms, first paint < 150 ms, metadata < 500 ms, idle memory < 60 MB, bundle < 10 MB |
| `make fixtures` | Test folders |

A task is done only when `make test`, `make ui-check` (all PASS) and `make bench` (all PASS) are green. If the screen is locked, ui-check fails with "could not activate app": say so, don't loop.

## Layout

- `Sources/ExplorerCore`: pure logic, no AppKit UI. File operation engine (`FileOperationEngine` actor, `FileOperationQueue`, `UndoJournal`, `ConflictResolution`, `FileSystemCalls` safety guard), listing/sorting, rename planning, archives, tags, badges, history, tab/workspace models. Unit-tested in `Tests/ExplorerCoreTests`.
- `Sources/ExplorerApp`: AppKit UI. `AppDelegate`, `WindowManager`, `BrowserWindowController`, `TabStripView`/`TabContent`, `FileTableViewController`, `AddressBarView`, `SidebarViewController`, `StatusBarView`, `OperationsController` (starts every file operation), sheets, `ContextMenuBuilder`, `PasteboardController`.
- `Sources/axdrive`: UI test driver. `scripts/`: bundle, bench, fixtures, ui-check.

## Safety invariants (never break these)

1. **The main thread never touches the filesystem**: no stat, enumerate, copy, move, trash, xattr or `fileExists`.
2. **Every file change goes through `journal.perform(...)`** (`UndoJournal`). Nothing is hard-deleted except the confirmed Delete Permanently command. Replace and undo use the Trash.
3. **Trash and Delete act only on a selection the user made** (`isSelectionUsers`). Restored, automatic and programmatic selections never count.
4. **The protection guard** (`FileSystemCalls`, compared by dev+inode) refuses: `/`, volume roots, system folders, the home folder and its standard folders, and other users' items. Moving to Trash is rename-only, never a copy.
5. **Archives can't write outside their staging folder.** Containment is checked byte-wise.
6. **Tests and UI scenarios modify files only in temp dirs or `build/opsfixtures`.** Never press ⌫ in a scenario outside it. Clean `~/.Trash` only by the exact paths a test created. Never touch the user's own folders or Finder windows.
7. **Key bindings:** the `Command` enum is append-only (raw values are persisted).

## Workflow (single agent, no subagents needed)

1. Read `docs/HANDOFF.md`, then the current plan task and the spec items it names. Read files by range; don't load whole large files.
2. Write the failing test first (`Tests/ExplorerCoreTests`, temp dirs). Then implement, then run `make test`.
3. Add or adjust a `UITests/scenarios/NN-name.json` for every visible feature. Then run `make ui-check` and `make bench`.
4. Commit on the milestone branch (`m<N>-<name>`, never directly on `main`), with a message like `feat(app): …` / `fix(core): …`. End it with a trailer naming the model that wrote it, e.g. `Co-Authored-By: Qwen3-Coder (local) <noreply@localhost>` or `Co-Authored-By: Claude Sonnet 5.6 <noreply@anthropic.com>`.
5. Update `docs/HANDOFF.md` (done, next, open issues, decisions with their cost if wrong) and commit it.
6. Milestone end: whole-branch review (a strong model if available) → fixes → all checks green → release (below).

## Git and privacy

- The repo-local git identity is already set to the GitHub noreply address. **Never commit or publish the user's work email**, local absolute paths with the username, or screenshots of personal folders.
- Don't commit `.claude/`, `.superpowers/` (local scratch) or `build/`.

## Release (the user has authorized automatic publishing after a milestone passes all checks)

1. Bump `Resources/Info.plist` (`CFBundleShortVersionString` 0.x.0, `CFBundleVersion` +1). Update the README feature list and roadmap.
2. Merge the milestone branch into `main` with `--no-ff`. Push. Tag `v0.x.0` and push the tag.
3. `make app`, then `ditto -c -k --keepParent build/MacExplorer.app MacExplorer-0.x.0-arm64.zip`, then `gh release create v0.x.0 <zip> --title … --notes-file …`.
4. In the homebrew-tap repo: set `version` and `sha256` (from `shasum -a 256` of the zip) in `Casks/macexplorer.rb`, commit and push. Re-download the asset and compare checksums.
