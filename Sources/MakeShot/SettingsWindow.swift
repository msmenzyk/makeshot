import AppKit
import AVFoundation
import Carbon.HIToolbox
import ServiceManagement
import SwiftUI

enum SettingsTab: String, CaseIterable { case general, shortcuts, quickAccess, screenshots, recording, annotate, advanced, slack, ai, about }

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
        w.styleMask = [.titled, .closable, .fullSizeContentView]
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.backgroundColor = Brand.nsInk
        w.appearance = NSAppearance(named: .darkAqua)
        w.isReleasedWhenClosed = false
        w.center()
        w.makeKeyAndOrderFront(nil)
        window = w
    }
}

struct SettingsView: View {
    @EnvironmentObject var nav: SettingsNav

    static let items: [(tab: SettingsTab, title: String, symbol: String)] = [
        (.general, "General", "gearshape"),
        (.shortcuts, "Shortcuts", "command"),
        (.quickAccess, "Quick Access", "square.stack"),
        (.screenshots, "Screenshots", "camera"),
        (.recording, "Recording", "record.circle"),
        (.annotate, "Annotate", "pencil.tip"),
        (.advanced, "Advanced", "slider.horizontal.3"),
        (.slack, "Slack", "number"),
        (.ai, "AI", "sparkles"),
        (.about, "About", "info.circle"),
    ]

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle().fill(Brand.line).frame(width: 1)
            VStack(alignment: .leading, spacing: 0) {
                Text((Self.items.first { $0.tab == nav.tab }?.title ?? "").uppercased())
                    .font(Brand.display(28))
                    .tracking(1.5)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 24)
                    .padding(.top, 40)
                    .padding(.bottom, 4)
                pane.padding(.horizontal, 8)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 900, height: 640)
        .background(Brand.ink)
        .preferredColorScheme(.dark)
        .tint(Brand.pool)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("SETTINGS")
                .font(Brand.display(13))
                .tracking(1.5)
                .foregroundStyle(Brand.zinc)
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
            ForEach(Self.items, id: \.tab) { item in
                SidebarRow(title: item.title, symbol: item.symbol, selected: nav.tab == item.tab) { nav.tab = item.tab }
            }
            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.top, 44)
        .frame(width: 200)
    }

    @ViewBuilder private var pane: some View {
        switch nav.tab {
        case .general: GeneralTab()
        case .shortcuts: ShortcutsTab()
        case .quickAccess: QuickAccessTab()
        case .screenshots: ScreenshotsTab()
        case .recording: RecordingTab()
        case .annotate: AnnotateTab()
        case .advanced: AdvancedTab()
        case .slack: SlackTab()
        case .ai: AITab()
        case .about: AboutTab()
        }
    }
}

/// One sidebar entry. The selected one gets the blue accent.
private struct SidebarRow: View {
    let title: String
    let symbol: String
    let selected: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol).frame(width: 18)
                Text(title).font(.system(size: 13, weight: .medium))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .foregroundStyle(selected ? Brand.pool : .white.opacity(0.85))
            .background(selected ? Brand.pool.opacity(0.14) : (hover ? Color.white.opacity(0.06) : .clear))
            .overlay(alignment: .leading) { Rectangle().fill(selected ? Brand.pool : .clear).frame(width: 2) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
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
        .mtlPane()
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
        .mtlPane()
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
            AfterCaptureMatrix()
            GeneralExtras()
            Section("History") {
                Toggle("Keep recent captures in the menu", isOn: Binding(get: { p.keepHistory }, set: {
                    p.keepHistory = $0
                    if !$0 { History.shared.clear() }
                }))
                if !p.afterSave && p.keepHistory {
                    Text("Saving is off, so recent captures are kept in a private folder (only you can read it, not backed up) until they drop off the list or you clear it.")
                        .font(.caption).foregroundStyle(.secondary)
                }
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
        .mtlPane()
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
        .mtlPane()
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
            QuickAccessExtras()
        }
        .mtlPane()
    }
}

private struct ScreenshotsTab: View {
    @EnvironmentObject var p: Prefs

    var body: some View {
        Form {
            Section("File") {
                TextField("File name", text: Binding(get: { p.nameTemplate }, set: { p.nameTemplate = $0 }))
                Text("Tokens: %y year, %m month, %d day, %H hour, %M minute, %S second")
                    .font(.caption).foregroundStyle(.secondary)
                LabeledContent("Example", value: p.fileName(retina: true))
                Toggle("Use UTC time in file name", isOn: Binding(get: { p.utcTime }, set: { p.utcTime = $0 }))
                Toggle("Add @2x to Retina screenshots", isOn: Binding(get: { p.retinaSuffix }, set: { p.retinaSuffix = $0 }))
                Toggle("Ask for name after every capture", isOn: Binding(get: { p.askName }, set: { p.askName = $0 }))
            }
            ScreenshotExtras()
            CaptureExtrasSettings()
            MultiAreaSettings()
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
        .mtlPane()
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
                    Text("24 fps").tag(24)
                    Text("30 fps").tag(30)
                    Text("60 fps").tag(60)
                }
            } footer: {
                Text("Videos are saved as MP4 in the screenshots folder. Retina resolution makes files about four times bigger. Use the GIF button on the card to make a GIF (see the GIF settings below).")
                    .font(.caption).foregroundStyle(.secondary)
            }
            RecordingExtras()
        }
        .mtlPane()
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
        (recording ? Brand.nsPool.withAlphaComponent(0.15) : NSColor.white.withAlphaComponent(0.08)).setFill()
        path.fill()
        (recording ? Brand.nsPool : NSColor.white.withAlphaComponent(0.18)).setStroke()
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
