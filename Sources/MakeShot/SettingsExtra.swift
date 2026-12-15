import AppKit
import SwiftUI

// Settings sections added for CleanShot X parity (issue 92). Kept apart from SettingsWindow.swift
// so that other branches editing that file do not collide with these views.

private func bind<T>(_ p: Prefs, _ kp: ReferenceWritableKeyPath<Prefs, T>) -> Binding<T> {
    Binding(get: { p[keyPath: kp] }, set: { p[keyPath: kp] = $0 })
}

/// After Capture: one row per action, with a column for screenshots and one for recordings.
struct AfterCaptureMatrix: View {
    @EnvironmentObject var p: Prefs

    private struct Row: Identifiable {
        let id: String
        let title: String
        let shot: ReferenceWritableKeyPath<Prefs, Bool>?
        let video: ReferenceWritableKeyPath<Prefs, Bool>?
    }

    private var rows: [Row] {
        [Row(id: "qa", title: "Show Quick Access", shot: \.afterQuickAccess, video: \.recQuickAccess),
         Row(id: "copy", title: "Copy to clipboard", shot: \.afterCopy, video: \.recCopy),
         Row(id: "save", title: "Save", shot: \.afterSave, video: \.recSave),
         Row(id: "annotate", title: "Open Annotate", shot: \.afterAnnotate, video: nil),
         Row(id: "pin", title: "Pin to the screen", shot: \.afterPin, video: nil),
         Row(id: "editor", title: "Open Video Editor", shot: nil, video: \.recOpenEditor)]
    }

    var body: some View {
        Section {
            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 6) {
                GridRow {
                    Text("")
                    Text("Screenshot").font(.caption).foregroundStyle(.secondary)
                    Text("Recording").font(.caption).foregroundStyle(.secondary)
                }
                ForEach(rows) { row in
                    GridRow {
                        Text(row.title)
                        cell(row.shot)
                        cell(row.video)
                    }
                }
            }
        } header: {
            Text("After capture")
        } footer: {
            Text("With Save off, recordings go to a private folder (or a temporary one) and are not kept in your screenshots folder. The video editor opens the recording in your default video app.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func cell(_ kp: ReferenceWritableKeyPath<Prefs, Bool>?) -> some View {
        if let kp {
            Toggle("", isOn: bind(p, kp)).labelsHidden()
        } else {
            Text("–").foregroundStyle(.tertiary)
        }
    }
}

struct GeneralExtras: View {
    @EnvironmentObject var p: Prefs

    var body: some View {
        Section("Menu bar and sound") {
            Toggle("Show menu bar icon", isOn: bind(p, \.showMenuBarIcon))
            Toggle("Play sounds", isOn: bind(p, \.playSounds))
            Picker("Shutter sound", selection: bind(p, \.shutterSound)) {
                ForEach(ShutterSound.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .disabled(!p.playSounds)
            .onChange(of: p.shutterSound) { _, new in new.soundName.flatMap { NSSound(named: $0) }?.play() }
        }
    }
}

struct QuickAccessExtras: View {
    @EnvironmentObject var p: Prefs

    var body: some View {
        Section {
            Picker("Auto-close after", selection: bind(p, \.qaAutoClose)) {
                Text("Never").tag(0)
                ForEach(CleanShotMap.autoCloseSeconds, id: \.self) { Text(Self.label($0)).tag($0) }
            }
            Picker("Action", selection: bind(p, \.qaAutoCloseAction)) {
                ForEach(AutoCloseAction.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .disabled(p.qaAutoClose == 0)
        } footer: {
            Text("Save and close writes a screenshot to your folder first when it is not saved yet.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    static func label(_ seconds: Int) -> String {
        seconds < 60 ? "\(seconds) seconds" : seconds == 60 ? "1 minute" : "\(seconds / 60) minutes"
    }
}

struct ScreenshotExtras: View {
    @EnvironmentObject var p: Prefs

    var body: some View {
        Section("Format and timer") {
            Picker("Format", selection: bind(p, \.imageFormat)) {
                ForEach(ImageFormat.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Toggle("Convert to sRGB", isOn: bind(p, \.convertToSRGB))
            Picker("Self-timer", selection: bind(p, \.selfTimerSeconds)) {
                ForEach([3, 5, 10], id: \.self) { Text("\($0) seconds").tag($0) }
            }
        }
    }
}

struct RecordingExtras: View {
    @EnvironmentObject var p: Prefs

    var body: some View {
        Section {
            Toggle("Show controls while recording", isOn: bind(p, \.recShowControls))
            Toggle("Remember last selection", isOn: bind(p, \.recRememberSelection))
        } header: {
            Text("Recording controls")
        } footer: {
            Text("Without controls, stop with the shortcut or the red button in the menu bar. With a remembered selection, hold ⌥ to pick a new area.")
                .font(.caption).foregroundStyle(.secondary)
        }
        if p.recordHighlightClicks {
            Section("Click highlight") {
                Picker("Colour", selection: bind(p, \.clickColor)) {
                    ForEach(["yellow", "red", "blue", "green"], id: \.self) { Text($0.capitalized).tag($0) }
                }
                Picker("Size", selection: bind(p, \.clickSize)) {
                    ForEach(["small", "medium", "large"], id: \.self) { Text($0.capitalized).tag($0) }
                }
            }
        }
        if p.recordShowKeystrokes {
            Section("Keystrokes") {
                Picker("Position", selection: bind(p, \.keysPosition)) {
                    Text("Bottom").tag("bottom")
                    Text("Top").tag("top")
                }
                Picker("Size", selection: bind(p, \.keysScale)) {
                    Text("Small").tag(0.8)
                    Text("Normal").tag(1.0)
                    Text("Large").tag(1.5)
                }
            }
        }
        Section {
            Picker("GIF frame rate", selection: gif(\.fps)) {
                ForEach([10, 15, 20, 25, 30], id: \.self) { Text("\($0) fps").tag($0) }
            }
            Picker("GIF resolution", selection: gif(\.maxWidth)) {
                Text("480 px wide").tag(480)
                Text("800 px wide").tag(800)
                Text("1200 px wide").tag(1200)
                Text("Original size").tag(0)
            }
            Toggle("Optimize GIFs", isOn: gif(\.optimize))
            VStack(alignment: .leading) {
                Text("GIF quality")
                Slider(value: gif(\.quality), in: 0.1...1)
            }
        } header: {
            Text("GIF")
        } footer: {
            Text("Optimize merges frames that did not change. Lower quality makes the frames smaller, so the file shrinks.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func gif<T>(_ kp: WritableKeyPath<GifSettings, T>) -> Binding<T> {
        Binding(get: { p.gifSettings[keyPath: kp] }, set: { var g = p.gifSettings; g[keyPath: kp] = $0; p.gifSettings = g })
    }
}

struct AnnotateTab: View {
    @EnvironmentObject var p: Prefs

    var body: some View {
        Form {
            Toggle("Smooth drawing", isOn: bind(p, \.annotateSmooth))
            Toggle("Draw shadow on objects", isOn: bind(p, \.annotateShadow))
            Toggle("Remember if the background tool was open", isOn: bind(p, \.annotateRememberBackground))
            Toggle("Show Dock icon", isOn: bind(p, \.showDockIcon))
        }
        .formStyle(.grouped)
    }
}

struct AdvancedTab: View {
    @EnvironmentObject var p: Prefs
    @State private var languages: [String] = []
    @State private var note = ""

    var body: some View {
        Form {
            Section("Clipboard and history") {
                Picker("Copy to clipboard", selection: bind(p, \.copyMode)) {
                    ForEach(CopyMode.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Picker("Keep history", selection: bind(p, \.keepHistoryDays)) {
                    Text("1 day").tag(1)
                    Text("1 week").tag(7)
                    Text("1 month").tag(30)
                    Text("1 year").tag(365)
                    Text("Forever").tag(0)
                }
            }
            Section("Text recognition (OCR)") {
                Picker("Language", selection: bind(p, \.ocrLanguage)) {
                    Text("Automatic").tag("auto")
                    ForEach(pickable, id: \.self) { Text(Locale.current.localizedString(forIdentifier: $0) ?? $0).tag($0) }
                }
                Toggle("Keep line breaks", isOn: bind(p, \.ocrKeepLineBreaks))
                Toggle("Detect and repair links", isOn: bind(p, \.ocrDetectLinks))
            }
            Section("All-In-One") {
                Toggle("Remember last selection", isOn: bind(p, \.allInOneRemember))
                Text("The last mode is outlined, and Return picks it.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Pinned screenshots") {
                Toggle("Rounded corners", isOn: bind(p, \.pinRounded))
                Toggle("Shadow", isOn: bind(p, \.pinShadow))
                Toggle("Border", isOn: bind(p, \.pinBorder))
            }
            Section("Automation") {
                Toggle("Allow makeshot:// URL scheme API", isOn: Binding(get: { p.urlSchemeAllowed }, set: {
                    p.urlSchemeAllowed = $0
                    p.urlSchemeDecided = true
                }))
                HStack {
                    Button("Reset All Warning Dialogs") {
                        p.resetWarningDialogs()
                        note = "Done. MakeShot will ask again."
                    }
                    if !note.isEmpty { Text(note).font(.caption).foregroundStyle(.secondary) }
                }
            }
        }
        .formStyle(.grouped)
        .task { languages = OCR.supportedLanguages }
    }

    /// Supported languages, plus the saved one so the picker never shows an empty choice.
    private var pickable: [String] {
        var list = languages
        if p.ocrLanguage != "auto", !list.contains(p.ocrLanguage) { list.append(p.ocrLanguage) }
        return list
    }
}

struct AboutTab: View {
    @EnvironmentObject var p: Prefs
    @State private var status = ""
    @State private var busy = false

    var body: some View {
        Form {
            Section {
                LabeledContent("Version", value: About.version)
                HStack {
                    Button(busy ? "Checking…" : "Check for Updates") { Task { await check() } }.disabled(busy)
                    if !status.isEmpty { Text(status).font(.caption).foregroundStyle(.secondary) }
                }
                Toggle("Automatically check for updates", isOn: bind(p, \.autoUpdateCheck))
            } footer: {
                Text("MakeShot asks GitHub for the latest release once a day and tells you when there is a newer one. It never installs anything by itself.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Button("About MakeShot") { About.show() }
            }
        }
        .formStyle(.grouped)
    }

    private func check() async {
        busy = true
        defer { busy = false }
        let result = await AppExtras.checkNow()
        switch result {
        case .upToDate: status = "You have the latest version."
        case let .failed(why): status = "Could not check: \(why)"
        case .newer: status = ""; AppExtras.show(result)
        }
    }
}
