import AppKit
import UniformTypeIdentifiers

/// A screenshot that floats above all windows. Drag to move, scroll to zoom, ⌥ scroll for opacity,
/// right-click for options, double-click or Esc to close, ⌘C to copy.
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
            Output.copy(shot); Toast.show("Copied"); return
        }
        super.keyDown(with: event)
    }

    override func scrollWheel(with event: NSEvent) {
        if event.modifierFlags.contains(.option) {
            let p = Prefs.shared
            p.pinOpacity = max(0.15, min(1, p.pinOpacity + Double(event.scrollingDeltaY) * 0.01))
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
        add("Copy", "doc.on.doc") { [weak self] in guard let self else { return }; Output.copy(self.shot); Toast.show("Copied") }
        add("Save as…", "square.and.arrow.down") { [weak self] in self?.saveAs() }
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
        add("Lock position", locked ? "lock.fill" : "lock.open", on: locked) { [weak self] in
            guard let self else { return }
            self.locked.toggle()
            self.isMovableByWindowBackground = !self.locked
        }
        m.addItem(.separator())
        add("Close", "xmark") { [weak self] in self?.closePin() }
        return m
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

final class PinImageView: NSImageView {
    var onDoubleClick: (() -> Void)?
    var menuProvider: (() -> NSMenu?)?
    var canDrag: (() -> Bool)?
    override var mouseDownCanMoveWindow: Bool { canDrag?() ?? true }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { onDoubleClick?(); return }
        if event.modifierFlags.contains(.control) { showMenu(event); return }
        if canDrag?() ?? true { window?.performDrag(with: event) }
    }

    override func rightMouseDown(with event: NSEvent) { showMenu(event) }

    private func showMenu(_ event: NSEvent) {
        guard let menu = menuProvider?() else { return }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }
}
