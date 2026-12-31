# M5a — Tabs and Windows Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Explorer-style tabs in the existing tab strip, multiple windows, Open in New Window, Duplicate/Pin/reorder tabs, Recently Closed (⌘⇧T), tab colours (manual + automatic by location), and restoring all tabs and windows across relaunch.

**Architecture:** One `BrowserState` (+ table/address bar/sidebar view controllers) per tab; a `TabStripView` (the custom strip already drawn at the top, with the window buttons inline) hosts tabs; `WindowManager` in the app owns windows; pure models in ExplorerCore (`TabModel`, `ClosedItemsStore`, `TabColorRules`, `WorkspaceState` codable for restore) with unit tests.

**Tech Stack:** Swift 6, pure AppKit, Codable state in Application Support (crash-safe write, corrupt file → defaults). No dependencies.

**Spec:** `docs/superpowers/specs/2026-12-30-explorer-design.md` — goal 10 (tabs, ⌘T/⌘W/Ctrl+Tab/⌘1–9, middle-/⌘-click opens folder in new tab, ⌘N), goal 18 (Open in New Window, ⌥Enter / ⌥double-click), §10 (Explorer-style tab strip decision), §15.41 (tabs and windows restored), §16.42 (reorder, drag out/in, Duplicate, Pin, Reopen Closed), §17.47 (tab colours, automatic by location), §17.50 (Recently Closed). Read those verbatim; their values are binding. **M5b** (later): dual pane §16.43, Quick Look, Get Info with permissions/xattrs/hashes, search §14.35, sessions §14.36, frequent folders §14.37, processes §14.39, Tags… editor and sidebar Tags.

## Global Constraints

- macOS 26+, Swift 6 strict concurrency, pure AppKit, no dependencies. Main thread never touches the filesystem.
- Each tab is fully independent (own history, selection, sort, scroll); the M3/M4 safety gates (user-made selection for Trash/Delete, journal for every file change) apply per tab; undo journal stays app-wide.
- Default bindings (append-only `Command` raw values): New Tab ⌘T, Close Tab ⌘W (pinned tab: no-op beep), New Window ⌘N, Next/Previous Tab ⌃Tab / ⌃⇧Tab, Go to Tab ⌘1–⌘8, last tab ⌘9, Reopen Closed ⌘⇧T, Open in New Window ⌥Enter; Duplicate/Pin/Colour — tab context menu only.
- Recently Closed: last 20 tabs and windows, persisted; restoring brings back folder, history and colour.
- Automatic tab colour by location, per §17.47: root = nearest enclosing project folder (ProjectBadge markers), else top-level folder under Home or the volume; same root → same colour from an 8-colour palette (stable hash); manual colour always wins. Settings rules ("path starts with … → colour") are M6 — store the rule list format now, no UI.
- Restore across relaunch: all windows, tabs (order, pinned, colour, folder, history, selection, scroll); missing folder → nearest existing ancestor or Home; UI-test mode neither reads nor writes persisted state.
- Budgets (`make bench`) unchanged: launch < 300 ms (restore launch with 1 window/1 tab too), first paint < 150 ms, idle memory < 60 MB with one tab; a second tab adds < 8 MB.
- Tests/scenarios modify files only in temp dirs or `build/opsfixtures`; scenarios `UITests/scenarios/8x-*.json`. Commits end with a Co-Authored-By trailer naming the authoring model.

## Review Focus

- ⌫ in a background tab or after switching tabs → acts only on that tab's user-made selection.
- Closing a tab/window while its operation runs → operation continues (queue is app-wide), progress stays visible, quit still asks.
- Corrupt or huge workspace file at launch → defaults, no crash, launch budget kept.
- Drag a tab out to a new window and back → history and state intact, no duplicate watchers left running.
- 20+ tabs → memory and FSEvents watchers bounded (watch only the visible tab's folder or a capped set).

---

### Task 1: Core models (ExplorerCore)

**Files:** Create `TabModel.swift`, `ClosedItemsStore.swift` (cap 20, Codable), `TabColorRules.swift` (root resolution + stable palette index; rule list type), `WorkspaceState.swift` (Codable windows → tabs, versioned, corrupt → nil); tests in `Tests/ExplorerCoreTests/`.
- [ ] Tests first; implement; `make test`; commit.

### Task 2: Tabs, windows and restore (app)

**Files:** `TabStripView.swift` (tabs in the existing strip: title + icon, close button, colour stripe, pinned icon-only at left, drag to reorder, drag out → new window, drop into another window's strip, context menu Duplicate / Pin / Colour ▸ / Close Other Tabs), `WindowManager.swift`, `BrowserWindowController.swift` (host N tab content controllers, swap on selection), `AppDelegate.swift` (⌘N, reopen, restore/save workspace, Recently Closed menu), `KeyBindings.swift` (append commands), `ContextMenuBuilder.swift` (Open in New Tab / Open in New Window on folders), table (middle-click / ⌘-click folder → new tab; ⌥Enter / ⌥double-click → new window).
- [ ] Scenarios: `80-tabs-basic` (⌘T, ⌘W, ⌃Tab, ⌘1/⌘9, middle-click), `81-tab-menu` (Duplicate, Pin, Colour), `82-reopen-closed`, `83-new-window`, `84-tab-drag` (reorder; drag out), `85-tab-colour-auto`.
- [ ] `make test`, `make ui-check`, `make bench`; commit.

### Task 3: Milestone gate

- [ ] `make test`, `make ui-check` (×2), `make bench` green.
- [ ] One `fable` whole-branch review, one `sonnet` fix wave, controller re-verifies, publish v0.6.0 (README, release, Homebrew cask) per the standing "publish automatically".
