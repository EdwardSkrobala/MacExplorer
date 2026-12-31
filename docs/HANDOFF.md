# Handoff — current state

Read this first in every session, whichever agent you are. Update it at the end of a task or session and commit it. Newest entry at the top of "Log".

## Now

- **Released:** v0.5.0 (M1–M4b). `main` = latest release.
- **Branch in progress:** `m5a-tabs-windows`. Plan: `docs/superpowers/plans/2026-12-31-m5a-tabs-windows.md`.
  - Task 1 (core models: `TabModel`, `ClosedItemsStore`, `TabColorRules`, `WorkspaceState`): **done**, merged (commit fea3a64).
  - Task 2 (tabs, windows, Open in New Window, Recently Closed, tab colours, workspace restore — app wiring): **in progress** (started by a Claude Sonnet agent on 2026-12-31). If its commit "feat: tabs …" is not on the branch, its changes may be uncommitted in the working tree: run `git status`, finish them, and make `make test` / `make ui-check` / `make bench` green before committing.
  - Task 3: milestone gate (whole-branch review → fixes → checks → release v0.6.0).
- **After M5a:** M5b (dual pane §16.43, Quick Look, Get Info with permissions/xattrs/hashes, wildcard search §14.35, sessions §14.36, frequent folders §14.37, processes using a file §14.39, Tags… editor and sidebar Tags), then M6 (Settings for every binding and option, customizable toolbar, split/join, default folder viewer).

## Open issues carried forward

- `FolderViewStore.save()` writes on the main thread on window close (M4b review I2). Move it off the main thread.
- Table spring-loading can chain under a resting pointer (M4a I2). Needs a "pointer moved since it fired" guard.
- Cyrillic names in legacy-Windows zips extract garbled (contents intact).
- Full lists: `docs/superpowers/notes/m*-carryover.md`.

## Log

- 2026-12-31 — Added `AGENTS.md` (shared rules) and pointers for Continue/Cline/Roo/Kilo, so the user can switch between Claude Code and a local Qwen3-Coder. v0.5.0 released. M5a Task 1 merged, Task 2 running.
