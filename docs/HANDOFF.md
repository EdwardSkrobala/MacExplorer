# Handoff — current state

Read this first in every session, whichever agent you are. Update it at the end of a task or session and commit it. Newest entry at the top of "Log".

## Now

- **Released:** v0.6.0 (M1–M5a: browsing, file operations, Finder clipboard/drag & drop, context menu, views/badges/tags/keep awake, tabs and windows). `main` = latest release. 
- **In progress: M5b** on branch `m5b-panes-info-search`, plan `docs/superpowers/plans/2026-12-31-m5b-panes-info-search.md`. **Task 1 (dual pane) done** (88f2a5f). **Next: Task 2 (Quick Look).** One task per session; tick the plan's checkboxes as you go. Tasks 6–7 (admin elevation) are security-sensitive: prefer Claude for them or for their review.
- **Then M6:** Settings (every key binding, options, terminal picker, tab colour rules UI), customizable toolbar, split/join, default folder viewer.

## Open issues carried forward

- **Idle memory bench now 78–80 MB (budget < 60)** — also on the unchanged v0.6.0 code (0d07275), which measured 45–48 MB earlier on 2026-12-31. Likely environmental (macOS state or framework change), not M5b code. Before v0.7.0: reboot, re-run `make bench` on main and on the branch; if main is still ~80 MB, find what grew (e.g. `footprint`/`vmmap --summary` on the bench app) and decide whether to fix it or re-baseline the budget.

- **`make bench` idle_memory_mb fails: 78–80 MB against < 60.** Measured the same (80 MB) on 0d07275, before Task 1, so it is not from dual pane. Not investigated (M1 noted ~52 MB). Resolve before releasing v0.7.0.
- Dual pane: the workspace file is now version 2; v0.6.0 will not read it (starts fresh if downgraded). Recently closed tabs' second pane does not follow a volume rename. Divider drag and drag between panes have no UI scenario; try them by hand.
- Tabs: minimum width 60 pt; tabs that don't fit are hidden with no overflow menu yet (reach them with ⌃Tab / ⌘1–9). Add an overflow menu.
- M5a review Minors and the hand-test list: `docs/superpowers/notes/m5a-final-review.md`.

- `FolderViewStore.save()` writes on the main thread on window close (M4b review I2). Move it off the main thread.
- Table spring-loading can chain under a resting pointer (M4a I2). Needs a "pointer moved since it fired" guard.
- Cyrillic names in legacy-Windows zips extract garbled (contents intact).
- Full lists: `docs/superpowers/notes/m*-carryover.md`.

## Log

- 2026-12-31 — Claude verified M5b Task 1 (88f2a5f): 373+6 tests pass, ui-check 66/66 (agent run), bench passes except idle memory (environmental, see Open issues). The Qwen task 1 attempt didn't compile; it's kept on branch qwen/m5b-task1-attempt. Next: Task 2 (Quick Look).

- 2026-12-31 — M5b Task 1 done by Claude Sonnet (88f2a5f). An earlier Qwen attempt did not compile; it is kept on `qwen/m5b-task1-attempt` and the task was redone from the plan. Next: Task 2 Quick Look.

- 2026-12-31 — M5b plan written by Claude for the local agent. Next: Task 1.

- 2026-12-31 — M5a must-fix done (c567618); v0.6.0 released by Claude. Next: M5b plan.

- 2026-12-31 — M5a review must-fixes done (c567618). Next: release v0.6.0.

- 2026-12-31 — M5a Task 2 done (5cdc893). Next: gate review → fixes → v0.6.0.

- 2026-12-31 — Added `AGENTS.md` (shared rules) and pointers for Continue/Cline/Roo/Kilo, so the user can switch between Claude Code and a local Qwen3-Coder. v0.5.0 released. M5a Task 1 merged, Task 2 running.
