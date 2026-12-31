# M4b — Views, Memory, Badges, Tags, Keep Awake Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The rest of milestone 4: folder sizes in the table, per-folder views, scroll and selection memory, project-folder badges, Finder colour tags (dots, column, context menu), item check boxes, and the keep-awake button.

**Architecture:** Pure logic in ExplorerCore (detectors, stores, LRUs, power assertion wrapper) with unit tests; app wiring in the table, history, nav bar and status bar. Background work off the main thread, results cached and published to the table.

**Tech Stack:** Swift 6, pure AppKit, `URLResourceValues.tagNames`/`labelNumber`, `IOPMAssertionCreateWithName`. No dependencies.

**Spec:** `docs/superpowers/specs/2026-12-30-explorer-design.md` — §12.23 (tags; the sidebar Tags section stays in M5), §13.26 (keep awake), §14.31 (item check boxes), §14.40 (folder sizes), §16.44 (per-folder view), §17.48–49 (scroll and selection memory), §17.51 (project badges). Read those items verbatim; their values are binding.

## Global Constraints

- macOS 26+, Swift 6 strict concurrency, pure AppKit, no third-party dependencies. Main thread never touches the filesystem (badge detection, sizes and tag reads run in the background, results cached until the folder changes).
- Tag writes go through `journal.perform` or an equivalent undoable path (⌘Z restores the previous tags); same tags as Finder so they sync both ways.
- Restored selection (history, memory) is programmatic: it never marks the selection as the user's (Trash/Delete gate) and never triggers folder sums.
- Keep awake: power assertion released on toggle off, on timer expiry and on quit; "Keep display on" checkbox off by default; no default key binding.
- Defaults: Calculate All Sizes off; Item Check Boxes off; Show Project Badges on; Tags column hidden.
- Must-fix carry-over before adding the Tags column: a column added in a later version comes back **hidden** for users with saved column settings (m2-carryover T8 M6); sorting by a column that is then hidden falls back to Name; unit test for `repaired()`.
- Budgets (`make bench`) unchanged: launch < 300 ms, first paint < 150 ms, metadata < 500 ms, idle memory < 60 MB, bundle < 10 MB. Badges and tags must not slow first paint (fill in after).
- Tests/scenarios modify files only in temp dirs or `build/opsfixtures`; new scenarios `UITests/scenarios/7x-*.json`. Commits end with a Co-Authored-By trailer naming the authoring model.

## Review Focus

- Per-folder view storage with 2,000+ folders and a corrupt store → falls back to defaults, no crash, no slow launch.
- Back after the folder changed (items deleted/renamed) → remaining items selected, scroll clamped, no user-selection flag.
- Calculate All Sizes on a huge tree, then navigate away → work cancelled, no stale sizes written into another folder's rows.
- Keep awake on, app quits or crashes → assertion released (process-scoped), Mac can sleep.
- Tag edits on read-only/locked files → per-item error, others applied, undo restores exactly.

---

### Task 1: Core logic (ExplorerCore only)

**Files:** Create in `Sources/ExplorerCore/`: `ProjectBadge.swift` (detector over direct children; markers per §17.51; kind text "Folder — Git repository" etc.), `FolderViewStore.swift` (per-folder sort/columns/folders-on-top, LRU 2,000, corrupt-store fallback), `PositionMemory.swift` (per-history-entry scroll anchor = top row URL + offset, plus selection URLs; session LRU 200), `KeepAwake.swift` (IOPMAssertion wrapper: modes indefinitely/15m/1h/2h/4h/untilOperationsFinish, display flag), `TagStore.swift` (read/write tag names + colours, Finder's 7 standard colours), `SizeCache.swift` (folder size cache keyed by URL + mtime, cancellable). Tests for each in `Tests/ExplorerCoreTests/`.
- [ ] Tests first for each type (temp dirs; assertion wrapper tested through an injectable backend).
- [ ] Implement; `make test` green; commit.

### Task 2: Keep-awake button

**Files:** nav bar view (cup button left of Search, dropdown + right-click menu with durations and "Keep display on"), status bar ("Awake"), `AppDelegate` (release on quit), `KeyBindings.swift` (append unbound command). Scenario `70-keep-awake` (toggle, menu, status text; UI-test mode uses a recording backend).
- [ ] Implement; `make test`, `make ui-check`, `make bench`; commit.

### Task 3: Table features

**Files:** `FileTableViewController.swift`, column settings code, `BrowserState.swift` (history entries carry position memory), View menu, context menu (`ContextMenuBuilder.swift` Tags ▸), cell views.
- [ ] Column carry-over fix + `repaired()` test (before Tags column).
- [ ] View ▸ Calculate All Sizes (folders sortable by size; cancelled on navigation).
- [ ] Per-folder view; View ▸ Apply This View to All Folders / Reset This Folder's View.
- [ ] Scroll and selection memory on Back/Forward and revisits.
- [ ] Project badges on folder icons + Kind text; View ▸ Show Project Badges.
- [ ] Tags: coloured dots after the name, optional sortable Tags column, context menu Tags ▸ (7 colours + existing custom tags, toggle), undoable.
- [ ] View ▸ Item Check Boxes (checkbox column toggles membership; header checkbox all/none; check box clicks count as user selection).
- [ ] Scenarios `71-sizes`, `72-folder-view`, `73-back-restores`, `74-badges`, `75-tags`, `76-checkboxes`.
- [ ] `make test`, `make ui-check`, `make bench`; commit.

### Task 4: Milestone gate

- [ ] `make test`, `make ui-check` (×2), `make bench` green.
- [ ] One `fable` whole-branch review, one `sonnet` fix wave, controller re-verifies, then publish v0.5.0 (README, release, Homebrew cask) per the standing "publish automatically".
