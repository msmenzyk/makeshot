# MakeShot

A free, open source screenshot tool for macOS: capture, annotate, pin and OCR. Native Swift, ScreenCaptureKit and Vision, no dependencies.

[![CI](https://github.com/msmenzyk/makeshot/actions/workflows/ci.yml/badge.svg)](https://github.com/msmenzyk/makeshot/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)
[![Sponsor](https://img.shields.io/badge/Sponsor-%E2%9D%A4-5BB7E2)](https://github.com/sponsors/msmenzyk)

## Features

- Capture an area, a window (with shadow) or the full screen. The area overlay freezes the screen; Space switches to window mode. Open menus can be captured too.
- Wallpaper (desktop, colour, gradient or image) behind window screenshots, with padding, a shadow toggle and Shift for a transparent background. The same wallpaper covers the desktop when icons are hidden. Crosshair mode and a magnifier help to pick pixels.
- Screen recording of an area or a window to MP4, with a red frame around it and a stop button with a timer in the menu bar. One click turns it into a GIF.
- Recording extras: a warning when the microphone is muted or silent, a level meter and a draggable control bar (position remembered), Shift for a 1:1 area and R to cycle 16:9, 4:3 and 9:16 while selecting, arrow keys to move the area (Shift resizes, Option steps by 10) before you press Record, camera bubble shapes (circle, square, rectangle) and Flip Camera from its right-click menu, click the bubble for a full area camera, the display stays awake while recording. Recordings are written to a recovery folder first; after a crash MakeShot offers to recover the unfinished file at the next launch. Do Not Disturb is not included: macOS has no public API to turn on a Focus.
- OCR: select an area and the text (Polish and English) goes to the clipboard.
- Quick Access card after each capture: copy, save as, drag into any app, pin, annotate, show in Finder. Settings: corner, active screen, size, close after Slack send; shortcuts to save all, close all and hide overlays.
- Quick Access card after each capture: copy, save as, drag into any app, pin, annotate, show in Finder.
- Quick Access card extras: right-click for Rotate, Flip Horizontally, Scale Retina to 1x, Open in Mail, Print, Move to Trash and Close All. Swipe down with two fingers to hide the cards. While the mouse is over a card: ⌘C copy (⌥⌘C keeps the card open), ⌘S save, ⌘W close, ⌘E annotate. A small dot marks the newest card.
- Video editor for recordings (scissors button on the card, or `makeshot://edit-video?path=/absolute/file.mp4`): preview, timeline with thumbnails, split (⌘B), delete a segment, zoom (⌘= ⌘- ⇧Z), frame stepping with the arrow keys, export the video (⌘E) or the current frame (⇧⌘E). Tools: V select, B cut. Turn on "Open video editor after recording" in Settings → General to open it after every recording.
- Send a screenshot or recording to a Slack channel or person: pick the workspace, the channel and send. Works with several workspaces (Settings → Slack; tokens stay in your Keychain).
- Share menu (AirDrop, Mail, Messages, Notes).
- Pin a screenshot above all windows. Two finger scroll on a trackpad (or ⌥ scroll) changes opacity, the mouse wheel zooms, middle click closes. The right-click menu has Copy, Save, Save as, Copy Text (OCR), Annotate and Close. Lock makes a pin click-through (undo it with Unlock Pins in the menu bar). A Drag Me handle drags the image into other apps.
- Screenshot output options: scale Retina shots to 1x, add a 1 px border, add a gradient background to every capture (hold Shift to skip it), and show x, y coordinates while selecting.
- Annotate editor: select, move and resize shapes; arrow, line, rectangle (and a filled one on F), ellipse, pencil, text, counter, highlighter, pixelate or blur, spotlight, crop, and a gradient background with padding. Undo and redo, zoom, drag out, copy and paste shapes (⌘C, ⌘V, ⌘D), = and - for size, print with ⌘P. Add a second screenshot or an image file as a movable layer (⇧⌘I, ⌘I). Five arrow styles and solid, dashed or dotted lines. A bottom bar with zoom, Drag Me, Share, Pin and Copy. Settings: expand the canvas for shapes outside the image, keep the window on top, inverse arrow direction (⌥ flips it), colour names. Opens any image file too.
- Capture History window (Open Capture History, or Capture History… in the menu): a grid of recent screenshots and recordings with a type filter and a file name search. Select one or more to restore them to Quick Access, annotate, pin, show in Finder or move to the Trash. Double-click opens the editor.
- Open With MakeShot in Finder: images open in Annotate and videos in the video editor.
- Printing a tall image (⌘P in Annotate, Print… in a Quick Access card menu) splits it over several pages, scaled to the page width.
- Annotate, round 2: editable projects (⌘S saves a `.makeshot` package; Done also keeps one for the file, so Quick Access and history reopen it with every shape editable), rotate and flip (⌘[ and ⌘]), a Resize tool (Z) for the output pixel size, a smart highlighter that snaps to text lines, five text styles, Black Out next to pixelate and blur, crop ratios (free, 1:1, 4:3, 16:9, 9:16, 5:4), saved colours and background presets (right-click removes one), a canvas lock, Space and drag to pan, Shift to lock the move axis and Option and drag to duplicate. Window screenshots keep the raw window, so the wallpaper can be changed or removed later in the Background tool. Not done: opening `.makeshot` by double click in Finder.
- Settings for the folder, file name, after-capture actions and shortcuts, with an import of your CleanShot X settings.
- Optional "Ask for name after every capture" (Settings → General): a small panel asks for the file name. Enter saves it, Esc keeps the default. There is also an option to add @2x to Retina file names.
- Settings with the same sections as CleanShot X: an After Capture table for screenshots and recordings, PNG, JPEG or HEIC, sRGB conversion, self-timer, GIF options, Annotate and Advanced tabs (clipboard mode, history length, OCR language, pinned shots) and a check for updates. The import reads the matching CleanShot X values. Not included: freeze screen off, update wallpaper when switching Spaces and WebP output (macOS cannot write WebP).
- Capture extras (Settings → Screenshots): scrolling capture works sideways too (direction is detected, or pick one) and can scroll for you (needs Accessibility, falls back to manual). Arrow keys move the cursor in the area overlay (1 point, Shift 10). Hold Ctrl when you finish a selection to copy only. Full screen shots of fullscreen apps lose the notch strip. JPEG quality slider. File name tokens %a (app), %t (window title) and %n (counter, %n3 pads to 001, with a start number). Capture text also reads QR codes: the payload is copied and a link opens from the toast.
- Opens at login.

## Shortcuts

| Shortcut | Action |
|---|---|
| ⇧⌘1 | All-In-One: a bar with every capture type (keys 1 to 7) |
| ⇧⌘4 | Capture area |
| ⇧⌘W | Capture window |
| ⇧⌘3 | Capture full screen |
| ⇧⌘2 | Capture text (OCR) |
| ⇧⌘5 | Start or stop a screen recording |
| ⇧⌘6 | Capture the previous area again |
| ⇧⌘7 | Scrolling capture: select an area, scroll, press Done for one tall image |
| ⇧⌘8 | Capture multiple areas: drag each area, press Enter for one image with the rest masked (or the cut-outs stacked, key L) |
| ⇧⌘A | Capture for an agent: select an area, the file path is copied for Claude Code or Codex |
| (set in Settings) | Self-timer: select an area, 5 s countdown, capture |

Change them in Settings → Shortcuts. ⇧⌘3 and ⇧⌘4 need the macOS screenshot shortcuts turned off (System Settings → Keyboard → Keyboard Shortcuts → Screenshots).

## Links for scripts and agents

`makeshot://capture-area`, `capture-window`, `capture-fullscreen`, `capture-text`, `capture-previous`, `capture-multi-area`, `timer`, `record`, `all-in-one`, `settings`, `annotate?path=/absolute/file.png` and `edit-video?path=/absolute/file.mp4`. Try `open makeshot://capture-area` in Terminal. MakeShot asks once before it accepts links (Settings → General).

## AI agents (MCP)

MakeShot is also an MCP server, so Claude Code, Codex and other agents can take screenshots themselves: `capture_screen`, `capture_window` (by app name), `select_area` (you pick, the agent waits), `latest_capture` and `list_windows`. The running app does the capture, so the agent needs no Screen Recording permission.

1. Turn on Settings → General → **Allow AI agents to take screenshots**. Each agent capture shows a message.
2. Add it to Claude Code:

```sh
claude mcp add makeshot -- ~/Applications/MakeShot.app/Contents/MacOS/MakeShot --mcp
```

## Quick Start

Download the signed and notarized app: [MakeShot.dmg](https://github.com/msmenzyk/makeshot/releases/latest/download/MakeShot.dmg). Open it, drag MakeShot onto the Applications folder and start it from there. A [zip](https://github.com/msmenzyk/makeshot/releases/latest/download/MakeShot.zip) is there too.

With Homebrew:

```sh
brew install --cask msmenzyk/tap/makeshot
``` You can also build it from source.

### Prerequisites

- macOS 15 or later
- Xcode 16 or later (Swift 6 toolchain)

### Build and run

```sh
git clone https://github.com/msmenzyk/makeshot.git
cd makeshot
make run
```

`make run` builds the app, signs it, installs it to `~/Applications` and starts it. On the first capture macOS asks for Screen Recording permission: allow **MakeShot** in System Settings → Privacy & Security → Screen & System Audio Recording, then open MakeShot again.

The Makefile signs with your "Apple Development" identity, so the permission survives rebuilds. Without one, sign ad hoc: `make run IDENTITY=-` (macOS will then ask for the permission again after each build).

## Development

```sh
swift test    # editor, export and selection tests, no screen permission needed
make icon     # re-render Resources/AppIcon.icns from scripts/make-icon.swift
open ~/Applications/MakeShot.app --args --annotate path/to/image.png   # open an image in the editor
```

[CLAUDE.md](CLAUDE.md) describes the code layout and conventions.

## Contributing

Contributions are welcome. Please read [CONTRIBUTING.md](CONTRIBUTING.md) before you open a pull request.

## Security

To report a vulnerability, see [SECURITY.md](SECURITY.md).

## Support the project

If MakeShot saves you time, you can [sponsor it on GitHub](https://github.com/sponsors/msmenzyk).

## License

MIT, see [LICENSE](LICENSE). MakeShot is not affiliated with CleanShot X or its makers.

---

<div align="center">
  Made by <a href="https://mtl.dev">Mariusz Smenżyk · mtl.dev</a> (MTL = Make Test Launch)<br>
  <a href="https://mtl.dev">Website</a>
  <span> | </span>
  <a href="https://github.com/msmenzyk">GitHub</a>
  <span> | </span>
  <a href="mailto:mariusz@mtl.dev">Let's talk</a>
</div>

The Oswald font in `Resources/Fonts` is by The Oswald Project Authors, under the SIL Open Font License 1.1 (`Resources/Fonts/OFL.txt`).
