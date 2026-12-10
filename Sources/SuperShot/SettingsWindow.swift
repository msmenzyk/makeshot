import AppKit
import Carbon.HIToolbox
import ServiceManagement
import SwiftUI

/// Settings window with the same sections as CleanShot X: General, Shortcuts, Quick Access, Screenshots.
@MainActor
final class SettingsWindow {
    private static var window: NSWindow?

    static func show() {
        NSApp.activate(ignoringOtherApps: true)
        if let w = window { w.makeKeyAndOrderFront(nil); return }
        let host = NSHostingController(rootView: SettingsView().environmentObject(Prefs.shared))
        let w = NSWindow(contentViewController: host)
        w.title = "SuperShot Settings"
        w.styleMask = [.titled, .closable]
        w.isReleasedWhenClosed = false
        w.setContentSize(NSSize(width: 560, height: 440))
        w.center()
        w.makeKeyAndOrderFront(nil)
        window = w
    }
}

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralTab().tabItem { Label("General", systemImage: "gearshape") }
            ShortcutsTab().tabItem { Label("Shortcuts", systemImage: "command") }
            QuickAccessTab().tabItem { Label("Quick Access", systemImage: "square.stack") }
            ScreenshotsTab().tabItem { Label("Screenshots", systemImage: "camera") }
            RecordingTab().tabItem { Label("Recording", systemImage: "record.circle") }
        }
        .padding(20)
        .frame(width: 560, height: 440)
    }
}

private struct GeneralTab: View {
    @EnvironmentObject var p: Prefs
    @State private var loginOn = SMAppService.mainApp.status == .enabled
    @State private var importNote = ""

    var body: some View {
        Form {
            Section("Save to") {
                HStack {
                    Text(p.saveFolder.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                        .truncationMode(.middle).lineLimit(1)
                    Spacer()
                    Button("Change…") { chooseFolder() }
                    Button("Open") { NSWorkspace.shared.open(p.saveFolder) }
                }
            }
            Section("After capture") {
                Toggle("Show Quick Access overlay", isOn: Binding(get: { p.afterQuickAccess }, set: { p.afterQuickAccess = $0 }))
                Toggle("Copy to clipboard", isOn: Binding(get: { p.afterCopy }, set: { p.afterCopy = $0 }))
                Toggle("Save to folder", isOn: Binding(get: { p.afterSave }, set: { p.afterSave = $0 }))
                Toggle("Play sound", isOn: Binding(get: { p.playSounds }, set: { p.playSounds = $0 }))
            }
            Section("System") {
                Toggle("Open at login", isOn: Binding(get: { loginOn }, set: { setLogin($0) }))
            }
            if Prefs.cleanShotInstalled {
                Section("CleanShot X") {
                    HStack {
                        Button("Import settings") { importNote = summary(p.importFromCleanShot(includeShortcuts: false)) }
                        Button("Import settings and shortcuts") {
                            importNote = summary(p.importFromCleanShot(includeShortcuts: true))
                        }
                    }
                    if !importNote.isEmpty { Text(importNote).font(.caption).foregroundStyle(.secondary) }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func summary(_ parts: [String]) -> String {
        parts.isEmpty ? "Nothing found to import." : "Imported: " + parts.joined(separator: ", ")
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = p.saveFolder
        if panel.runModal() == .OK, let url = panel.url { p.saveFolder = url }
    }

    private func setLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch let error as NSError {
            Toast.show("Open at Login failed: \(error.localizedDescription)")
        }
        loginOn = SMAppService.mainApp.status == .enabled
    }
}

private struct ShortcutsTab: View {
    @EnvironmentObject var p: Prefs

    var body: some View {
        Form {
            Section {
                ForEach(HotKeyAction.allCases) { action in
                    HStack {
                        Text(action.title)
                        Spacer()
                        ShortcutRecorder(combo: Binding(get: { p.combo(action) }, set: { p.setCombo($0, for: action) }))
                            .frame(width: 140, height: 24)
                        Button {
                            p.setCombo(action.defaultCombo, for: action)
                        } label: { Image(systemName: "arrow.counterclockwise") }
                            .buttonStyle(.borderless)
                            .help("Reset to \(action.defaultCombo.label)")
                    }
                }
            } footer: {
                Text("Click a field and press the new shortcut. Backspace clears it. To use ⇧⌘3 or ⇧⌘4, first turn off the macOS screenshot shortcuts (System Settings → Keyboard → Keyboard Shortcuts → Screenshots) and quit CleanShot X.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct QuickAccessTab: View {
    @EnvironmentObject var p: Prefs

    var body: some View {
        Form {
            Picker("Position", selection: Binding(get: { p.qaLeft }, set: { p.qaLeft = $0 })) {
                Text("Bottom left").tag(true)
                Text("Bottom right").tag(false)
            }
            Toggle("Close after dragging", isOn: Binding(get: { p.qaCloseAfterDrag }, set: { p.qaCloseAfterDrag = $0 }))
            Picker("Close automatically", selection: Binding(get: { p.qaAutoClose }, set: { p.qaAutoClose = $0 })) {
                Text("Never").tag(0)
                Text("After 10 seconds").tag(10)
                Text("After 30 seconds").tag(30)
                Text("After 1 minute").tag(60)
            }
        }
        .formStyle(.grouped)
    }
}

private struct ScreenshotsTab: View {
    @EnvironmentObject var p: Prefs

    var body: some View {
        Form {
            Section("File") {
                Picker("Format", selection: Binding(get: { p.format }, set: { p.format = $0 })) {
                    Text("PNG").tag("png")
                    Text("JPG").tag("jpg")
                }
                TextField("File name", text: Binding(get: { p.nameTemplate }, set: { p.nameTemplate = $0 }))
                Text("Tokens: %y year, %m month, %d day, %H hour, %M minute, %S second")
                    .font(.caption).foregroundStyle(.secondary)
                LabeledContent("Example", value: p.fileName(retina: true))
                Toggle("Use UTC time in file name", isOn: Binding(get: { p.utcTime }, set: { p.utcTime = $0 }))
                Toggle("Add @2x to Retina screenshots", isOn: Binding(get: { p.retinaSuffix }, set: { p.retinaSuffix = $0 }))
            }
            Section("Window capture") {
                Toggle("Include window shadow", isOn: Binding(get: { p.windowShadow }, set: { p.windowShadow = $0 }))
            }
        }
        .formStyle(.grouped)
    }
}

private struct RecordingTab: View {
    @EnvironmentObject var p: Prefs

    var body: some View {
        Form {
            Section {
                Toggle("Show the cursor", isOn: Binding(get: { p.recordCursor }, set: { p.recordCursor = $0 }))
                Toggle("Record at Retina resolution", isOn: Binding(get: { p.recordFullResolution }, set: { p.recordFullResolution = $0 }))
                Picker("Frame rate", selection: Binding(get: { p.recordFPS }, set: { p.recordFPS = $0 })) {
                    Text("30 fps").tag(30)
                    Text("60 fps").tag(60)
                }
            } footer: {
                Text("Videos are saved as MP4 in the screenshots folder. Retina resolution makes files about four times bigger. Use the GIF button on the card to make a GIF (15 fps, up to 800 px wide).")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

/// Click, then press a key combination. Needs at least one of ⌘ ⌥ ⌃.
struct ShortcutRecorder: NSViewRepresentable {
    @Binding var combo: KeyCombo?

    func makeNSView(context: Context) -> RecorderField {
        let v = RecorderField()
        v.onChange = { combo = $0 }
        v.combo = combo
        return v
    }

    func updateNSView(_ v: RecorderField, context: Context) {
        v.onChange = { combo = $0 }
        v.combo = combo
    }
}

final class RecorderField: NSView {
    var combo: KeyCombo? { didSet { needsDisplay = true } }
    var onChange: ((KeyCombo?) -> Void)?
    private var recording = false { didSet { needsDisplay = true } }

    override var acceptsFirstResponder: Bool { true }
    override func mouseDown(with event: NSEvent) {
        recording = true
        window?.makeFirstResponder(self)
        // Pause global hotkeys so pressing the current combo records it instead of taking a screenshot.
        HotKeys.shared.unregisterAll()
    }

    override func resignFirstResponder() -> Bool {
        stop()
        return true
    }

    private func stop() {
        guard recording else { return }
        recording = false
        Prefs.shared.onChange?()
    }

    override func keyDown(with event: NSEvent) {
        guard recording else { return super.keyDown(with: event) }
        let code = Int(event.keyCode)
        if code == 53 { stop(); return } // Esc
        if code == 51 || code == 117 { onChange?(nil); stop(); return } // Backspace / Delete
        let mods = KeyCombo.carbonMods(event.modifierFlags)
        guard mods & ~shiftKey != 0 else { NSSound.beep(); return }
        onChange?(KeyCombo(key: code, mods: mods))
        stop()
    }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6)
        (recording ? NSColor.controlAccentColor.withAlphaComponent(0.15) : NSColor.controlBackgroundColor).setFill()
        path.fill()
        (recording ? NSColor.controlAccentColor : NSColor.separatorColor).setStroke()
        path.stroke()
        let text = recording ? "Press shortcut…" : (combo?.label ?? "None")
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12),
                                                    .foregroundColor: combo == nil && !recording ? NSColor.secondaryLabelColor : NSColor.labelColor]
        let s = NSAttributedString(string: text, attributes: attrs)
        let size = s.size()
        s.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2))
    }
}
