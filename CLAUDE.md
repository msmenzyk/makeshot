# CLAUDE.md

SuperShot: an open source macOS screenshot tool (capture, annotate, pin, OCR). Swift 6 toolchain (language mode 5), AppKit plus SwiftUI for Settings, ScreenCaptureKit, Vision. No third-party dependencies.

## Build, run, test

- `make run`: build in release, assemble `build/SuperShot.app`, sign with the "Apple Development" identity, install to `~/Applications` and start it.
- `swift test`: unit tests and mouse-driven editor tests (Swift Testing, off-screen windows, no screen permission needed).
- `make icon`: re-render `Resources/AppIcon.icns` from `scripts/make-icon.swift`.
- `open ~/Applications/SuperShot.app --args --annotate <file>`: open an image straight in the editor, useful to check UI changes.

Always sign with the same identity. Screen Recording permission is tied to the signature and the bundle ID `dev.mtl.supershot`; an ad-hoc signature makes macOS ask again after every build.

## Layout

- `AppDelegate.swift`: menu bar item, global hotkeys, capture actions, what happens after a capture.
- `Capture.swift`: ScreenCaptureKit stills (screen, single window) and the on-screen window list.
- `Selection.swift`: frozen full-screen overlay for area and window selection.
- `QuickAccess.swift`: cards after a capture. `Pin.swift`: floating pinned shots. `Toast.swift`: HUD messages.
- `Annotate*.swift`, `Annotator.swift`: the editor. Model and renderer (`AnnotateModel`), canvas interaction (`AnnotateCanvas`), window, toolbar and style bar (`Annotator`).
- `Prefs.swift`, `SettingsWindow.swift`: settings in `UserDefaults` (domain `dev.mtl.supershot`), CleanShot X import, shortcut recorder.
- `Output.swift`: file names, saving, clipboard.

## Conventions

- Annotation geometry is stored in image pixels with a top-left origin. `DocLayout` maps image pixels to document pixels (crop and background padding); the canvas works in points (pixels / scale) inside a magnifying `NSScrollView`.
- `Renderer` draws for both the editor and the export, so what you see is what you get. Add new shapes there, plus hit testing, handles, move and resize in `Mark`.
- Global hotkeys use Carbon `RegisterEventHotKey` (no Accessibility permission).
- No broad `catch`. Catch specific errors, or use APIs that report failure as a value.
- Branch per feature (`feature/`, `fix/`, `docs/`), Conventional Commits, PR into `main`.
