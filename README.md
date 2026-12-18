<p align="center">
  <img src="assets/app-icon.png" width="112" alt="PaneFinder Icon" />
</p>

<h1 align="center">PaneFinder</h1>

<p align="center">
  A lightweight, native, zero-dependency multi-pane file manager for macOS built with Swift, SwiftUI, and AppKit.
</p>

<p align="center">
  <a href="README.md">English</a> · <a href="README.zh-CN.md">简体中文</a>
</p>

<p align="center">
  Combines native macOS aesthetics with Windows Explorer productivity: 1/2/4-pane layouts, per-pane tabs, named workspaces, native Finder colored tags, pinned &amp; annotated core config files, live right-side preview, and a <code>⌘K</code> quick-jump command palette.
</p>

---

## Screenshots

### Light Mode
![PaneFinder Light Mode](assets/preview-light.png)

### Dark Mode
![PaneFinder Dark Mode](assets/preview-dark.png)

---

## Features

- **Multi-Pane & Per-Pane Tabs**: Switch instantly between Single, Dual Horizontal, Dual Vertical, and Quad layouts (`⌘1`–`⌘4`), with independent tabs per pane (`⌘T` / `⌘W`).
- **Named Workspaces**: Save and restore complete layout presets—pane arrangement, open directories, and preview panel state—in one click.
- **Native High-FPS AppKit File List**: Powered by `NSTableView` cell reuse with hover row highlights, responsive columns, column sorting, drag-and-drop move/copy (hold `Option` to copy), and thumbnail grid view.
- **Windows-Style Keyboard Ergonomics**: Real Cut/Copy/Paste (`⌘X` / `⌘C` / `⌘V` with conflict resolution dialog), `Enter` to open, `Backspace` to go up, `F2` inline rename, `⌘⇧R` batch rename (replace, regex, affix, auto-numbering), and `⌘Z` undo stack.
- **Pinned & Annotated Core Config Files**: Pin key files or folders to the top of any directory with custom annotation badges (e.g., `Core Config`, `Env`, `Prod`). Pinned dotfiles (`.env`, `.aws`, `.kube`) stay visible even when hidden files are toggled off, and are searchable via `⌘K`.
- **Collapsible Live Preview Panel (`⌘I`)**: Built-in preview for PDFs, images, code/text (with word-wrap toggle and one-click copy), `.zip` / `.tar.gz` archive contents, and macOS QuickLook for Office/media files; drag the divider to resize or collapse.
- **`⌘K` Quick Jump & Address Bar `Tab` Completion**: Fuzzy-search workspaces, pinned/annotated files, favorites, recent folders, and commands via `⌘K` / `⌘⇧P`; press `⌘L` + `Tab` to autocomplete directory paths.
- **Native macOS Finder Colored Tags**: Reads and writes `URLResourceKey.tagNamesKey` directly (100% compatible with macOS Finder), with row tag dots, context menu toggles, preview panel dots, and instant system-wide filtering via `mdfind`.
- **Automatic `.app` Bundle & Folder Sizes**: Reads `.app` package sizes instantaneously via Spotlight metadata (`kMDItemFSSize`) and calculates folder sizes concurrently in the background with caching.
- **Bilingual UI (English & 简体中文)**: Automatically follows your macOS language with instant live switching from the toolbar menu (`...` → Language) or the `⌘K` Command Palette—no restart required.
- **Built-In Power Tools**: Recursive filename (`fd`) and file-content (`rg`) search, `.zip` & `.tar.gz` compress/extract, File Stash Shelf (`⌘B`), and native macOS administrator-authorized Trash fallback for root-owned `.app` bundles.

---

## Requirements

- macOS 14.0+ (Apple Silicon or Intel)
- Xcode Command Line Tools (Swift 5.9+) — full Xcode is not required
- Optional: `fd` and `ripgrep` (`rg`) for faster recursive filename and content search (falls back to built-in traversal automatically if not installed)

---

## Install

### Download Prebuilt Release (Apple Silicon)

Download `PaneFinder-v0.5.0-macOS-arm64.zip` from [Releases](https://github.com/mengxiangzhita/panefinder/releases), unzip it, and drag `PaneFinder.app` into `/Applications`.

> Note: Prebuilt releases are locally ad-hoc signed. If macOS Gatekeeper warns on first launch, right-click `PaneFinder.app` → **Open**, or run:
> ```bash
> xattr -cr /Applications/PaneFinder.app
> ```

### Build from Source

```bash
git clone https://github.com/mengxiangzhita/panefinder.git
cd panefinder

# Build release binary and package build/PaneFinder.app (with AppIcon & ad-hoc signature)
./build_app.sh

# Run the built-in 10-case end-to-end self-test suite
./build/PaneFinder.app/Contents/MacOS/PaneFinder --self-test

# Install to /Applications and launch
cp -R build/PaneFinder.app /Applications/PaneFinder.app
open /Applications/PaneFinder.app
```

---

## Keyboard Shortcuts

| Shortcut | Action |
| --- | --- |
| `⌘1` / `⌘2` / `⌘3` / `⌘4` | Single / Dual Horizontal / Dual Vertical / Quad layout |
| `⌘K` / `⌘⇧P` | Quick Jump & Command Palette |
| `⌘L` + `Tab` | Edit path bar with directory `Tab` auto-completion |
| `Tab` | Cycle active pane |
| `⌘T` / `⌘W` | New / Close tab in active pane |
| `Enter` / `Backspace` | Open item / Go to parent directory |
| `⌘X` / `⌘C` / `⌘V` | Cut / Copy / Paste (with conflict resolution) |
| `F2` / `⌘⇧R` | Inline rename / Batch rename |
| `⌘Z` | Undo last rename, move, or copy |
| `Delete` / `⌘⌫` | Move to Trash (auto-prompts admin auth when required) |
| `Space` / `⌘I` | QuickLook modal preview / Toggle right preview panel |
| `⌘F` / `⌘⇧F` | Filter current folder / Recursive subfolder search |
| `⌘B` | Toggle File Stash Shelf |
| `⌘⇧S` | Calculate all folder sizes & sort descending |
| `⌘⇧.` | Toggle hidden files |
| `F5` / `⌘R` | Refresh current directory |

---

## Project Structure

```text
Sources/PaneFinder/
├── PaneFinderApp.swift               # App entry, layout, unified toolbar, status bar, snapshot runner
├── Models.swift                      # Data models, Finder tags, pinned file annotation store
├── PaneState.swift                   # Pane/tab state, sorting, undo stack, file action orchestration
├── FileOperations.swift              # File I/O, conflict detection, Spotlight package sizes, authorized Trash
├── ArchiveAndSearchService.swift     # ZIP/tar.gz archive ops, fd/rg search, async directory sizing
├── NativeFileTableView.swift         # AppKit NSTableView cell reuse, hover rows, context menus
├── FilePaneView.swift                # Pane chrome, tab bar, thumbnail grid view
├── AddressBarView.swift              # Breadcrumb bar & editable path input with Tab completion
├── FilePreviewPanel.swift            # Right-side multi-format live preview inspector
├── SidebarAndModals.swift            # Full-height sidebar, file info, pin/annotation modal, help popover
├── QuickJumpAndWorkspaceViews.swift  # ⌘K fuzzy palette & named workspace modal
├── PowerToolsViews.swift             # Conflict resolution, batch rename, stash shelf views
├── KeyboardMonitor.swift             # Global Windows-style keyboard shortcut monitor
└── SelfTestRunner.swift              # Built-in 10-test end-to-end verification suite
```

---

## License

[MIT](LICENSE)
