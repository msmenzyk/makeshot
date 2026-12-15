import AppKit
import UniformTypeIdentifiers

/// A screenshot that floats above all windows. Drag to move, mouse wheel to zoom, two finger scroll
/// (trackpad) or ⌥ scroll for opacity, right-click for options, middle click, double-click or Esc to close,
/// ⌘C to copy. Lock makes it click-through, the Drag Me handle drags the image into other apps.
@MainActor
final class PinWindow: NSPanel {
    private static var open: [PinWindow] = []
    private(set) var shot: Shot
    private let baseSize: NSSize
    private var zoom: CGFloat = 1
    private let imageView: PinImageView
    private(set) var locked = false

    static func pin(_ shot: Shot) {
        let w = PinWindow(shot: shot)
        open.append(w)
        w.makeKeyAndOrderFront(nil)
    }

    static var hasPins: Bool { !open.isEmpty }

    /// Hides every pin when any is visible, otherwise shows them again. Returns true when pins are now visible.
    @discardableResult
    static func toggleVisibility() -> Bool {
        let show = !open.contains { $0.isVisible }
        for w in open { show ? w.orderFrontRegardless() : w.orderOut(nil) }
        return show
    }

    static var hasLockedPins: Bool { open.contains { $0.locked } }

    /// Locked pins are click-through, so this is the way back (menu bar item or hotkey).
    static func unlockAll() {
        for w in open where w.locked { w.setLocked(false) }
    }

    static func closeAll() {
        for w in open { w.closePin() }
    }

    init(shot: Shot) {
        self.shot = shot
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main!
        var size = shot.pointSize
        let maxW = screen.visibleFrame.width * 0.6, maxH = screen.visibleFrame.height * 0.6
        let fit = min(1, maxW / size.width, maxH / size.height)
        size = NSSize(width: size.width * fit, height: size.height * fit)
        baseSize = size
        let frame = NSRect(x: screen.visibleFrame.midX - size.width / 2, y: screen.visibleFrame.midY - size.height / 2,
                           width: size.width, height: size.height)
        imageView = PinImageView(frame: NSRect(origin: .zero, size: size))
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .floating
        isMovableByWindowBackground = true
        isOpaque = false
        backgroundColor = .clear
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        imageView.image = Output.nsImage(shot)
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.autoresizingMask = [.width, .height]
        imageView.wantsLayer = true
        imageView.onDoubleClick = { [weak self] in self?.closePin() }
        imageView.menuProvider = { [weak self] in self?.optionsMenu() }
        imageView.canDrag = { [weak self] in self?.locked == false }
        imageView.onMiddleClick = { [weak self] in self?.closePin() }
        imageView.dragFile = { [weak self] in self?.fileForDrag() }
        contentView = imageView
        applyStyle()
    }

    override var canBecomeKey: Bool { true }

    /// Rounded corners, border, shadow and opacity from the shared pin settings.
    func applyStyle() {
        let p = Prefs.shared
        imageView.layer?.cornerRadius = p.pinRounded ? 8 : 0
        imageView.layer?.masksToBounds = true
        imageView.layer?.borderWidth = p.pinBorder ? 1 : 0
        imageView.layer?.borderColor = NSColor.white.withAlphaComponent(0.45).cgColor
        hasShadow = p.pinShadow
        alphaValue = CGFloat(p.pinOpacity)
        invalidateShadow()
    }

    private func restyleAll() { PinWindow.open.forEach { $0.applyStyle() } }

    func closePin() {
        orderOut(nil)
        PinWindow.open.removeAll { $0 === self }
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { closePin(); return }
        if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers == "c" {
            Output.copy(shot); Toast.show("Copied to clipboard"); return
        }
        super.keyDown(with: event)
    }

    override func scrollWheel(with event: NSEvent) {
        // Two finger scroll on a trackpad (or ⌥ scroll) changes opacity. A mouse wheel zooms, and so does ⇧ on a trackpad.
        let trackpad = event.hasPreciseScrollingDeltas && !event.modifierFlags.contains(.shift)
        if trackpad || event.modifierFlags.contains(.option) {
            let p = Prefs.shared
            p.pinOpacity = PinOpacity.after(scroll: event.scrollingDeltaY, from: p.pinOpacity)
            restyleAll()
            return
        }
        zoom = max(0.2, min(4, zoom * (1 + event.scrollingDeltaY * 0.01)))
        let newSize = NSSize(width: baseSize.width * zoom, height: baseSize.height * zoom)
        let f = frame
        setFrame(NSRect(x: f.midX - newSize.width / 2, y: f.midY - newSize.height / 2, width: newSize.width, height: newSize.height),
                 display: true)
    }

    // MARK: Right-click menu

    func optionsMenu() -> NSMenu {
        let p = Prefs.shared
        let m = NSMenu()
        func add(_ title: String, _ symbol: String?, on: Bool? = nil, _ action: @escaping () -> Void) {
            let i = ClosureMenuItem(title: title, action: action)
            if let symbol { i.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
            if let on { i.state = on ? .on : .off }
            m.addItem(i)
        }
        add("Copy", "doc.on.doc") { [weak self] in guard let self else { return }; Output.copy(self.shot); Toast.show("Copied to clipboard") }
        add("Save", "square.and.arrow.down.on.square") { [weak self] in
            guard let self, let url = Output.save(self.shot) else { return }
            Toast.show("Saved \(url.lastPathComponent)")
        }
        add("Save as…", "square.and.arrow.down") { [weak self] in self?.saveAs() }
        add("Copy Text (OCR)", "text.viewfinder") { [weak self] in self?.copyText() }
        add("Annotate", "pencil.tip") { [weak self] in
            guard let self else { return }
            Annotator.open(self.shot) { [weak self] edited in
                self?.shot = edited
                self?.imageView.image = Output.nsImage(edited)
            }
        }
        m.addItem(.separator())
        add("Rounded corners", nil, on: p.pinRounded) { [weak self] in p.pinRounded.toggle(); self?.restyleAll() }
        add("Border", nil, on: p.pinBorder) { [weak self] in p.pinBorder.toggle(); self?.restyleAll() }
        add("Shadow", nil, on: p.pinShadow) { [weak self] in p.pinShadow.toggle(); self?.restyleAll() }
        let opacity = NSMenuItem(title: "Opacity", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for v in [1.0, 0.75, 0.5, 0.25] {
            let i = ClosureMenuItem(title: "\(Int(v * 100))%") { [weak self] in p.pinOpacity = v; self?.restyleAll() }
            i.state = abs(p.pinOpacity - v) < 0.01 ? .on : .off
            sub.addItem(i)
        }
        opacity.submenu = sub
        m.addItem(opacity)
        add("Lock (click-through)", locked ? "lock.fill" : "lock.open", on: locked) { [weak self] in
            guard let self else { return }
            self.setLocked(!self.locked)
            if self.locked { Toast.show("Pin locked. Use Unlock Pins in the menu bar to change it.") }
        }
        m.addItem(.separator())
        add("Close", "xmark") { [weak self] in self?.closePin() }
        return m
    }

    /// A locked pin ignores the mouse completely, so clicks reach the window below it.
    func setLocked(_ on: Bool) {
        locked = on
        isMovableByWindowBackground = !on
        ignoresMouseEvents = on
        imageView.setHandleVisible(false)
    }

    private var dragURL: URL?

    /// File for the Drag Me handle: a temporary copy of the pinned image.
    private func fileForDrag() -> URL? {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(Output.fileName(for: shot))
        dragURL = Output.save(shot, to: tmp)
        return dragURL
    }

    /// Recognises the text in the pinned image and copies it, like the Capture Text command.
    private func copyText() {
        let image = shot.image
        Task { @MainActor in
            guard let lines = await OCR.recognizeLines(image, language: Prefs.shared.ocrLanguage) else {
                Toast.show("Text recognition failed")
                return
            }
            let prefs = Prefs.shared
            var text = OCR.join(lines, keepLineBreaks: prefs.ocrKeepLineBreaks)
            guard !text.isEmpty else { Toast.show("No text found"); return }
            if prefs.ocrDetectLinks { text = OCR.fixLinks(text) }
            Output.copy(text: text)
            Toast.show("Copied \(text.count) characters")
        }
    }

    private func saveAs() {
        Focus.take()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png, .jpeg]
        panel.nameFieldStringValue = Output.fileName(for: shot)
        panel.directoryURL = Output.folder
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if Output.save(shot, to: url) != nil { Toast.show("Saved") }
    }
}

/// Menu item that runs a closure, so menus need no target/selector plumbing.
final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void
    init(title: String, action: @escaping () -> Void) {
        handler = action
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func fire() { handler() }
}

final class PinImageView: NSImageView, NSDraggingSource {
    var onDoubleClick: (() -> Void)?
    var onMiddleClick: (() -> Void)?
    var menuProvider: (() -> NSMenu?)?
    var canDrag: (() -> Bool)?
    var dragFile: (() -> URL?)?
    override var mouseDownCanMoveWindow: Bool { canDrag?() ?? true }

    private let handle = NSButton()
    private var handleDown: NSEvent?

    override init(frame: NSRect) {
        super.init(frame: frame)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self))
        handle.title = "Drag Me"
        handle.image = NSImage(systemSymbolName: "arrow.up.and.down.and.arrow.left.and.right", accessibilityDescription: "Drag Me")?
            .withSymbolConfiguration(.init(pointSize: 10, weight: .semibold))
        handle.imagePosition = .imageLeading
        handle.font = .systemFont(ofSize: 11, weight: .semibold)
        handle.isBordered = false
        handle.wantsLayer = true
        handle.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.96).cgColor
        handle.layer?.cornerRadius = 11
        handle.contentTintColor = NSColor(white: 0.1, alpha: 1)
        handle.sizeToFit()
        handle.frame.size = NSSize(width: handle.frame.width + 14, height: 22)
        handle.isHidden = true
        handle.autoresizingMask = [.minXMargin, .maxXMargin, .maxYMargin]
        addSubview(handle)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        handle.frame.origin = NSPoint(x: bounds.midX - handle.frame.width / 2, y: 8)
    }

    func setHandleVisible(_ on: Bool) { handle.isHidden = !on }

    override func mouseEntered(with event: NSEvent) { setHandleVisible(canDrag?() ?? true) }
    override func mouseExited(with event: NSEvent) { setHandleVisible(false) }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { onDoubleClick?(); return }
        if event.modifierFlags.contains(.control) { showMenu(event); return }
        if !handle.isHidden, handle.frame.contains(convert(event.locationInWindow, from: nil)) {
            handleDown = event
            return
        }
        if canDrag?() ?? true { window?.performDrag(with: event) }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let down = handleDown, let url = dragFile?() else { return }
        handleDown = nil
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        item.setDraggingFrame(bounds, contents: image)
        beginDraggingSession(with: [item], event: down, source: self)
    }

    override func mouseUp(with event: NSEvent) { handleDown = nil }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }

    override func otherMouseDown(with event: NSEvent) {
        if event.buttonNumber == 2 { onMiddleClick?() } else { super.otherMouseDown(with: event) }
    }

    override func rightMouseDown(with event: NSEvent) { showMenu(event) }

    private func showMenu(_ event: NSEvent) {
        guard let menu = menuProvider?() else { return }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }
}
