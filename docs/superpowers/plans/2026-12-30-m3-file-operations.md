# M3 — File Operations Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A safe, undoable file-operations engine with progress and conflict handling, and the commands built on it: Move to Trash (⌫), permanent delete, inline and batch rename, new folder / text document / from template, duplicate, Merge Into, Compress/Extract (zip, 7z) — plus the M2 carry-over items assigned to M3.

**Architecture:** All file work lives in `ExplorerCore` behind one actor (`FileOperationQueue`) that runs operations off the main thread, reports progress as an `AsyncStream`, asks the UI to resolve conflicts through an async callback, and records an inverse for every reversible operation in an app-wide `UndoJournal`. The app layer adds commands, an inline/batch rename UI, a progress panel and a conflict sheet. Copy/cut/paste and drag & drop arrive in M4; in M3 the engine's copy/move paths are exercised by Duplicate, Merge Into, Extract and unit tests.

**Tech Stack:** Swift 6.3 (strict concurrency), AppKit, Foundation `FileManager`/POSIX (`copyfile`, `renamex_np`, `clonefile`), system `/usr/bin/ditto` and `/usr/bin/bsdtar` (libarchive 3.7.4) for archives, Swift Testing via `make test`.

**Spec:** `docs/superpowers/specs/2026-12-30-explorer-design.md` — goals 7–9, 17, §10 (Replace/undo safety, cross-volume verify), §14 items 27 (batch rename), 29, 30, 33, 34. Carry-overs: `docs/superpowers/notes/m1-carryover.md` (M3+), `docs/superpowers/notes/m2-carryover.md` (rows marked M3).

## Global Constraints

- macOS 26+, Swift 6 strict concurrency, pure AppKit, no third-party dependencies; only system tools `/usr/bin/ditto`, `/usr/bin/bsdtar` launched via `Process` with argument arrays (never a shell string).
- Main thread never touches the filesystem (no enumeration, stat, copy, move, trash, xattr, `fileExists`, `resourceValues`).
- **Nothing is hard-deleted except by the confirmed Delete Permanently command.** Replace moves the existing target to Trash; undo of create/copy/duplicate/extract/compress moves the created items to Trash.
- Cross-volume move: per file, copy completes and its size matches (and item count for folders) before that source file is removed; cancel or error leaves every not-yet-moved source intact.
- Symlinks are copied as symlinks (never followed); packages (`.app`, bundles) are copied whole; extended attributes, ACLs, flags and dates are preserved (`copyfile(COPYFILE_ALL | COPYFILE_NOFOLLOW_SRC)`, `COPYFILE_CLONE` when same volume).
- Naming (Explorer style, Windows habits): new folder **"New folder"**, then "New folder (2)"…; **"New Text Document.txt"**, "New Text Document (2).txt"; Duplicate **"Name - Copy.ext"**, "Name - Copy (2).ext"; Keep Both **"Name (2).ext"**. Numbering skips existing names; comparison is case-insensitive when the volume is (`volumeSupportsCaseSensitiveNamesKey`).
- Default key bindings (append-only `Command` raw values): Move to Trash **⌫** and **⌘⌫** (table focus only); Delete Permanently **⌥⌘⌫** and **⇧⌫**; Rename **F2** (one item → inline, several → batch sheet); New Folder **⇧⌘N**; New Text Document — unbound (menu + context menu in M4); Duplicate **⌘D**; Undo **⌘Z**, Redo **⇧⌘Z** (file undo only when the table has focus; text fields keep text undo); Compress/Extract/Merge Into — menu only, unbound.
- Progress panel appears only for operations running > 0.5 s; UI never blocks; every long operation has Cancel.
- Budgets (`make bench`) unchanged and must stay green: launch < 300 ms, first paint < 150 ms, metadata < 500 ms, idle memory < 60 MB, bundle < 10 MB; restore launch/first paint as M2.
- Tests and UI scenarios that modify files work only in temp dirs or `build/opsfixtures/` (recreated per scenario by a script); never in the user's folders. UI-test mode neither reads nor writes persisted state.
- Every new UI flow gets a `UITests/scenarios/5x-*.json` scenario; `make ui-check` all-PASS (currently 25). Commits end with a Co-Authored-By trailer naming the authoring model.

## Review Focus

1. **Case-only and swap renames** on case-insensitive APFS ("a.txt"→"A.txt"; batch rename where new names collide with other selected items' old names) must succeed, via `renamex_np(RENAME_SWAP/EXCL)` or temp names — owned by Task 3.
2. **Cancel or failure mid cross-volume move / merge** leaves sources of unfinished items intact and the undo record describing exactly what moved — Task 1 (unit tests with a disk image via `hdiutil`, cleaned up in `defer`).
3. **Permission denied / locked (`uchg`) / vanished items mid-operation** produce a per-item error list (Skip / Retry / Cancel), never a crash or silent loss — Task 1 + Task 5 sheet.
4. **Large operations** (10,000 small files, one 2 GB file) keep the UI responsive and progress monotonic with a sane ETA — Task 1 bench-style test + Task 5.
5. **Live reload during inline rename** must not cancel or reset the edit (FolderWatcher fires when the new name lands) — Task 4.

---

### Task 1: Core operation engine

**Files:** Create `Sources/ExplorerCore/FileOperation.swift`, `FileOperationQueue.swift`, `ConflictResolution.swift`, `UniqueName.swift`; Test `Tests/ExplorerCoreTests/FileOperationTests.swift`, `UniqueNameTests.swift`, `CrossVolumeMoveTests.swift`.

**Interfaces (produces):**
- `enum FileOperation: Sendable { case copy([URL], to: URL), move([URL], to: URL), trash([URL]), deletePermanently([URL]), createFolder(in: URL, name: String?), createFile(in: URL, name: String?, template: URL?), rename(URL, to: String), duplicate([URL]), mergeInto(source: URL, target: URL) }`
- `enum ConflictChoice: Sendable { case replace, skip, keepBoth }`; `struct ConflictRequest: Sendable { let source: URL; let existing: URL; let index: Int; let remaining: Int }`; resolver: `@Sendable (ConflictRequest) async -> (ConflictChoice, applyToAll: Bool)`
- `struct OperationProgress: Sendable { completedBytes, totalBytes: Int64; completedItems, totalItems: Int; currentName: String; eta: TimeInterval? }`
- `struct OperationError: Sendable { let url: URL; let message: String }` + `enum ErrorChoice { case skip, retry, cancel }` resolver like conflicts.
- `actor FileOperationQueue { func run(_ op: FileOperation, conflicts: ConflictResolver, errors: ErrorResolver) -> OperationHandle }`; `final class OperationHandle: Sendable { let progress: AsyncStream<OperationProgress>; func cancel(); var result: OperationResult { get async } }`; `struct OperationResult: Sendable { let created: [URL]; let undo: UndoRecord?; let errors: [OperationError]; let cancelled: Bool }`
- `enum UniqueName { static func next(for name: String, in folder: URL, style: .newItem | .copySuffix | .keepBoth, caseInsensitive: Bool, existing: Set<String>) -> String }` (pure; `existing` supplied by caller).

- [ ] **Step 1:** Tests for `UniqueName` (all naming rules from Global Constraints; extension handling incl. no extension, `.tar.gz` treated as `.gz`, dot-files; case-insensitive collision).
- [ ] **Step 2:** Tests for the engine in temp dirs: copy file/folder/symlink(preserved, not followed)/package; xattr + mtime preserved; same-volume move = atomic rename; folder onto same-named folder **merges** (spec §14.33), only same-named files raise conflicts; Replace sends the old item to Trash (assert it's in `~/.Trash` via `trashItem(resultingItemURL:)`, then clean it up); Keep Both naming; applyToAll; Skip; cancel mid-copy (large file) leaves no partial target and source intact; permission-denied item → error resolver called, Skip continues; vanished source → error; `createFile` with template copies contents; `mergeInto` empties source then trashes it.
- [ ] **Step 3:** Cross-volume tests (`CrossVolumeMoveTests`): `hdiutil create -size 64m -fs APFS` + attach in `build/`, `defer` detach+delete; move 50 files, cancel after N → exactly N sources gone and N targets present and size-verified. Also covers m2-carryover "mountPointsNotCrossed characterization (hdiutil)".
- [ ] **Step 4:** Implement. Copy with `copyfile` (clone on same volume, progress callback for bytes), enumeration off-main with `FileManager.enumerator(includingPropertiesForKeys:options: [])`, cancellation checked per file and per chunk. Trash via `FileManager.trashItem` recording `resultingItemURL`.
- [ ] **Step 5:** `make test` green; commit.

### Task 2: Undo journal

**Files:** Create `Sources/ExplorerCore/UndoJournal.swift`; Test `UndoJournalTests.swift`.
**Interfaces:** `struct UndoRecord: Sendable { let title: String; let steps: [UndoStep] }` with `enum UndoStep { case moveBack(from: URL, to: URL), trashCreated(URL), restoreFromTrash(trashURL: URL, original: URL), renameBack(from: URL, to: URL) }`; `actor UndoJournal { func push(_:); func undo(using: FileOperationQueue) async -> OperationResult?; func redo(...); var canUndo/canRedo; var undoTitle/redoTitle }` (title e.g. "Undo Move to Trash", "Undo Rename"). Redo re-runs the original operation (journal stores it).
- [ ] Tests: undo of each operation kind restores the exact prior state (names, contents); undo after the user changed things externally (target gone/renamed) fails gracefully with an error, journal stays consistent; redo; new action clears redo stack; permanent delete pushes nothing; stack capped at 100 groups.
- [ ] Implement, `make test`, commit.

### Task 3: Rename and batch-rename model

**Files:** Create `Sources/ExplorerCore/RenamePlan.swift`; Test `RenamePlanTests.swift`.
**Interfaces:** `enum RenameMode: Sendable { case format(text: String, counter: Counter?, date: DateStamp?), replace(find: String, with: String, caseSensitive: Bool), add(text: String, position: .before | .after) }`; `struct Counter { start: Int; digits: Int; position: .before | .after }`; `struct DateStamp { source: .modified | .created | .today; format: String /* default "yyyy-MM-dd" */ }`; `struct RenamePlan { static func preview(items: [FileItem] /* table order */, mode: RenameMode, existingNames: Set<String>, caseInsensitive: Bool) -> [RenamePreview] }`; `struct RenamePreview { let item: FileItem; let newName: String; let problem: RenameProblem? }` with `RenameProblem: .empty, .invalidCharacter(":" or "/"), .tooLong(>255 UTF-8 bytes), .duplicateInBatch, .existsInFolder, .unchanged`. Extensions always preserved (folders have none; packages keep `.app`). Format = `text` + (date with "_" prefix if text non-empty) + (counter with "_" prefix) e.g. `Trip_2026-12-30_001.jpg`; counter `.before` gives `001_Trip.jpg`.
- [ ] Tests incl. Review Focus 1 (swap and case-only), all problems, numbering follows given order, date source per item.
- [ ] Engine: `FileOperation.batchRename([(URL, String)])` (append case) executes atomically-as-possible: two-phase via temp names inside the same folder when any target name is a source name in the batch; one `UndoRecord`. Implement + `make test` + commit.

### Task 4: Commands, inline rename, trash/delete in the app

**Files:** Modify `KeyBindings.swift` (append `moveToTrash, deletePermanently, rename, newFolder, newTextDocument, duplicate, undo, redo, compress, extract, mergeInto` — check none exist), `CommandDispatcher.swift`, `AppDelegate.swift` (File ▸ New Folder / New ▸ / Duplicate / Rename / Compress ▸ Zip | 7z / Extract / Merge Into… / Move to Trash / Delete Permanently; Edit ▸ Undo/Redo show journal titles when the table is first responder), `FileTableViewController.swift`, `BrowserState.swift`; Create `Sources/ExplorerApp/OperationsController.swift` (one per app: owns `FileOperationQueue`, `UndoJournal`, presents panels, maps results to selection).
- Inline rename: F2 or click-pause-click on the selected row's name (Finder's delay); editor selects the base name without extension; Enter commits, Escape cancels, click elsewhere commits; invalid name → alert and stay in edit; live reloads while editing never end the edit (Review Focus 5); after commit the renamed item stays selected.
- Move to Trash: selection → trash, no confirmation (Explorer/Finder), selection moves to the next row; sound like Finder (`NSSound(named: "dragToTrash")` optional, off in UI-test mode).
- Delete Permanently: sheet "Permanently delete N items? You can't undo this action." (Delete / Cancel, Cancel default).
- New Folder / New Text Document: create, then select the new row and start inline rename once the listing contains it.
- Duplicate: next to original with "- Copy" names; new items selected.
- Surfaces m1 carry "NSWorkspace.open failure only logged" as an alert.
- [ ] Unit/app tests for dispatcher wiring and selection-after-op rules; scenarios `50-trash-undo` (⌫ then ⌘Z restores), `51-rename-inline` (F2, type, Enter; Escape cancels; extension preserved), `52-new-folder` (⇧⌘N + typing), `53-delete-permanent` (⇧⌫ confirm sheet: Cancel keeps; Delete removes), `54-duplicate`. Fixtures via `scripts/make-opsfixtures.sh` → `build/opsfixtures/` recreated before each 5x scenario.
- [ ] `make test`, `make ui-check`, `make bench`; commit.

### Task 5: Progress panel, conflict sheet, error sheet

**Files:** Create `Sources/ExplorerApp/ProgressPanelController.swift`, `ConflictSheet.swift`, `OperationErrorSheet.swift`.
- Progress: one floating utility window per app listing running operations (Finder style): title ("Copying 1,234 items to Photos"), bar, "1.2 GB of 4.0 GB — About 2 minutes", per-op ✕ cancel; shown after 0.5 s, hidden when empty. Status bar shows "Working…" while any op runs.
- Conflict sheet (on the window that started the op): "An item named “X” already exists in “Folder”." with both items' icon/size/date, buttons **Replace / Skip / Keep Both**, checkbox **Do this for all remaining conflicts (N)**; folder-onto-folder never asks (merge).
- Error sheet: item, reason, **Skip / Retry / Cancel**, "apply to all".
- [ ] Scenario `55-conflict` (duplicate-then-merge path or Merge Into with a same-named file: choose Keep Both, verify names); `56-progress` (operation on a generated 300 MB file in `build/opsfixtures` shows the panel and Cancel stops it, sources intact). `make test`, `make ui-check`, `make bench`; commit.

### Task 6: Batch rename sheet

**Files:** Create `Sources/ExplorerApp/BatchRenameSheet.swift`.
- F2 / Rename with >1 selected opens "Rename N items": mode popup (Format / Replace Text / Add Text) with fields per `RenameMode`; live preview table "Old name → New name" with problem rows in red and reason; **Rename** disabled while any problem exists; one ⌘Z undoes all. Numbering follows the table's current order.
- [ ] Scenario `57-batch-rename` (3 files → `Trip_001…003`, then ⌘Z restores). `make test`, `make ui-check`; commit.

### Task 7: Templates, Merge Into, Compress / Extract

**Files:** Create `Sources/ExplorerCore/ArchiveService.swift`, `Templates.swift`; App menu wiring in `AppDelegate.swift`/`OperationsController.swift`; Tests `ArchiveServiceTests.swift`, `TemplatesTests.swift`.
- Templates: folder `~/Library/Application Support/MacExplorer/Templates` seeded on first run if missing with `Text Document.txt` (empty), `Markdown Document.md` ("# "), `Rich Text Document.rtf` (minimal RTF); File ▸ New ▸ lists them (display name = file name without extension, sorted) + separator + "Open Templates Folder"; choosing copies with numbering rule and starts inline rename. UI-test mode uses a temp templates dir (env `EXPLORER_TEMPLATES_DIR`).
- Merge Into…: enabled with exactly two folders selected (target = the one chosen in a small sheet "Merge “A” into “B”" with a swap button) or one folder (NSOpenPanel for target); runs `.mergeInto`.
- Compress ▸ Zip: `ditto -c -k --sequesterRsrc --keepParent` for one item → `Name.zip`; several → `Archive.zip` (unique), staging via a temp folder of clones. Compress ▸ 7z: `bsdtar -c --format 7zip -f <out> -C <parent> <names…>`. Extract (on `.zip`/`.7z`): `bsdtar -x -f <archive> -C <tempDirOnSameVolume>`; if the archive has exactly one top-level item, move it next to the archive (unique-named), else move the temp folder to `ArchiveName/` (unique); temp cleaned on cancel/failure. Progress: indeterminate + bytes read from archive size; Cancel terminates the process. Undo trashes the result. Archive paths with `..` or absolute members are rejected (zip-slip) — check listing (`bsdtar -t`) before extracting.
- [ ] Tests: round-trip zip and 7z (names with spaces, unicode, nested folders, symlink), one-vs-many top-level extraction, zip-slip archive rejected (build one in-test), cancel cleans temp, templates seeding idempotent. Scenarios `58-compress-extract` (Compress ▸ Zip on 2 items → Archive.zip; Extract → Archive folder), `59-new-from-template`. `make test`, `make ui-check`, `make bench`; commit.

### Task 8: M2 carry-overs for live updates and status

**Files:** `FolderWatcher.swift`, `BrowserState.swift`, `SelectionSizer.swift`, `DirectoryLister.swift`, `StatusBarView.swift`, `UITests/scenarios/45-status.json`, `48-*.json`.
- FSEvents: honour `MustScanSubDirs` only when the flagged path is the watched folder or a direct child; skip republishing a listing identical to the previous one (by URL+mtime+size set); back-off: if a listing took > 300 ms, coalesce the next window to 1 s.
- Selection identity by URL, not full `FileItem` (T7 m1 / T9 M5): metadata pass and folder mtime changes don't restart sums.
- "0 items" not shown beside a folder error (T7 m3); `45-status` "bytes" assertion made exact (T7 m7); hidden-files toggle counts as a user action for the selection rule (T8 M2); `DirectoryLister` drops entries that vanish mid-listing instead of yielding empty-kind items (m1 carry); scenario 48 cleans `Beta2` on failure (T9 M6).
- [ ] Tests for each; `make test`, `make ui-check`, `make bench`; commit.

### Task 9: Milestone gate

- [ ] **Step 1:** `make test && make ui-check && make bench` all green; bench ×3.
- [ ] **Step 2:** Controller dispatches a `fable` whole-branch review (code vs spec/plan; safety review of every destructive path — trash, replace, delete permanently, cross-volume move, merge, extract; screenshots of progress panel, conflict sheet, batch rename sheet vs Finder, light + dark). One fix wave via `sonnet`. Then user sign-off with screenshots and a short hand-test list (real external drive move, iCloud Drive item, network share if available).
