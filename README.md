# SuperShot

A personal screenshot tool for macOS, in the spirit of CleanShot X. Native Swift, ScreenCaptureKit and Vision, no dependencies.

## Features

- Capture an area, a window (with shadow) or the full screen. The area overlay freezes the screen; Space switches to window mode.
- OCR: select an area and the text (Polish and English) goes to the clipboard.
- Quick Access card after each capture: copy, save as, drag into any app, pin, annotate, show in Finder.
- Pin a screenshot above all windows.
- Annotate editor: select, move and resize shapes; arrow, line, rectangle, ellipse, pencil, text, counter, highlighter, pixelate or blur, spotlight, crop, and a gradient background with padding. Undo and redo, zoom, drag out.
- Settings modelled on CleanShot X, with an import of your CleanShot X settings.
- Opens at login.

## Shortcuts

| Shortcut | Action |
|---|---|
| ⇧⌘4 | Capture area |
| ⇧⌘W | Capture window |
| ⇧⌘3 | Capture full screen |
| ⇧⌘2 | Capture text (OCR) |

Change them in Settings → Shortcuts. ⇧⌘3 and ⇧⌘4 need the macOS screenshot shortcuts turned off (System Settings → Keyboard → Keyboard Shortcuts → Screenshots).

## Build

Needs Xcode 26 and an Apple Development signing identity. A stable signature keeps the Screen Recording permission across rebuilds.

```sh
make run      # build, sign, install to ~/Applications and start
make icon     # re-render Resources/AppIcon.icns from scripts/make-icon.swift
```

Open an image straight in the editor:

```sh
open ~/Applications/SuperShot.app --args --annotate path/to/image.png
```

## License

MIT © Mariusz Smenżyk · [mtl.dev](https://mtl.dev)
