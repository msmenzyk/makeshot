import AppKit
import UniformTypeIdentifiers

/// Annotate editor window: tools in the title bar, a style bar at the bottom, a zoomable canvas in between.
@MainActor
final class Annotator: NSWindowController, NSWindowDelegate, NSToolbarDelegate, CanvasDelegate {
    private static var open: [Annotator] = []

    private let shot: Shot
    /// The exported file this edit belongs to. Its project is kept next to the app data so it can be reopened.
    private let file: URL?
    /// A `.makeshot` package the user chose: Done and ⌘S write the project there.
    private var projectURL: URL?
    private let onDone: (Shot) -> Void
    private let canvas: AnnotateCanvas
    private let scroll = NSScrollView()
    private let bar = StyleBar()
    private let actionBar = NSView()
    private let zoomMenu = NSPopUpButton(frame: .zero, pullsDown: true)
    private var toolControl: NSSegmentedControl!
    private var undoButton: NSButton!
    private var redoButton: NSButton!
    private var lockButton: NSButton?
    private var finishing = false

    // Tools shown in the toolbar, in order. Background sits apart at the end.
    private let tools: [Tool] = [.select, .arrow, .line, .rect, .filledRect, .ellipse, .pencil, .text, .counter,
                                 .highlight, .pixelate, .spotlight, .crop, .resize, .background]

    /// With `project` (or a stored project for `file`), the editor starts with the original picture and every mark editable.
    static func open(_ shot: Shot, file: URL? = nil, project: Project? = nil, projectURL: URL? = nil, onDone: @escaping (Shot) -> Void) {
        var project = project
        if project == nil, let file {
            project = ProjectStore.project(for: file, resultSize: CGSize(width: shot.image.width, height: shot.image.height))
        }
        var base = shot
        if let project {
            base = Shot(image: project.base, scale: project.scale)
            base.windowRaw = project.windowRaw
        }
        let a = Annotator(shot: base, file: file, onDone: onDone)
        a.projectURL = projectURL
        if let project {
            a.canvas.state = project.state
            a.canvas.isLocked = project.locked
            a.lockButton?.state = project.locked ? .on : .off
            a.bar.refresh()
        }
        open.append(a)
        Focus.take()
        a.window?.makeKeyAndOrderFront(nil)
        a.window?.makeFirstResponder(a.canvas)
        a.zoomToFit()
    }

    private init(shot: Shot, file: URL?, onDone: @escaping (Shot) -> Void) {
        self.shot = shot
        self.file = file
        self.onDone = onDone
        canvas = AnnotateCanvas(shot: shot)

        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main!
        let vf = screen.visibleFrame
        let chrome: CGFloat = 52 + 48 + 40 // toolbar, style bar and action bar
        let fit = min(1, vf.width * 0.85 / shot.pointSize.width, (vf.height * 0.85 - chrome) / shot.pointSize.height)
        let w = max(1120, shot.pointSize.width * fit + 80), h = max(560, shot.pointSize.height * fit + chrome + 80)
        let window = NSWindow(contentRect: NSRect(x: vf.midX - w / 2, y: vf.midY - h / 2, width: min(w, vf.width), height: min(h, vf.height)),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = "Annotate"
        window.titleVisibility = .hidden
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        if Prefs.shared.annotateAlwaysOnTop { window.level = .floating }
        window.minSize = NSSize(width: 1060, height: 420)
        super.init(window: window)
        window.delegate = self
        canvas.delegate = self
        buildToolbar(window)
        buildContent(window)
        let prefs = Prefs.shared
        select(tool: prefs.annotateRememberBackground && prefs.annotateBackgroundOpen ? .background : .arrow)
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: Layout

    private func buildContent(_ window: NSWindow) {
        let root = NSView()
        let barHeight: CGFloat = 48

        scroll.contentView = CenteringClipView()
        scroll.documentView = canvas
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.allowsMagnification = true
        scroll.minMagnification = 0.05
        scroll.maxMagnification = 8
        scroll.drawsBackground = true
        scroll.backgroundColor = NSColor(white: 0.12, alpha: 1)
        scroll.translatesAutoresizingMaskIntoConstraints = false
        NotificationCenter.default.addObserver(forName: NSScrollView.didEndLiveMagnifyNotification, object: scroll, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshZoomLabel() }
        }

        bar.translatesAutoresizingMaskIntoConstraints = false
        bar.owner = self
        root.addSubview(scroll)
        root.addSubview(bar)
        buildActionBar()
        root.addSubview(actionBar)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: root.safeAreaLayoutGuide.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bar.topAnchor),
            bar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            bar.bottomAnchor.constraint(equalTo: actionBar.topAnchor),
            bar.heightAnchor.constraint(equalToConstant: barHeight),
            actionBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            actionBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            actionBar.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            actionBar.heightAnchor.constraint(equalToConstant: 40),
        ])
        window.contentView = root
    }

    /// Bottom row like CleanShot X: zoom menu on the left, the drag handle in the middle, Share, Pin and Copy on the right.
    private func buildActionBar() {
        actionBar.translatesAutoresizingMaskIntoConstraints = false
        zoomMenu.addItem(withTitle: "100%")
        for t in ["Fit", "25%", "50%", "100%", "200%", "400%"] { zoomMenu.menu?.addItem(withTitle: t, action: #selector(zoomPicked(_:)), keyEquivalent: "").target = self }
        zoomMenu.bezelStyle = .texturedRounded
        zoomMenu.toolTip = "Zoom"

        let drag = DragOutView { [weak self] in self?.exportFile() }
        drag.toolTip = "Drag the result into any app"
        let dragLabel = NSTextField(labelWithString: "Drag Me")
        dragLabel.textColor = .secondaryLabelColor
        dragLabel.font = .systemFont(ofSize: 12)
        let dragMe = NSStackView(views: [drag, dragLabel])
        dragMe.spacing = 2

        let share = iconButton("square.and.arrow.up", tip: "Share") {}
        (share as? ActionButton)?.onClickWithSender = { [weak self] sender in
            guard let url = self?.exportFile() else { return }
            NSSharingServicePicker(items: [url]).show(relativeTo: sender.bounds, of: sender, preferredEdge: .maxY)
        }
        let pin = iconButton("pin", tip: "Pin to the screen") { [weak self] in
            guard let r = self?.result() else { return }
            PinWindow.pin(r)
        }
        let copy = textButton("Copy") { [weak self] in self?.copyResult() }
        let right = NSStackView(views: [share, pin, copy])
        right.spacing = 8

        let line = NSBox()
        line.boxType = .separator
        for v in [zoomMenu, dragMe, right, line] {
            v.translatesAutoresizingMaskIntoConstraints = false
            actionBar.addSubview(v)
        }
        NSLayoutConstraint.activate([
            zoomMenu.leadingAnchor.constraint(equalTo: actionBar.leadingAnchor, constant: 14),
            zoomMenu.centerYAnchor.constraint(equalTo: actionBar.centerYAnchor),
            dragMe.centerXAnchor.constraint(equalTo: actionBar.centerXAnchor),
            dragMe.centerYAnchor.constraint(equalTo: actionBar.centerYAnchor),
            right.trailingAnchor.constraint(equalTo: actionBar.trailingAnchor, constant: -14),
            right.centerYAnchor.constraint(equalTo: actionBar.centerYAnchor),
            line.topAnchor.constraint(equalTo: actionBar.topAnchor),
            line.leadingAnchor.constraint(equalTo: actionBar.leadingAnchor),
            line.trailingAnchor.constraint(equalTo: actionBar.trailingAnchor),
        ])
    }

    @objc private func zoomPicked(_ sender: NSMenuItem) {
        switch sender.title {
        case "Fit": zoomToFit()
        default:
            guard let pct = Double(sender.title.dropLast()) else { return }
            let doc = canvas.frame.size
            scroll.setMagnification(pct / 100, centeredAt: NSPoint(x: doc.width / 2, y: doc.height / 2))
            refreshZoomLabel()
        }
    }

    // MARK: Toolbar

    private enum Item {
        static let tools = NSToolbarItem.Identifier("tools")
        static let undo = NSToolbarItem.Identifier("undo")
        static let drag = NSToolbarItem.Identifier("drag")
        static let actions = NSToolbarItem.Identifier("actions")
    }

    private func buildToolbar(_ window: NSWindow) {
        let tb = NSToolbar(identifier: "annotate")
        tb.delegate = self
        tb.displayMode = .iconOnly
        tb.allowsUserCustomization = false
        window.toolbar = tb
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Item.undo, .flexibleSpace, Item.tools, .flexibleSpace, Item.actions]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: id)
        switch id {
        case Item.tools:
            let images = tools.map { NSImage(systemSymbolName: $0.symbol, accessibilityDescription: $0.name)! }
            let c = NSSegmentedControl(images: images, trackingMode: .selectOne, target: self, action: #selector(toolClicked))
            c.segmentStyle = .separated
            for (i, t) in tools.enumerated() {
                c.setToolTip("\(t.name)  \(t.key.uppercased())", forSegment: i)
                c.setWidth(28, forSegment: i)
            }
            toolControl = c
            item.view = c
            item.visibilityPriority = .high
        case Item.undo:
            undoButton = iconButton("arrow.uturn.backward", tip: "Undo  ⌘Z") { [weak self] in self?.canvas.undo() }
            redoButton = iconButton("arrow.uturn.forward", tip: "Redo  ⇧⌘Z") { [weak self] in self?.canvas.redo() }
            let redact = iconButton("eye.slash", tip: "Redact emails, keys and numbers with black boxes") { [weak self] in self?.redact() }
            let addShot = iconButton("camera.viewfinder", tip: "Add New Screenshot  ⇧⌘I") { [weak self] in self?.canvasRequestsAddCapture() }
            let addFile = iconButton("photo.badge.plus", tip: "Add Screenshot From File  ⌘I") { [weak self] in self?.canvasRequestsAddFile() }
            let lock = iconButton("lock.open", tip: "Lock canvas: no edits, only looking and panning") { [weak self] in self?.toggleLock() }
            lock.setButtonType(.pushOnPushOff)
            lock.alternateImage = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: "Unlock canvas")
            lockButton = lock
            item.view = NSStackView(views: [undoButton, redoButton, redact, addShot, addFile, buildMoreMenu(), lock])
        case Item.actions:
            let save = textButton("Save as…") { [weak self] in self?.saveAs() }
            let done = textButton("Done") { [weak self] in self?.finish() }
            done.bezelColor = .controlAccentColor
            done.toolTip = "Save and close  ↩"
            let slack = iconButton("number", tip: "Send to Slack") { [weak self] in
                guard let self, let url = self.exportFile() else { return }
                SlackSendWindow.show(file: url)
            }
            item.view = NSStackView(views: [slack, save, done])
            item.visibilityPriority = .user
        default:
            return nil
        }
        return item
    }

    /// Rotate, flip and project actions in one pull-down.
    private func buildMoreMenu() -> NSPopUpButton {
        let b = NSPopUpButton(frame: .zero, pullsDown: true)
        b.bezelStyle = .texturedRounded
        b.toolTip = "Rotate, flip and save project"
        b.addItem(withTitle: "")
        b.item(at: 0)?.image = NSImage(systemSymbolName: "rotate.right", accessibilityDescription: "Transform")
        let m = b.menu!
        let rot = ClosureMenuItem(title: "Rotate Right  ⌘]") { [weak self] in self?.canvas.orient(.rotateRight) }
        let rotL = ClosureMenuItem(title: "Rotate Left  ⌘[") { [weak self] in self?.canvas.orient(.rotateLeft) }
        let fh = ClosureMenuItem(title: "Flip Horizontal") { [weak self] in self?.canvas.orient(.flipH) }
        let fv = ClosureMenuItem(title: "Flip Vertical") { [weak self] in self?.canvas.orient(.flipV) }
        let save = ClosureMenuItem(title: "Save Project…  ⌘S") { [weak self] in self?.canvasRequestsSaveProject() }
        let clear = ClosureMenuItem(title: "Clear Saved Projects") {
            let n = ProjectStore.clearSidecars()
            Toast.show(n == 0 ? "No saved projects" : "Cleared \(n) saved project\(n == 1 ? "" : "s")")
        }
        for i in [rot, rotL, fh, fv, .separator(), save, clear] { m.addItem(i) }
        return b
    }

    private func toggleLock() {
        canvas.isLocked.toggle()
        lockButton?.state = canvas.isLocked ? .on : .off
        Toast.show(canvas.isLocked ? "Canvas locked" : "Canvas unlocked")
        bar.refresh()
    }

    private func iconButton(_ symbol: String, tip: String, action: @escaping () -> Void) -> NSButton {
        let b = ActionButton(action: action)
        b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)
        b.bezelStyle = .texturedRounded
        b.toolTip = tip
        return b
    }

    private func textButton(_ title: String, action: @escaping () -> Void) -> NSButton {
        let b = ActionButton(action: action)
        b.title = title
        b.bezelStyle = .rounded
        return b
    }

    @objc private func toolClicked() {
        let tool = tools[toolControl.selectedSegment]
        if Prefs.shared.annotateRememberBackground { Prefs.shared.annotateBackgroundOpen = tool == .background }
        select(tool: tool)
    }

    func select(tool: Tool) {
        if tool == .background && !canvas.state.bg.enabled {
            canvas.updateBackground(key: "enable") { $0.enabled = true }
        }
        canvas.tool = tool
        toolControl?.selectedSegment = tools.firstIndex(of: tool) ?? 0
        bar.refresh()
        if tool == .crop || tool == .background { zoomToFit() }
    }

    // MARK: Redact

    private func redact() {
        Toast.show("Looking for emails, keys and numbers…")
        Task { @MainActor in
            let rects = await Redactor.rects(in: canvas.baseImage)
            canvas.addRedactions(rects)
            Toast.show(rects.isEmpty ? "Nothing sensitive found" : "Covered \(rects.count) item\(rects.count == 1 ? "" : "s"). Undo with ⌘Z.")
        }
    }

    // MARK: Zoom

    private func zoomToFit() {
        scroll.layoutSubtreeIfNeeded()
        let clip = scroll.contentView.bounds.size
        let avail = NSSize(width: scroll.frame.width - 60, height: scroll.frame.height - 60)
        let doc = canvas.frame.size
        guard doc.width > 0, doc.height > 0, clip.width > 0 else { return }
        let m = min(1, avail.width / doc.width, avail.height / doc.height)
        scroll.setMagnification(m, centeredAt: NSPoint(x: doc.width / 2, y: doc.height / 2))
        refreshZoomLabel()
    }

    private func zoom(by factor: CGFloat) {
        let doc = canvas.frame.size
        scroll.setMagnification(scroll.magnification * factor, centeredAt: NSPoint(x: doc.width / 2, y: doc.height / 2))
        refreshZoomLabel()
    }

    func refreshZoomLabel() {
        let title = "\(Int((scroll.magnification * 100).rounded()))%"
        bar.zoomLabel.stringValue = title
        zoomMenu.item(at: 0)?.title = title
        canvas.needsDisplay = true
    }

    // MARK: Results

    private func result() -> Shot? {
        canvas.commitText()
        guard let img = Renderer.export(shot.image, state: canvas.state, scale: shot.scale, autoExpand: canvas.autoExpand) else { return nil }
        var scale = shot.scale
        if canvas.state.outputSize != nil {
            scale = ResizeMath.scale(shot.scale, from: Int(canvas.contentSize.width.rounded()), to: img.width)
        }
        return Shot(image: img, scale: scale)
    }

    private func copyResult() {
        guard let r = result() else { return }
        Output.copy(r)
        Toast.show("Copied to clipboard")
    }

    private func exportFile() -> URL? {
        guard let r = result() else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(Output.fileName(for: r))
        return Output.save(r, to: url)
    }

    private func saveAs() {
        guard let window, let r = result() else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png, .jpeg]
        panel.nameFieldStringValue = Output.fileName(for: r)
        panel.directoryURL = Output.folder
        panel.beginSheetModal(for: window) { resp in
            guard resp == .OK, let url = panel.url else { return }
            MainActor.assumeIsolated { if Output.save(r, to: url) != nil { Toast.show("Saved") } }
        }
    }

    /// What the editor holds right now, as a project: original pictures, marks and settings.
    private func project(result r: Shot) -> Project {
        var p = Project(base: shot.image, scale: shot.scale, windowRaw: shot.windowRaw, state: canvas.state)
        p.locked = canvas.isLocked
        p.resultSize = CGSize(width: r.image.width, height: r.image.height)
        return p
    }

    func canvasRequestsSaveProject() {
        guard let window, let r = result() else { return }
        if let url = projectURL {
            Toast.show(ProjectStore.save(project(result: r), to: url) ? "Project saved" : "Could not save the project")
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [ProjectStore.type]
        panel.message = "A project keeps the original pixels, including anything you blurred or covered."
        panel.nameFieldStringValue = (Output.fileName(for: r) as NSString).deletingPathExtension + "." + ProjectStore.ext
        panel.directoryURL = Output.folder
        panel.beginSheetModal(for: window) { [weak self] resp in
            guard resp == .OK, let url = panel.url else { return }
            MainActor.assumeIsolated {
                guard let self, let r = self.result() else { return }
                if ProjectStore.save(self.project(result: r), to: url) {
                    self.projectURL = url
                    Toast.show("Project saved")
                } else {
                    Toast.show("Could not save the project")
                }
            }
        }
    }

    private func finish() {
        guard let r = result() else { return }
        if let url = projectURL {
            ProjectStore.save(project(result: r), to: url)
        } else if let file, canvas.isDirty {
            // Blurred or covered content must not survive in a stored project.
            if ProjectStore.hidesContent(canvas.state) {
                ProjectStore.removeSidecar(for: file)
            } else {
                ProjectStore.saveSidecar(project(result: r), for: file)
            }
        }
        onDone(r)
        finishing = true
        window?.close()
    }

    // MARK: Window

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        canvas.commitText()
        guard canvas.isDirty, !finishing else { return true }
        let alert = NSAlert()
        alert.messageText = "Keep your changes?"
        alert.informativeText = "Done saves the edited image and copies it to the clipboard."
        alert.addButton(withTitle: "Done")
        alert.addButton(withTitle: "Discard")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: sender) { [weak self] resp in
            MainActor.assumeIsolated {
                guard let self else { return }
                switch resp {
                case .alertFirstButtonReturn: self.finish()
                case .alertSecondButtonReturn: self.finishing = true; sender.close()
                default: break
                }
            }
        }
        return false
    }

    func windowWillClose(_ notification: Notification) {
        // Without this, Cmd+Z after closing replays undo actions on the freed editor and crashes.
        canvas.commitText()
        window?.undoManager?.removeAllActions()
        Annotator.open.removeAll { $0 === self }
    }

    // MARK: CanvasDelegate

    func canvasChanged() {
        undoButton?.isEnabled = !canvas.undoStack.isEmpty
        redoButton?.isEnabled = !canvas.redoStack.isEmpty
        bar.refresh()
    }

    func canvasSelectionChanged() { bar.refresh() }
    func canvasRequestsTool(_ tool: Tool) { select(tool: tool) }
    func canvasRequestsDone() { finish() }
    func canvasRequestsCopy() { copyResult() }
    func canvasRequestsPrint() {
        guard let window, let shot = result() else { return }
        Printing.print(shot, in: window)
    }

    func canvasRequestsAddCapture() {
        guard let window else { return }
        // Hide the editor so it is not in the picture, then bring it back with the new shot.
        window.orderOut(nil)
        SelectionController.start(mode: .area) { [weak self] picked in
            guard let self, let window = self.window else { return }
            Focus.take()
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(self.canvas)
            if let picked { self.canvas.addImage(picked) }
        }
    }

    func canvasRequestsAddFile() {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.beginSheetModal(for: window) { [weak self] resp in
            guard resp == .OK, let url = panel.url else { return }
            MainActor.assumeIsolated {
                guard let self else { return }
                guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
                      let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
                    Toast.show("Can't open \(url.lastPathComponent)")
                    return
                }
                // Treat file pixels like the pixels of the image being edited.
                self.canvas.addImage(Shot(image: img, scale: self.shot.scale))
                self.window?.makeFirstResponder(self.canvas)
            }
        }
    }

    func canvasRequestsClose() { window?.performClose(nil) }

    func canvasRequestsZoom(_ command: String) {
        switch command {
        case "+", "=": zoom(by: 1.25)
        case "-": zoom(by: 0.8)
        case "0": zoomToFit()
        default:
            scroll.setMagnification(1, centeredAt: NSPoint(x: canvas.frame.midX, y: canvas.frame.midY))
            refreshZoomLabel()
        }
    }

    // MARK: Style bar hooks

    var currentCanvas: AnnotateCanvas { canvas }
    func zoomCommand(_ c: String) { canvasRequestsZoom(c) }
}

/// Keeps the document centred when it is smaller than the visible area.
final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var r = super.constrainBoundsRect(proposedBounds)
        guard let doc = documentView else { return r }
        if r.width > doc.frame.width { r.origin.x = (doc.frame.width - r.width) / 2 }
        if r.height > doc.frame.height { r.origin.y = (doc.frame.height - r.height) / 2 }
        return r
    }
}

/// Toolbar handle: drag it to drop the edited image as a PNG file into any app.
final class DragOutView: NSView, NSDraggingSource {
    private let makeFile: () -> URL?
    private let icon = NSImageView()

    init(makeFile: @escaping () -> URL?) {
        self.makeFile = makeFile
        super.init(frame: NSRect(x: 0, y: 0, width: 34, height: 28))
        icon.image = NSImage(systemSymbolName: "hand.draw", accessibilityDescription: "Drag out")
        icon.frame = bounds.insetBy(dx: 6, dy: 4)
        icon.contentTintColor = .secondaryLabelColor
        addSubview(icon)
        widthAnchor.constraint(equalToConstant: 34).isActive = true
        heightAnchor.constraint(equalToConstant: 28).isActive = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

    override func mouseDragged(with event: NSEvent) {
        guard let url = makeFile() else { return }
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        item.setDraggingFrame(bounds, contents: NSImage(contentsOf: url))
        beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
}

/// Round colour swatch with a ring when selected.
final class SwatchButton: NSButton {
    var swatch: NSColor = .red { didSet { needsDisplay = true } }
    var gradient: [NSColor]? { didSet { needsDisplay = true } }
    /// Thumbnail of an own background picture, drawn instead of a colour.
    var picture: NSImage? { didSet { needsDisplay = true } }
    var isOn = false { didSet { needsDisplay = true } }
    private let handler: () -> Void

    init(size: CGFloat = 20, action: @escaping () -> Void) {
        handler = action
        super.init(frame: NSRect(x: 0, y: 0, width: size, height: size))
        isBordered = false
        title = ""
        target = self
        self.action = #selector(fire)
        widthAnchor.constraint(equalToConstant: size).isActive = true
        heightAnchor.constraint(equalToConstant: size).isActive = true
    }

    required init?(coder: NSCoder) { fatalError() }
    @objc private func fire() { handler() }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 3, dy: 3)
        let path = NSBezierPath(ovalIn: r)
        if let picture {
            NSGraphicsContext.saveGraphicsState()
            path.addClip()
            let fill = BackgroundImages.fillRect(image: picture.size, in: r.size).offsetBy(dx: r.minX, dy: r.minY)
            picture.draw(in: fill)
            NSGraphicsContext.restoreGraphicsState()
        } else if let gradient, let g = NSGradient(colors: gradient) {
            g.draw(in: path, angle: -45)
        } else {
            swatch.setFill()
            path.fill()
        }
        NSColor.separatorColor.setStroke()
        path.lineWidth = 1
        path.stroke()
        if isOn {
            let ring = NSBezierPath(ovalIn: bounds.insetBy(dx: 0.75, dy: 0.75))
            ring.lineWidth = 1.5
            NSColor.controlAccentColor.setStroke()
            ring.stroke()
        }
    }
}

/// Bottom bar: shows only the settings that matter for the current tool or the selected shape.
@MainActor
final class StyleBar: NSView {
    weak var owner: Annotator?
    let zoomLabel = NSTextField(labelWithString: "100%")

    private var swatches: [SwatchButton] = []
    private let customColor = NSColorWell(style: .minimal)
    private let sizeControl = NSSegmentedControl(labels: ["S", "M", "L"], trackingMode: .selectOne, target: nil, action: nil)
    private let fillControl = NSSegmentedControl(labels: ["Outline", "Filled"], trackingMode: .selectOne, target: nil, action: nil)
    private let textStylePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let blurControl = NSSegmentedControl(labels: Palette.redactStyles, trackingMode: .selectOne, target: nil, action: nil)
    private let smartToggle = NSButton(checkboxWithTitle: "Snap to text", target: nil, action: nil)
    private let aspectPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private var savedColorStack = NSStackView()
    private var resizeGroup: NSStackView!
    private let widthField = NSTextField(string: "")
    private let heightField = NSTextField(string: "")
    private let lockRatio = NSButton(checkboxWithTitle: "Keep ratio", target: nil, action: nil)
    private let resizeInfo = NSTextField(labelWithString: "")
    private let startColor = NSColorWell(style: .minimal)
    private let endColor = NSColorWell(style: .minimal)
    private let savedBgStack = NSStackView()
    private let imageBgStack = NSStackView()
    private let addBgImage = NSButton(title: "", target: nil, action: nil)
    private let windowBgPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let saveBg = NSButton(title: "Save look", target: nil, action: nil)
    private let colorName = NSTextField(labelWithString: "")
    private let arrowPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let dashControl = NSSegmentedControl(labels: Palette.dashStyles, trackingMode: .selectOne, target: nil, action: nil)
    private let hint = NSTextField(labelWithString: "")

    private var colorGroup: NSStackView!
    private var cropGroup: NSStackView!
    private var bgGroup: NSStackView!
    private var bgSwatches: [SwatchButton] = []
    private let bgToggle = NSButton(checkboxWithTitle: "Background", target: nil, action: nil)
    private let padding = NSSlider(value: 56, minValue: 0, maxValue: 160, target: nil, action: nil)
    private let radius = NSSlider(value: 10, minValue: 0, maxValue: 32, target: nil, action: nil)
    private let shadowToggle = NSButton(checkboxWithTitle: "Shadow", target: nil, action: nil)

    private var canvas: AnnotateCanvas? { owner?.currentCanvas }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor

        for (i, c) in Palette.colors.enumerated() {
            let s = SwatchButton { [weak self] in self?.pickColor(c) }
            s.swatch = c
            s.toolTip = Palette.names[i]
            s.setAccessibilityLabel(Palette.names[i])
            swatches.append(s)
        }
        customColor.target = self
        customColor.action = #selector(customColorChanged)
        customColor.toolTip = "Custom colour"
        colorName.textColor = .secondaryLabelColor
        colorName.font = .systemFont(ofSize: 12)
        savedColorStack.spacing = 4
        colorGroup = NSStackView(views: swatches + [customColor, savedColorStack, colorName])
        colorGroup.spacing = 4
        rebuildSavedColors()

        arrowPopup.addItems(withTitles: Palette.arrowStyles)
        arrowPopup.target = self
        arrowPopup.action = #selector(arrowChanged)
        arrowPopup.toolTip = "Arrow style"
        textStylePopup.addItems(withTitles: Palette.textStyles)
        textStylePopup.target = self
        textStylePopup.action = #selector(textStyleChanged)
        textStylePopup.toolTip = "Text style"
        smartToggle.target = self
        smartToggle.action = #selector(smartChanged)
        smartToggle.toolTip = "Snap the highlighter to the text lines under your drag"
        for c in [sizeControl, dashControl, fillControl, blurControl] {
            c.target = self
            c.action = #selector(segmentChanged(_:))
            c.controlSize = .regular
        }
        sizeControl.setToolTip("Line and text size", forSegment: 0)

        let reset = ActionButton { [weak self] in self?.canvas?.resetCrop() }
        reset.title = "Reset crop"
        reset.bezelStyle = .rounded
        let apply = ActionButton { [weak self] in self?.owner?.select(tool: .select) }
        apply.title = "Apply"
        apply.bezelStyle = .rounded
        aspectPopup.addItems(withTitles: CropAspect.allCases.map(\.title))
        aspectPopup.target = self
        aspectPopup.action = #selector(aspectChanged)
        aspectPopup.toolTip = "Aspect ratio"
        cropGroup = NSStackView(views: [label("Ratio"), aspectPopup, reset, apply])
        cropGroup.spacing = 8

        for f in [widthField, heightField] {
            f.alignment = .right
            f.target = self
            f.action = #selector(sizeFieldChanged(_:))
            f.widthAnchor.constraint(equalToConstant: 64).isActive = true
        }
        lockRatio.state = .on
        resizeInfo.textColor = .secondaryLabelColor
        resizeInfo.font = .systemFont(ofSize: 12)
        let resetSize = ActionButton { [weak self] in self?.canvas?.setOutputSize(nil); self?.refresh() }
        resetSize.title = "Original size"
        resetSize.bezelStyle = .rounded
        resizeGroup = NSStackView(views: [label("Width"), widthField, label("Height"), heightField, label("px"), lockRatio, resetSize, resizeInfo])
        resizeGroup.spacing = 8

        windowBgPopup.addItems(withTitles: ["Window as captured", "With wallpaper", "Transparent"])
        windowBgPopup.target = self
        windowBgPopup.action = #selector(windowBgChanged)
        windowBgPopup.toolTip = "Change the background behind this window screenshot"
        for w in [startColor, endColor] {
            w.target = self
            w.action = #selector(customBgChanged)
        }
        startColor.toolTip = "Gradient start"
        endColor.toolTip = "Gradient end"
        saveBg.target = self
        saveBg.action = #selector(saveBackground)
        saveBg.bezelStyle = .rounded
        saveBg.toolTip = "Keep the current gradient as a preset"
        savedBgStack.spacing = 4
        imageBgStack.spacing = 4
        addBgImage.image = NSImage(systemSymbolName: "photo.badge.plus", accessibilityDescription: "Add picture")
        addBgImage.imagePosition = .imageOnly
        addBgImage.bezelStyle = .rounded
        addBgImage.target = self
        addBgImage.action = #selector(pickBackgroundImage)
        addBgImage.toolTip = "Use your own picture as the background"

        for (i, preset) in Palette.backgrounds.enumerated() {
            let s = SwatchButton(size: 24) { [weak self] in
                self?.canvas?.updateBackground(key: "preset") { $0.preset = i; $0.custom = nil; $0.image = nil; $0.enabled = true }
                self?.refresh()
            }
            s.gradient = preset.colors
            s.toolTip = preset.name
            bgSwatches.append(s)
        }
        for c in [bgToggle, shadowToggle] { c.target = self; c.action = #selector(bgChanged(_:)) }
        for s in [padding, radius] {
            s.target = self
            s.action = #selector(bgChanged(_:))
            s.isContinuous = true
            s.widthAnchor.constraint(equalToConstant: 110).isActive = true
        }
        padding.toolTip = "Padding"
        radius.toolTip = "Corner radius"
        bgGroup = NSStackView(views: [bgToggle] + bgSwatches + [savedBgStack, startColor, endColor, saveBg, imageBgStack, addBgImage, label("Padding"), padding, label("Corners"), radius, shadowToggle, windowBgPopup])
        bgGroup.spacing = 6

        hint.textColor = .secondaryLabelColor
        hint.font = .systemFont(ofSize: 12)
        zoomLabel.textColor = .secondaryLabelColor
        zoomLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let stack = NSStackView(views: [colorGroup, sizeControl, arrowPopup, dashControl, fillControl, textStylePopup, blurControl, smartToggle,
                                        cropGroup, resizeGroup, bgGroup, hint, spacer])
        stack.spacing = 14
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 14, bottom: 0, right: 14)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        let line = NSBox()
        line.boxType = .separator
        line.translatesAutoresizingMaskIntoConstraints = false
        addSubview(line)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            line.topAnchor.constraint(equalTo: topAnchor),
            line.leadingAnchor.constraint(equalTo: leadingAnchor),
            line.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    private func label(_ s: String) -> NSTextField {
        let l = NSTextField(labelWithString: s)
        l.textColor = .secondaryLabelColor
        l.font = .systemFont(ofSize: 12)
        return l
    }

    /// Shows the controls for the selected shape, or for the current tool when nothing is selected.
    func refresh() {
        guard let canvas else { return }
        let ctx = canvas.selected?.tool ?? canvas.tool
        let st = canvas.style
        colorGroup.isHidden = !ctx.usesColor
        sizeControl.isHidden = !ctx.usesSize
        fillControl.isHidden = !(ctx == .rect || ctx == .ellipse)
        arrowPopup.isHidden = ctx != .arrow
        dashControl.isHidden = ![.arrow, .line, .rect, .ellipse].contains(ctx) || (st.filled && (ctx == .rect || ctx == .ellipse))
        textStylePopup.isHidden = ctx != .text
        blurControl.isHidden = ctx != .pixelate
        smartToggle.isHidden = ctx != .highlight
        cropGroup.isHidden = ctx != .crop
        resizeGroup.isHidden = ctx != .resize
        windowBgPopup.isHidden = !canvas.canChangeWindowBackground
        let locked = canvas.isLocked
        for v in [colorGroup, sizeControl, arrowPopup, dashControl, fillControl, textStylePopup, blurControl, smartToggle, cropGroup, resizeGroup, bgGroup] as [NSView] {
            if locked { v.isHidden = true }
        }
        bgGroup.isHidden = ctx != .background

        swatches.forEach { $0.isOn = $0.swatch == st.color }
        colorName.isHidden = !Prefs.shared.annotateColorNames
        colorName.stringValue = Palette.name(of: st.color)
        sizeControl.selectedSegment = st.size
        arrowPopup.selectItem(at: st.arrow)
        dashControl.selectedSegment = st.dash
        fillControl.selectedSegment = st.filled ? 1 : 0
        textStylePopup.selectItem(at: min(max(st.textStyle, 0), Palette.textStyles.count - 1))
        blurControl.selectedSegment = st.blackOut ? 2 : st.blur ? 1 : 0
        smartToggle.state = canvas.smartHighlight ? .on : .off
        aspectPopup.selectItem(at: CropAspect.allCases.firstIndex(of: canvas.cropAspect) ?? 0)
        rebuildSavedColors()
        let outSize = canvas.state.outputSize ?? canvas.contentSize
        widthField.stringValue = "\(Int(outSize.width.rounded()))"
        heightField.stringValue = "\(Int(outSize.height.rounded()))"
        resizeInfo.stringValue = canvas.state.outputSize == nil ? "" : "Resized"
        windowBgPopup.selectItem(at: canvas.state.windowBackground == .wallpaper ? 1 : canvas.state.windowBackground == .transparent ? 2 : 0)

        let bg = canvas.state.bg
        bgToggle.state = bg.enabled ? .on : .off
        bgSwatches.enumerated().forEach { $1.isOn = bg.enabled && bg.custom == nil && bg.image == nil && $0 == bg.preset }
        let stops = bg.stops
        startColor.color = stops.first ?? .white
        endColor.color = stops.last ?? .black
        rebuildSavedBackgrounds()
        rebuildBackgroundImages()
        // A picture is already kept, so "Save look" is for gradients only.
        saveBg.isEnabled = bg.image == nil
        padding.doubleValue = bg.padding
        radius.doubleValue = bg.radius
        shadowToggle.state = bg.shadow ? .on : .off

        switch ctx {
        case .select: hint.stringValue = canvas.selected == nil ? "Click a shape to select it. Del removes, ⌘D duplicates." : ""
        case _ where locked: hint.stringValue = "Canvas locked. Drag to pan, click the lock to edit again."
        case .crop: hint.stringValue = "Drag to crop, pull the handles to adjust, ↩ to apply"
        case .spotlight: hint.stringValue = "Drag to light up an area, the rest goes dark"
        case .pencil: hint.stringValue = ""
        default: hint.stringValue = ""
        }
    }

    private func pickColor(_ c: NSColor) {
        canvas?.applyStyle(key: "color") { $0.color = c }
        refresh()
    }

    @objc private func customColorChanged() {
        SavedStyles.addColor(Palette.hexValue(of: customColor.color))
        pickColor(customColor.color)
    }

    /// Colours picked before, next to the fixed palette. Right-click removes one.
    private func rebuildSavedColors() {
        savedColorStack.arrangedSubviews.forEach { savedColorStack.removeArrangedSubview($0); $0.removeFromSuperview() }
        let current = canvas?.style.color
        for hex in SavedStyles.colors() {
            let c = Palette.hex(hex)
            let s = SwatchButton { [weak self] in self?.pickColor(c) }
            s.swatch = c
            s.isOn = current == c
            s.toolTip = String(format: "Saved colour #%06X. Right-click to remove.", hex)
            let menu = NSMenu()
            menu.addItem(ClosureMenuItem(title: "Remove saved colour") { [weak self] in
                SavedStyles.removeColor(hex)
                self?.refresh()
            })
            s.menu = menu
            savedColorStack.addArrangedSubview(s)
        }
    }

    private func rebuildSavedBackgrounds() {
        savedBgStack.arrangedSubviews.forEach { savedBgStack.removeArrangedSubview($0); $0.removeFromSuperview() }
        let bg = canvas?.state.bg
        for (i, stops) in SavedStyles.backgrounds().enumerated() {
            let s = SwatchButton(size: 24) { [weak self] in
                self?.canvas?.updateBackground(key: "saved") { $0.custom = stops; $0.image = nil; $0.enabled = true }
                self?.refresh()
            }
            s.gradient = stops.map(Palette.hex)
            s.isOn = bg?.enabled == true && bg?.image == nil && bg?.custom == stops
            s.toolTip = "Saved background. Right-click to remove."
            let menu = NSMenu()
            menu.addItem(ClosureMenuItem(title: "Remove saved background") { [weak self] in
                SavedStyles.removeBackground(at: i)
                self?.refresh()
            })
            s.menu = menu
            savedBgStack.addArrangedSubview(s)
        }
    }

    @objc private func customBgChanged() {
        let stops = [Palette.hexValue(of: startColor.color), Palette.hexValue(of: endColor.color)]
        canvas?.updateBackground(key: "custom") { $0.custom = stops; $0.image = nil; $0.enabled = true }
        refresh()
    }

    /// One round thumbnail per stored picture. Right-click removes it.
    private func rebuildBackgroundImages() {
        imageBgStack.arrangedSubviews.forEach { imageBgStack.removeArrangedSubview($0); $0.removeFromSuperview() }
        let bg = canvas?.state.bg
        for url in BackgroundImages.list() {
            guard let picture = BackgroundImages.image(atPath: url.path) else { continue }
            let s = SwatchButton(size: 24) { [weak self] in
                self?.canvas?.updateBackground(key: "image") { $0.image = url.path; $0.enabled = true }
                self?.refresh()
            }
            s.picture = NSImage(cgImage: picture, size: NSSize(width: picture.width, height: picture.height))
            s.isOn = bg?.enabled == true && bg?.image == url.path
            s.toolTip = "\(url.lastPathComponent). Right-click to remove."
            let menu = NSMenu()
            menu.addItem(ClosureMenuItem(title: "Remove picture") { [weak self] in
                BackgroundImages.remove(url)
                self?.canvas?.needsDisplay = true
                self?.refresh()
            })
            s.menu = menu
            imageBgStack.addArrangedSubview(s)
        }
    }

    @objc private func pickBackgroundImage() {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.message = "Choose a picture for the background"
        panel.beginSheetModal(for: window) { [weak self] resp in
            guard resp == .OK, let url = panel.url else { return }
            MainActor.assumeIsolated {
                guard let stored = BackgroundImages.add(url) else {
                    Toast.show("Can't use \(url.lastPathComponent) as a background")
                    return
                }
                self?.canvas?.updateBackground(key: "image") { $0.image = stored.path; $0.enabled = true }
                self?.refresh()
            }
        }
    }

    @objc private func saveBackground() {
        guard let bg = canvas?.state.bg else { return }
        SavedStyles.addBackground(bg.stops.map(Palette.hexValue))
        refresh()
    }

    @objc private func windowBgChanged() {
        let i = windowBgPopup.indexOfSelectedItem
        canvas?.setWindowBackground(i == 0 ? nil : i == 1 ? .wallpaper : .transparent)
        refresh()
    }

    @objc private func textStyleChanged() {
        let i = textStylePopup.indexOfSelectedItem
        canvas?.applyStyle(key: "text") { $0.textStyle = i }
        refresh()
    }

    @objc private func smartChanged() { canvas?.smartHighlight = smartToggle.state == .on }

    @objc private func aspectChanged() {
        canvas?.setCropAspect(CropAspect.allCases[aspectPopup.indexOfSelectedItem])
    }

    @objc private func sizeFieldChanged(_ sender: NSTextField) {
        guard let canvas else { return }
        let base = canvas.contentSize
        let current = canvas.state.outputSize ?? base
        let axis: ResizeMath.Axis = sender === widthField ? .width : .height
        let next = ResizeMath.linked(axis, value: sender.integerValue, base: base, lock: lockRatio.state == .on, current: current)
        canvas.setOutputSize(next == base ? nil : next)
        refresh()
    }

    @objc private func segmentChanged(_ sender: NSSegmentedControl) {
        let i = sender.selectedSegment
        switch sender {
        case sizeControl: canvas?.applyStyle(key: "size") { $0.size = i }
        case fillControl: canvas?.applyStyle(key: "fill") { $0.filled = i == 1 }
        case dashControl: canvas?.applyStyle(key: "dash") { $0.dash = i }
        default: canvas?.applyStyle(key: "blur") { $0.blur = i == 1; $0.blackOut = i == 2 }
        }
        refresh()
    }

    @objc private func arrowChanged() {
        let i = arrowPopup.indexOfSelectedItem
        canvas?.applyStyle(key: "arrow") { $0.arrow = i }
        refresh()
    }

    @objc private func bgChanged(_ sender: NSControl) {
        switch sender {
        case bgToggle: canvas?.updateBackground(key: "enable") { $0.enabled = bgToggle.state == .on }
        case shadowToggle: canvas?.updateBackground(key: "shadow") { $0.shadow = shadowToggle.state == .on }
        case padding: canvas?.updateBackground(key: "padding") { $0.padding = padding.doubleValue.rounded() }
        default: canvas?.updateBackground(key: "radius") { $0.radius = radius.doubleValue.rounded() }
        }
    }
}
