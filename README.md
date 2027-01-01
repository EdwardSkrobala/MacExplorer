<p align="center"><img src="docs/images/icon.png" width="128" alt="MacExplorer icon"></p>

<h1 align="center">MacExplorer</h1>

<p align="center"><b>The Windows Explorer way of working, made native for macOS.</b><br>
A fast, lightweight file manager with Explorer's layout and keyboard habits and Finder's look.</p>

![MacExplorer in light mode: two tabs, a sidebar, and a details table with colour tags and project badges](docs/images/main-light.png)

## Why

I've used a MacBook for three years and still miss File Explorer every day: the Up button, the clickable path bar, a plain details table, Delete that actually deletes, F2 to rename, a status bar that tells you what's selected. MacExplorer brings the best of how Explorer *behaves* to the Mac, and keeps everything that makes the Mac look and feel native. It's for anyone who came from Windows and finds Finder a little foreign.

It's free and open source (MIT). It's meant to grow: features get added on demand, and the roadmap includes user-defined toolbar commands so you can plug your own scripts and tools in.

The whole project is built with [Claude Code](https://claude.com/claude-code): design, plans, code, tests and reviews. The design documents in [`docs/`](docs/) show how it was specified and decided, step by step.

## Features (v0.7)

Light and dark follow your Mac:

| Light | Dark |
|---|---|
| ![The demo folder in light mode](docs/images/main-light.png) | ![The demo folder in dark mode](docs/images/main-dark.png) |

### Layout and navigation

- **Explorer layout:** Back, Forward, **Up** and Recent locations.
- **Address bar** with clickable path segments (each with a subfolder menu) that turns into an editable path with ⌘L / Alt+D.
- **Sidebar you can hide** (⌃⌘S): Favorites, iCloud Drive, drives with eject. Pin your own folders by dragging, reorder or remove them.
- **Status bar:** item count, selection count and size (folders are sized in the background), free space on the drive.

### Table and views

- **Details table only:** Name, Date Modified, Kind, Size, plus optional Date Created, Date Added and Extension. Rows match Finder's spacing and use real file icons.
- **Sorting and columns:** sort by any column, keep folders on top, reorder and resize columns.
- **Views that remember:** each folder keeps its own sort and columns (View ▸ Apply This View to All Folders / Reset); Back and Forward return to the exact scroll position and selection.
- **Hidden files** toggle (⌘⇧.), shown dimmed like Finder.
- **Live updates:** the table refreshes as files change, keeping your selection and scroll position.

### Tabs, windows and dual pane

![Dual pane: the demo folder on the left, its Photos folder on the right](docs/images/dual-pane.png)

- **Explorer-style tabs:** ⌘T, ⌘W, ⌃Tab, ⌘1–9; middle-click or ⌘-click a folder to open it in a new tab.
- **Arrange them:** drag to reorder or out into a new window; Duplicate, Pin and Colour from the tab menu, with automatic colours by project or top-level folder.
- **Windows:** ⌘N new window, ⌥Enter opens a folder in a new window; ⌘⇧T reopens closed tabs and windows.
- **Dual pane** (Total Commander style): View ▸ Split Vertically / Horizontally gives the tab two independent browsers; F6 switches panes; Copy / Move to Other Pane; drag between panes; the split is remembered per tab.
- **Picks up where you left off:** every window and tab, with its folder, Back/Forward history, selection and scroll, is restored after relaunch.

### File operations and undo

![The Rename 4 items sheet with a live preview of the new names](docs/images/batch-rename.png)

- **Everyday operations:** move to Trash with ⌫, Delete Permanently (with confirmation), rename inline (F2), New folder, Duplicate, File ▸ New from templates (Text Document, Markdown, RTF, your own).
- **Batch rename:** prefix + number or date, replace text, add text, with a live preview.
- **Archives and merging:** Compress and Extract (zip and 7z), Merge Into. Copying or moving a folder onto a same-named one merges them, Explorer style.
- **Undo everything:** ⌘Z / ⇧⌘Z for every operation; undo never deletes, it uses the Trash.
- **Safe by design:** Replace sends the old item to the Trash; ⌫ only acts on a selection you made; system folders, your home folder and its standard folders are refused; archives can't write outside their folder.
- **Progress and conflicts:** a progress window with Cancel for long operations, Replace / Skip / Keep Both with "do this for all", Skip / Retry / Cancel on errors.

### Works with Finder

![The right-click menu on a file](docs/images/context-menu.png)

- **Clipboard both ways:** copy in Finder and paste here (and back), ⌘X / ⌘V to move, ⌥⌘V to paste-move.
- **Drag and drop:** between MacExplorer and Finder, the Desktop or the Dock (same drive moves, another drive copies; ⌥ copies, ⌘ moves); drop onto folder rows, sidebar folders or address-bar segments; spring-loaded folders.
- **Right-click menus:** Open, Open With, Open Terminal Here, Cut/Copy/Paste, Rename, Duplicate, Compress/Extract, Merge Into, Add to Favorites, Copy Path, Share, Services, New, Sort By. Invert Selection with ⌃⌘I.
- **Finder colour tags:** coloured dots after names, an optional Tags column, and Tags in the right-click menu. They are the same tags as Finder's, and changes are undoable.

### Extras

![Quick Look previewing an image](docs/images/quick-look.png)

- **Quick Look:** Space previews the selected file; ↑/↓ move through items while it's open; Space or Esc closes it.
- **Folder sizes:** View ▸ Calculate All Sizes fills in folder sizes in the background, so folders sort by size too.
- **Project badges:** folders holding a Git, Docker, Terraform, Node, Swift, Rust, Go, Python, Java or Ruby project get a small badge and say so in the Kind column.
- **Item check boxes** (View menu).
- **Keep-awake button** (cup icon: indefinitely, 15 min … 4 h, or until file operations finish; optional "Keep display on").
- **Fast and small:** launches in about 0.2 s, draws a 10,000-item folder in about 0.1 s, 4 MB app. Pure AppKit, no dependencies.

### Keyboard (Windows-style defaults)

| Action | Key |
|---|---|
| Open | Enter |
| Up one folder | ⌘↑ / Alt+↑ |
| Back / Forward | Alt+← / Alt+→ or ⌘[ / ⌘] |
| Edit the path | ⌘L / Alt+D |
| Refresh | F5 / ⌘R |
| Toggle sidebar | ⌃⌘S |
| Show hidden files | ⌘⇧. |
| Move to Trash | ⌫ / ⌘⌫ |
| Delete permanently | ⇧⌫ / ⌥⌘⌫ |
| Rename | F2 |
| New folder | ⇧⌘N |
| Duplicate | ⌘D |
| Undo / Redo | ⌘Z / ⇧⌘Z |
| Copy / Cut / Paste | ⌘C / ⌘X / ⌘V |
| Paste and move | ⌥⌘V |
| Invert selection | ⌃⌘I |
| New tab / Close tab | ⌘T / ⌘W |
| Next / previous tab | ⌃Tab / ⌃⇧Tab |
| Reopen closed tab | ⌘⇧T |
| New window | ⌘N |
| Switch pane | F6 |
| Quick Look | Space |

## Install

**Homebrew**

```
brew install --cask edwardskrobala/tap/macexplorer
```

If Homebrew says the tap is untrusted, run `brew trust edwardskrobala/tap` first.

**Manual:** download `MacExplorer-<version>-arm64.zip` from [Releases](https://github.com/EdwardSkrobala/MacExplorer/releases), unzip it and move `MacExplorer.app` to Applications.

**First launch:** the app is not notarized by Apple, so macOS blocks it the first time. Either run once:

```
xattr -dr com.apple.quarantine /Applications/MacExplorer.app
```

or open it, then go to System Settings → Privacy & Security and click **Open Anyway**.

Requires macOS 26 or later on Apple Silicon.

## Build from source

Only Apple's Command Line Tools are needed (Swift 6.3); Xcode is optional.

```
git clone https://github.com/EdwardSkrobala/MacExplorer.git
cd MacExplorer
make app      # builds build/MacExplorer.app (ad-hoc signed)
make run      # builds and launches
make install  # copies it to ~/Applications
make test     # unit tests (use this rather than plain `swift test`)
```

`make ui-check` drives the running app through accessibility scenarios and `make bench` checks the speed and memory budgets. Both need Accessibility (and for screenshots, Screen Recording) permission for your terminal.

## Roadmap

- **Next:** Get Info (⌘I) with permissions, extended attributes and file hashes (SHA-256, MD5, SHA-1, SHA-512); then permission editing with an autofix for permission errors, wildcard search, saved sessions, frequent folders, "which process is using this file", and a Tags editor.
- **Later:** Settings for every key binding, a customizable toolbar with your own commands and scripts, split/join large files.

The full specification is in [`docs/superpowers/specs/2026-12-30-explorer-design.md`](docs/superpowers/specs/2026-12-30-explorer-design.md).

## Contributing

Issues and pull requests are welcome. Please run `make test` (and `make ui-check` for UI changes) before sending a PR.

## Contributors

- **[EdwardSkrobala](https://github.com/EdwardSkrobala)**: idea, product decisions, review.
- **Claude Code** (Anthropic): design, planning and most of the implementation.
- **Qwen4 35B** (local model via Cline in VS Code): implementation since milestone 5b.

## License

[MIT](LICENSE). Use it, change it, share it.

---

MacExplorer is an independent project. It is not affiliated with, endorsed by or sponsored by Microsoft or Apple. Windows and File Explorer are trademarks of Microsoft Corporation; macOS and Finder are trademarks of Apple Inc.
