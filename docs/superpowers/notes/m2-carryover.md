# M2 carry-over (rulings and deferred items)

Source: M2 SDD ledger and reviews (workspace deleted after merge). Each later milestone's plan must pull its items from here.

## Rulings made during M2
- R1: CommandDispatcher period key code (kVK_ANSI_Period → ".") lands in T6 (first UI task) so ⌘⇧. works when T8 wires it — cost: none.
- R2: T6 and T9 may modify Sources/axdrive (Scenario.swift/main.swift) for new step types — cost: none.
- R3: Batch T1+T2+T3 into one cycle and T4+T5 (core) into one cycle — token economy — cost: bigger review diffs.
- R4: Pinned persistence = bookmark + last-known path per entry; unresolvable bookmark → keep path URL in `pinned` (omitted from sections until it exists); encode stores path-only when bookmarking fails; stale bookmark → re-save; resolved URL inside a Trash folder → treat as missing. Changes unresolvableBookmarkDropped expectation — cost: format change before first release (none persisted yet).
- R5: Ejectable = !startup && (ejectable || removable || isInternal == false || isLocal == false); symbol by internal/local (internaldrive / externaldrive / network) — cost: none.
- R6: movePinned becomes URL-based `movePinned(_ url: URL, before: URL?)`; skip non-startup volumes whose values can't be read; FileItem.fileExtension precomputed stored property; outline items not keyed by SidebarItem.id alone — all in T6 first commit.
- R7: Missing pins are shown dimmed (not navigable) in Favorites with "Remove from Sidebar" — satisfies Review Focus 4 UI path; supersedes "omitted" in R4 — cost: small.
- R8: Focus: mouse click on sidebar row → focus moves to table (Finder); keyboard arrow navigation inside sidebar keeps focus in sidebar — cost: none.
- Ruling (T7 concern 1): folder recursive sizing runs only for user-initiated selections; programmatic auto-select of first row on navigation shows count only (no size, no "Calculating…") until user changes selection — avoids I/O + privacy prompts in / and ~ — cost if wrong: user sees no size for initially-selected folder until reselect. Applied in T7 fix round.
- Ruling (T7 concern 2): deep changes inside a selected folder don't re-sum until reselect/F5 — accepted (Explorer behaves same) — cost: stale size.
- Ruling: final fix wave also automates the manual checks as scenarios where feasible (hdiutil disk image for eject/rename) instead of hand runs — cost: scenario flakiness; remaining non-automatable flows (Finder drag-to-pin) stay manual for user sign-off.
- Ruling: after T11, one small follow-up (sonnet): treat ⌘A as selection gesture in GestureTableView.selects (FileTableViewController.swift:27); axdrive re-activates app before key steps; selected hidden rows use selected-text colour (readable, like Finder) — cost: tiny extra review.

## Deferred-minor triage (final whole-branch review)
## Deferred-minor triage

| Ledger item | Decision |
|---|---|
| T1-3: `/tmp` vs `/private/tmp` distinct history entries | Accept (cost of the lexical rule); add the comment when the file is next touched |
| T1-3: `burstIsCoalesced` asserts count only | Later, M6 |
| T1-3: `row(of:)` builds an alias for non-aliased paths | Accept |
| T1-3: hard links double-counted | Later, M5 (Get Info sizes) |
| Carry T9: watcher may emit after `stop()`; start watcher before listing | Done (`BrowserState.swift:113,146-149`) |
| T4-5: iCloud detection by directory only | Later, M5 |
| T4-5: `pin()` uses the real home, not the injected one | Later, M4 (favorites management, §12.22) |
| T4-5: `mountPointsNotCrossed` characterization test (hdiutil) | Later, M3 (disk-image tests arrive there) |
| T4-5: sizing "/" skips firmlinked Data folders (comment) | Accept; comment in M5 |
| T4-5: held-`folderGone` path and `os_log` untested | Later, M6 |
| T6: AX-driven selection after a key press counted as keyboard-driven | Accept |
| T6: SidebarSplit comment; one-time defaults write on first launch | Accept |
| T6: Finder file-reference drags untested | **Now, manual** (Important 1). On this OS a file-reference `NSURL` bridges to a path URL with the directory hint, so `draggedFolders` should accept it; still try one real Finder drag |
| T6: `homeDirectoryForCurrentUser` on main | Accept (not stat-backed) |
| Carry T9: pin availability refresh; renamed volume strands browser | Done (`FolderSetWatcher`, `BrowserState.relocate`) |
| T7 m1: selection identity includes metadata | Later, M3 |
| T7 m2: ⌘A on 100k builds a `Set` on main per change | Later, M6 |
| T7 m3: "0 items" beside an error | Later, M3 |
| T7 m4: `statusFree` updates before the listing | Later, M5 |
| T7 m5: transient free-space failure blanks the label | Later, M6 |
| T7 m6: selection label position / truncation order | Later, M4 (the "Awake" status text of §13.26 changes this layout anyway) |
| T7 m7: `45-status` "bytes" assertion fragile | Later, M3 (fixtures change there) |
| T7 m8: sidebar `keyboardTarget` sticky | Accept; revisit M5 |
| T7 "Manual at gate" (click auto-selected folder; re-sort + F5; real volume rename) | **Now, manual** (Important 1) |
| T7 re-review round minors (r1 ×6, r2 ×5, r3 ×3) | Accept, except r1-4 duplicate `recent` entry after relocate → M5 |
| T8 M1: sort by a column that is then hidden | Later, M4 (fall back to Name; do with the Tags column) |
| T8 M2: hidden-files toggle not a user action for the selection rule | Later, M3 |
| T8 M3 / round N2: UserDefaults write per resize step; saved Name width follows window | Later, M6 |
| T8 M4: no upper clamp on saved widths | Later, M6 |
| T8 M5: `repaired()` has no unit test | Later, M4 |
| T8 M6: a column added later comes back visible | **Must fix in M4 before the Tags column is added** (not before this merge) |
| T8 M7: menu key equivalent bypasses dispatcher guards | Later, M6 (key-binding settings) |
| T8 M8: hiding re-lists instead of filtering | Accept |
| T8 M9: literal 200; two `46-` scenario files | Accept |
| T8: no scenario for header-menu flows | Now manual (Important 1); scenario in M4 when axdrive gets right-click for the context menu |
| T8 round N1: re-tile per clip change | Manual check with always-visible scrollers now; else M6 |
| T8 round N3: real `NSWindow`s and exact-width asserts in unit tests | Accept |
| T8 round N4: stale report status | Accept |
| T8 controller note: columns overflow in `columns-menu.png` | Fixed by f050064; **retake the screenshot** |
| T8b: icon pane corners rounder than the brief | Closed (user approved) |
| T8b: old `build/Explorer.app` left | **Now, user deletes** (see Before sign-off) |
| T8b: `make install` old-copy removal | Closed, implemented (`Makefile:22-25`) |
| T8b: no separate task review | Covered here; one finding (m1) |
| T9 M1: `MustScanSubDirs` unfiltered | Later, M3 (measured: negligible today) |
| T9 M2: unchanged listing republished | Later, M3 |
| T9 M3: no back-off after a slow listing | Later, M3 |
| T9 M4 / concern: renamed pin dimmed until relaunch | Later, M4 |
| T9 M5: running sum restarts on folder mtime change | Later, M3 (same fix as T7 m1) |
| T9 M6: scenario 48 leaves `Beta2` on failure | Later, M3 |
| T9 M7: no default row / focus after gone → back | Accept |
| T9 M8: redundant listing for a missing folder | Accept |
| T9 N1: failed stream start during `seek()` has no retry | Later, M6 |
| T9 N2: seeking can sit on a large tree | Later, M6 |
| T9 N3: stream released inside its own callback | Accept; watch crash logs |
| T9 N4: tests lean on fixed sleeps | Later, M6 if they flake |
| T9 N5: target fixed to the real path after resolve | Accept |
| T9 concern: pin refresh has no UI scenario | Later, M4 |
| T9 concern: recursive FSEvents on `~` and `/` | See measurement; M3/M6 |


## Task 11 minors (after final review)
- **M-1. A folder reached through a symlink is treated as moved.** `WindowState.swift:124-131`. Verified: the bookmark of `…/link/Deep` resolves to `…/real/Deep`, and `/Volumes/Macintosh HD/Users` to `/Users`. On relaunch the address changes to the target and Back/Forward/Recent entries under the link are rewritten (`BrowserState.swift:94`). Selection and scroll still restore. Compare against the resolved saved path, or treat as moved only when the saved path is no longer a folder.
- **M-2. Ejected or not-yet-mounted volume lands in `/Volumes`, and the saved place is then overwritten.** `WindowState.swift:133-138`. `/Volumes/Disk/a` falls back to `/Volumes` (the nearest existing parent, as the spec literally says), whereas ejecting at run time goes Home. The fallback is saved within a second, so a share that mounts a moment after launch has lost its selection and scroll, and the folder is dropped from Back (it stays in Recent).
- **M-3. Blank window while a dead mount is being resolved.** `BrowserWindowController.swift:90-105`. `fileExists` on a hung network path can block the detached task for the mount timeout. Launch does not block and the user can navigate away (the guard at line 96 then discards the result), and nothing is saved over the old state meanwhile — but the table is empty with no message or progress until it returns.
- **M-4. Scroll or keyboard-free interaction between the two passes is undone.** `FileTableViewController.swift:337-361`. `restoring` is cleared by a selection gesture but not by scrolling. If the detailed pass reorders rows (sort by size or date), the saved scroll is applied again, and saves made in that window store the old position (`place`, line 314).
- **M-5. Top row gone → no nearest-row fallback.** `FileTableViewController.swift:351-360`. If the saved top row was deleted, the list scrolls to the first selected row, or stays at the top.
- **M-6. A stale or missing bookmark is never refreshed while staying in the folder.** `BrowserWindowController.swift:73, 120`. `isStale` is ignored (`WindowState.swift:123`), and `bookmark = (saved.path, saved.bookmark)` satisfies the guard in `bookmarkLocation()`, also when the saved bookmark is nil (quit before it was made).
- **M-7. Back can become a no-op after a fallback.** `NavigationHistory.swift` `replaceCurrent`. Back `[/a]`, current `/a/b` gone → current `/a`; Back then pops `/a`, which is where we are.
- **M-8. `encode` failure writes empty data.** `WindowState.swift:103`. Cannot happen with today's fields; if it ever does, `saveNow` stores `Data()` over good state. Return nil and skip the write.
- **M-9. Test gaps.** The scenario restores a selected *file*, so "no folder sums after restore" rests on code reading; window-close save, parent fallback at app level, and `--open` with saved state have no scenario.
- **R1-1.** ⌘A arriving in `keyDown` is counted as the user's selection whether or not anything was selected by it (the test itself notes there is no selection change), and it clears a pending restore. Harmless today; only reached when the Edit menu did not take the key.
- **R1-2.** On `.moved`, the first listing is published with `listedFolder` = the bookmark-resolved URL, while `history.current` is rebuilt by `relocated` from the lexical path. Code elsewhere compares these with `==` on URL. If the two forms ever differ, `place` returns nothing and `reveal` does not select until the follow-up load (which `follow` always schedules) republishes with `history.current`. By reading only; not reproduced.
- **R1-3.** The cap is applied when reading the table, not in `decode` or on the `restoring` path of `place`. A state written by 6abf822 with a larger selection is still parsed whole once and re-saved until the first gesture or detailed pass. Only affects states written by the unreleased build.
- **R1-4.** `WindowStatePerformanceTests` asserts wall-clock time (10 ms). 20x headroom, but it can still fail on a heavily loaded machine.
- **R1-5.** `bench.sh` `seed` builds JSON by string concatenation; a checkout path containing `"` or `\` gives corrupt state, which the title check then reports as "the saved folder was not restored".
- **R1-6.** `restore_firstpaint_ms` is the navigation to the big folder after a restoring launch, not the paint of the restored folder (that is inside `restore_launch_ms`). The restore runs use the small fixtures folder, so a restore into a very large folder is still unmeasured (stated in the report).
- **R1-7.** The title check proves the saved state was read (the title comes from the saved path before resolution), not that the resolution returned `.saved`.

## Manual checks for the user (not automatable)
- Finder drag of a folder onto Favorites; eject from Finder itself; column widths/order after relaunch; System Settings 'Always show scroll bars'; restore into a very large folder (unmeasured).
