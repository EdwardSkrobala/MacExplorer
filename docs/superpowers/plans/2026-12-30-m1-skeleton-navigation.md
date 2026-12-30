# M1 — Skeleton, File Table, Navigation, Harness — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking. Model routing per `CLAUDE.md`: implementers = `sonnet`, reviewers = `fable`.

**Goal:** A launchable, signed `Explorer.app` showing one window with an Explorer-style chrome (placeholder single-tab strip, nav row with Back/Forward/Up/Recent, breadcrumb address bar), a Finder-styled file table listing a folder, Windows-style navigation keys — plus the full test/UI-check/bench harness.

**Architecture:** SwiftPM package: `ExplorerCore` (pure logic, no AppKit, Swift Testing), `ExplorerApp` (pure AppKit executable, product `Explorer`), `axdrive` (dev-only AX driver). A `Makefile` fronts every agent-runnable action.

**Tech Stack:** Swift 6.3, SwiftPM, AppKit, Swift Testing, ApplicationServices (AX), zero third-party deps.

**Spec:** `docs/superpowers/specs/2026-12-30-explorer-design.md` (§2 goals 1–2, 4 partial; §5; §7; §8; §10 tabs/signing/UI automation).

## Global Constraints

- macOS 26+ (`.macOS(.v26)`), Apple Silicon, Swift 6 language mode, strict concurrency.
- Pure AppKit, **no SwiftUI**, **no third-party dependencies**.
- Not sandboxed. Bundle id `local.explorer.app`. Signed with stable self-signed identity "Explorer Local Dev" (fallback ad-hoc `-` if absent, with a warning).
- Main thread never does directory enumeration or metadata fetches.
- Budgets: cold launch < 300 ms; 10 000-entry folder first paint < 150 ms, full metadata < 500 ms; idle memory < 60 MB; bundle < 10 MB.
- Windows-style keys; ⌫/Enter/F2/Space act only when the file table is first responder.
- Every interactive view has a stable `accessibilityIdentifier` (list in Task 5).
- Commit after each task; messages end with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

## Review Focus

1. **Unreadable folder** (e.g. `~/Library/Mail` without Full Disk Access, or folder deleted while open): table shows an inline message "You don't have permission to view this folder" / "This folder no longer exists"; nav buttons still work; no crash. → test in Task 2 (`accessDenied`, `notFound`), UI scenario in Task 7.
2. **Symlinks**: symlink to a folder navigates into the target (breadcrumb shows the link's path, like Finder); broken symlink lists and opening it shows an error, not a crash. → tests in Task 2.
3. **Packages** (`.app`, `.rtfd`, `.photoslibrary`) are files: Enter opens via NSWorkspace, never navigates into them. → test in Task 2.
4. **Root & volumes**: at `/` Up is disabled; breadcrumb for `/` shows the startup volume name; `/Volumes/X/...` starts at the volume name. → tests in Task 3.
5. **Odd names**: NFD-normalised unicode (APFS), emoji, leading dots, 255-char names, names containing `/` shown as `:` on disk — sort like Finder (`localizedStandardCompare`) and display correctly. → tests in Task 2.

---

### Task 1: Package skeleton + test runner

**Files:**
- Create: `Package.swift`, `Makefile`, `.gitignore` (`.build/`, `build/`)
- Create: `Sources/ExplorerCore/ExplorerCore.swift` (`public enum ExplorerCore { public static let version = "0.1.0" }`)
- Create: `Sources/ExplorerApp/main.swift` (temporary: prints version), `Sources/axdrive/main.swift` (temporary stub)
- Test: `Tests/ExplorerCoreTests/SmokeTests.swift`

**Interfaces:** Produces targets `ExplorerCore` (library), `ExplorerApp` (executable, product name `Explorer`), `axdrive` (executable), `ExplorerCoreTests`.

- [ ] **Step 1:** Write `SmokeTests.swift`: `@Test func versionIsSet() { #expect(ExplorerCore.version == "0.1.0") }` using `import Testing`.
- [ ] **Step 2:** Write `Package.swift` (tools 6.2+, platforms `.macOS(.v26)`) and `Makefile` with target `test: ; swift test`.
- [ ] **Step 3:** Run `make test`. Expected: 1 test passed. **If Swift Testing is unavailable under Command Line Tools**, switch to XCTest for all test files in this plan and record that in `CLAUDE.md` under a "Toolchain notes" heading.
- [ ] **Step 4:** Commit `chore: package skeleton and test runner`.

---

### Task 2: `FileItem` + `DirectoryLister`

**Files:**
- Create: `Sources/ExplorerCore/FileItem.swift`, `Sources/ExplorerCore/DirectoryLister.swift`, `Sources/ExplorerCore/Sorting.swift`
- Create: `Tests/ExplorerCoreTests/Support/TempDir.swift` (helper: creates/removes a unique temp dir; `func file(_ name:, bytes: Int = 0)`, `func dir(_ name:)`, `func symlink(_ name:, to:)`)
- Test: `Tests/ExplorerCoreTests/DirectoryListerTests.swift`, `SortingTests.swift`

**Interfaces — Produces:**
```swift
public struct FileItem: Hashable, Sendable, Identifiable {
  public var id: URL { url }
  public let url: URL            // as listed (symlink path, not resolved)
  public let name: String        // display name (FileManager.displayName semantics, ':'→'/')
  public let isDirectory: Bool   // true for folders and symlinks resolving to folders; false for packages
  public let isPackage: Bool
  public let isHidden: Bool
  public let isSymlink: Bool
  public let isBrokenSymlink: Bool
  public let size: Int64?        // nil for directories
  public let dateModified: Date?
  public let dateCreated: Date?
  public let kind: String        // localizedTypeDescription, "Folder" for dirs
}
public enum ListingError: Error, Equatable { case accessDenied(URL), notFound(URL), notADirectory(URL), other(URL, String) }
public enum DirectoryLister {
  public static func list(_ folder: URL, showHidden: Bool) throws(ListingError) -> [FileItem]
}
public enum SortKey: String, Sendable, Codable, CaseIterable { case name, dateModified, kind, size }
public struct SortDescriptor: Sendable, Codable, Equatable {
  public var key: SortKey; public var ascending: Bool; public var foldersFirst: Bool
  public static let `default` = SortDescriptor(key: .name, ascending: true, foldersFirst: true)
}
extension Array where Element == FileItem { public func sorted(by d: SortDescriptor) -> [FileItem] }
```
Use `FileManager.contentsOfDirectory(at:includingPropertiesForKeys:options:)` with prefetched resource keys (isDirectory, isPackage, isHidden, isSymbolicLink, fileSize, contentModificationDate, creationDate, localizedTypeDescription). Name compare = `localizedStandardCompare`; ties on any key broken by name. Nil sizes/dates sort last when ascending.

- [ ] **Step 1: Failing tests** (`DirectoryListerTests`):
  - `listsFilesAndFolders`: dir `A`, files `b.txt`(10 bytes) → 2 items; `A.isDirectory`, `b.txt.size == 10`, `A.size == nil`.
  - `hidesDotFilesUnlessShowHidden`: `.secret` excluded with `showHidden:false`, included with `true`, `isHidden == true`.
  - `packageIsNotDirectory`: dir `Foo.app` → `isPackage == true`, `isDirectory == false`.
  - `symlinkToFolderIsDirectory` and `brokenSymlinkListed` (`isBrokenSymlink == true`, `isDirectory == false`).
  - `missingFolderThrowsNotFound`, `fileThrowsNotADirectory`, `unreadableFolderThrowsAccessDenied` (chmod 000 temp dir; restore in cleanup).
  - `oddNamesRoundTrip`: names `"e\u{301}cole"` (NFD), `"🙂.txt"`, `".x"`, 255×`"a"` all listed with correct `name`.
  - `tenThousandEntriesUnder500ms` (create 10 000 empty files; assert elapsed < 0.5 s; tag `.slow`).
- [ ] **Step 2: Failing tests** (`SortingTests`): `naturalNameOrder` (`file2` < `file10`), `foldersFirst` (folder `z` before file `a`), `foldersFirstOff` (pure name order), `descendingSize`, `nilDatesLast`, `kindThenName`.
- [ ] **Step 3:** Run `make test` → new tests fail (symbols missing).
- [ ] **Step 4:** Implement the three files per Interfaces.
- [ ] **Step 5:** Run `make test` → all pass.
- [ ] **Step 6:** Commit `feat(core): FileItem, DirectoryLister, sorting`.

---

### Task 3: `NavigationHistory` + `PathParser` + breadcrumb segments

**Files:**
- Create: `Sources/ExplorerCore/NavigationHistory.swift`, `Sources/ExplorerCore/PathParser.swift`
- Test: `Tests/ExplorerCoreTests/NavigationHistoryTests.swift`, `PathParserTests.swift`

**Interfaces — Produces:**
```swift
public struct NavigationHistory: Sendable {
  public init(start: URL)
  public private(set) var current: URL
  public var canGoBack: Bool { get }; public var canGoForward: Bool { get }
  public var canGoUp: Bool { get }                      // false at "/"
  public private(set) var recent: [URL]                 // most-recent first, deduped, max 10, includes current
  public mutating func visit(_ url: URL)               // no-op if url == current; clears forward stack
  public mutating func goBack() -> URL?
  public mutating func goForward() -> URL?
  public mutating func goUp() -> URL?                   // pushes like visit
  public static func parent(of url: URL) -> URL?
}
public struct PathSegment: Sendable, Equatable { public let url: URL; public let title: String }
public enum PathResolution: Equatable { case directory(URL), file(URL), invalid }
public enum PathParser {
  public static func resolve(_ text: String, relativeTo base: URL) -> PathResolution  // trims, expands ~, relative to base, tolerates trailing "/"
  public static func segments(for url: URL) -> [PathSegment]  // first = volume (title = volume localized name), then each folder
}
```
Compare URLs by `standardizedFileURL.path` (no trailing slash).

- [ ] **Step 1: Failing tests:** `visitThenBackForward`, `visitClearsForward`, `visitSameIsNoop`, `upFromRootIsNil` (`canGoUp == false` at `/`), `upPushesHistory` (Back after Up returns child), `recentDedupedMax10`.
- [ ] **Step 2: Failing tests:** `resolveTilde` (`"~/"` → home `.directory`), `resolveRelative` (`"sub"` vs base containing `sub`), `resolveTrailingSlashAndSpaces`, `resolveFile` (`.file`), `resolveMissing` (`.invalid`), `segmentsOfRootIsVolumeOnly` (count 1, title == startup volume name from `URLResourceValues.volumeLocalizedName`), `segmentsOfHome` (last title == home folder name, first is volume), `segmentsOnExternalVolume` (for a `/Volumes/<name>/x` path when any external volume exists, first segment url == `/Volumes/<name>`; otherwise `withKnownIssue`/skip).
- [ ] **Step 3:** `make test` → fail. **Step 4:** Implement. **Step 5:** `make test` → pass.
- [ ] **Step 6:** Commit `feat(core): navigation history and path parsing`.

---

### Task 4: `KeyBindings` (core model)

**Files:**
- Create: `Sources/ExplorerCore/KeyBindings.swift`
- Test: `Tests/ExplorerCoreTests/KeyBindingsTests.swift`

**Interfaces — Produces:**
```swift
public enum Command: String, Sendable, Codable, CaseIterable {
  case goBack, goForward, goUp, openSelection, editAddress, refresh
  // later milestones append cases; never reorder/rename (persisted)
}
public struct KeyModifiers: OptionSet, Sendable, Codable, Hashable { command, option, control, shift }
public struct KeyChord: Sendable, Codable, Hashable {
  public let key: String          // lowercased character, or named key: "return","delete","up","down","left","right","f2","f5","space","escape","tab","[","]"
  public let modifiers: KeyModifiers
}
public struct KeyBindings: Sendable, Codable, Equatable {
  public static let defaults: KeyBindings
  public func command(for chord: KeyChord) -> Command?
  public func chords(for command: Command) -> [KeyChord]
  public mutating func set(_ chords: [KeyChord], for command: Command) -> [Command] // returns commands that lost a chord due to conflict
}
```
Defaults (spec §2): goBack = ⌥← and ⌘[; goForward = ⌥→ and ⌘]; goUp = ⌥↑ and ⌘↑; openSelection = return; editAddress = ⌘L and ⌥D; refresh = F5 and ⌘R. **⌫ is not bound to goBack.**

- [ ] **Step 1: Failing tests:** `defaultsMatchSpec` (each chord above maps to its command), `deleteKeyNotBack` (`command(for: delete,[]) != .goBack`), `conflictReassigns` (set ⌘R on goUp → returns `[.refresh]`, refresh loses ⌘R keeps F5), `codableRoundTrip`.
- [ ] **Step 2:** fail → **Step 3:** implement → **Step 4:** pass.
- [ ] **Step 5:** Commit `feat(core): key bindings model`.

---

### Task 5: App bundle, signing, window shell

**Files:**
- Create: `Resources/Info.plist` (CFBundleIdentifier `local.explorer.app`, CFBundleName `Explorer`, LSMinimumSystemVersion 26.0, NSPrincipalClass NSApplication, LSApplicationCategoryType `public.app-category.productivity`)
- Create: `scripts/setup-signing.sh` (idempotent: creates self-signed code-signing identity "Explorer Local Dev" in login keychain via `openssl` + `security import`, trusts it for code signing; prints identity), `scripts/bundle.sh` (assemble `build/Explorer.app` from `swift build -c release` output + Info.plist; `codesign --force --sign "Explorer Local Dev"` or `-` with warning)
- Modify: `Makefile` — targets `app`, `run` (`open build/Explorer.app --args …`), `install` (copy to `~/Applications/`), `clean`
- Replace: `Sources/ExplorerApp/main.swift` (NSApplication bootstrap), Create: `AppDelegate.swift`, `BrowserWindowController.swift`, `TabStripView.swift`, `LaunchOptions.swift`

**Interfaces — Produces:**
- `struct LaunchOptions { let openPath: URL?; let uiTest: Bool; static func parse(_ args: [String], env: [String:String]) -> LaunchOptions }` — `--open <path>`; `EXPLORER_UI_TEST=1` ⇒ fixed window frame 1200×800 at (100,100), no state restore.
- `final class BrowserWindowController: NSWindowController` — `init(start: URL)`; window: `.fullSizeContentView`, `titleVisibility = .hidden`, `titlebarAppearsTransparent = true`, min size 640×400. Vertical layout: `TabStripView` (height 36, traffic lights inline at left, one tab titled with current folder name — placeholder, real tabs in M5) → nav row (height 40, filled in Tasks 8–9) → content (Task 7). Background: window material like Finder (`NSVisualEffectView` `.headerView`/`.titlebar` for strip+nav, plain content).
- Accessibility identifiers (used by later tasks, keep exact): `tabStrip`, `navBack`, `navForward`, `navUp`, `navRecent`, `addressBar`, `addressField`, `searchField`, `fileTable`, `listingMessage`.
- Default start folder: home directory.

- [ ] **Step 1:** Write scripts, Info.plist, Makefile targets.
- [ ] **Step 2:** Implement app bootstrap + window shell (empty nav row and content placeholder views with identifiers).
- [ ] **Step 3:** Run `./scripts/setup-signing.sh && make app`. Expected: `build/Explorer.app` exists; `codesign -dv build/Explorer.app 2>&1 | grep Authority=Explorer Local Dev`; `du -sh` < 10 MB.
- [ ] **Step 4:** Run `make run`, then `mkdir -p build/screens && screencapture -x build/screens/t5.png`; orchestrator views PNG: tab strip with traffic lights inline, nav row band, empty content.
- [ ] **Step 5:** Commit `feat(app): bundle, signing, window shell`.

---

### Task 6: UI-check harness (`axdrive`, fixtures, scenarios)

**Files:**
- Replace: `Sources/axdrive/main.swift`; Create: `Sources/axdrive/Scenario.swift`, `AXClient.swift`, `KeySender.swift`
- Create: `scripts/make-fixtures.sh` (builds `build/fixtures/` deterministically: `Alpha/` (with `Nested/deep.txt`), `Beta/`, `file2.txt`, `file10.txt`, `.hidden`, `Pkg.app/` (bundle dir), `link-to-Alpha` symlink, `broken-link`, `Locked/` chmod 000, `🙂 emoji.txt`)
- Create: `scripts/ui-check.sh`, `UITests/scenarios/00-launch.json`
- Modify: `Makefile` — `fixtures`, `ui-check` (depends on `app fixtures`; runs all `UITests/scenarios/*.json` or `SCENARIO=name`)

**Interfaces — Produces:** scenario JSON format (later tasks add files):
```json
{ "name": "launch", "open": "$FIXTURES",
  "steps": [
    {"waitFor": "fileTable", "timeoutMs": 3000},
    {"assertRowCount": {"id": "fileTable", "equals": 9}},
    {"key": "down"}, {"key": "up", "mods": ["option"]},
    {"click": "navBack"}, {"type": "text"},
    {"assertValue": {"id": "addressBar", "equals": "$FIXTURES"}},
    {"assertFocused": "fileTable"},
    {"assertEnabled": {"id": "navUp", "equals": false}},
    {"screenshot": "launch"}, {"sleepMs": 200}
  ] }
```
`axdrive run <scenario.json> --app build/Explorer.app --fixtures <dir>`: launches app with `EXPLORER_UI_TEST=1 --open <path>`, finds elements by `AXIdentifier`, sends keys via `CGEvent` to the app pid, screenshots the app window via `screencapture -l <windowID>` to `build/screens/<name>.png`, terminates app, prints `PASS <name>` or `FAIL <name>: step N <reason>`; exit code = failures. `axdrive check-permissions` prints whether AX + Screen Recording are granted and how to grant.
Contract: `addressBar`'s AXValue = current folder's full path; `fileTable` row count = AX rows.

- [ ] **Step 1:** Implement fixtures script; run `make fixtures`; `ls -la build/fixtures` shows the 10 entries.
- [ ] **Step 2:** Implement axdrive; `swift run axdrive check-permissions` → if not granted, **stop and ask the user** to grant Accessibility + Screen Recording to the terminal/VS Code.
- [ ] **Step 3:** `00-launch.json`: waitFor `tabStrip`, `navBack`, `fileTable`; screenshot `launch`. Run `make ui-check` → `PASS launch`, PNG exists.
- [ ] **Step 4:** Negative check: temporarily edit scenario to `waitFor: "nope"` → `FAIL launch: step 1 …`, exit ≠ 0; revert.
- [ ] **Step 5:** Commit `feat(harness): axdrive UI checks and fixtures`.

---

### Task 7: File table

**Files:**
- Create: `Sources/ExplorerApp/FileTableViewController.swift`, `FileTableCells.swift`, `IconCache.swift`, `Formatters.swift`
- Create: `Sources/ExplorerApp/BrowserState.swift` (per-window model: history, items, sort, showHidden; publishes changes via closure callbacks)
- Create: `UITests/scenarios/10-table.json`

**Interfaces:**
- Consumes: `DirectoryLister.list`, `SortDescriptor`, `[FileItem].sorted(by:)`, `NavigationHistory`.
- Produces:
```swift
@MainActor final class BrowserState {
  init(start: URL)
  private(set) var history: NavigationHistory
  private(set) var items: [FileItem]
  private(set) var listingError: ListingError?
  var sort: SortDescriptor            // persisted in UserDefaults key "sort"
  var showHidden: Bool                // UserDefaults "showHidden", default false
  var onChange: (() -> Void)?
  func navigate(to url: URL)          // visit + reload
  func goBack(); func goForward(); func goUp()
  func reload()                       // lists on a background Task, applies on main; stale results discarded by generation counter
  func open(_ item: FileItem)         // directory → navigate; package/file → NSWorkspace.open; broken symlink → NSAlert "The item can't be opened because the original can't be found."
}
```
- Table: view-based `NSTableView`, style `.inset`/Finder-like, `usesAlternatingRowBackgroundColors = true`, row height 22 (Finder default), columns `name` (icon 16pt + text), `dateModified` ("Today at 14:40"/"12 Dec 2026 at 09:00", `relativeDateFormatting`), `kind`, `size` ("4 KB", `ByteCountFormatter` `.file`, "--" for folders). Header click toggles sort via `sortDescriptorPrototype`. Type-select enabled. Double-click and Enter (`Command.openSelection`) call `state.open`. Multiple selection allowed. Icons: `NSWorkspace.shared.icon(forFile:)` cached by path in `NSCache`, loaded lazily per visible row.
- On `listingError`: hide table, show centered `listingMessage` label ("You don't have permission to view this folder." / "This folder no longer exists." / generic).
- After navigation, first responder = table, selection = first row; after goUp/goBack, select the folder we came from if present.

- [ ] **Step 1:** Scenario `10-table.json`: open `$FIXTURES`; assert rowCount 9 (hidden excluded); `type "Al"` → assertValue of selected row name? (use `{"assertSelectedName": {"id":"fileTable","equals":"Alpha"}}` — add this step type to axdrive); `key return` → assertValue addressBar `$FIXTURES/Alpha`; screenshot `table`. Open `$FIXTURES/Locked` → `waitFor listingMessage`. Open `$FIXTURES`, select `Pkg.app`, Enter → addressBar unchanged.
- [ ] **Step 2:** `make ui-check SCENARIO=10-table` → FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** `make test && make ui-check` → all PASS. Orchestrator looks at `build/screens/table.png`.
- [ ] **Step 5:** Commit `feat(app): file table with sorting and open`.

---

### Task 8: Navigation bar + command dispatch

**Files:**
- Create: `Sources/ExplorerApp/NavBarView.swift`, `CommandDispatcher.swift`
- Create: `UITests/scenarios/20-nav.json`

**Interfaces:**
- Consumes: `BrowserState.goBack/goForward/goUp/navigate`, `history.canGoBack/canGoForward/canGoUp/recent`, `KeyBindings.defaults.command(for:)`.
- Produces: `@MainActor final class CommandDispatcher { init(bindings: KeyBindings); var handlers: [Command: () -> Void]; func handle(_ event: NSEvent, firstResponderIsTextInput: Bool) -> Bool }` installed via `NSEvent.addLocalMonitorForEvents(.keyDown)` in `BrowserWindowController`. When the first responder is a text input, only chords with ⌘ or function keys (F5) are dispatched; `openSelection` only when first responder is `fileTable`. `func KeyChord(event: NSEvent) -> KeyChord?` conversion lives here.
- NavBarView: SF Symbol buttons `chevron.left`, `chevron.right`, `arrow.up`, `chevron.down` (recent menu, items = `history.recent` with folder icon + name, current checked) — borderless, Finder toolbar sizing; enabled state bound to `canGo*`. Address bar container to the right (Task 9), `searchField` (`NSSearchField`, 220 pt, placeholder "Search", inert in M1) far right.

- [ ] **Step 1:** Scenario: open `$FIXTURES/Alpha/Nested`; `key up mods [option]` → addressBar `$FIXTURES/Alpha`, selected `Nested`; `click navBack` → `.../Nested`; `click navForward` → `.../Alpha`; `key [ mods [command]` → `.../Nested`; open `/` → `assertEnabled navUp false`; `key delete` in table → addressBar unchanged (⌫ is not Back).
- [ ] **Step 2:** FAIL → **Step 3:** implement → **Step 4:** `make ui-check` all PASS.
- [ ] **Step 5:** Commit `feat(app): nav bar and key command dispatch`.

---

### Task 9: Breadcrumb address bar

**Files:**
- Create: `Sources/ExplorerApp/AddressBarView.swift`, `BreadcrumbSegmentButton.swift`
- Create: `UITests/scenarios/30-address.json`

**Interfaces:**
- Consumes: `PathParser.segments(for:)`, `PathParser.resolve(_:relativeTo:)`, `DirectoryLister.list(_:showHidden:)` (for chevron menus, directories only, sorted by name), `BrowserState.navigate`, `Command.editAddress`.
- Behaviour: rounded field-styled container (`addressBar`, AXValue = current path). Display mode: leading volume/folder icon, segments as borderless buttons separated by `chevron.right` buttons; clicking a segment navigates; clicking a chevron pops an `NSMenu` of that segment's subfolders (navigate on pick). If segments overflow, collapse leading ones into a `«` menu. Click in empty area, ⌘L or ⌥D → edit mode: `NSTextField` (`addressField`) with full path selected. Enter → `resolve`: `.directory` navigate; `.file` navigate to parent and select the file; `.invalid` → horizontal shake animation, stay in edit mode, text kept. Esc or focus loss → revert to display mode, focus table.

- [ ] **Step 1:** Scenario: open `$FIXTURES`; `key l mods [command]` → `assertFocused addressField`; `type "Alpha/Nested"`; `key return` → addressBar `$FIXTURES/Alpha/Nested`; `key d mods [option]`, `type "~/"`, return → addressBar == home; `key l mods [command]`, `type "/nope/x"`, return → `assertFocused addressField`; `key escape` → `assertFocused fileTable`; `key l mods [command]`, `type "$FIXTURES/file2.txt"`, return → addressBar `$FIXTURES`, selected `file2.txt`; `key delete` while in addressField erases text (assert field value shortened) and addressBar path unchanged. Screenshot `address`.
- [ ] **Step 2:** FAIL → **Step 3:** implement → **Step 4:** `make test && make ui-check` all PASS.
- [ ] **Step 5:** Commit `feat(app): breadcrumb address bar with edit mode`.

---

### Task 10: Bench + milestone gate

**Files:**
- Create: `scripts/bench.sh`, `scripts/make-bigdir.sh` (10 000 files in `build/bench/big/`)
- Modify: `Makefile` — `bench`
- Modify: `Sources/ExplorerApp` — emit `os_signpost` / stderr timing lines only when `EXPLORER_BENCH=1`: `BENCH launch_ms=…` (process start → first window displayed with table populated), `BENCH firstpaint_ms=…`, `BENCH metadata_ms=…` for the `--open` folder.

**Interfaces:** `make bench` prints a table `metric | value | budget | PASS/FAIL` for: launch_ms (<300, median of 5 cold-ish launches), firstpaint_ms (<150) and metadata_ms (<500) on `big/`, idle memory MB via `footprint <pid>` after 3 s idle (<60), bundle MB (<10). Exit ≠ 0 on any FAIL.

- [ ] **Step 1:** Implement scripts + bench hooks.
- [ ] **Step 2:** `make bench` → all PASS. If any FAIL: dispatch a `fable` agent to diagnose with the numbers, then a `sonnet` agent to fix; repeat until PASS.
- [ ] **Step 3:** Commit `feat(harness): performance bench`.
- [ ] **Step 4 (gate):** `make test && make ui-check && make bench` all green. Dispatch a `fable` reviewer: whole-milestone code review against spec + Global Constraints, and visual review of `build/screens/*.png` vs a Finder window screenshot (`screencapture` of Finder at same size) — native look, spacing, fonts. Fix findings via `sonnet`. Then hand the screenshots to the user for milestone sign-off.
