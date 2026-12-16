import AppKit
import UniformTypeIdentifiers
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, RecordingMenuTarget {
    private var statusItem: NSStatusItem!
    private var lastShot: Shot?
    private let prefs = Prefs.shared

    /// Menu bar apps have no visible main menu, but ⌘C, ⌘V, ⌘X, ⌘A and ⌘Z in text fields
    /// only work through one. This menu is never shown; it only carries the key equivalents.
    private func installEditMenu() {
        let main = NSMenu()
        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)
        NSApp.mainMenu = main
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Migration.run()
        installEditMenu()
        Focus.watchWindows()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = AppDelegate.menuBarGlyph()
        AppExtras.statusItem = statusItem

        // First launch: take over the CleanShot X setup (folder, file name, actions), but keep our own shortcuts.
        if !UserDefaults.standard.bool(forKey: "didFirstLaunch") {
            UserDefaults.standard.set(true, forKey: "didFirstLaunch")
            if Prefs.cleanShotInstalled { prefs.importFromCleanShot(includeShortcuts: false) }
        }

        // Start at login by default; the toggle in Settings → General can turn it off.
        if !UserDefaults.standard.bool(forKey: "didEnableLogin") {
            UserDefaults.standard.set(true, forKey: "didEnableLogin")
            do {
                try SMAppService.mainApp.register()
            } catch let error as NSError {
                NSLog("MakeShot: login item failed: \(error)")
            }
        }

        AgentServer.shared.update(enabled: prefs.agentAccess)
        prefs.onChange = { [weak self] in
            self?.applyShortcuts()
            AgentServer.shared.update(enabled: Prefs.shared.agentAccess)
            AppExtras.apply()
        }
        AppExtras.apply()
        AppExtras.checkForUpdatesIfDue()
        RecordingController.shared.onStateChange = { [weak self] on in self?.recordingChanged(on) }
        applyShortcuts()
        RecordingRecovery.offer()
        if !ScreenPermission.granted { ScreenPermission.ask() }

        // `open MakeShot.app --args --annotate <file>` opens a file straight in the editor (handy for testing).
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--annotate"), i + 1 < args.count {
            annotate(URL(fileURLWithPath: args[i + 1]))
        }
        if args.contains("--about") { About.show() }
        // `--focus-test <file>`: open About, close it, then write which app is in front (it should not be MakeShot).
        if let i = args.firstIndex(of: "--focus-test"), i + 1 < args.count {
            let out = args[i + 1]
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                About.show()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    let during = NSWorkspace.shared.frontmostApplication?.localizedName ?? "?"
                    NSApp.windows.filter { $0.styleMask.contains(.titled) && $0.isVisible }.forEach { $0.close() }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                        let after = NSWorkspace.shared.frontmostApplication?.localizedName ?? "?"
                        try? "during=\(during) after=\(after)\n".write(toFile: out, atomically: true, encoding: .utf8)
                    }
                }
            }
        }
        // `--settings <tab>` opens Settings on one tab (general, shortcuts, quickAccess, screenshots, recording, slack, ai).
        if let i = args.firstIndex(of: "--settings"), i + 1 < args.count, let tab = SettingsTab(rawValue: args[i + 1]) {
            SettingsWindow.show(tab: tab)
        }
        if args.contains("--settings-slack") { SettingsWindow.show(tab: .slack) }
        if args.contains("--all-in-one") { run(.allInOne) }
        if let i = args.firstIndex(of: "--slack-send"), i + 1 < args.count {
            SlackSendWindow.show(file: URL(fileURLWithPath: args[i + 1]))
        }
        // `--record-test <file.mp4>`: records 2 s of the main screen's top-left corner and makes a GIF next to it.
        if let i = args.firstIndex(of: "--record-test"), i + 1 < args.count, let screen = NSScreen.main {
            let url = URL(fileURLWithPath: args[i + 1])
            Task { @MainActor in
                let rec = Recorder(url: url)
                // With --overlay: record a small strip at the bottom middle, where the key display and a ripple appear.
                var rect = CGRect(x: 0, y: 0, width: 400, height: 300)
                var include: [CGWindowID] = []
                var overlay: RecordingOverlay?
                if args.contains("--overlay") {
                    let f = screen.frame
                    rect = CGRect(x: f.width / 2 - 180, y: f.height - 160, width: 360, height: 160)
                    let o = RecordingOverlay(screen: screen, clicks: true, keystrokes: false)
                    o.start()
                    overlay = o
                    include = [o.windowID]
                    try? await Task.sleep(for: .milliseconds(200))
                }
                var options = Recorder.Options()
                options.systemAudio = args.contains("--audio")
                let ok = (try? await rec.start(screen: Capture.displayID(of: screen), scale: screen.backingScaleFactor,
                                               rect: rect, options: options, include: include)) != nil
                overlay?.show(keys: "⌘⇧4")
                overlay?.ripple(at: NSPoint(x: screen.frame.midX + 120, y: screen.frame.minY + 120), right: false)
                defer { overlay?.stop() }
                NSLog("MakeShot: record test started=\(ok)")
                if args.contains("--with-pause") {
                    // 1 s recorded, 2 s paused, 1 s recorded: the video should last about 2 s.
                    try? await Task.sleep(for: .seconds(1))
                    rec.setPaused(true)
                    try? await Task.sleep(for: .seconds(2))
                    rec.setPaused(false)
                    try? await Task.sleep(for: .seconds(1))
                } else {
                    try? await Task.sleep(for: .seconds(2))
                }
                let out = await rec.stop()
                let gif = out != nil ? await VideoTools.gif(from: url) : nil
                NSLog("MakeShot: record test video=\(out?.path ?? "nil") gif=\(gif?.path ?? "nil")")
            }
        }
        if args.contains("--menu") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.statusItem.button?.performClick(nil) }
        }
    }

    /// Menu bar version of the app icon: tilted brackets and a dashed selection.
    /// A template image, so macOS tints it for light and dark menu bars.
    static func menuBarGlyph() -> NSImage {
        let img = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.translateBy(x: 9, y: 9)
            ctx.rotate(by: -15 * .pi / 180)
            ctx.translateBy(x: -9, y: -9)
            ctx.setStrokeColor(NSColor.black.cgColor)
            ctx.setLineWidth(2.2)
            ctx.move(to: CGPoint(x: 2.5, y: 7.5)); ctx.addLine(to: CGPoint(x: 2.5, y: 2.5)); ctx.addLine(to: CGPoint(x: 7.5, y: 2.5))
            ctx.move(to: CGPoint(x: 15.5, y: 10.5)); ctx.addLine(to: CGPoint(x: 15.5, y: 15.5)); ctx.addLine(to: CGPoint(x: 10.5, y: 15.5))
            ctx.strokePath()
            ctx.setLineWidth(1)
            ctx.setLineDash(phase: 0, lengths: [1.6, 1.2])
            ctx.stroke(CGRect(x: 5.5, y: 5.5, width: 7, height: 7))
            return true
        }
        img.isTemplate = true
        img.accessibilityDescription = "MakeShot"
        return img
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            // Finder "Open With" and drops on the Dock icon send plain files.
            if url.isFileURL { openFile(url); continue }
            // Nothing from the link is shown or run before links are allowed.
            guard let cmd = URLCommands.parse(url) else {
                if Prefs.shared.urlSchemeAllowed { Toast.show("Unknown makeshot:// link") }
                continue
            }
            guard URLCommands.allowed(for: cmd) else { return }
            switch cmd {
            case let .action(a): run(a)
            case let .annotate(file): annotate(file)
            case let .editVideo(file): VideoEditorController.open(file)
            case .settings: SettingsWindow.show()
            }
        }
    }

    /// Images open in the editor, videos in the video editor.
    private func openFile(_ url: URL) {
        let type = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType
        switch OpenWith.kind(of: type) {
        case .image: annotate(url)
        case .video: VideoEditorController.open(url)
        case nil: Toast.show("MakeShot can't open \(url.lastPathComponent)")
        }
    }

    /// Opening MakeShot again (Finder, Spotlight, Raycast) shows Settings, in case the menu bar icon is hidden.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        SettingsWindow.show()
        return false
    }

    private func run(_ action: HotKeyAction) {
        CaptureContext.refresh()
        switch action {
        case .area: captureArea()
        case .window: captureWindow()
        case .fullscreen: captureFullScreen()
        case .ocr: captureText()
        case .record: RecordingController.shared.toggle()
        case .previousArea: capturePreviousArea()
        case .timer: captureWithTimer()
        case .allInOne: AllInOne.toggle { [weak self] picked in self?.run(picked) }
        case .agent: captureForAgent()
        case .scrolling: ScrollingCapture.shared.start { [weak self] shot in self?.handle(shot) }
        case .multiArea: SelectionController.start(mode: .area, allowWindowMode: false, multi: true) { [weak self] in self?.handle($0) }
        case .qaSaveAll: QuickAccess.shared.saveAll()
        case .qaCloseAll: QuickAccess.shared.closeAll()
        case .qaToggle: QuickAccess.shared.toggleHidden()
        case .restoreLast: restoreLastCapture()
        case .openHistory: HistoryWindowController.show()
        case .togglePins:
            if PinWindow.hasPins { Toast.show(PinWindow.toggleVisibility() ? "Pins shown" : "Pins hidden") } else { Toast.show("No pins") }
        case .closePins: PinWindow.closeAll()
        case .pinLast: pinLast()
        case .pinImage: pinImageFile()
        case .copyArea: captureAreaOnly { shot in
            Output.copy(shot)
            Toast.show("Copied to clipboard")
        }
        case .saveArea: captureAreaOnly { [weak self] shot in
            guard let file = Output.save(shot) else { return }
            if self?.prefs.keepHistory == true { History.shared.add(file, video: false) }
            Toast.show("Saved")
        }
        case .annotateArea: captureAreaOnly { [weak self] shot in
            Annotator.open(shot) { edited in self?.handle(edited, edited: true) }
        }
        case .pinArea: captureAreaOnly { PinWindow.pin($0) }
        }
    }

    private func applyShortcuts() {
        HotKeys.shared.unregisterAll()
        var failed: [String] = []
        for a in HotKeyAction.allCases {
            guard let c = prefs.combo(a) else { continue }
            let ok = HotKeys.shared.register(keyCode: c.key, modifiers: c.mods) { [weak self] in self?.run(a) }
            if !ok { failed.append(c.label) }
        }
        buildMenu()
        if !failed.isEmpty { Toast.show("Shortcut taken by another app: \(failed.joined(separator: ", "))") }
    }

    private func buildMenu() {
        let menu = NSMenu()
        func actionItem(_ a: HotKeyAction) -> NSMenuItem {
            let item = NSMenuItem(title: a.title, action: #selector(runAction(_:)), keyEquivalent: "")
            if let c = prefs.combo(a) {
                // The menu shows the shortcut; the real trigger is the global hotkey.
                item.keyEquivalent = KeyCombo.keyName(c.key).lowercased()
                item.keyEquivalentModifierMask = c.cocoaMods
            }
            item.image = NSImage(systemSymbolName: a.symbol, accessibilityDescription: nil)
            item.representedObject = a.rawValue
            item.target = self
            return item
        }
        for a in HotKeyAction.allCases where !a.isExtra { menu.addItem(actionItem(a)) }
        let more = item("More Actions", #selector(noop), symbol: "ellipsis.circle")
        let moreMenu = NSMenu(title: "More Actions")
        for a in HotKeyAction.allCases where a.isExtra { moreMenu.addItem(actionItem(a)) }
        more.submenu = moreMenu
        menu.addItem(more)
        menu.addItem(.separator())
        let recent = item("Recent Captures", #selector(noop), symbol: "clock.arrow.circlepath")
        let sub = NSMenu(title: "Recent Captures")
        sub.delegate = self
        recent.submenu = sub
        menu.addItem(recent)
        menu.addItem(item("Capture History…", #selector(openHistoryWindow), symbol: "square.grid.2x2"))
        menu.addItem(item("Pin Last Capture", #selector(pinLast), symbol: "pin"))
        menu.addItem(item("Unlock Pins", #selector(unlockPins), symbol: "lock.open"))
        menu.addItem(item("Annotate Last Capture", #selector(annotateLast), symbol: "pencil.tip.crop.circle"))
        menu.addItem(item("Annotate Image…", #selector(annotateFile), symbol: "photo.badge.plus"))
        menu.addItem(item("Send Last Capture to Slack…", #selector(slackLast), symbol: "paperplane"))
        menu.addItem(item("Create GitHub Issue from Last Capture…", #selector(issueLast), symbol: "exclamationmark.bubble"))
        menu.addItem(.separator())
        menu.addItem(item("Open Screenshots Folder", #selector(openFolder), symbol: "folder"))
        let settings = item("Settings…", #selector(openSettings), symbol: "gearshape")
        settings.keyEquivalent = ","
        menu.addItem(settings)
        menu.addItem(.separator())
        menu.addItem(item("About MakeShot", #selector(showAbout), symbol: "info.circle"))
        menu.addItem(item("Report a Problem…", #selector(reportProblem), symbol: "exclamationmark.bubble"))
        menu.addItem(item("Contact Support…", #selector(contactSupport), symbol: "envelope"))
        menu.addItem(item("Sponsor MakeShot…", #selector(donate), symbol: "heart"))
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit MakeShot", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.image = NSImage(systemSymbolName: "power", accessibilityDescription: nil)
        menu.addItem(quit)
        statusItem.menu = menu
    }

    private func item(_ title: String, _ sel: Selector, symbol: String) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: sel, keyEquivalent: "")
        i.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        i.target = self
        return i
    }

    // MARK: Recording state in the menu bar

    private var recordTimer: Timer?

    /// While recording, the menu bar item becomes a red stop button with the elapsed time.
    private func recordingChanged(_ on: Bool) {
        AppExtras.apply(recording: on)
        guard let button = statusItem.button else { return }
        recordTimer?.invalidate()
        recordTimer = nil
        if on {
            statusItem.menu = nil
            let stop = NSImage(systemSymbolName: "stop.circle.fill", accessibilityDescription: "Stop recording")?
                .withSymbolConfiguration(.init(paletteColors: [.white, .systemRed]))
            stop?.isTemplate = false
            button.image = stop
            button.imagePosition = .imageLeading
            button.title = " 0:00"
            button.target = self
            button.action = #selector(statusClickedWhileRecording)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            statusItem.length = NSStatusItem.variableLength
            recordTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
                MainActor.assumeIsolated { button.title = " " + RecordingController.shared.elapsed }
            }
            Toast.show("Recording. Click ⏹ to stop, right-click it for pause, restart and cancel.")
        } else {
            button.image = AppDelegate.menuBarGlyph()
            button.title = ""
            button.action = nil
            statusItem.length = NSStatusItem.squareLength
            buildMenu()
        }
    }

    /// Left click stops; right click (or ⌃ click) shows pause, restart and cancel.
    @objc private func statusClickedWhileRecording() {
        let e = NSApp.currentEvent
        if e?.type == .rightMouseUp || e?.modifierFlags.contains(.control) == true {
            statusItem.menu = RecordingController.shared.menu(target: self)
            statusItem.button?.performClick(nil)
            statusItem.menu = nil
        } else {
            stopRecording()
        }
    }

    @objc func stopRecording() { RecordingController.shared.stop() }
    @objc func pauseRecording() { RecordingController.shared.togglePause() }
    @objc func restartRecording() { RecordingController.shared.restart() }
    @objc func cancelRecording() { RecordingController.shared.cancel() }

    @objc private func runAction(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let a = HotKeyAction(rawValue: raw) else { return }
        run(a)
    }

    // MARK: Captures

    func captureArea() { SelectionController.start(mode: .area) { [weak self] in self?.handle($0) } }
    func captureWindow() { SelectionController.start(mode: .window) { [weak self] in self?.handle($0) } }

    func captureFullScreen() {
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main!
        Task { @MainActor in
            do {
                let full = try await Capture.screen(screen, cursor: prefs.captureCursor, hideDesktopIcons: prefs.hideDesktopIcons)
                handle(Shot(image: NotchCrop.apply(to: full, screen: screen), scale: screen.backingScaleFactor))
            } catch {
                NSLog("MakeShot: full screen capture failed: \(error)")
                ScreenPermission.captureFailed()
            }
        }
    }

    func capturePreviousArea() {
        guard let last = SelectionController.lastArea else {
            Toast.show("Select an area first (⇧⌘4), then this repeats it")
            return
        }
        captureArea(display: last.display, rect: last.rect)
    }

    /// Pick an area, count down 5 seconds, then capture it, so menus and hover states can be set up first.
    func captureWithTimer() {
        SelectionController.pickRect { [weak self] result in
            guard let self, let (screen, rect) = result, rect.width >= 4, rect.height >= 4 else { return }
            SelectionController.lastArea = (Capture.displayID(of: screen), rect)
            let f = screen.frame
            let global = NSRect(x: f.minX + rect.minX, y: f.minY + f.height - rect.maxY, width: rect.width, height: rect.height)
            Countdown.run(seconds: self.prefs.selfTimerSeconds, centeredIn: global) {
                self.captureArea(display: Capture.displayID(of: screen), rect: rect)
            }
        }
    }

    private func captureArea(display: CGDirectDisplayID, rect: CGRect) {
        Task { @MainActor in
            guard let shot = try? await Capture.area(display: display, rect: rect, cursor: prefs.captureCursor, hideDesktopIcons: prefs.hideDesktopIcons) else {
                ScreenPermission.captureFailed()
                return
            }
            handle(shot)
        }
    }

    /// Select an area, save it, and copy the file path, ready to paste into Claude Code or Codex.
    func captureForAgent() {
        SelectionController.start(mode: .area) { [weak self] shot in
            guard let self, let raw = shot else { return }
            let shot = ShotProcessor.process(raw)
            let folder = self.prefs.afterSave ? Output.folder : FileManager.default.temporaryDirectory
            guard let file = Output.save(shot, to: Output.uniqueURL(folder.appendingPathComponent(Output.fileName(for: shot)))) else { return }
            if self.prefs.keepHistory { History.shared.add(file, video: false) }
            Output.copy(text: AppDelegate.agentPath(file))
            Toast.show("Path copied, paste it into your agent")
        }
    }

    /// Plain path, quoted when it has spaces, so terminals and agents read it as one argument.
    static func agentPath(_ url: URL) -> String {
        url.path.contains(" ") ? "\"\(url.path)\"" : url.path
    }

    func captureText() {
        SelectionController.start(mode: .area, allowWindowMode: false) { shot in
            guard let shot else { return }
            Task { @MainActor in
                let codes = await OCR.qrPayloads(shot.image)
                if !codes.isEmpty {
                    Output.copy(text: codes.joined(separator: "\n"))
                    let first = codes[0]
                    if let url = OCR.qrURL(first) {
                        Toast.show("QR code copied. Click to open \(url.host ?? "link")") { NSWorkspace.shared.open(url) }
                    } else {
                        Toast.show("QR code copied: \(first.prefix(40))")
                    }
                    return
                }
                guard let lines = await OCR.recognizeLines(shot.image, language: Prefs.shared.ocrLanguage) else {
                    Toast.show("Text recognition failed")
                    return
                }
                let prefs = Prefs.shared
                var text = OCR.join(lines, keepLineBreaks: prefs.ocrKeepLineBreaks)
                guard !text.isEmpty else { Toast.show("No text found"); return }
                var note = ""
                if prefs.ocrDetectLinks {
                    text = OCR.fixLinks(text)
                    let links = OCR.links(in: text)
                    if links.count == 1, let link = links.first {
                        // One clipboard item with both the URL and the text, so a browser or Slack gets a real link.
                        let pb = NSPasteboard.general
                        pb.clearContents()
                        pb.writeObjects([link as NSURL])
                        pb.setString(text, forType: .string)
                        note = " · 1 link"
                    } else {
                        Output.copy(text: text)
                        if links.count > 1 { note = " · \(links.count) links" }
                    }
                } else {
                    Output.copy(text: text)
                }
                Toast.show("Copied \(text.count) characters\(note)")
            }
        }
    }

    /// `edited` is true for a shot that comes back from the editor: no output processing, no editor or pin again.
    private func handle(_ raw: Shot?, edited: Bool = false) {
        guard let raw else { return }
        let shot = edited ? raw : ShotProcessor.process(raw)
        lastShot = shot
        if shot.clipboardOnly {
            Output.copy(shot)
            Toast.show("Copied to clipboard")
            return
        }
        guard prefs.askName else { finish(shot, name: nil, edited: edited); return }
        NamePrompt.ask(defaultName: Output.fileName(for: shot)) { [weak self] name in self?.finish(shot, name: name, edited: edited) }
    }

    private func finish(_ shot: Shot, name: String?, edited: Bool) {
        let url = name.map { Output.uniqueURL(Output.folder.appendingPathComponent($0)) }
        let file = prefs.afterSave ? Output.save(shot, to: url) : nil
        // With saving off, a file is written only when the user keeps history (Settings → General).
        if let file {
            History.shared.add(file, video: false)
        } else if prefs.keepHistory, let url = History.privateFileURL(for: Output.fileName(for: shot)),
                  let kept = Output.save(shot, to: url) {
            History.shared.add(kept, video: false)
        }
        if prefs.afterCopy { Output.copy(shot, file: file, mode: prefs.copyMode); Toast.show("Copied to clipboard") }
        if prefs.playSounds { prefs.shutterSound.soundName.flatMap { NSSound(named: $0) }?.play() }
        if !edited && prefs.afterPin { PinWindow.pin(shot) }
        if !edited && prefs.afterAnnotate { annotateLast() }
        if prefs.afterQuickAccess {
            QuickAccess.shared.show(shot, file: file)
        } else if !prefs.afterCopy && !prefs.afterSave && !prefs.afterPin && !prefs.afterAnnotate {
            Toast.show("Captured, but every after-capture action is off")
        }
    }

    // MARK: Menu actions

    @objc private func issueLast() {
        guard let s = lastShot else { Toast.show("Nothing captured yet"); return }
        IssueWindow.show(shot: s)
    }

    @objc private func slackLast() {
        guard let s = lastShot else { Toast.show("Nothing captured yet"); return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(Output.fileName(for: s))
        guard let file = Output.save(s, to: url) else { return }
        SlackSendWindow.show(file: file)
    }

    @objc private func noop() {}

    /// Fills the Recent Captures submenu each time it opens.
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu.title == "Recent Captures" else { return }
        fillHistory(menu)
    }

    /// Reopens the newest capture from history in a Quick Access card.
    private func restoreLastCapture() {
        guard let item = History.shared.recent.first else { Toast.show("No captures yet"); return }
        History.reopen(item)
    }

    /// Area capture that skips the after-capture settings: the caller does one thing with the shot.
    private func captureAreaOnly(_ done: @escaping (Shot) -> Void) {
        SelectionController.start(mode: .area) { [weak self] shot in
            guard let shot else { return }
            self?.lastShot = shot
            if self?.prefs.playSounds == true { NSSound(named: "Grab")?.play() }
            done(shot)
        }
    }

    @objc private func pinImageFile() {
        Focus.take()
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image, ProjectStore.type]
        panel.directoryURL = Output.folder
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let shot = AppDelegate.loadShot(url) else { Toast.show("Can't open \(url.lastPathComponent)"); return }
        PinWindow.pin(shot)
    }

    private func fillHistory(_ menu: NSMenu) {
        menu.removeAllItems()
        let items = Array(History.shared.recent.prefix(History.menuLimit))
        if items.isEmpty {
            menu.addItem(NSMenuItem(title: "No captures yet", action: nil, keyEquivalent: ""))
            return
        }
        let f = DateFormatter()
        f.dateStyle = .short
        f.timeStyle = .short
        f.doesRelativeDateFormatting = true
        for (i, h) in items.enumerated() {
            let mi = NSMenuItem(title: "\(h.video ? "Recording" : "Screenshot") · \(f.string(from: h.date))",
                                action: #selector(reopenHistory(_:)), keyEquivalent: "")
            mi.image = History.thumbnail(h)
            mi.toolTip = h.url.lastPathComponent
            mi.tag = i
            mi.target = self
            menu.addItem(mi)
        }
        menu.addItem(.separator())
        let clear = NSMenuItem(title: "Clear History", action: #selector(clearHistory), keyEquivalent: "")
        clear.target = self
        menu.addItem(clear)
    }

    @objc private func reopenHistory(_ sender: NSMenuItem) {
        let items = History.shared.recent
        guard items.indices.contains(sender.tag) else { return }
        History.reopen(items[sender.tag])
    }

    @objc private func clearHistory() { History.shared.clear() }
    @objc private func openHistoryWindow() { HistoryWindowController.show() }

    @objc private func unlockPins() {
        if PinWindow.hasLockedPins { PinWindow.unlockAll(); Toast.show("Pins unlocked") } else { Toast.show("No locked pins") }
    }

    @objc private func pinLast() {
        if let s = lastShot { PinWindow.pin(s) } else { Toast.show("Nothing captured yet") }
    }

    @objc private func annotateLast() {
        guard let s = lastShot else { return }
        Annotator.open(s) { [weak self] edited in
            self?.handle(edited, edited: true)
        }
    }

    @objc private func annotateFile() {
        Focus.take()
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.directoryURL = Output.folder
        if panel.runModal() == .OK, let url = panel.url { annotate(url) }
    }

    /// Reads an image file as a Shot, using its DPI for the scale.
    static func loadShot(_ url: URL) -> Shot? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
        let dpi = props?[kCGImagePropertyDPIWidth] as? CGFloat ?? 144
        return Shot(image: img, scale: max(1, (dpi / 72).rounded()))
    }

    /// Opens an image file in the editor. Done writes the result back to the same file.
    func annotate(_ url: URL) {
        // An editable project: every shape is still there. Done writes the project back to the same package.
        if url.pathExtension == ProjectStore.ext {
            guard let p = ProjectStore.load(url) else {
                Toast.show("Can't open \(url.lastPathComponent)")
                return
            }
            Annotator.open(Shot(image: p.base, scale: p.scale), project: p, projectURL: url) { Output.copy($0); Toast.show("Copied to clipboard") }
            return
        }
        guard let shot = AppDelegate.loadShot(url) else {
            Toast.show("Can't open \(url.lastPathComponent)")
            return
        }
        Annotator.open(shot, file: url) { edited in
            Output.save(edited, to: url)
            Output.copy(edited)
            Toast.show("Copied to clipboard")
        }
    }

    @objc private func openFolder() {
        try? FileManager.default.createDirectory(at: Output.folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(Output.folder)
    }

    @objc private func openSettings() { SettingsWindow.show() }
    @objc private func showAbout() { About.show() }
    @objc private func reportProblem() { About.reportProblem() }
    @objc private func contactSupport() { About.contact() }
    @objc private func donate() { About.donate() }
}
