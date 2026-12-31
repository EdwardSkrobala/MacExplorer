# M4a — Clipboard, Drag & Drop, Context Menu Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Copy/cut/paste and drag & drop that interoperate with Finder in both directions, a right-click context menu, Open Terminal Here and Invert Selection — on top of the M3 engine, with the M3 safety carry-overs that these features make reachable fixed first.

**Architecture:** All file changes still go through `UndoJournal.perform` → `FileOperationQueue`/`FileOperationEngine` (actor). New app-side `PasteboardController` (read/write file URLs, cut state) and `ContextMenuBuilder`; `FileTableViewController` becomes drag source and drop target; sidebar and address bar segments become drop targets. Terminal launch via `NSWorkspace.open(_:withApplicationAt:configuration:)`.

**Tech Stack:** Swift 6, pure AppKit, `NSPasteboard` (`public.file-url`, plain text), `NSDraggingSource/Destination`. No dependencies.

**Spec:** `docs/superpowers/specs/2026-12-30-explorer-design.md` — goal 7, goal 19, §12.22 (Add to Favorites), §13.28 (Finder interop acceptance criteria), §14.32 (Invert Selection), §10 (context menu: core + Open With, Share, Services). M4 items not in this plan (folder sizes §14.40, per-folder view §16.44, scroll/selection memory §17.48–49, project badges §17.51, keep-awake §13.26, item check boxes §14.31, tags §12.23) move to **M4b**.

## Global Constraints

- macOS 26+, Swift 6 strict concurrency, pure AppKit, no third-party dependencies. Main thread never touches the filesystem.
- Every file change goes through `journal.perform(...)` (undoable, nothing hard-deleted except confirmed Delete Permanently). Safety rules from M3 stay intact: removal only of user-made selections, dev+inode protection guard, rename-only Trash.
- Default bindings (append-only `Command` raw values): Copy **⌘C**, Cut **⌘X**, Paste **⌘V** (copy), Paste-move **⌥⌘V**, Invert Selection **⌃⌘I**; Open Terminal Here — unbound (menu/context menu). Bindings act only when the table has focus; text fields keep their own ⌘C/⌘X/⌘V.
- Pasteboard: one `NSPasteboardItem` per file with `public.file-url`, plus the names (newline-separated) as plain text. Cut is MacExplorer-internal: a cut writes the same pasteboard (Finder pastes it as a copy) plus an internal cut marker tied to the pasteboard `changeCount`; cut rows are drawn dimmed until paste, Escape, or the pasteboard changes.
- Paste target: the selected folder if exactly one folder is selected by the user, else the current folder. Pasting into the source folder = Duplicate naming ("Name - Copy.ext").
- Drag & drop: same volume = move, different volume = copy; ⌥ forces copy, ⌘ forces move; drop cursor shows copy/move badge. Drop targets: table background (current folder), folder rows, sidebar folders, address-bar segments. Dropping onto itself or a descendant is refused. Spring-loading: hovering a folder row/sidebar item/segment for 0.7 s during a drag navigates into it.
- Context menu on items: Open, Open With ▸, Open in Terminal (folders) / Open Terminal Here, Cut, Copy, Paste (folder), Rename, Duplicate, Compress, Extract (archives), Merge Into…, Add to Favorites (folders), Copy Path (⌥ variant: as Pathname), Share ▸, Move to Trash, Delete Permanently, Services. On background: New ▸ (Folder, templates), Paste, Open Terminal Here, Sort By ▸, Show Hidden Files, Refresh.
- Open Terminal Here: target = selected folder, else current folder; app from user default `terminalApp` (bundle id, default `com.apple.Terminal`; iTerm2/Ghostty/Warp honoured if set). Failure → visible alert (M1 carry-over: NSWorkspace failures are surfaced, not only logged).
- Budgets (`make bench`) unchanged: launch < 300 ms, first paint < 150 ms, metadata < 500 ms, idle memory < 60 MB, bundle < 10 MB.
- Tests/scenarios modify files only in temp dirs or `build/opsfixtures`; Finder is driven only on fixture folders; scenarios close the Finder windows they open. Every new flow gets a `UITests/scenarios/6x-*.json`. Commits end with a Co-Authored-By trailer naming the authoring model.

## Review Focus

- Pasting/dropping a cut or dragged folder into itself or its descendant → refused before anything moves.
- Cut in MacExplorer, then ⌘C something else in Finder → the stale cut marker must not turn the next paste into a move.
- Dragging a protected item (home standard folder, /Applications) as a move → refused up front, nothing moves (M3 carry-over).
- Drop of files from a read-only or network volume → copy, with clear errors per item, never partial silent loss.
- ⌘C/⌘V while editing a name or the address bar → text clipboard only, no file operation.

---

### Task 1: Engine safety carry-overs (before cut/paste and drag & drop)

**Files:** Modify `Sources/ExplorerCore/FileOperationEngine.swift`, `UndoJournal.swift`, `FileSystemCalls.swift`; tests in `Tests/ExplorerCoreTests/`.
From `docs/superpowers/notes/m3-carryover.md` (M4 rows):
- [ ] `.move`: refuse protected sources up front (same `refuseProtected` pre-check as `merge()`), nothing moves. Test with injected home.
- [ ] Refuse moving/copying a folder into itself or its descendant (resolve symlinked parents; dev+inode ancestry). Test.
- [ ] Same-folder detection through a symlinked parent. Test.
- [ ] Replace: if the move then fails with `EXDEV`/any error, restore the trashed original. Test with a spy.
- [ ] `EEXIST` at commit re-asks the conflict question instead of failing. Test.
- [ ] Undo steps carry dev+inode and refuse on mismatch (no acting on a different file of the same name). Test.
- [ ] `make test` green; commit.

### Task 2: Clipboard, context menu, Open Terminal Here, Invert Selection

**Files:** Create `Sources/ExplorerApp/PasteboardController.swift`, `ContextMenuBuilder.swift`, `TerminalLauncher.swift`; modify `KeyBindings.swift` (append commands), `CommandDispatcher.swift`, `OperationsController.swift`, `FileTableViewController.swift` (menu(for:), dimmed cut rows), `AddressBarView.swift` (segment context menu: Open Terminal Here, Copy Path), `SidebarViewController.swift` (Add to Favorites wiring); axdrive: add a `finder` step (AppleScript on fixture paths only: open window, select, copy, paste, read selection) and `contextMenu` (rightClick + choose item by title).
- [ ] Unit tests: pasteboard round-trip (file URLs + names text), cut marker invalidated by external `changeCount`, paste-target rule, Duplicate naming when pasting into source folder, terminal app resolution (default + custom bundle id, missing app → error).
- [ ] Scenarios: `62-copy-paste` (⌘C/⌘V in app, ⌘X/⌘V move, ⌥⌘V), `63-finder-clipboard` (Finder ⌘C → app ⌘V; app ⌘C → Finder paste), `64-context-menu` (item + background menus, Rename/Duplicate/New via menu), `65-invert-selection`, `66-terminal-here` (assert the configured app was asked to open the folder — UI-test mode routes the launch to a recorder, no real terminal opens).
- [ ] Carry-overs: built-in New ▸ Text Document when the template is gone; Open-failure alert; batch rename: Rename disabled with empty text.
- [ ] `make test`, `make ui-check` (all PASS), `make bench`; commit.

### Task 3: Drag & drop with Finder and inside the app, spring-loading

**Files:** Modify `FileTableViewController.swift` (drag source + destination), `SidebarViewController.swift`, `AddressBarView.swift` (drop targets); create `DropPolicy.swift` in ExplorerCore (pure: operation for source/target volumes + modifiers, self/descendant refusal) with tests.
- [ ] `DropPolicy` unit tests: same volume → move, cross-volume → copy, ⌥ → copy, ⌘ → move, onto self/descendant → none, onto a file row → current folder.
- [ ] Drag source writes the same pasteboard format as copy; drop runs through `journal.perform` (undoable).
- [ ] Spring-loading 0.7 s on folder rows, sidebar folders, segments.
- [ ] Scenarios: `67-drag-internal` (row → folder row, ⌘Z), `68-drag-finder` (Finder fixture window → app table; app row → Finder window), `69-spring-load`.
- [ ] `make test`, `make ui-check`, `make bench`; commit.

### Task 4: Milestone gate

- [ ] `make test && make ui-check && make bench` green (ui-check twice).
- [ ] One `fable` whole-branch review (safety of every paste/drop path, Finder interop vs §13.28, context-menu screenshots light+dark), ONE `sonnet` fix wave, controller re-verifies, then publish v0.4.0 (README, release, Homebrew cask) per the user's standing "publish automatically".
