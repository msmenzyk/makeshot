# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added
- Homebrew cask: `brew install --cask msmenzyk/tap/makeshot`. `make release` updates it after each release.

## [0.1.2] - 2026-12-14

### Added
- Releases ship a notarized MakeShot.dmg with an Applications shortcut, so the app installs by drag and drop.

## [0.1.1] - 2026-12-13

### Fixed
- Pressing ⌘Z after closing the editor no longer crashes the app.

### Changed
- Copy is now the second button on the capture card.

### Added
- `--settings <tab>` launch argument opens Settings on a given tab.

## [0.1.0] - 2026-12-13

### Added
- `make release`: universal build, Developer ID signing, notarization and a GitHub Release with MakeShot.zip.

### Changed
- Without Screen Recording permission, MakeShot now offers to open the right System Settings pane instead of only showing a message.
- Renamed the app from SuperShot to MakeShot: new bundle ID, `makeshot://` links and MCP server name. Existing settings, history and saved tokens carry over on first launch.

### Added
- Send to Slack from the card, the editor and the menu: workspace, searchable channels and people, recent channels first, optional message. Several workspaces, tokens in the Keychain.
- Share button (macOS share menu) on cards and in the editor.
- Screen recording to MP4 (⇧⌘5): pick an area or a window, red frame around it, stop button with a timer in the menu bar, GIF export from the card. Settings for cursor, Retina resolution and frame rate.
- Capture an area, a window or the full screen with ⇧⌘ shortcuts, and OCR to the clipboard.
- Quick Access cards after each capture: copy, save, drag, pin, annotate.
- Annotate editor with selectable shapes, crop, pixelate and blur, spotlight and a gradient background.
- Capture of open menus, including the SuperShot menu.
- Settings modelled on CleanShot X, with an import of CleanShot X settings.
- About window in the mtl.dev style, support links and GitHub Sponsors.
- Tests for the editor, the export and the selection mask.
