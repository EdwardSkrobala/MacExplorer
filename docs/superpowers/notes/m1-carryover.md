# M1 carry-over (deferred items, triaged by the M1 final review)

## M2 (this milestone)
- `standardizedFileURL` stats on main thread (AddressBarView, FileTableViewController.row(of:), NavigationHistory) — move off-main before network volumes appear in the sidebar.
- Volume detection in `PathParser.segments` is path-based (`/Volumes/...`) — switch to `.volumeURLKey` (sidebar Locations needs real volume roots).
- Status bar must not regress idle memory (now ~52 MB of 60 MB budget).
- Unreachable symlink (parent permission) reported as broken (`DirectoryLister.item`) — revisit with sidebar/Locations.

## M3+
- `try? resourceValues` yields empty-kind item when an entry vanishes mid-listing (DirectoryLister) — M3 (file ops make this common).
- NSWorkspace.open failure only logged — surface to user in M3/M4 context-menu work.
- Chevron menus show raw names, not localized names (AddressBarView) — M4.
- `KeySender.press` sends key codes only (axdrive) — scenarios break on Dvorak/AZERTY; extend when needed.
- axdrive window lookup picks first layer-0 window — revisit with sheets/multiple windows (M5).
- Traffic lights ~2 pt above tab centre; window corner radius smaller than Finder's (no NSToolbar) — M5 tab strip.
- KeyBindings: a default for a missing earlier command can steal a saved chord of a later command — must fix before M6 persists bindings.
- `.slow` suites selected by name convention (Makefile); `make run` doesn't forward env; relative `--open` unresolved; PathParser split on Characters with combining mark after "/"; `setup-signing.sh` exits 1 silently if cert lacks key; `oddNamesSortLikeFinder` uses a derived oracle; failed names pass shows error before full pass; bench launch gate uses median (max printed, not gated).
- Held-Return guard on "Open N items?" sheet is in code but unproven against a physical key.
