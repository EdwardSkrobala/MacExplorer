# Explorer — design

Date: 2026-12-30 · Status: awaiting user approval

## 1. Intent

A native macOS file manager the user lives in **instead of Finder** for daily work. It combines the **Windows 11 File Explorer layout and keyboard habits** with the **Finder visual style** (native AppKit controls, system materials, SF Symbols, real file icons, light/dark). Local, personal use only. It must be **fast and lightweight**.

Own name and icon (working name "Explorer" is internal only); no Microsoft logos, names or Fluent assets.

## 2. Goals

1. Navigation bar: Back, Forward, **Up**, recent-locations dropdown.
2. Address bar: breadcrumb segments, each with a chevron listing subfolders; click empty area / ⌘L / Alt+D → editable path text field (accepts `~`, absolute paths; Enter navigates, Esc reverts; invalid path → shake + stays editable).
3. Search box (right of address bar): instant filename filter of current folder; Enter or after 300 ms with ≥2 chars → recursive search of the current folder subtree via Spotlight (`NSMetadataQuery`) with a "Searching in <folder>" scope row; Esc clears.
4. **Table view only** (no icon/list/gallery). Columns: Name (icon + name), Date Modified, Kind, Size (defaults); optional via header context menu: Date Created, Date Added, Extension. Click header to sort; folders-first toggle (default on). Column widths/visibility/sort persisted globally.
5. **Hideable sidebar**: Favorites (Desktop, Documents, Downloads, Home, Applications + user-pinned folders via drag/“Pin to sidebar”), iCloud Drive (if present), Locations (mounted volumes incl. network/external, with eject). Toggle via toolbar button, ⌃⌘S, or drag-collapse; state persisted.
6. **Status bar (footer)**: left `N items` (respects hidden-files setting); middle `K items selected  <size>` (folder sizes computed async, cancellable, shows "Calculating…"); right `<free> available on <volume>`.
7. File operations: open (default app), Open With, copy, cut/paste-move, Finder-style ⌥-paste move, duplicate, rename (inline), new folder, move to Trash, delete permanently, **undo/redo** for all reversible ops, drag & drop within the app and to/from other apps (copy/move/alias per modifier keys, spring-loaded folders in table and sidebar).
8. Conflict handling on copy/move: dialog Replace / Skip / Keep Both, with "Apply to all".
9. Long operations (> 0.5 s) show a progress panel (bytes, items, ETA, Cancel); UI never blocks.
10. **Tabs** (Explorer-style strip on top, see §10): ⌘T new, ⌘W close, Ctrl+Tab cycle, ⌘1–9 jump, middle-click / ⌘-click folder opens in new tab; multiple windows (⌘N).
11. **Quick Look**: Space toggles `QLPreviewPanel` for selection, arrow keys move selection while open.
12. **Get Info** (Alt+Enter and ⌘I): own lightweight panel — icon, name, kind, size (async), location, created/modified/accessed, permissions (owner/group/others, read-only display + "Locked" toggle), Open With selector.
13. Show/hide hidden files (⌘⇧.), persisted.
14. Live updates: current folder watched with FSEvents; table updates incrementally preserving selection and scroll.
15. **Configurable key bindings** in Settings (command list → click → press key), with conflict detection and "Reset to defaults".
16. Launch at login (optional), global hotkey to bring app forward (default ⌥⌘E, configurable), Services menu item "Reveal in Explorer".
17. **Compress / Extract** (added 2026-12-30, user request). Formats: **zip and 7z**, both directions, using the system `bsdtar` (libarchive 3.7, verified on this Mac to create and extract 7z) and `ditto` for Finder-identical zips — no bundled tools. Context menu "Compress ▸ Zip / 7z": one item → `Name.zip|.7z`, several → `Archive.zip|.7z` (unique-suffixed), next to the originals. "Extract" on `.zip`/`.7z`: into a folder named after the archive next to it (single top-level folder in archive → extract as-is, no double nesting). Background with progress panel + Cancel (partial output removed on cancel); result undoable (moves created archive/folder to Trash). Password-protected / unsupported-method archives → clear error. Archive browsing stays a non-goal.
18. **Open in New Window** (added 2026-12-30): context-menu item on folders; ⌥+double-click / ⌥Enter opens the folder in a new window.
19. **Open Terminal Here** (added 2026-12-30): context-menu item and address-bar context menu; opens a terminal at the selected folder (or the current folder if nothing/a file is selected). Settings: terminal app picker (Terminal, iTerm2, Ghostty, Warp, or any chosen app), default Apple Terminal. Bindable command (default unbound until user picks a key).
20. **Calculate Hash** (added 2026-12-30): context-menu item and a Get Info section for selected file(s). Algorithms: **SHA-256 (default, shown first)**, plus MD5, SHA-1, SHA-512 on demand — Apple CryptoKit (`Insecure.MD5`, `Insecure.SHA1`, `SHA256`, `SHA512`), streamed in chunks off-main with progress + Cancel for large files. Result panel: per-algorithm lowercase hex with Copy button; Verify field — paste a hash, shows match/mismatch against computed values (case-insensitive, whitespace-trimmed). Folders: not hashed (item disabled).

### Default key bindings (Windows-style)

| Command | Key |
|---|---|
| Open selection | Enter |
| Rename | F2 |
| Move to Trash | ⌫ (Backspace) and ⌘⌫ |
| Delete permanently (confirm) | ⌥⌘⌫ and ⇧⌫ |
| Copy / Cut / Paste | ⌘C / ⌘X / ⌘V |
| Paste-move (Finder style) | ⌥⌘V |
| Undo / Redo | ⌘Z / ⇧⌘Z |
| Select all | ⌘A |
| Back / Forward | Alt+← / Alt+→ (also ⌘[ / ⌘]) |
| Up | Alt+↑ (also ⌘↑) |
| Edit address | ⌘L, Alt+D |
| Search | ⌘F |
| New folder | ⇧⌘N |
| New tab / window / close tab | ⌘T / ⌘N / ⌘W |
| Refresh | F5, ⌘R |
| Get Info | Alt+Enter, ⌘I |
| Quick Look | Space |
| Toggle sidebar | ⌃⌘S |
| Toggle hidden files | ⌘⇧. |

“Alt” = ⌥. Destructive/editing keys (⌫, F2, Enter, Space) act **only when the file table has focus**; in text fields they behave as text editing.

## 3. Non-goals

- Icon, list, column, gallery views; preview pane.
- Windows visual styling (Mica, Fluent icons).
- Replacing Desktop, Dock Finder icon, or system Open/Save dialogs (not possible on macOS).
- App Store / sandboxing, notarization, auto-update, distribution.
- Tags, smart folders, AirDrop, cloud sync management, archive browsing, network share discovery (mounted shares are shown).

## 4. Anti-goals (failure even if it "works")

- **Any data loss**: an operation that silently overwrites, loses files on cancel/crash, or deletes without Trash/confirmation.
- UI stutter: main thread blocked > 16 ms by file I/O; navigation that feels slower than Finder.
- Looking non-native next to Finder.
- Bloat: heavy dependencies, large memory footprint.

## 5. Constraints & performance budgets

- macOS 26+, Apple Silicon. Swift 6.3, **Swift Package Manager only** (no Xcode project); Command Line Tools present, full Xcode absent.
- **Pure AppKit** UI, no SwiftUI, **zero third-party dependencies**.
- Not sandboxed; user grants Full Disk Access once. Ad-hoc code signing for local use.
- Budgets (release build, M-series):
  - Cold launch to interactive window: < 300 ms.
  - Open folder with 10 000 entries: first paint < 150 ms, full metadata < 500 ms.
  - Scrolling: 60 fps in 10 000-row folder.
  - Idle memory, one window: < 60 MB. App bundle: < 10 MB.

## 6. Approaches considered

| Approach | Trade-off | Verdict |
|---|---|---|
| A. SwiftUI shell + AppKit table | Less window code; extra framework overhead and bridging | Rejected — user prioritised fast & lightweight |
| B. Pure SwiftUI | Least code; weak table (rename, keys, DnD, large folders) | Rejected — fails core needs |
| **C. Pure AppKit** | More code (written by agents); smallest, fastest, fullest control, Finder's own building blocks | **Chosen** |
| Electron / Tauri | Non-native look, heavy | Ruled out |

## 7. Architecture

SwiftPM package with three targets:

- **`ExplorerCore`** (library, no AppKit): pure logic, fully unit-tested.
  - `DirectoryLister` — enumerates a folder (`FileManager`/`URLResourceValues` prefetch keys), produces `FileItem` value types; sort/filter.
  - `FileOperationEngine` — async copy/move/duplicate/rename/trash/delete/new-folder with progress, cancellation, conflict resolution callback; safe semantics (copy to temp name + atomic rename; move across volumes = copy+verify+delete; cancel leaves source intact and removes partial targets).
  - `UndoJournal` — records reversible ops (including Trash, via resulting trashed URL) and their inverses.
  - `NavigationHistory` — back/forward/up/recent stacks per tab.
  - `FolderWatcher` — FSEvents wrapper emitting diffs.
  - `SizeCalculator` — async, cancellable recursive sizing.
  - `KeyBindings` — command ↔ key chord model, defaults, persistence, conflict detection.
  - `PathParser` — address bar text → URL (`~`, relative to current, trailing slash).
- **`ExplorerApp`** (executable, AppKit): `NSApplication` delegate, `BrowserWindowController` (one per tab, native tabbing), `NavBarView`, `BreadcrumbView`, `SearchField`, `SidebarViewController` (`NSOutlineView`, source-list style), `FileTableViewController` (view-based `NSTableView`, type-select, inline rename, DnD via `NSFilePromise`/pasteboard file URLs), `StatusBarView`, `InfoPanelController`, `SettingsWindowController`, `ProgressPanelController`. Key routing: a single `CommandDispatcher` maps key events → commands via `KeyBindings`, honouring first-responder rules.
- **`axdrive`** (dev-only executable): tiny Accessibility-API driver for UI checks (see §8).

Persistence: `UserDefaults` (columns, sort, sidebar state, hidden files, pinned favorites as bookmarks, key bindings, hotkey).

## 8. Harness (build, test, verify)

All agent-runnable from the terminal; each script exits non-zero on failure.

- `make test` → `swift test` (Swift Testing) for `ExplorerCore`. File-op tests run in per-test temp directories, cover: conflicts, cancel mid-copy, cross-volume move (via a temporary APFS disk image created with `hdiutil`, tagged slow), undo/redo of every op, symlinks, permission-denied, names with unicode/emoji/leading dots, 10 000-file folders.
- `make app` → release build + assemble `build/MacExplorer.app` (Info.plist, icon, ad-hoc `codesign`).
- `make run` → build and launch.
- `make ui-check` → launches the app on a fixture folder (`scripts/make-fixtures.sh`), runs `axdrive` scenario files (JSON: keystrokes, clicks by accessibility identifier, assertions on AX values/row counts/focused element), saves `screencapture` PNGs to `build/screens/` for visual review. Requires one-time Accessibility permission for the terminal.
- `make bench` → measures launch time, 10k-folder listing, idle memory (`footprint`/`vmmap`), bundle size against §5 budgets.
- Every UI element gets a stable `accessibilityIdentifier` to make scenarios robust.

Definition of done per feature: unit tests (core) + a ui-check scenario (UI) + bench still within budget.

## 9. Delivery order (milestones)

1. Skeleton: package, window, table listing a folder, navigation (back/forward/up, breadcrumb, editable path), harness scripts working.
2. Sidebar (hideable) + status bar + hidden files + sorting/columns + folder watching.
3. File operations engine + undo + conflicts + progress; trash/delete with ⌫ binding; rename; new folder; Compress/Extract zip+7z (goal 17).
4. Clipboard copy/cut/paste, drag & drop (internal + external), spring-loading; context menu incl. Open Terminal Here (goal 19).
5. Tabs, multiple windows incl. Open in New Window (goal 18), Quick Look, Get Info incl. Calculate Hash (goal 20), search.
6. Settings (key bindings), global hotkey, launch at login, Services item; performance pass.

## 10. Decisions settled after builder check (orchestrator's calls — user may override)

- **(User decision) Default folder viewer:** app registers as `NSFileViewer` / handler for `public.folder` (opt-in toggle in Settings + first-launch prompt, with "Restore Finder" one-click revert). Handles open-folder and reveal-and-select requests from other apps (`activateFileViewerSelecting`, `open <dir>`).
- **(User decision) Tabs: Explorer-style.** Custom tab strip at the top of the window in the titlebar area (`NSWindow` with full-size content view, hidden title, traffic lights inline), nav row (‹ › ↑ ⌄ │ breadcrumb │ search) directly beneath it. Native `NSWindow` tabbing is **not** used; tabs are app-managed views inside one window; dragging a tab out creates a new window. ⌘T/⌘W/Ctrl+Tab/⌘1–9 behave as in §2.
- **(User decision) UI automation allowed:** `make ui-check` may drive keyboard/mouse in the live session (~1–2 min per run) and take screenshots. Terminal/VS Code gets Accessibility + Screen Recording once. A Fable agent reviews screenshots against Finder for native look at the end of each milestone; user reviews at milestone end.
- **Signing:** ad-hoc (`codesign -s -`); the user could not grant a keychain signing identity, so the optional `scripts/setup-signing.sh` path (`EXPLORER_SIGN_IDENTITY`) stays opt-in. Cost: the app's own privacy grants (e.g. Full Disk Access) reset after rebuilds. App installed to `~/Applications/MacExplorer.app` by `make install` (removes an older `Explorer.app` copy).
- **Replace / undo safety:** "Replace" moves the existing target to Trash (undoable). Undo of copy/duplicate/new folder moves created items to Trash, never hard-deletes. Undo stack is app-wide (like Finder), in-memory only, not restored after relaunch. Permanent delete is not undoable and always confirms.
- **Cross-volume move verify:** per file size + item count check before deleting source; no checksum. Source deleted file-by-file only after its copy is complete.
- **Lifecycle:** regular app with Dock icon; stays running with no windows (hotkey works); launch-at-login starts hidden; windows/tabs and their folders restored on launch.
- **Search:** results in the same table with an added Location column; all file ops and DnD allowed on results. Volumes/folders without a Spotlight index fall back to a background enumeration walk (cancellable, streaming results).
- **Context menu:** Open, Open With ▸, Open in New Tab, Quick Look, Get Info, Rename, Duplicate, Copy/Cut/Paste, Copy Path, Move to Trash, Pin to Sidebar, Share ▸, Services ▸. No Finder Sync extension items / Quick Actions. Menu bar mirrors all commands with current bindings.
- **Edge policies:** protected locations → clear error, no admin escalation. iCloud items not downloaded → cloud badge in Name cell; copying them triggers download (shown in progress). Get Info "Open With" changes the default app for that file type ("Change All"), per-file choice is via Open With ▸.

## 11. Left to the builder

Exact visual spacing (match Finder), icon caching strategy, internal module layout within targets, test fixture contents, wording of dialogs, app name/icon details beyond §11.

## 11a. Name and icon (user decision, 2026-12-30)

- **Name:** MacExplorer — Dock, menu bar, About, window title fallback, bundle name `MacExplorer.app`. Internal module/target names may stay `Explorer*`.
- **Icon:** original artwork, no Apple or Microsoft artwork. Standard macOS rounded-square icon; background split vertically like Finder's palette — light sky blue (~#6EC3F4) left, deep blue (~#1E6FD9) right, soft gradient and standard shadow; centred white straight-on 2×2 four-pane window grid crossing the split. No face, no tilted/multicolour logo, no wordmark. Drawn in Swift (CoreGraphics) by a dev script and rendered to `.icns` at all sizes; no third-party tools.

## 12. Additional features (user request, 2026-12-30)

21. **Hidden & system files** — one toggle (⌘⇧., View → Show Hidden Files) shows dot-files and items with the hidden flag; macOS has no separate "protected OS files" class, so one toggle covers both. Hidden items render dimmed (≈50% opacity icon + secondary text colour), as in Finder/Explorer. (M2 T8 built the toggle; dimming lands with M2 gate fixes or M4.)
22. **Manage favorites** — besides drag-to-pin, reorder and "Remove from Sidebar" (M2): context-menu **Add to Favorites** on any folder (M4); built-in favorites (Desktop, Documents, Downloads, Home, Applications) can be removed and restored via sidebar context menu "Restore Default Favorites" (M4).
23. **Finder color tags** — read/write the same tags as Finder (`URLResourceValues.tagNames`, labelNumber), so they stay in sync both ways. Coloured dot(s) after the name; optional sortable **Tags** column; context menu: the 7 standard colours + the user's custom tags (toggle on/off), "Tags…" editor. Sidebar **Tags** section listing tags; clicking one shows all files with that tag via Spotlight (`kMDItemUserTags`), in the search-results table (M4 menu/column, M5 sidebar section).
24. **View & edit permissions** — Get Info section **Sharing & Permissions** (Finder style): owner / group / everyone rows with Read & Write / Read only / Write only / No Access, owner and group pickers, **Apply to enclosed items…** (confirm). Unix form shown read-only beneath (`rwxr-xr-x`, `755`). Changing owner/group, or permissions on items not owned by the user, requires administrator authentication (see 25B mechanism). ACLs shown read-only (M5).
25. **Permission-error autofix** — when an operation fails with EACCES/EPERM the error sheet offers a fix matched to the cause; every fix shows exactly what it will change (paths, before → after mode/owner) and needs a confirm:
    - **A. Own item, missing permission** → add the missing u+r/u+w(/u+x for folders) bit for the owner; no password.
    - **B. Owned by another user / root** (user decision: included) → change permissions (add the needed bit for the current user via group/other or ACL — prefer an ACL entry granting the current user the minimum right) or take ownership, as administrator. Asks for the admin password **every time** (system authorization dialog; e.g. `osascript … with administrator privileges` running a fixed, argument-escaped `/bin/chmod`/`/usr/sbin/chown` command — never a shell string built from paths). **Refused** for anything under `/System`, `/usr` (except `/usr/local`), `/bin`, `/sbin`, `/private/var/db`, and SIP-protected items (detected via `EPERM` + `SF_RESTRICTED` flag); not recursive unless the user ticks "Apply to enclosed items".
    - **C. macOS privacy protection (TCC)** → button opens System Settings at the matching Privacy pane (Full Disk Access / Files & Folders); note that with ad-hoc signing the grant resets after rebuilds.
    This supersedes the §10 "no admin-password prompt" decision for this explicit, user-confirmed flow only; nothing else in the app elevates (M5).

## 13. More features (user request, 2026-12-30)

26. **Keep awake ("coffee") button** — cup icon at the right end of the nav row (left of Search), toggle; filled when active; status bar shows "Awake". Dropdown / right-click: Indefinitely · 15 min · 1 h · 2 h · 4 h · Until file operations finish; checkbox **Keep display on** (user decision: **off by default** — then only idle system sleep is prevented). Implemented with IOKit power assertions (`IOPMAssertionCreateWithName`, `PreventUserIdleSystemSleep`; plus `PreventUserIdleDisplaySleep` when the checkbox is on); released on toggle-off, timer expiry and app quit. Bindable command, no default key. Closing the lid still sleeps (no clamshell hacks, no admin changes) (M4).
27. **Batch rename** — with >1 item selected, F2 / context-menu Rename opens "Rename N items" sheet (Finder-style) with modes: **Format** (prefix/custom text + **number** [start, digits/padding, before/after] or **date** [Date Modified / Date Created / today; format e.g. yyyy-MM-dd] or both), **Replace text**, **Add text** (before/after). Extensions preserved; numbering follows current table order; live preview old → new for every item; duplicates/invalid names/conflicts with existing names flagged and block confirm; one ⌘Z undoes the whole batch; files and folders alike (M3, uses the undo engine).
28. **Finder interoperability (drag & drop and clipboard)** — explicit acceptance criteria for goal 7 / M4:
    - Drag from Finder into MacExplorer (table, a folder row, a sidebar folder, a breadcrumb segment) and from MacExplorer to Finder windows, Desktop and Dock folders. Same-volume drag = move, cross-volume = copy; ⌥ forces copy, ⌘ forces move (Finder convention); drop indicator shows copy/move badge.
    - Dragged items are written as file URLs (`NSPasteboardItem` per file, `public.file-url`) plus file promises not required; drops accept file URLs and `NSFilenamesPboardType`-equivalent.
    - ⌘C in Finder → ⌘V in MacExplorer copies the files; ⌥⌘V in MacExplorer moves them. ⌘C in MacExplorer → ⌘V in Finder copies (and ⌥⌘V in Finder moves). ⌘X in MacExplorer marks for move within MacExplorer only (Finder has no cut; Finder ⌘V of a MacExplorer cut copies). Copying files also puts their names as plain text for text fields.
    - Users who press Ctrl+C/Ctrl+V (Windows habit) can bind ⌃C/⌃V in Settings; defaults stay ⌘C/⌘V.
    - Verified by ui-check scenarios that drive Finder via AppleScript/AX (Finder window on a fixtures folder).

## 14. Feature batch 3 (user request, 2026-12-30)

29. **New Text Document** — context menu New ▸ Text Document and command bar; creates "New Text Document.txt" (numbered on conflict) and enters inline rename (M3).
30. **New from template** — New ▸ lists files in `~/Library/Application Support/MacExplorer/Templates` (seeded on first run: text, Markdown, empty RTF); copies with name in edit mode; "Open Templates Folder" item (M3).
31. **Item check boxes** — View ▸ Item Check Boxes (off by default): checkbox column toggles membership without ⌘; header checkbox = select all/none (M4).
32. **Invert Selection** — Edit menu; bindable, default ⌃⌘I (M4).
33. **Folder merge — Explorer style (user decision)**: copying/moving a folder onto a same-named folder merges contents automatically; only same-named *files* prompt (Replace / Skip / Keep Both, "Do this for all"). Plus **Merge Into…** command: with two folders selected (or one + folder picker) moves contents of source into target with the same per-file conflict handling, then removes the emptied source (to Trash); one undo reverts it (M3).
34. **Permanent delete** — already goal 7; add Shift+Delete (⌫ with ⇧ / fn⇧⌫) as second default alongside ⌥⌘⌫; confirm sheet (M3).
35. **Wildcard search** — `*` and `?` in the search box (glob, case-insensitive) search the current subtree; prefix `re:` = regular expression (M5).
36. **Sessions** — File ▸ Save Session… stores windows/tabs (paths, sort, scroll) under a name; File ▸ Sessions ▸ restore (opens new window) / rename / delete (M5).
37. **Frequent folders** — local visit counts with time decay; top 8 in a collapsible sidebar "Frequent" section and top of the Recent ⌄ menu; "Remove from Frequent" hides one (M5).
38. **Split / Join** — Split File… (100 MB / 1 GB / 4 GB FAT32 / custom), parts `name.ext.001…` (7-Zip/Total Commander compatible) + sidecar SHA-256; Join Files… on `.001` rebuilds and verifies; background with progress/cancel (M6 or M7).
39. **Processes using a file** — "Show Processes Using This…" on file/folder/volume (via `lsof`/libproc), listing name, PID, user with Quit / Force Quit; offered automatically when eject or trash fails with "in use"; other users'/root processes need admin auth (same mechanism as 25B) (M5 or M7).
40. **Folder sizes** — View ▸ Calculate All Sizes (off by default): Size column fills folder sizes in background for the open folder, cancellable, cached; folders sortable by size (M4).

## 15. Persistent state (user request, 2026-12-30)

41. **Everything survives quit, relaunch, rebuild and reinstall** (bundle id `local.explorer.app` never changes; state lives in its UserDefaults + `~/Library/Application Support/MacExplorer/`). Already persisted in M2: window frame, sidebar visible/width, pinned folders, column order/widths/visibility, sort, folders-on-top, show hidden. Added:
    - **Where you were:** each window's current folder, Back/Forward history (last 50) and Recent-locations list, selected items and scroll position — restored on launch (missing folders fall back to the nearest existing parent, then Home). **M2 (task 11).**
    - **Tabs and multiple windows** restored the same way once tabs exist (M5); sessions (feature 36) reuse this format.
    - **All Settings** (key bindings, terminal app, keep-awake options, check boxes, calculate-all-sizes, frequent-folder counts, templates choice) persisted as they're built (M4–M6); Settings ▸ **Export / Import Settings…** to a JSON file, and **Reset to Defaults**.
    - Writes are debounced (≤ 1/s) and atomic; a corrupt/unknown stored value falls back to the default for that key only, never crashes. UI-test mode neither reads nor writes any of it.

## 16. Feature batch 5 (user request, 2026-12-30)

42. **Tabs, extended** (M5): drag to reorder; drag out → new window, or into another window's strip; context menu **Duplicate Tab** (copies history); **Pin Tab** (icon-only at left, survives "Close Other Tabs", ⌘W doesn't close it); **Reopen Closed Tab** ⌘⇧T (last 20, persisted across relaunch per §15).
43. **Dual pane — Total Commander style (user decision)** (M5): View ▸ Split Vertically / Split Horizontally per tab; two independent browsers, each with its own address bar, table and history; single status bar follows the active pane (outlined); **F6** switches panes; context menu + bindable **Copy to Other Pane** / **Move to Other Pane** (no default keys; F5 stays Refresh); drag between panes; split orientation, ratio and both folders persisted per tab.
44. **Per-folder view** (M4): each folder remembers sort, columns (visibility/order/widths) and folders-on-top; folders never adjusted use the default view (today's global settings); View ▸ Apply This View to All Folders / Reset This Folder's View; stored in Application Support, LRU 2,000 folders. Show Hidden stays global.
45. **Customizable toolbar** (M6): View ▸ Customize Toolbar… — drag any bindable command onto the bar, reorder/remove, Reset. **User buttons:** name, SF Symbol, action = Open selection with app, or Run shell command (`/bin/zsh -c <script>` with selected paths passed as positional args `$@` — never interpolated — cwd = current folder; optional output panel).
46. **Extended attributes** (M5): Get Info section listing xattrs (name, size, value); decoded views for `com.apple.metadata:kMDItemWhereFroms`, `com.apple.quarantine`, `_kMDItemUserTags`, `com.apple.FinderInfo`; text/hex for others; add/edit/delete with confirm; one-click **Remove Quarantine**; other users' files via admin auth (25B mechanism). M5 will be split into M5a/M5b at planning time.

## 17. UI batch 6 (user request, 2026-12-30)

47. **Tab colours** (M5): tab context menu ▸ Colour ▸ 8 colours / None (coloured stripe on the tab), persisted per tab; pinned tabs keep theirs. **Automatic colouring by location (user decision):** tabs whose folder lies under the same root share a colour — root = nearest enclosing project folder (feature 51 markers), else the user rule that matches (Settings: "path starts with … → colour"), else the top-level folder under Home / the volume. Colour is a stable hash of the root into the 8-colour palette unless a rule or manual colour overrides. Manual choice always wins.
48. **Scroll position memory** (M4): each Back/Forward history entry stores scroll position (top row URL + offset) and selection; Back/Forward restores them exactly. Revisiting a folder by any other route restores its last position from a session LRU (200 folders). Up keeps selecting the folder you came from.
49. **Selection memory** (M4): same mechanism; items that no longer exist drop out; restored selection is programmatic (no folder sums).
50. **Recently closed** (M5): File ▸ Recently Closed ▸ last 20 closed tabs and windows (folder, history, split panes, colour), restorable; ⌘⇧T reopens the most recent; persisted (§15).
51. **Project folder badges** (M4): small badge on folder icons whose direct children contain a marker — Git `.git`; Terraform `*.tf`; Docker `Dockerfile`/`compose.y(a)ml`/`docker-compose.y(a)ml`; Node `package.json`; Swift `Package.swift`; Rust `Cargo.toml`; Go `go.mod`; Python `pyproject.toml`/`requirements.txt`/`setup.py`; Java `pom.xml`/`build.gradle(.kts)`; Ruby `Gemfile`; Xcode `*.xcodeproj`/`*.xcworkspace` (first match in this order wins). Kind column: "Folder — Git repository" etc. Checked lazily for visible rows only, off-main, one level deep, cached until the folder's mtime changes; View ▸ Show Project Badges (default on). Original badge glyphs — no third-party logos.
