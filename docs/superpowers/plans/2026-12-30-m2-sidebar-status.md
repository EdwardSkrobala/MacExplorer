# M2 — Sidebar, Status Bar, Columns, Hidden Files, Live Updates — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking. Model routing per `CLAUDE.md`: implementers = `sonnet`, reviewers = `fable`.

**Goal:** Add the hideable sidebar (Favorites / iCloud Drive / Locations with eject and pinning), the Explorer-style status bar (items · selection + size · free space), optional table columns with persisted layout and folders-first toggle, the hidden-files toggle, and live folder updates — while staying inside all M1 budgets.

**Architecture:** Pure logic in `ExplorerCore` (FolderWatcher, SizeCalculator, VolumeInfo, SidebarModel, new commands), AppKit views in `ExplorerApp`. The window's content area becomes an `NSSplitView` (sidebar | file table) with the status bar beneath it.

**Tech Stack:** Swift 6.3, SwiftPM, AppKit, CoreServices (FSEvents), Swift Testing, zero third-party deps.

**Spec:** `docs/superpowers/specs/2026-12-30-explorer-design.md` (§2 goals 4, 5, 6, 13, 14; §5 budgets; §9 milestone 2). Carry-over: `docs/superpowers/notes/m1-carryover.md` (M2 section).

## Global Constraints

- macOS 26+, Swift 6 strict concurrency, pure AppKit (no SwiftUI), no third-party dependencies.
- Main thread never does directory enumeration, metadata fetches or `stat`-backed calls (`standardizedFileURL`, `resourceValues`, `fileExists`) — including the sidebar and status bar.
- Budgets (`make bench`): launch < 300 ms; first paint < 150 ms; metadata < 500 ms; idle memory < 60 MB (currently ~52); bundle < 10 MB.
- Windows-style keys; new defaults: toggle sidebar ⌃⌘S, toggle hidden files ⌘⇧. (key `"."` + command+shift). `Command` raw values are persisted: only append cases.
- Finder look: source-list sidebar (`NSOutlineView` `.sourceList` style, section headers "Favorites", "iCloud", "Locations"), SF Symbols for sidebar items, status bar 22 pt high with 11 pt secondary text.
- Accessibility identifiers (exact): `sidebar`, `sidebarToggle`, `statusBar`, `statusItems`, `statusSelection`, `statusFree`. AXValue contracts: `statusItems` = e.g. `"9 items"` / `"1 item"`; `statusSelection` = `""` when nothing selected, else e.g. `"2 items selected  10 bytes"` (size part may read `"Calculating…"` transiently); `statusFree` = `"<size> available on <volume>"`; sidebar rows' AX title = displayed name.
- Persisted UserDefaults keys: `sidebarCollapsed` (Bool), `sidebarWidth` (Double), `pinnedFolders` (Data, bookmarks), `tableColumns` (Data: ordered ids + widths + hidden set), existing `sort`, `showHidden`. UI-test mode (`EXPLORER_UI_TEST=1`) neither reads nor writes any of them (defaults: sidebar visible, width 180).
- Every new UI flow gets a `UITests/scenarios/4x-*.json` scenario (one app launch per file); `make ui-check` must stay all-PASS (AX is granted).
- Commits end with a Co-Authored-By trailer naming the authoring model.

## Review Focus

1. **Volume unmounted while shown** (eject from sidebar or externally) while it is the current folder: browser navigates to Home, sidebar row disappears, no crash. → Task 6 scenario + Task 4 test.
2. **Folder deleted or renamed while open** (FSEvents): table shows "This folder no longer exists." instead of stale rows; navigating away works. → Task 9 test + scenario.
3. **Huge selection sizing** (⌘A in a folder with large subtrees): status bar shows "Calculating…", UI stays responsive, a new selection cancels the old sum. → Task 3 test (cancellation) + Task 7 scenario.
4. **Pinned folder that later disappears** (bookmark unresolvable): sidebar shows it dimmed/omitted without crashing; "Remove from Sidebar" still works. → Task 4 test.
5. **Event storms** (a build writing thousands of files into the open folder): reloads are coalesced (≤ 1 per 300 ms), selection and scroll preserved, no main-thread stalls. → Task 2 test (coalescing) + Task 9.

---

### Task 1: Core carry-over — lexical path identity + real volume roots

**Files:** Modify `Sources/ExplorerCore/NavigationHistory.swift`, `PathParser.swift`; Modify `Sources/ExplorerApp/AddressBarView.swift`, `FileTableViewController.swift` (call sites); Tests `NavigationHistoryTests.swift`, `PathParserTests.swift`.

**Interfaces — Produces:**
```swift
extension URL { public var lexicalPath: String }   // standardized (lexical, no stat), no trailing "/" except root
public struct VolumeRoot: Sendable, Equatable { public let url: URL; public let name: String }
extension PathParser {
  public static func volumeRoot(for url: URL) -> VolumeRoot?   // via .volumeURLKey + .volumeLocalizedNameKey (filesystem-touching: off-main)
}
```
`NavigationHistory` compares by `lexicalPath`; `PathParser.segments(for:)` uses `volumeRoot(for:)` instead of the `/Volumes/` string rule. App call sites stop calling `standardizedFileURL` on main (compute off-main where needed, else use `lexicalPath`).

- [ ] **Step 1:** Failing tests: `lexicalPathStripsDotsAndTrailingSlash`, `historyComparesLexically` (`/a/b/../c` == `/a/c`), `volumeRootOfHomeIsStartupVolume` (url == `/`, name == startup volume name), `segmentsUseVolumeRoot` (first segment url == `volumeRoot(for:)!.url`).
- [ ] **Step 2:** `make test` → FAIL. **Step 3:** Implement + update call sites. **Step 4:** `make test && make ui-check` → all PASS.
- [ ] **Step 5:** Commit `refactor(core): lexical path identity, real volume roots`.

---

### Task 2: `FolderWatcher` (FSEvents)

**Files:** Create `Sources/ExplorerCore/FolderWatcher.swift`; Test `Tests/ExplorerCoreTests/FolderWatcherTests.swift`.

**Interfaces — Produces:**
```swift
public final class FolderWatcher: @unchecked Sendable {
  public enum Event: Sendable, Equatable { case contentsChanged, folderGone }
  /// Watches `folder` (non-recursive interest: events for the folder itself and its direct children).
  /// Coalesces: at most one callback per `latency` (default 0.3 s). Callback on an internal serial queue.
  public init(folder: URL, latency: TimeInterval = 0.3, handler: @escaping @Sendable (Event) -> Void)
  public func start(); public func stop()   // idempotent; deinit stops
}
```
Use `FSEventStreamCreate` with `kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer`, dispatch queue. Ignore events in grandchildren paths. `folderGone` when the watched folder itself is removed/renamed (check `kFSEventStreamEventFlagItemRemoved/Renamed` on the folder path, confirm absence).

- [ ] **Step 1:** Failing tests (temp dirs; await with 3 s timeout): `createFileFires`, `deleteFileFires`, `grandchildChangeIgnored` (write into `sub/x` → no event within 1 s), `burstIsCoalesced` (create 500 files quickly → ≤ 3 callbacks), `folderRemovalReportsGone`, `stopSilences`.
- [ ] **Step 2:** FAIL → **Step 3:** implement → **Step 4:** `make test` PASS.
- [ ] **Step 5:** Commit `feat(core): FSEvents folder watcher`.

---

### Task 3: `SizeCalculator` + `VolumeInfo`

**Files:** Create `Sources/ExplorerCore/SizeCalculator.swift`, `VolumeInfo.swift`; Tests `SizeCalculatorTests.swift`, `VolumeInfoTests.swift`.

**Interfaces — Produces:**
```swift
public enum SizeCalculator {
  /// Sum of logical file sizes (fileSizeKey) of the items; folders recursed (symlinks not followed, packages recursed).
  /// Cooperative cancellation: throws CancellationError promptly (checks every 256 entries).
  public static func totalSize(of urls: [URL]) async throws -> Int64
}
public struct VolumeInfo: Sendable, Equatable {
  public let name: String; public let availableBytes: Int64
  public static func of(_ url: URL) throws -> VolumeInfo   // volumeAvailableCapacityForImportantUsageKey; filesystem-touching
}
```
- [ ] **Step 1:** Failing tests: `sumsFilesAndNestedFolders` (files 10 + 20 bytes, folder with 5-byte file → 35), `symlinkNotFollowed`, `unreadableSubfolderSkipped` (chmod 000 subfolder → counts the rest, no throw), `cancellationStopsQuickly` (10k-file tree, cancel after 5 ms → throws `CancellationError` within 100 ms), `volumeInfoOfHome` (name non-empty, availableBytes > 0).
- [ ] **Step 2:** FAIL → **Step 3:** implement → **Step 4:** PASS. **Step 5:** Commit `feat(core): size calculator and volume info`.

---

### Task 4: `SidebarModel`

**Files:** Create `Sources/ExplorerCore/SidebarModel.swift`; Test `SidebarModelTests.swift`.

**Interfaces — Produces:**
```swift
public struct SidebarItem: Sendable, Equatable, Identifiable {
  public enum Kind: Sendable, Equatable { case favorite, pinned, iCloud, volume(ejectable: Bool) }
  public var id: URL { url }
  public let url: URL; public let title: String; public let symbol: String; public let kind: Kind
}
public struct SidebarSection: Sendable, Equatable { public let title: String; public let items: [SidebarItem] }
public struct SidebarModel: Sendable, Equatable {
  public private(set) var pinned: [URL]
  public init(pinned: [URL] = [])
  public mutating func pin(_ url: URL)        // no duplicates (lexicalPath), no duplicate of a default favorite, appended
  public mutating func unpin(_ url: URL)
  public mutating func movePinned(from: Int, to: Int)
  /// Builds sections from filesystem state (off-main): Favorites = Desktop, Documents, Downloads, Home, Applications (only existing) + pinned (existing only);
  /// "iCloud" = iCloud Drive (~/Library/Mobile Documents/com~apple~CloudDocs) if present; "Locations" = mounted volumes
  /// (FileManager.mountedVolumeURLs(skipHiddenVolumes)), startup volume first, ejectable flag from .volumeIsEjectableKey/.volumeIsRemovableKey.
  public func sections(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [SidebarSection]
  public static func encodePinned(_ urls: [URL]) -> Data      // bookmark data array
  public static func decodePinned(_ data: Data) -> [URL]      // unresolvable bookmarks dropped
}
```
Symbols: Desktop `menubar.dock.rectangle`, Documents `doc`, Downloads `arrow.down.circle`, Home `house`, Applications `square.grid.3x3`, pinned `folder`, iCloud `icloud`, startup volume `internaldrive`, external `externaldrive`, network `network`.

- [ ] **Step 1:** Failing tests: `favoritesOrder` (with a temp "home" containing Desktop/Documents/Downloads → titles in spec order, missing ones omitted), `pinDedupes`, `pinIgnoresDefaultFavorite`, `unpinRemoves`, `movePinned`, `missingPinnedOmitted` (pinned folder deleted → absent from sections, still in `pinned`), `bookmarkRoundTrip`, `unresolvableBookmarkDropped`, `locationsStartWithStartupVolume`.
- [ ] **Step 2:** FAIL → **Step 3:** implement → **Step 4:** PASS. **Step 5:** Commit `feat(core): sidebar model`.

---

### Task 5: New commands + `FileItem` fields for optional columns

**Files:** Modify `Sources/ExplorerCore/KeyBindings.swift`, `FileItem.swift`, `DirectoryLister.swift`; Tests `KeyBindingsTests.swift`, `DirectoryListerTests.swift`.

**Interfaces — Produces:**
- `Command` appends `toggleSidebar`, `toggleHiddenFiles` (after `refresh`). Defaults: toggleSidebar = ⌃⌘S (`"s"`, [.control,.command]); toggleHiddenFiles = ⌘⇧. (`"."`, [.command,.shift]). `"."` added to the key-name set (and to CommandDispatcher's key-code map in Task 6/8: kVK_ANSI_Period).
- `FileItem` adds `public let dateAdded: Date?` (`.addedToDirectoryDateKey`, detailed pass only; nil in names pass) and `public var fileExtension: String { (name as NSString).pathExtension }`.
- `SortKey` appends `dateCreated`, `dateAdded`, `fileExtension` (nil-last rule applies).

- [ ] **Step 1:** Failing tests: `newDefaultsBound`, `savedBindingsWithoutNewCommandsGetDefaults` (decode JSON lacking the new keys → defaults present), `dateAddedFilledInDetailedPass`, `sortByExtension`, `sortByDateAddedNilLast`.
- [ ] **Step 2:** FAIL → **Step 3:** implement → **Step 4:** `make test` PASS; `make bench` metadata still < 500.
- [ ] **Step 5:** Commit `feat(core): sidebar/hidden commands, date-added and extension columns`.

---

### Task 6: Sidebar UI (hideable, eject, pinning)

**Files:** Create `Sources/ExplorerApp/SidebarViewController.swift`, `SidebarCells.swift`, `VolumeMonitor.swift`; Modify `BrowserWindowController.swift` (split view), `NavBarView.swift` (`sidebarToggle` button, SF Symbol `sidebar.left`, leftmost); Create `UITests/scenarios/40-sidebar.json`, `41-sidebar-toggle.json`.

**Interfaces:**
- Consumes: `SidebarModel`, `SidebarItem`, `BrowserState.navigate`, `Command.toggleSidebar`, `VolumeRoot`.
- Produces: `@MainActor final class SidebarViewController: NSViewController { var onSelect: ((URL) -> Void)?; func reload(); func highlight(_ folder: URL) }` — `NSOutlineView` source list (`sidebar` id), sections as group rows; rebuilds sections off-main via `SidebarModel.sections` on launch, on volume mount/unmount (`VolumeMonitor` wraps `NSWorkspace.didMountNotification/didUnmountNotification/didRenameVolumeNotification`) and on pin changes. Clicking a row navigates; current folder highlighted when it is a sidebar item. Ejectable volumes show an `eject` button → `NSWorkspace.shared.unmountAndEjectDevice(at:)` off-main; failure → NSAlert with the error. If the current folder is on an unmounted volume → navigate Home.
- Pinning: drag folder(s) from the file table or Finder onto Favorites → `pin`; row context menu "Remove from Sidebar" on pinned items; drag within pinned to reorder. Persist `pinnedFolders` (not in UI-test mode).
- Split view: `NSSplitView` vertical, sidebar min 140 / max 320 / default 180; collapse by toolbar button, ⌃⌘S, or dragging below min; collapsed state and width persisted. Window min width stays 640.

- [ ] **Step 1:** Scenarios: `40-sidebar` (open `$FIXTURES`; waitFor `sidebar`; click sidebar row "Home" via new axdrive step `{"clickRow": {"id":"sidebar","title":"Home"}}` → addressBar == `$HOME`; screenshot `sidebar`). `41-sidebar-toggle` (key `s` mods [control, command] → `assertHidden sidebar` (new step: element absent or AXHidden/zero width); again → visible; `click sidebarToggle` → hidden). Add `clickRow` and `assertHidden` step types to axdrive with unit-free validation.
- [ ] **Step 2:** `make ui-check` → new scenarios FAIL. **Step 3:** Implement. **Step 4:** `make test && make ui-check && make bench` → all PASS; view `build/screens/sidebar.png`.
- [ ] **Step 5:** Commit `feat(app): hideable sidebar with volumes and pinning`.

---

### Task 7: Status bar

**Files:** Create `Sources/ExplorerApp/StatusBarView.swift`, `SelectionSizer.swift`; Modify `BrowserWindowController.swift`, `FileTableViewController.swift` (selection-changed callback); Create `UITests/scenarios/45-status.json`.

**Interfaces:**
- Consumes: `BrowserState.items` (+ `showHidden` already applied), table selection, `SizeCalculator.totalSize`, `VolumeInfo.of`.
- Produces: `StatusBarView` (22 pt, below the split view, ids per Global Constraints). Left: `"N items"` / `"1 item"` (ByteCount-free count, grouping separators). Middle: empty when no selection; `"K items selected"` / `"1 item selected"` + two spaces + size: files-only selection → immediate sum of known sizes; any folder → `"Calculating…"` then the `SizeCalculator` result (`SelectionSizer` owns one cancellable Task; new selection cancels). Size via `Formatters` (Finder style, "Zero bytes"). Right: `"<free> available on <volume>"`, refreshed on navigation, on volume change and every 30 s while the window is key (off-main).
- `FileTableViewController` exposes `var onSelectionChange: (([FileItem]) -> Void)?`.

- [ ] **Step 1:** Scenario `45-status`: open `$FIXTURES`; `assertValue statusItems equals "9 items"`; `type "file2"` → `assertValue statusSelection contains "1 item selected"` and `contains "4 bytes"`; `key a mods [command]` (table focused) → `statusSelection contains "9 items selected"`; `assertValue statusFree contains "available on"`; screenshot `status`.
- [ ] **Step 2:** FAIL → **Step 3:** implement → **Step 4:** all PASS (bench idle memory < 60).
- [ ] **Step 5:** Commit `feat(app): status bar with async selection size and free space`.

---

### Task 8: Columns, folders-first, hidden files

**Files:** Modify `Sources/ExplorerApp/FileTableViewController.swift`, `FileTableCells.swift`, `Formatters.swift`, `AppDelegate.swift` (View menu), `CommandDispatcher.swift` (period key code), `BrowserWindowController.swift` (handlers); Create `Sources/ExplorerApp/ColumnLayout.swift`; Create `UITests/scenarios/46-hidden.json`.

**Interfaces:**
- Consumes: `SortKey` new cases, `FileItem.dateAdded/fileExtension`, `Command.toggleHiddenFiles`, `BrowserState.showHidden`, `FileSortDescriptor.foldersFirst`.
- Produces: `struct ColumnLayout: Codable, Equatable { var order: [String]; var widths: [String: Double]; var hidden: Set<String>; static let `default` }` (ids: `name, dateModified, dateCreated, dateAdded, kind, size, fileExtension`; default visible: name, dateModified, kind, size; `name` can't be hidden). Header right-click menu: checkable column items + separator + "Keep Folders on Top" (toggles `sort.foldersFirst`). Column reorder/resize/visibility persisted to `tableColumns` (not in UI-test mode). View menu: "Show Hidden Files ⌘⇧." (checkmark), "Hide Sidebar / Show Sidebar ⌃⌘S". Toggling hidden files reloads, keeping selection.

- [ ] **Step 1:** Scenario `46-hidden`: open `$FIXTURES`; rowCount 9; `key . mods [command, shift]` → rowCount 10; again → 9.
- [ ] **Step 2:** FAIL → **Step 3:** implement → **Step 4:** all PASS; screenshot of header menu not required.
- [ ] **Step 5:** Commit `feat(app): optional columns, folders-first toggle, hidden files`.

---

### Task 9: Live updates

**Files:** Modify `Sources/ExplorerApp/BrowserState.swift`; Create `UITests/scenarios/47-live.json`; add axdrive step `{"shell": "<command>"}` (runs `/bin/sh -c` with `$FIXTURES` substituted; for test setup only).

**Interfaces:**
- Consumes: `FolderWatcher`, `BrowserState.reload()` (same-folder path keeps selection/scroll), `ListingError.notFound`.
- Produces: `BrowserState` owns one `FolderWatcher` for `history.current`, replaced on every navigation, stopped on window close. `.contentsChanged` → hop to main → `reload()` (coalescing via watcher latency; at most one reload in flight, a trailing one if events arrived meanwhile). `.folderGone` → show `notFound` message (listingError) and clear items.

- [ ] **Step 1:** Scenario `47-live`: open `$FIXTURES/Beta`; rowCount 0; `shell "touch $FIXTURES/Beta/new.txt"`; `assertRowCount fileTable equals 1` (retry up to 3 s); `shell "rm $FIXTURES/Beta/new.txt"`; rowCount 0. Second scenario `48-live-gone.json`: open `$FIXTURES/Beta`; `shell "mv $FIXTURES/Beta $FIXTURES/Beta2"`; `waitFor listingMessage`; `shell "mv $FIXTURES/Beta2 $FIXTURES/Beta"` (cleanup).
- [ ] **Step 2:** FAIL → **Step 3:** implement → **Step 4:** all PASS.
- [ ] **Step 5:** Commit `feat(app): live folder updates`.

---

### Task 10: Milestone gate

- [ ] **Step 1:** `make test && make ui-check && make bench` all green; bench idle memory < 60 (3 runs).
- [ ] **Step 2:** Controller dispatches a `fable` whole-branch review (code vs spec/plan + screenshots vs Finder incl. sidebar and status bar; plus a light-mode screenshot: in UI-test mode the app honours env `EXPLORER_APPEARANCE=light|dark` (sets `NSApp.appearance`; add in Task 7) — never change the user's system appearance). One fix wave via `sonnet`. Then user sign-off with screenshots.
