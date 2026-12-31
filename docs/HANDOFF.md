# Handoff — current state

Read this first in every session, whichever agent you are. Update it at the end of a task or session and commit it. Newest entry at the top of "Log".

## Now

- **Released:** v0.5.0 (M1–M4b). `main` = latest release.
- **Branch in progress:** `m5a-tabs-windows`. Plan: `docs/superpowers/plans/2026-12-31-m5a-tabs-windows.md`.
  - Task 1 (core models: `TabModel`, `ClosedItemsStore`, `TabColorRules`, `WorkspaceState`): **done**, merged (commit fea3a64).
  - Task 2 (tabs, windows, Open in New Window, Recently Closed, tab colours, workspace restore): **done**, commit 5cdc893. 366+6 tests, ui-check 63/64 in the full run (43-pin sidebar-drag flaky, passes alone), bench PASS. Decisions: ⌘-click opens a folder in a new tab only on its icon or name; ⌘T/⌘N open Home; background tabs for middle-click/⌘-click; the window moves only by the empty tab-strip area; Window ▸ Close is ⇧⌘W (⌘W closes the tab); tab switching is disabled while a sheet is open. Not verified: dragging a tab into another window's strip, middle-click on a tab, the "+8 MB per tab" budget.
  - Task 3: milestone gate. The review is **done**: APPROVE WITH FIXES (`docs/superpowers/notes/m5a-final-review.md`). Must-fix I1–I3: **done**, commit c567618. 368+6 tests, ui-check 65/65, bench PASS. Tabs are now at least 60 pt; those that do not fit are hidden, the selected one stays visible (proper overflow still to do).
  - **Next:** release v0.6.0 (AGENTS.md "Release"). Still open from the review: hand test and Minor M1–M8 (copy to `docs/superpowers/notes/m5a-carryover.md`).
- **After M5a:** M5b (dual pane §16.43, Quick Look, Get Info with permissions/xattrs/hashes, wildcard search §14.35, sessions §14.36, frequent folders §14.37, processes using a file §14.39, Tags… editor and sidebar Tags), then M6 (Settings for every binding and option, customizable toolbar, split/join, default folder viewer).

## Open issues carried forward

- `FolderViewStore.save()` writes on the main thread on window close (M4b review I2). Move it off the main thread.
- Table spring-loading can chain under a resting pointer (M4a I2). Needs a "pointer moved since it fired" guard.
- Cyrillic names in legacy-Windows zips extract garbled (contents intact).
- Full lists: `docs/superpowers/notes/m*-carryover.md`.

## Log

- 2026-12-31 — M5a review must-fixes done (c567618). Next: release v0.6.0.

- 2026-12-31 — M5a Task 2 done (5cdc893). Next: gate review → fixes → v0.6.0.

- 2026-12-31 — Added `AGENTS.md` (shared rules) and pointers for Continue/Cline/Roo/Kilo, so the user can switch between Claude Code and a local Qwen3-Coder. v0.5.0 released. M5a Task 1 merged, Task 2 running.
