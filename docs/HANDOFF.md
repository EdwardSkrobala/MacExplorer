# Handoff — current state

Read this first in every session, whichever agent you are. Update it at the end of a task or session and commit it. Newest entry at the top of "Log".

## Now

- **Released:** v0.6.0 (M1–M5a: browsing, file operations, Finder clipboard/drag & drop, context menu, views/badges/tags/keep awake, tabs and windows). `main` = latest release. No branch in progress.
- **Next milestone: M5b.** No plan yet: write `docs/superpowers/plans/<date>-m5b-<name>.md` in the same format as `2026-12-31-m5a-tabs-windows.md`, from spec items §16.43 (dual pane, Total Commander style), Quick Look (goal list), Get Info incl. Calculate Hash (goal 20, §11), permissions §12.24–25, extended attributes §16.46, wildcard search §14.35, sessions §14.36, frequent folders §14.37, processes using a file §14.39, Tags… editor + sidebar Tags §12.23. Split it if large (e.g. M5b-1 dual pane + Quick Look + Get Info basics; M5b-2 the rest). Branch `m5b-…` from main.
- **Then M6:** Settings (every key binding, options, terminal picker, tab colour rules UI), customizable toolbar, split/join, default folder viewer.

## Open issues carried forward

- Tabs: minimum width 60 pt; tabs that don't fit are hidden with no overflow menu yet (reach them with ⌃Tab / ⌘1–9). Add an overflow menu.
- M5a review Minors and the hand-test list: `docs/superpowers/notes/m5a-final-review.md`.

- `FolderViewStore.save()` writes on the main thread on window close (M4b review I2). Move it off the main thread.
- Table spring-loading can chain under a resting pointer (M4a I2). Needs a "pointer moved since it fired" guard.
- Cyrillic names in legacy-Windows zips extract garbled (contents intact).
- Full lists: `docs/superpowers/notes/m*-carryover.md`.

## Log

- 2026-12-31 — M5a must-fix done (c567618); v0.6.0 released by Claude. Next: M5b plan.

- 2026-12-31 — M5a review must-fixes done (c567618). Next: release v0.6.0.

- 2026-12-31 — M5a Task 2 done (5cdc893). Next: gate review → fixes → v0.6.0.

- 2026-12-31 — Added `AGENTS.md` (shared rules) and pointers for Continue/Cline/Roo/Kilo, so the user can switch between Claude Code and a local Qwen3-Coder. v0.5.0 released. M5a Task 1 merged, Task 2 running.
