# M5a final review (whole branch, 4561244..edd5c53)

**Verdict: APPROVE WITH FIXES** — 0 Critical, 3 Important (all must-fix, all small), 8 Minor.
Reviewed by reading the diff and the surrounding code; nothing was run (test/ui-check/bench evidence taken as given).

## What was checked and holds

- **Safety per tab.** Keys reach only the shown tab: each window's monitor is guarded by `event.window === window`, and commands build their target from `shown` (`BrowserWindowController.target`). Background tables are out of the view tree. The remove gate (`isSelectionUsers`) is per table; restored selections are set non-user (`FileTableViewController.restorePlace`, line 822); reopened/closed tabs carry no selection (`ClosedItemsStore.trimmed`); duplicated tabs start with none. A tab moved to another window is re-wired (`wire`) so its later commands use the new window.
- **Operations outliving their tab/window.** The queue and `runs` are app-wide; the run keeps its `OperationsTarget` alive. Tab closed, window open: question is a sheet on that window. Window closed: `OperationAlert` already asks on its own (M4 path, `isClosed`). Tab dragged to another window: question appears on the old window, which is visible — **Minor**, not a blocker. Quit-while-busy is `runModal` on `runningCount`, independent of windows.
- **Watchers.** `BrowserState.suspend()` stops the watcher; `reload()` and `watchCurrentFolder()` are both guarded by `isSuspended`, so navigation, volume relocation and operation completion cannot restart a watcher on a background, closed or detached tab. Background tabs get no `TabContent` until first shown. `windowWillClose` suspends every content. No retain cycles found in `wire` (all `weak`).
- **Restore.** Load is detached; corrupt / wrong version / over the size limit gives nil and then defaults; non-absolute paths and empty windows are dropped on decode; missing folders go through the existing `WindowState.resolveFolder` per tab, off the main thread; off-screen frames are ignored. UI-test mode: `file == nil`, only the named suite is read or written, `.standard` is not touched.
- **Main thread / Swift 6.** No new main-thread filesystem access apart from the synchronous write at quit (stated, acceptable). Colour lookup, bookmarks, folder resolution and saves are off the main thread.

## Important

**I1. With a handful of tabs the window can hardly be moved; with many, tabs are unreachable.**
`TabStripView.swift:100-113` (layout) with `BrowserWindowController.swift` `window.isMovable = false`.
Tabs take all of `room`; the only empty strip left is ~8 pt beside "+" and the slivers around the traffic lights. At 1000 pt that happens from 5 tabs, at the 640 pt minimum from 3. Past `room / 24` tabs (about 35 at 1000 pt) tabs and the "+" button run off the right edge with no scrolling.
Fix: reserve a trailing drag gap (about 60 pt) in `room`, and never lay tabs or "+" beyond `bounds.maxX - gap` (shrink below 24 or stop at the edge; proper overflow can wait).

**I2. The same tab ids can be live in two windows, and a drag between them loses the tab.**
`WindowManager.swift` `start()` (restore) / `windowWillClose` / `drop`.
Close the last window, quit, relaunch: the window is restored from `lastWindow` and is also first in Recently Closed. ⌘⇧T opens a second copy with identical tab UUIDs. Dragging a tab from one to the other: `source.detach` removes it, `TabModel.insert` ignores an id it already has, and the content is stored in `contents` with no tab — the tab is gone and its `TabContent` leaks.
Fix: (a) in `start()`, drop from `closed` any item whose tab ids are among the restored windows (as `reopenLastWindow` does in-session); (b) in `reopenClosed` and `drop`, give a tab a fresh id (or refuse the drop before detaching) when the target already has that id.

**I3. The size limit does not protect the launch budget.**
`WorkspaceState.swift` `sizeLimit = 16 MB`; `WindowManager.start()` shows no window until the load task returns.
A well-formed but wrong 10–16 MB file is parsed in full before the first window appears; that is hundreds of ms and breaks "< 300 ms". A real workspace is tens of KB.
Fix: lower `sizeLimit` to 1 MB (one line, plus the test that names the limit).

## Minor

- **M1.** `BrowserWindowController.tabMenu` "Close Other Tabs" loops `closeTab`; when the active tab is among those closed, each successor is shown, listed and watched for an instant. Use `TabModel.closeOthers(than:)`, record the result, show once.
- **M2.** Questions of an operation whose tab moved to another window appear on the old window; if that window has closed, the result is not selected (`OperationsController.finish`, `isClosed`). Cosmetic.
- **M3.** Show Hidden, default sort, sizes/badges/check boxes are copied only from the previously shown tab of the same window (`showActiveTab`); other windows keep their old setting until relaunch.
- **M4.** A corrupt `Workspace.json` falls back to the M2 `windowState` default, which is never removed, rather than to defaults. Harmless, but remove the legacy key after the first successful save.
- **M5.** `saveForQuit` does not wait for an in-flight detached `writing` task; an older snapshot could land last. Narrow window.
- **M6.** `WindowManager.colors` grows by one entry per folder ever shown and is never refreshed (a project marker added later does not change the colour until relaunch).
- **M7.** Every started background tab keeps its listing and table; nothing caps it. The "+8 MB per tab" budget is unmeasured.
- **M8.** ⌃Tab while renaming commits the typed name (`leaveScreen` → `finish(commit: true)`). Consistent with clicking away; note for hand test.

## Implementer decisions

1. **⌘-click opens a tab only on icon/name** — accept. It keeps ⌘-toggle on the rest of the row. Risk to hand-test: users who ⌘-click names to build a selection get background tabs instead; make it an option in M6.
2. **`isMovable = false`, empty strip drags** — accept only with I1 fixed. Hand-test dragging, double-click zoom, tiling by drag to screen edges, and a display being unplugged.
3. **Close Window ⇧⌘W, ⌘W closes the tab** — accept (the convention in tabbed Mac apps, matches the plan).
4. **Tab switching/closing disabled under a sheet** — accept; a sheet belongs to the window and its question to one tab.

## MUST-FIX (one fix agent)

1. **I1** — `TabStripView.layout`: reserve a ~60 pt trailing drag gap; keep tabs and "+" inside the strip. Add a scenario or unit check with 12 tabs at 640 pt width.
2. **I2** — `WindowManager.start()`: remove restored windows from Recently Closed; `reopenClosed`/`drop`: never insert an id the target (or any window) already holds — re-id on reopen, check before `detach` on drop. Add a `ClosedItemsStore`/`TabModel` test where practical.
3. **I3** — `WorkspaceState.sizeLimit` → 1 MB; update its test.

Then `make test`, `make ui-check`, `make bench`.

## Carry-overs (to `docs/superpowers/notes/m5a-carryover.md`)

M1–M8 above; tab overflow (scrolling or a menu) beyond the I1 stopgap; dragging a tab into another window's strip and middle-click on a tab are not covered by a scenario; existing: `FolderViewStore.save()` on the main thread (`views.flush()` at quit), spring-loading chain, 43-pin flakiness.

## Hand test

1. Select files in tab A, switch to B (nothing clicked), press ⌫ and ⌘⌫ — nothing happens or only B's own clicked selection goes; back in A, ⌫ trashes A's.
2. Relaunch with a restored selection; ⌫ does nothing until you click.
3. Start a slow copy with a name conflict in a tab; (a) close the tab, (b) drag it to another window, (c) close the window. The question appears each time, the progress panel stays, ⌘Q asks.
4. 25 tabs: strip usable, window still draggable; Activity Monitor memory before/after showing each tab.
5. Drag a tab out, back in, into a second window; history (Back) intact; change a file in the folder from Terminal — the list updates once, and only in the shown tab.
6. Close the last window, quit, relaunch, ⌘⇧T — no duplicate window.
7. Replace `~/Library/Application Support/MacExplorer/Workspace.json` with garbage, then with a 20 MB file: launches to Home quickly.
8. ⌘-click a folder's name vs. the empty part of its row; middle-click a folder and a tab; ⌥Enter and ⌥-double-click.
9. Move the window by the strip, double-click to zoom, tile left/right, full screen.
10. Pin a tab: ⌘W beeps, Close Other Tabs keeps it, it survives relaunch with its colour.
