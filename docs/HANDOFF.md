# Handoff — current state

Read this first in every session, whichever agent you are. Update it at the end of a task or session and commit it. Newest entry at the top of "Log".

## Now
- Branch `m5b-panes-info-search`. Task 1 (dual pane) done. **Task 2 (Quick Look) is code-complete but NOT verified.**
- Task 2 state: Space → `.quickLook` command (KeyBindings, appended), `toggleQuickLook()` + QLPreviewPanel data source/delegate in `BrowserWindowController.swift` (responder-chain control via `acceptsPreviewPanelControl`), arrows forwarded through `FileTableViewController.forwardSelectionKey(_:)`. `make test` passes (373+6).
- **Open problem:** `make ui-check SCENARIO=91-quick-look` fails at step 5: System Events still counts 1 window after Space. Unknown whether (a) the panel never opens (check `isAvailable(.quickLook)` in `validate`/`CommandDispatcher`: `fileTable.isFocused`, `isListingCurrent`, `selectedItems.count == 1`), or (b) it opens but System Events doesn't list it (then check differently, e.g. `screenshotScreen` + look, or add an accessibility id to the panel).
- Debug in this order: 1) add a temporary `NSLog` in `toggleQuickLook()`, run the scenario, read `log show --last 2m --predicate 'process == "MacExplorer"'`; 2) fix; 3) remove the log; 4) `make test`, full `make ui-check`, `make bench`; 5) tick Task 2 in the plan, commit, update this file.
- Then Task 3 (Get Info core: FileHasher, ExtendedAttributes, PermissionInfo). It is pure ExplorerCore logic with unit tests only — the best fit for a local model. Do it in this order, one commit each: FileHasher (test vector SHA-256("abc") from the plan) → ExtendedAttributes read/list → PermissionInfo → setXattr/removeXattr FileOperation + undo.
- Tasks 6–7 (admin password) are security-sensitive: use Claude for them or for their review.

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
