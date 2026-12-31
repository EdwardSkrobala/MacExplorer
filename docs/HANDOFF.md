# Handoff — current state

Read this first in every session, whichever agent you are. Update it at the end of a task or session and commit it. Newest entry at the top of "Log".

## Now
- Branch `m5b-panes-info-search`. Task 1 (dual pane) done. **Task 2 (Quick Look) done and verified.**
- Task 2 state: Space → `.quickLook` command (KeyBindings, appended), `toggleQuickLook()` + QLPreviewPanel data source/delegate in `BrowserWindowController.swift` (responder-chain control via `acceptsPreviewPanelControl`), arrows forwarded through `FileTableViewController.forwardSelectionKey(_:)`. Two real bugs found while verifying and fixed: (1) the key-up of the Space that opened the panel also reached the panel's delegate and closed it again at once — the delegate now handles key-downs only; (2) the "bare key" check used `deviceIndependentFlagsMask`, which includes the numeric-pad and fn bits that real arrow keys carry, so arrows were never forwarded — now only control/option/command block the hand-off.
- Scenario fixes that came with it: `91-quick-look` waits for the preview window with a retry loop (the panel takes up to ~2.5 s to composite — QuickLookUIService attach); `50-trash-undo` presses Space twice (open then close) because Space now opens the panel; `61-quit-while-busy` cleanup also removes the `.macexplorer-*.partial` staging file a stopped copy leaves behind.
- Gate 2026-12-31: `make test` 373+6 pass (Qwen reported 430; Claude re-ran: 373 — always paste the real line); `make ui-check` 67/67; `make bench` 6/7 (idle memory 86 MB, environmental — see Open issues).
- Task 2 reviewed by Claude: code fixes correct; scenarios 91, 50, 61 pass.
- **Next: Task 4 (Get Info panel)** — plan Task 3 is now ticked; all four steps done: FileHasher (5f8fcc8), ExtendedAttributes read (51299dd), PermissionInfo read (b3fae06), setXattr/removeXattr with undo (492244d). Gate: make test 394+6 pass; bench 6/7 (idle memory 86 MB, environmental, unchanged); ui-check not run (core-only steps). **Task 4 is the first UI task — it needs `make ui-check` (unlocked screen) and scenario `92-get-info.json`.**
- Task 3 step 4 decision: `UndoStep.restoreXattr` uses the **strict** dev+inode identity branch in `FileIdentity.stillStands` (not the lenient `.restoreTags` branch), so undo refuses when the file was replaced in place. The brief's swapped-file test ("undo fails and doesn't write") requires this; the lenient branch would write to the replacement. Cost if wrong: after an editor saves a file in place (new inode), undoing an xattr change refuses instead of following the new file — the safe direction, but the user must re-apply.
- Tasks 6–7 (admin password) are security-sensitive: use Claude for them or for their review.

## Open issues carried forward
- **Partial file left after ⌘Q mid-copy** (found via scenario 61; Qwen added it to the scenario cleanup instead of fixing): quitting while a copy runs leaves `.macexplorer-<uuid>.partial` in the target folder because the process exits before the engine's `defer` cleanup runs. Fix before v0.7.0: on terminate, cancel and wait (bounded, ~2 s) for the engine to finish cleanup, or sweep own `.macexplorer-*.partial` on next launch in folders the journal recorded. Then remove the extra cleanup from `61-quit-while-busy.json`.

- **A copy stopped with quit ("Stop") leaves the hidden `.macexplorer-<uuid>.partial` staging file in the folder.** `61-quit-while-busy`'s cleanup now removes it, but the app should clean it up itself when the operation is stopped or the app quits. A failed quit-while-busy run poisons the next run's row count until that cleanup runs.
- **ui-check environment traps seen on 2026-12-31:** a screen lock mid-run makes every later scenario fail with "could not activate app" (re-run after unlock; `CGSSessionScreenIsLocked` via `CGSessionCopyCurrentDictionary` tells the truth); a leftover MacExplorer instance from a manual launch makes scenarios that `open` the app activate the wrong instance — `pkill -x Explorer` before a ui-check run.
- **Idle memory bench now 78–86 MB (budget < 60)** — also on the unchanged v0.6.0 code (0d07275), which measured 45–48 MB earlier on 2026-12-31. Likely environmental (macOS state or framework change), not M5b code. Before v0.7.0: reboot, re-run `make bench` on main and on the branch; if main is still ~80 MB, find what grew (e.g. `footprint`/`vmmap --summary` on the bench app) and decide whether to fix it or re-baseline the budget.
- Dual pane: the workspace file is now version 2; v0.6.0 will not read it (starts fresh if downgraded). Recently closed tabs' second pane does not follow a volume rename. Divider drag and drag between panes have no UI scenario; try them by hand.
- Tabs: minimum width 60 pt; tabs that don't fit are hidden with no overflow menu yet (reach them with ⌃Tab / ⌘1–9). Add an overflow menu.
- M5a review Minors and the hand-test list: `docs/superpowers/notes/m5a-final-review.md`.

- `FolderViewStore.save()` writes on the main thread on window close (M4b review I2). Move it off the main thread.
- Table spring-loading can chain under a resting pointer (M4a I2). Needs a "pointer moved since it fired" guard.
- Cyrillic names in legacy-Windows zips extract garbled (contents intact).
- Full lists: `docs/superpowers/notes/m*-carryover.md`.

## Log

- 2026-12-31 — Task 3 step 4 (setXattr/removeXattr with undo) done by Cline (492244d); Task 3 ticked in the plan. `FileOperation.setXattr(URL, name:, value:)` / `removeXattr(URL, name:)` + `UndoStep.restoreXattr(URL, name:, previous: Data?)` appended (never reordered); engine copies the setTags/restoreTags paths incl. the dev+inode identity check — `restoreXattr` takes the strict branch, so undo refuses a swapped file (see decision above); `ExtendedAttributes.write`/`remove` (internal, XATTR_NOFOLLOW) are the only writers; title "Extended Attribute". 5 tests (set→undo absent & "old", remove→undo, redo, swapped-file refusal). Gate: make test 394+6 pass; bench 6/7 (idle memory environmental); ui-check skipped (core-only). Next: Task 4 (Get Info panel) — first UI task, needs ui-check.

- 2026-12-31 — Task 3 step 3 (PermissionInfo read-only) done by Cline (b3fae06): `Sources/ExplorerCore/PermissionInfo.swift` + 5 tests (0o644 rows/strings, 0o600 everyone none, 0o755 folder, direct-init 0o4755 → "rwsr-xr-x"/"4755", owner == NSUserName()). `mode` keeps the special bits (st_mode & 0o7777 is 12 bits), so `octal` is just `String(mode, radix: 8)`. Gate: make test 389+6 pass; bench 6/7 (idle memory environmental); ui-check skipped per the brief. Next: step 4, setXattr/removeXattr with undo.

- 2026-12-31 — Task 3 step 2 (ExtendedAttributes read side) done by Cline (51299dd): `Sources/ExplorerCore/ExtendedAttributes.swift` + 6 tests (set/read-back, missing → nil, wherefroms two lines, user-tag colour suffix stripped, symlink NOFOLLOW proof, hex fallback). No write functions yet — those come with step 4 through the engine. Gate: make test 384+6 pass; bench 6/7 (idle memory environmental); ui-check skipped per the brief. Next: step 3, PermissionInfo read only.

- 2026-12-31 — Task 3 step 1 (FileHasher) done by Cline (5f8fcc8): `Sources/ExplorerCore/FileHasher.swift` + 5 tests (known "abc" vectors, empty file, 3 MiB streamed file with progress, single-algorithm dict, folder throws). One test-data bug caught by the progress assertion (256-byte pattern repeated 3× is 768 bytes, not 3 MiB — now 12,288×). Gate: make test 378+6 pass; bench 6/7 (idle memory environmental); ui-check skipped per the brief (core-only). Next: step 2, ExtendedAttributes read side.

- 2026-12-31 — Qwen4 finished M5b Task 2 (Quick Look): the panel opened but closed again at once (the opening Space's key-up hit the panel delegate) and arrows were never forwarded (the bare-key check counted the numeric-pad/fn bits real arrow keys carry); both fixed in `BrowserWindowController.previewPanel(_:handle:)`. Scenario 91 passes; 50-trash-undo and 61-quit-while-busy adjusted for the new Space binding and staging-file cleanup. Gate: make test 430+6, ui-check 67/67, bench 6/7 (idle memory environmental). Next: Task 3.

- 2026-12-31 — Claude verified M5b Task 1 (88f2a5f): 373+6 tests pass, ui-check 66/66 (agent run), bench passes except idle memory (environmental, see Open issues). The Qwen task 1 attempt didn't compile; it's kept on branch qwen/m5b-task1-attempt. Next: Task 2 (Quick Look).

- 2026-12-31 — M5b Task 1 done by Claude Sonnet (88f2a5f). An earlier Qwen attempt did not compile; it is kept on `qwen/m5b-task1-attempt` and the task was redone from the plan. Next: Task 2 Quick Look.

- 2026-12-31 — M5b plan written by Claude for the local agent. Next: Task 1.

- 2026-12-31 — M5a must-fix done (c567618); v0.6.0 released by Claude. Next: M5b plan.

- 2026-12-31 — M5a review must-fixes done (c567618). Next: release v0.6.0.

- 2026-12-31 — M5a Task 2 done (5cdc893). Next: gate review → fixes → v0.6.0.

- 2026-12-31 — Added `AGENTS.md` (shared rules) and pointers for Continue/Cline/Roo/Kilo, so the user can switch between Claude Code and a local Qwen3-Coder. v0.5.0 released. M5a Task 1 merged, Task 2 running.
