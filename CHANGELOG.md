# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.3.1] - 2026-12-16

### Fixed
- Quick Access: Save as no longer closes the card. The card keeps the edited image and points at the saved file.

## [0.3.0] - 2026-12-16

### Added
- Capture multiple areas (⇧⌘8): drag each area, click an area to remove it, press Enter. The result is one image with the rest of the screen masked (solid colour or blur), or only the cut-outs stacked. Layout and mask are in Settings → Screenshots, and L switches the layout while selecting.
- Annotate: use your own picture as the background. Add it with the photo button in the Background tool. It stays in the bar as a thumbnail, and a right-click removes it.

### Changed
- Quick Access: the card buttons are dark glass chips with a pool blue rim (Liquid Glass on macOS 26), and the cursor becomes a hand over them.

### Fixed
- Quick Access: dragging a card works on the first try, with no click before it.

## [0.2.0] - 2026-12-15

Most CleanShot X features, except Cloud. Settings import from CleanShot X in one click.

### Added
- Homebrew cask: `brew install --cask msmenzyk/tap/makeshot`. `make release` updates it after each release.
- Quick Access: right-click menu, swipe to hide, Save All and Close All, a trash button, and a message after every action.
- Capture: window shots with or without wallpaper and padding, horizontal scrolling capture, arrow keys in the area overlay, copy only with Ctrl, QR codes in Capture Text, a camera cursor in window mode, ask for a file name.
- Annotate: arrow and line styles, filled shapes, text styles, Black Out, crop ratios, resize, rotate and flip, image layers, editable .makeshot projects.
- Pins: lock mode, opacity by scroll, right-click menu with OCR.
- Recording: video editor with cut and split, mic level and mute warning, camera shapes, crash recovery.
- Capture History window, Open With MakeShot in Finder, printing.
- Settings: every CleanShot X setting except Cloud, new shortcuts, and an import of CleanShot X settings and shortcuts.

### Changed
- Settings use the MTL style: dark background, a sidebar and Oswald headings.
- Window shots have no shadow by default.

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
