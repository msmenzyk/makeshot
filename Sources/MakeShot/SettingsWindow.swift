import AppKit
import AVFoundation
import Carbon.HIToolbox
import ServiceManagement
import SwiftUI

enum SettingsTab: String, CaseIterable { case general, shortcuts, quickAccess, screenshots, recording, slack, ai }

/// Which tab is open, so other windows can open Settings on a given tab.
@MainActor
final class SettingsNav: ObservableObject {
    static let shared = SettingsNav()
    @Published var tab: SettingsTab = .general
}

/// Settings window with the same sections as CleanShot X, plus Slack.
@MainActor
final class SettingsWindow {
    private static var window: NSWindow?

    static func show(tab: SettingsTab? = nil) {
        Focus.take()
        if let tab { SettingsNav.shared.tab = tab }
        if let w = window { w.makeKeyAndOrderFront(nil); return }
        let root = SettingsView()
            .environmentObject(Prefs.shared)
            .environmentObject(SettingsNav.shared)
            .environmentObject(SlackAccounts.shared)
        let w = NSWindow(contentViewController: NSHostingController(rootView: root))
        w.title = "MakeShot Settings"
        w.styleMask = [.titled, .closable]
        w.isReleasedWhenClosed = false
        w.center()
        w.makeKeyAndOrderFront(nil)
        window = w
    }
}

struct SettingsView: View {
    @EnvironmentObject var nav: SettingsNav

    var body: some View {
        TabView(selection: $nav.tab) {
            GeneralTab().tabItem { Label("General", systemImage: "gearshape") }.tag(SettingsTab.general)
            ShortcutsTab().tabItem { Label("Shortcuts", systemImage: "command") }.tag(SettingsTab.shortcuts)
            QuickAccessTab().tabItem { Label("Quick Access", systemImage: "square.stack") }.tag(SettingsTab.quickAccess)
            ScreenshotsTab().tabItem { Label("Screenshots", systemImage: "camera") }.tag(SettingsTab.screenshots)
            RecordingTab().tabItem { Label("Recording", systemImage: "record.circle") }.tag(SettingsTab.recording)
            SlackTab().tabItem { Label("Slack", systemImage: "number") }.tag(SettingsTab.slack)
            AITab().tabItem { Label("AI", systemImage: "sparkles") }.tag(SettingsTab.ai)
        }
        .padding(20)
        .frame(width: 600, height: 500)
    }
}

private struct AITab: View {
    @EnvironmentObject var p: Prefs
    @State private var key = ""
    @State private var saved = !AnthropicKey.load().isEmpty

    var body: some View {
        Form {
            Section {
                HStack {
                    SecureField(saved ? "Key saved in the Keychain" : "Anthropic API key (sk-ant-…)", text: $key)
                    Button("Save") { AnthropicKey.save(key); key = ""; saved = !AnthropicKey.load().isEmpty }
                        .disabled(key.isEmpty)
                    if saved { Button("Remove") { AnthropicKey.save(""); saved = false } }
                }
                Picker("Model", selection: Binding(get: { p.issueModel }, set: { p.issueModel = $0 })) {
                    ForEach(IssueDrafter.models, id: \.id) { Text($0.name).tag($0.id) }
                }
                TextField("Your repositories (owner/repo, comma separated)", text: Binding(get: { p.issueRepos }, set: { p.issueRepos = $0 }))
            } header: {
                Text("Screenshot to GitHub issue")
            } footer: {
                Text("Right-click a capture card and choose Create GitHub Issue. Claude writes a short title and body from the screenshot; you edit it, and GitHub opens with the text filled in. The screenshot is sent to Anthropic only when you draft; the key stays in your Keychain. Get a key at console.anthropic.com.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct SlackTab: View {
    @EnvironmentObject var accounts: SlackAccounts
    @State private var token = ""
    @State private var status = ""
    @State private var busy = false

    var body: some View {
        Form {
            Section("Connected workspaces") {
                if accounts.workspaces.isEmpty {
                    Text("None yet.").foregroundStyle(.secondary)
                }
                ForEach(accounts.workspaces) { ws in
                    HStack(spacing: 10) {
                        WorkspaceIcon(workspace: ws, size: 32)
                        VStack(alignment: .leading) {
                            Text(ws.name)
                            Text("\(ws.user) · \(ws.url)").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Remove") { accounts.remove(ws) }
                    }
                }
            }
            Section {
                Text("1. Create a Slack app from our manifest: copy it, open Slack apps, choose Create New App → From a manifest, pick the workspace you want to add and paste. One app per workspace.")
                HStack {
                    Button("Copy manifest") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(SlackAccounts.manifest, forType: .string)
                        status = "Manifest copied."
                    }
                    Button("Open Slack apps") { NSWorkspace.shared.open(URL(string: "https://api.slack.com/apps?new_app=1")!) }
                }
                Text("2. In the app, open Install App, click Install to Workspace, then click Copy next to User OAuth Token.")
                Text("3. Come back here:")
                HStack {
                    Button(busy ? "Checking…" : "Paste token & connect") {
                        token = NSPasteboard.general.string(forType: .string) ?? ""
                        Task { await connect() }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(busy)
                    Spacer()
                }
                DisclosureGroup("Or type it in") {
                    HStack {
                        SecureField("User OAuth Token (paste it whole)", text: $token)
                        Button("Connect") { Task { await connect() } }.disabled(token.isEmpty || busy)
                    }
                }
                if !status.isEmpty { Text(status).font(.caption).foregroundStyle(.secondary) }
            } header: {
                Text(accounts.workspaces.isEmpty ? "Add a workspace" : "Add another workspace")
            } footer: {
                Text("Repeat for each workspace. Tokens are stored in your Keychain and are only sent to slack.com.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .task { await accounts.refreshIcons() }
    }

    private func connect() async {
        guard !token.isEmpty else { status = "The clipboard is empty. Copy the token in Slack first."; return }
        busy = true
        defer { busy = false }
        do throws(SlackError) {
            let ws = try await accounts.add(token: token)
            token = ""
            status = "Connected to \(ws.name) as \(ws.user)."
        } catch {
            status = error.localizedDescription
        }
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
                Toggle("Open video editor after recording", isOn: Binding(get: { p.afterVideoEditor }, set: { p.afterVideoEditor = $0 }))
                Toggle("Keep recent captures in the menu", isOn: Binding(get: { p.keepHistory }, set: {
                    p.keepHistory = $0
                    if !$0 { History.shared.clear() }
                }))
                if !p.afterSave && p.keepHistory {
                    Text("Saving is off, so recent captures are kept in a private folder (only you can read it, not backed up) until they drop off the list or you clear it.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Toggle("Play sound", isOn: Binding(get: { p.playSounds }, set: { p.playSounds = $0 }))
            }
            Section("Annotate") {
                Toggle("Automatically expand the canvas for shapes outside the image", isOn: Binding(get: { p.annotateAutoExpand }, set: { p.annotateAutoExpand = $0 }))
                Toggle("Keep the editor window on top", isOn: Binding(get: { p.annotateAlwaysOnTop }, set: { p.annotateAlwaysOnTop = $0 }))
                Toggle("Inverse arrow direction (hold ⌥ to flip it)", isOn: Binding(get: { p.annotateInverseArrow }, set: { p.annotateInverseArrow = $0 }))
                Toggle("Show colour names in the colour picker", isOn: Binding(get: { p.annotateColorNames }, set: { p.annotateColorNames = $0 }))
            }
            Section("System") {
                Toggle("Open at login", isOn: Binding(get: { loginOn }, set: { setLogin($0) }))
                Toggle("Allow AI agents to take screenshots (MCP)", isOn: Binding(get: { p.agentAccess }, set: { p.agentAccess = $0 }))
                if p.agentAccess {
                    Text("Claude Code, Codex and other programs you run can now take screenshots through MakeShot without asking macOS again. Each capture shows a message. Add it to Claude Code with:\nclaude mcp add makeshot -- \(Bundle.main.executablePath ?? "MakeShot") --mcp")
                        .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
                Toggle("Allow makeshot:// links (scripts, Raycast, agents)", isOn: Binding(get: { p.urlSchemeAllowed }, set: {
                    p.urlSchemeAllowed = $0
                    p.urlSchemeDecided = true
                }))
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
                            .help("Reset to \(action.defaultCombo?.label ?? "none")")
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
            Picker("Horizontal position", selection: Binding(get: { p.qaLeft }, set: { p.qaLeft = $0 })) {
                Text("Left").tag(true)
                Text("Right").tag(false)
            }
            Picker("Vertical position", selection: Binding(get: { p.qaTop }, set: { p.qaTop = $0 })) {
                Text("Bottom").tag(false)
                Text("Top").tag(true)
            }
            Toggle("Show on the screen with the cursor", isOn: Binding(get: { p.qaActiveScreen }, set: { p.qaActiveScreen = $0 }))
            HStack {
                Text("Overlay size")
                Slider(value: Binding(get: { p.qaScale }, set: { p.qaScale = $0 }), in: QuickAccessLayout.scaleRange)
            }
            Toggle("Close after sending to Slack", isOn: Binding(get: { p.qaCloseAfterSend }, set: { p.qaCloseAfterSend = $0 }))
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
                Toggle("Ask for name after every capture", isOn: Binding(get: { p.askName }, set: { p.askName = $0 }))
            }
            Section("Text recognition (OCR)") {
                Toggle("Keep line breaks", isOn: Binding(get: { p.ocrKeepLineBreaks }, set: { p.ocrKeepLineBreaks = $0 }))
                Toggle("Detect and repair links", isOn: Binding(get: { p.ocrDetectLinks }, set: { p.ocrDetectLinks = $0 }))
            }
            Section("Cursor") {
                Toggle("Include the mouse cursor in screenshots", isOn: Binding(get: { p.captureCursor }, set: { p.captureCursor = $0 }))
                Toggle("Hide desktop icons in screenshots", isOn: Binding(get: { p.hideDesktopIcons }, set: { p.hideDesktopIcons = $0 }))
                Toggle("Show the magnifier while selecting an area", isOn: Binding(get: { p.showMagnifier }, set: { p.showMagnifier = $0 }))
                Toggle("Crosshair mode: guide lines while dragging", isOn: Binding(get: { p.crosshairMode }, set: { p.crosshairMode = $0 }))
            }
            Section("Screenshots") {
                Toggle("Scale Retina screenshots to 1x", isOn: Binding(get: { p.scaleTo1x }, set: { p.scaleTo1x = $0 }))
                Toggle("Add a 1 px border to all screenshots", isOn: Binding(get: { p.shotBorder }, set: { p.shotBorder = $0 }))
                Toggle("Show coordinates while selecting an area", isOn: Binding(get: { p.showCoordinates }, set: { p.showCoordinates = $0 }))
                Toggle("Add a background to every screenshot", isOn: Binding(get: { p.shotBackground }, set: { p.shotBackground = $0 }))
                if p.shotBackground {
                    Picker("Background", selection: Binding(get: { p.shotBackgroundPreset }, set: { p.shotBackgroundPreset = $0 })) {
                        ForEach(Palette.backgrounds.indices, id: \.self) { Text(Palette.backgrounds[$0].name).tag($0) }
                    }
                    Text("Hold Shift when you finish selecting to skip the background.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            WallpaperSections()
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
                Toggle("Record the Mac's sound", isOn: Binding(get: { p.recordSystemAudio }, set: { p.recordSystemAudio = $0 }))
                Toggle("Record the microphone", isOn: Binding(get: { p.recordMicrophone }, set: {
                    p.recordMicrophone = $0
                    // Ask now, so the permission prompt does not appear in the middle of a recording.
                    if $0 { AVCaptureDevice.requestAccess(for: .audio) { _ in } }
                }))
                Toggle("Record audio in mono", isOn: Binding(get: { p.recordMono }, set: { p.recordMono = $0 }))
                if p.recordSystemAudio && p.recordMicrophone {
                    Toggle("Keep the microphone and the Mac's sound as separate tracks", isOn: Binding(get: { p.recordSeparateTracks }, set: { p.recordSeparateTracks = $0 }))
                }
                Toggle("Show the camera in a bubble", isOn: Binding(get: { p.recordCamera }, set: {
                    p.recordCamera = $0
                    if $0 { AVCaptureDevice.requestAccess(for: .video) { _ in } }
                }))
                Toggle("Dim the screen around the area", isOn: Binding(get: { p.recordDim }, set: { p.recordDim = $0 }))
                Toggle("Highlight the cursor and clicks", isOn: Binding(get: { p.recordHighlightClicks }, set: { p.recordHighlightClicks = $0 }))
                Toggle("Show pressed keys", isOn: Binding(get: { p.recordShowKeystrokes }, set: {
                    p.recordShowKeystrokes = $0
                    // macOS asks for Accessibility the first time, so the prompt comes now and not mid-recording.
                    if $0 { _ = RecordingOverlay.keystrokePermission(prompt: true) }
                }))
                if p.recordShowKeystrokes {
                    Toggle("Also show plain typing (not only shortcuts)", isOn: Binding(get: { p.recordShowAllKeys }, set: { p.recordShowAllKeys = $0 }))
                    Text("Password fields are never shown. With plain typing on, everything else you type ends up in the video.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Toggle("Record at Retina resolution", isOn: Binding(get: { p.recordFullResolution }, set: { p.recordFullResolution = $0 }))
                Picker("Max resolution", selection: Binding(get: { p.recordMaxResolution }, set: { p.recordMaxResolution = $0 })) {
                    ForEach(RecordingSize.Limit.allCases, id: \.rawValue) { Text($0.label).tag($0.rawValue) }
                }
                Picker("Countdown", selection: Binding(get: { p.recordCountdown }, set: { p.recordCountdown = $0 })) {
                    Text("Off").tag(0)
                    Text("3 seconds").tag(3)
                    Text("5 seconds").tag(5)
                }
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

/// Workspace icon from Slack, or its initials on a square when there is none.
struct WorkspaceIcon: View {
    let workspace: SlackWorkspace
    var size: CGFloat = 24

    var body: some View {
        Group {
            if let url = workspace.iconURL.flatMap(URL.init(string:)) {
                AsyncImage(url: url) { img in img.resizable() } placeholder: { initials }
            } else {
                initials
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.22))
    }

    private var initials: some View {
        ZStack {
            Brand.pool
            Text(workspace.initials).font(.system(size: size * 0.42, weight: .bold)).foregroundStyle(Brand.ink)
        }
    }
}
