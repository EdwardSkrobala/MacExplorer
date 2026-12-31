# M5b — Dual Pane, Quick Look, Get Info, Search & More — Implementation Plan

> **For agentic workers:** Do one task per session, in order. Read `AGENTS.md` and `docs/HANDOFF.md` first. Each task's Steps use checkbox (`- [ ]`) syntax; tick them in this file as you finish them and commit the file along with the work.

**Goal:** Finish milestone 5 in two releases. **Part 1 → v0.7.0:** dual pane, Quick Look, Get Info (general info, hashes, extended attributes, read-only permissions). **Part 2 → v0.8.0:** editing permissions and the permission-error autofix, wildcard search, sessions, frequent folders, processes using a file, the Tags… editor and the sidebar Tags section.

**Architecture:** Same pattern as M3–M5a. Pure logic and system calls live in `Sources/ExplorerCore` (unit-tested, no AppKit UI). UI lives in `Sources/ExplorerApp`. Every file change goes through `journal.perform` (`UndoJournal`) and `FileOperationQueue`. Each tab owns its `BrowserState`; a split tab owns two.

**Tech Stack:** Swift 6, pure AppKit, Quartz `QLPreviewPanel`, CryptoKit, `getxattr`/`listxattr`/`setxattr`/`removexattr`, `stat`/`chmod`/`acl_*`, libproc (`proc_listpids`, `proc_pidinfo`, `proc_pidfdinfo`), Spotlight `NSMetadataQuery` (tags), `fts`/`FileManager.enumerator` (search). No third-party dependencies.

**Spec:** `docs/superpowers/specs/2026-12-30-explorer-design.md`. Search it for the § numbers below instead of reading the whole file: goal 11 (Quick Look), goal 20 (Calculate Hash), §12.23 (tags: "Tags…" editor and the sidebar Tags section), §12.24 (permissions), §12.25 (autofix A/B/C), §14.35 (wildcard search), §14.36 (sessions), §14.37 (frequent folders), §14.39 (processes using a file), §16.43 (dual pane), §16.46 (extended attributes). Their values are binding.

## Global Constraints

- Everything in `AGENTS.md` applies, in particular the 7 safety invariants.
- **Main thread never touches the filesystem.** Hashing, xattr reads, permission reads, search and libproc scans run in the background, cancellable, with results posted to the main actor.
- Default key bindings (append to the `Command` enum; never reorder): **Switch Pane F6**; **Quick Look Space** (table focus only, toggles the panel); **Get Info ⌘I**; **Find ⌘F** (focus the search box); Copy to Other Pane / Move to Other Pane — unbound (context menu + menu); Save Session… — unbound; Calculate Hash — context menu + Get Info only.
- Dual pane: split per tab, View ▸ Split Vertically / Split Horizontally / Unsplit. Each pane has its own address bar, table and history. One status bar follows the active pane, which is outlined. Orientation, ratio and both folders are saved with the tab (extend `TabModel`/`WorkspaceState`, versioned, old files still load).
- Get Info: one non-modal panel per item, ⌘I. Several selected items open several panels; above 10 items, ask first. Sections: General (icon, name, kind, size, location, created, modified, tags), Hashes, Extended Attributes, Sharing & Permissions.
- Hashes (goal 20): SHA-256 shown first and computed on open for files ≤ 1 GB. Larger files and MD5 / SHA-1 / SHA-512 compute on demand. Streamed in 1 MiB chunks with progress and Cancel. Output is lowercase hex, each value with a Copy button. The Verify field compares case-insensitively after trimming whitespace. Folders: disabled.
- **Extended attributes:** decoded views for `com.apple.metadata:kMDItemWhereFroms` (binary plist → URLs), `com.apple.quarantine` (fields + date), `_kMDItemUserTags`, and `com.apple.FinderInfo` (hex + type/creator). Other attributes show as UTF-8 text, or as hex when they aren't valid text.
  - **Editing:** add, edit and delete ask for confirmation and are undoable (new `FileOperation` cases plus `UndoStep`s restoring the exact previous bytes).
  - **Remove Quarantine:** one click, undoable.
- **Permissions, Part 1:** read-only Finder-style rows for owner, group and everyone, the Unix form (`rwxr-xr-x`, `755`), and ACL entries. **Part 2:** editing per §12.24.
  - **Admin elevation:** only through one helper, `PrivilegedRunner`. It runs a fixed `/bin/chmod` or `/usr/sbin/chown` with an argument array, via `osascript … with administrator privileges`. Every argument is escaped, and no shell string is ever built from paths. It asks for the password every time and refuses the §12.25 protected locations.
- **Search:** typing in the search box searches the current folder's subtree, in the same table with an extra Location column.
  - **Syntax:** `*` and `?` are glob patterns (case-insensitive); a `re:` prefix means a regular expression; plain text means "name contains".
  - **Behaviour:** background search, results streamed in, capped at 10,000 results with a "more…" notice. Esc or clearing the box returns to the folder.
  - **Scope:** packages and hidden items are skipped unless hidden files are shown.
  - **Safety:** results are a selection like any other; the M3 safety gates apply to them.
- Sessions: a JSON file per session in `~/Library/Application Support/MacExplorer/Sessions/` (reuse `WorkspaceState`). File ▸ Save Session…, File ▸ Sessions ▸ (restore opens new windows; Rename…; Delete…).
- **Frequent folders:**
  - **Tracking:** visit counts with time decay (half-life 14 days), stored locally. UI-test mode neither reads nor writes them.
  - **Shown:** the top 8 appear in a collapsible "Frequent" sidebar section and at the top of the Recent ⌄ menu.
  - **Hiding:** "Remove from Frequent" hides a folder.
- **Processes using a file:** list name, PID and user via libproc, with no `lsof` dependency.
  - **Ending a process:** Quit sends SIGTERM and Force Quit sends SIGKILL, each after a confirmation. Processes owned by other users go through `PrivilegedRunner` (`/bin/kill`).
  - **When offered:** automatically when Eject or Move to Trash fails because the item is busy.
- Budgets (`make bench`) unchanged: launch < 300 ms, first paint < 150 ms, idle memory < 60 MB (one tab, unsplit).
- Tests modify files only in temp dirs; UI scenarios only in `build/opsfixtures` (`scripts/make-opsfixtures.sh`). New scenarios are numbered `9x-*.json` (Part 1) and `10x-*.json` (Part 2).

## Review Focus

- Pressing ⌫ in the inactive pane, or right after switching panes with F6, acts only on the active pane's user-made selection.
- Hashing a 10 GB file, then closing the Get Info panel → work cancelled, no memory growth, UI responsive throughout.
- An xattr value that is binary garbage or 64 KB+ → hex view, truncated display, no crash. Editing it is undoable byte-for-byte.
- A path containing quotes, spaces, `$()` or a newline sent to `PrivilegedRunner` → passed as one literal argument, never interpreted. Protected locations are refused before any password prompt.
- A search under `/` or Home with 1M files → results stream in, capped, cancellable on Esc; no main-thread stalls; TCC-protected folders don't trigger prompts (reuse `ProjectBadge.mayDetect(in:)`-style skipping for ~/Library and similar).

---

## Part 1 → v0.7.0

### Task 1: Dual pane core and layout

**Files:**
- Modify: `Sources/ExplorerCore/TabModel.swift` and `Sources/ExplorerCore/WorkspaceState.swift` (split state: `orientation` none/vertical/horizontal, `ratio`, second pane folder + history; version bump, old format still decodes).
- Modify: `Sources/ExplorerApp/TabContent.swift` (host one or two pane controllers in an `NSSplitView`), `BrowserWindowController.swift` (active pane, outline, status bar follows the active pane), `KeyBindings.swift` (append `switchPane` = F6, `copyToOtherPane`, `moveToOtherPane` unbound), `CommandDispatcher.swift`, `ContextMenuBuilder.swift` (Copy/Move to Other Pane when split), the View menu in `AppDelegate.swift`.
- Test: `Tests/ExplorerCoreTests/` (split-state round-trip, old-format decode). Scenario `90-dual-pane.json` (split, F6, navigate each pane independently, Copy to Other Pane, ⌘Z, unsplit).

- [x] Write the failing core tests; run `make test` and see them fail.
- [x] Implement the core changes; `make test` passes.
- [x] Implement the app side. Copy/Move to Other Pane use the existing `OperationsController` copy/move through `journal.perform`. Dragging between panes reuses the existing drop code.
- [x] Scenario 90; `make ui-check`, `make bench` all PASS. (ui-check 66/66; bench: idle memory fails on the unchanged baseline too, see HANDOFF.)
- [x] Commit, update `docs/HANDOFF.md`, commit.

### Task 2: Quick Look

**Files:** `Sources/ExplorerApp/FileTableViewController.swift` (`QLPreviewPanelDataSource`/`Delegate` via `acceptsPreviewPanelControl`/`beginPreviewPanelControl`), `KeyBindings.swift` (append `quickLook` = Space), `CommandDispatcher.swift`. Scenario `91-quick-look.json` (Space opens the panel, ↓ changes the previewed item, Space or Esc closes it).
- [x] Space with table focus toggles the panel for the selection. Arrow keys move the selection while it's open and the panel follows. Type-to-select must still work for letters. Space must no longer mark a selection as the user's (keep the M3 rule).
- [x] `make test`, `make ui-check`, `make bench`; commit; update HANDOFF. (test 430+6; ui-check 67/67; bench: idle memory fails on the unchanged baseline too, see HANDOFF.)

### Task 3: Get Info core (hashes, xattrs, permissions read)

**Files:** Create in `Sources/ExplorerCore/`: `FileHasher.swift` (`func hash(url:algorithms:progress:) async throws -> [HashAlgorithm: String]`, CryptoKit, 1 MiB chunks, cancellable), `ExtendedAttributes.swift` (list/read/write/remove with `XATTR_NOFOLLOW`; decoders for the four named attributes), `PermissionInfo.swift` (owner, group, mode, ACL entries via `acl_get_file`; Finder-style access per row; Unix string and octal). Add `FileOperation` cases `setXattr`, `removeXattr` with `UndoStep.restoreXattr(url:name:previous: Data?)`. Tests for each, using known vectors (SHA-256 of "abc" = `ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad`).
- [ ] Tests first, then implement; `make test`; commit; update HANDOFF.

### Task 4: Get Info panel

**Files:** Create `Sources/ExplorerApp/GetInfoPanelController.swift` (non-modal `NSPanel`, sections General / Hashes / Extended Attributes / Sharing & Permissions (read-only)). Modify `KeyBindings.swift` (append `getInfo` = ⌘I), `ContextMenuBuilder.swift` (Get Info, Calculate Hash), `CommandDispatcher.swift`. Scenario `92-get-info.json` (⌘I on a fixture file shows its name and size; the SHA-256 field shows the known hash of a fixture with fixed contents; Copy; Verify match/mismatch; add + delete an xattr, ⌘Z restores it; Remove Quarantine on a fixture given one by the fixture script).
- [ ] Implement per the Global Constraints (above 10 items asks first; folders: hashes disabled).
- [ ] `make test`, `make ui-check`, `make bench`; commit; update HANDOFF.

### Task 5: Part 1 gate and release v0.7.0

- [ ] `make test`, `make ui-check` twice in a row, `make bench`: all PASS.
- [ ] Whole-branch review against this plan's Global Constraints and Review Focus. Use the strongest model available, ideally Claude. Fix what it marks must-fix.
- [ ] Release v0.7.0 per `AGENTS.md` ("Release"). Update the README (features, shortcuts F6 / Space / ⌘I, roadmap) and the Homebrew cask.

## Part 2 → v0.8.0

### Task 6: PrivilegedRunner and permission editing

> Security-sensitive. If you can, let Claude do or review this task.

**Files:** Create `Sources/ExplorerCore/PrivilegedRunner.swift` (builds the `osascript` argument with each path escaped for AppleScript `quoted form of`. Allowed commands: `/bin/chmod`, `/usr/sbin/chown`, `/bin/chmod +a` for ACLs, `/bin/kill`. Refuses protected locations before running. Injectable runner for tests). Modify `PermissionInfo.swift` (planned changes as before → after). Modify `GetInfoPanelController.swift` (editable rows, owner/group pickers, "Apply to enclosed items…" with confirmation). Own items use plain `chmod` through `journal.perform`, so they're undoable; elevated changes record before → after for undo through the runner.
- [ ] Tests: escaping (quotes, spaces, `$()`, newline, backslash) produces exactly one literal argument each; protected paths are refused without calling the runner; planned changes for A and B.
- [ ] Implement; scenario `100-permissions.json` (own fixture file: change everyone to Read only, ⌘Z). Elevated paths are not UI-tested; they use the injected runner in unit tests.
- [ ] `make test`, `make ui-check`, `make bench`; commit; update HANDOFF.

### Task 7: Permission-error autofix (A / B / C)

**Files:** `Sources/ExplorerApp/OperationErrorSheet.swift` (offer the fix matched to the cause: A own item → add the missing u+r/u+w(+x); B other owner → `PrivilegedRunner`, prefer an ACL entry granting the current user the minimum right; C TCC → open System Settings at the Privacy pane via `x-apple.systempreferences:` URL), a cause classifier in core with tests. Every fix shows paths and before → after, and needs a confirmation. Scenario `101-autofix-own.json` (a read-only fixture file the operation can't write → offered fix A → applied → operation retried).
- [ ] Tests first; implement; checks; commit; update HANDOFF.

### Task 8: Wildcard search

**Files:** Create `Sources/ExplorerCore/SearchQuery.swift` (parse plain / glob / `re:`; glob → case-insensitive match) and `SubtreeSearch.swift` (background enumeration, skips packages, hidden items unless shown, and TCC-sensitive locations like ~/Library unless the search starts inside them; streaming batches; cap 10,000; cancellable). Modify the search field in `NavBarView.swift`, `BrowserState.swift` (search mode with results + Location column), `FileTableViewController.swift`. Append `find` = ⌘F. Scenario `102-search.json` (`*.txt` finds the fixtures' text files in subfolders; `re:^mxops-[ab]`; Esc returns to the folder).
- [ ] Tests first (parser and search over a temp tree); implement; checks; commit; update HANDOFF.

### Task 9: Sessions and frequent folders

**Files:** Create `Sources/ExplorerCore/SessionStore.swift` (named `WorkspaceState` files; rename and delete; invalid file names refused) and `FrequentFolders.swift` (decayed counts, half-life 14 days, top 8, hidden set). Modify `AppDelegate.swift` (File ▸ Save Session…, File ▸ Sessions ▸), `SidebarViewController.swift` (collapsible Frequent section, "Remove from Frequent"), the Recent ⌄ menu in `NavBarView.swift`. Scenarios `103-sessions.json`, `104-frequent.json` (UI-test mode uses an in-memory store, so nothing is written).
- [ ] Tests first; implement; checks; commit; update HANDOFF.

### Task 10: Processes using a file

**Files:** Create `Sources/ExplorerCore/ProcessScanner.swift` (libproc: every PID's open file descriptors and cwd under the given path; name, PID, user; skips its own process). Create `Sources/ExplorerApp/ProcessesPanelController.swift` (list, Quit = SIGTERM, Force Quit = SIGKILL, each confirmed; other users' processes via `PrivilegedRunner`). Context menu "Show Processes Using This…" on files, folders and volumes. Offer it when Eject or Move to Trash fails with EBUSY or "in use". Unit test: open a temp file in the test process via a child process (e.g. `/bin/sleep` with its cwd set to the temp dir) and find it. Scenario `105-processes.json` (the fixture script starts a `sleep` with cwd in opsfixtures; the panel lists it; Quit ends it).
- [ ] Tests first; implement; checks; commit; update HANDOFF.

### Task 11: Tags… editor and sidebar Tags

**Files:** `Sources/ExplorerApp/TagsEditorPanel.swift` (choose or add custom tags for the selection, undoable through the existing `setTags` operation), `SidebarViewController.swift` (Tags section: the 7 colours plus used tags; clicking one shows matching files in the table via `NSMetadataQuery` on `kMDItemUserTags`, with a Location column like search). Scenario `106-tags-sidebar.json`. Spotlight may not index `build/opsfixtures`: if so, the scenario asserts the section and menu only and the query is unit-tested with an injected source.
- [ ] Implement; checks; commit; update HANDOFF.

### Task 12: Part 2 gate and release v0.8.0

- [ ] All checks green, run twice. Whole-branch review with the strongest model available, with special attention to `PrivilegedRunner` and every elevation path. Fix the must-fix items.
- [ ] Release v0.8.0 per `AGENTS.md`. Update the README and the cask. Update HANDOFF: next = M6 (Settings, customizable toolbar, split/join, default folder viewer).
