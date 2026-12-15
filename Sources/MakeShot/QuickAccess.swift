import AppKit
import UniformTypeIdentifiers

/// Floating cards in a bottom corner after each capture.
/// Hover for actions, drag the card into any app, double-click to annotate.
@MainActor
final class QuickAccess {
    static let shared = QuickAccess()
    private var cards: [QuickCard] = []

    /// Card for a screen recording; `poster` is its first frame.
    func showVideo(_ url: URL, poster: Shot) {
        show(poster, file: url, video: true)
    }

    func show(_ shot: Shot, file: URL?, video: Bool = false) {
        let card = QuickCard(shot: shot, file: file, video: video)
        card.onClose = { [weak self, weak card] in
            guard let self, let card else { return }
            card.orderOut(nil)
            self.cards.removeAll { $0 === card }
            self.layout()
        }
        if hidden { hidden = false; cards.forEach { $0.orderFrontRegardless() } }
        cards.insert(card, at: 0)
        layout()
        card.orderFrontRegardless()
        let seconds = Prefs.shared.qaAutoClose
        if seconds > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(seconds)) { [weak card] in card?.autoClose() }
        }
    }

    private var hidden = false

    private func layout() {
        let screens = NSScreen.screens
        let idx = QuickAccessLayout.screenIndex(frames: screens.map(\.frame), mouse: NSEvent.mouseLocation,
                                                followCursor: Prefs.shared.qaActiveScreen)
        let screen = screens.indices.contains(idx) ? screens[idx] : NSScreen.main!
        let sizes = cards.map { $0.frame.size }
        let origins = QuickAccessLayout.origins(sizes: sizes, in: screen.visibleFrame,
                                                left: Prefs.shared.qaLeft, top: Prefs.shared.qaTop)
        for (card, origin) in zip(cards, origins) {
            card.setFrame(NSRect(origin: origin, size: card.frame.size), display: true, animate: true)
        }
    }

    var hasCards: Bool { !cards.isEmpty }

    /// Hide or show all cards without closing them.
    func toggleHidden() {
        guard hasCards else { return }
        hidden.toggle()
        cards.forEach { hidden ? $0.orderOut(nil) : $0.orderFrontRegardless() }
    }

    func closeAll() {
        for card in cards { card.orderOut(nil) }
        cards.removeAll()
        hidden = false
    }

    /// Saves every card to the save folder, then closes them.
    func saveAll() {
        guard hasCards else { return }
        let saved = cards.filter { $0.saveToFolder() }.count
        Toast.show(saved == cards.count ? "Saved \(saved)" : "Saved \(saved) of \(cards.count)")
        closeAll()
    }
}

@MainActor
final class QuickCard: NSPanel {
    var onClose: (() -> Void)?
    private(set) var shot: Shot
    private var file: URL?
    private let thumb: CardView
    let isVideo: Bool

    init(shot: Shot, file: URL?, video: Bool = false) {
        self.shot = shot
        self.file = file
        isVideo = video
        let size = QuickCard.size(for: shot)
        thumb = CardView(frame: NSRect(origin: .zero, size: size), video: video)
        super.init(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        level = .floating
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        thumb.card = self
        thumb.image = Output.nsImage(shot)
        contentView = thumb
    }

    private static func size(for shot: Shot) -> NSSize {
        QuickAccessLayout.cardSize(aspect: shot.pointSize.height / max(shot.pointSize.width, 1), scale: Prefs.shared.qaScale)
    }

    override var canBecomeKey: Bool { true }

    func fileForDrag() -> URL? {
        if let file, FileManager.default.fileExists(atPath: file.path) { return file }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(Output.fileName(for: shot))
        file = Output.save(shot, to: tmp)
        return file
    }

    /// Timer ended: with "Save and close" a card that is not saved yet is written to the folder first.
    func autoClose() {
        if Prefs.shared.qaAutoCloseAction == .saveAndClose, !isVideo, file == nil {
            if let saved = Output.save(shot) { file = saved; Toast.show("Saved \(saved.lastPathComponent)") }
        }
        onClose?()
    }

    func copy() {
        if isVideo, let file {
            // Apps like Slack and Finder take the file itself from the clipboard.
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects([file as NSURL])
            Toast.show("Copied video file")
        } else {
            Output.copy(shot, file: file, mode: Prefs.shared.copyMode)
            Toast.show("Copied")
        }
        onClose?()
    }

    func saveAs() {
        Focus.take()
        if isVideo, let file {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [file.pathExtension == "gif" ? .gif : .mpeg4Movie]
            panel.nameFieldStringValue = file.lastPathComponent
            panel.directoryURL = Output.folder
            guard panel.runModal() == .OK, let url = panel.url else { return }
            try? FileManager.default.removeItem(at: url)
            if (try? FileManager.default.copyItem(at: file, to: url)) != nil { Toast.show("Saved"); onClose?() }
            else { Toast.show("Save failed") }
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png, .jpeg, .heic]
        panel.nameFieldStringValue = file?.lastPathComponent ?? Output.fileName(for: shot)
        panel.directoryURL = Output.folder
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if Output.save(shot, to: url) != nil { Toast.show("Saved"); onClose?() }
    }

    /// Writes the card to the save folder. Returns false when it failed.
    func saveToFolder() -> Bool {
        if isVideo, let file {
            let target = Output.uniqueURL(Output.folder.appendingPathComponent(file.lastPathComponent))
            return (try? FileManager.default.copyItem(at: file, to: target)) != nil
        }
        return Output.save(shot) != nil
    }

    func pin() { PinWindow.pin(shot); onClose?() }

    func sendToSlack() {
        guard let url = fileForDrag() else { return }
        SlackSendWindow.show(file: url) { [weak self] in
            if Prefs.shared.qaCloseAfterSend { self?.onClose?() }
        }
    }

    /// Classic macOS share menu (AirDrop, Mail, Messages, Notes and apps with a share extension).
    func share(from view: NSView) {
        guard let url = fileForDrag() else { return }
        NSSharingServicePicker(items: [url]).show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
    }

    /// Converts the recording to a GIF next to it and shows the GIF as a new card.
    func exportGIF() {
        guard let file else { return }
        Toast.show("Making GIF…")
        let poster = shot
        Task { @MainActor in
            if let gif = await VideoTools.gif(from: file, settings: Prefs.shared.gifSettings) {
                if Prefs.shared.keepHistory { History.shared.add(gif, video: true) }
                QuickAccess.shared.show(poster, file: gif, video: true)
                Toast.show("GIF ready")
            } else {
                Toast.show("GIF export failed")
            }
        }
    }

    func open() {
        if let file { NSWorkspace.shared.open(file) }
    }

    func annotate() {
        if isVideo, let file { VideoEditorController.open(file); return }
        Annotator.open(shot) { [weak self] edited in
            guard let self else { return }
            self.shot = edited
            // Keep the saved file and the clipboard in step with the edited image.
            if let file = self.file { Output.save(edited, to: file) }
            Output.copy(edited)
            self.thumb.image = Output.nsImage(edited)
            self.thumb.needsDisplay = true
        }
    }

    func showInFinder() {
        guard let file else { return }
        NSWorkspace.shared.activateFileViewerSelecting([file])
    }
}

final class CardView: NSView, NSDraggingSource {
    weak var card: QuickCard?
    var image: NSImage?
    // Internal so previews and tests can show the buttons.
    var hovering = false { didSet { buttons.forEach { $0.isHidden = !hovering }; needsDisplay = true } }
    private var buttons: [NSButton] = []
    private var downEvent: NSEvent?

    private let isVideo: Bool

    init(frame: NSRect, video: Bool = false) {
        isVideo = video
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = true
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self))
        let d: CGFloat = 28, m: CGFloat = 7
        let close = makeButton("xmark", tip: "Close") { [weak self] in self?.card?.onClose?() }
        close.frame = NSRect(x: m, y: frame.height - d - m, width: d, height: d)
        let pin = video
            ? makeButton("photo.stack", tip: "Export GIF") { [weak self] in self?.card?.exportGIF() }
            : makeButton("pin.fill", tip: "Pin") { [weak self] in self?.card?.pin() }
        pin.frame = NSRect(x: frame.width - d - m, y: frame.height - d - m, width: d, height: d)
        let edit = video
            ? makeButton("scissors", tip: "Edit video") { [weak self] in self?.card?.annotate() }
            : makeButton("pencil.tip", tip: "Annotate") { [weak self] in self?.card?.annotate() }
        edit.frame = NSRect(x: frame.width - d - m, y: m, width: d, height: d)
        let finder = makeButton("folder.fill", tip: "Show in Finder") { [weak self] in self?.card?.showInFinder() }
        finder.frame = NSRect(x: m, y: m, width: d, height: d)
        // Middle row: round icon buttons with tooltips, so the screenshot stays visible.
        let copy = makeButton("doc.on.doc", tip: "Copy", size: 15) { [weak self] in self?.card?.copy() }
        let save = makeButton("square.and.arrow.down", tip: "Save as…", size: 15) { [weak self] in self?.card?.saveAs() }
        let share = makeButton("square.and.arrow.up", tip: "Share…", size: 15) {}
        (share as? ActionButton)?.onClickWithSender = { [weak self] sender in self?.card?.share(from: sender) }
        let slack = makeButton("paperplane", tip: "Send to Slack…", size: 15) { [weak self] in self?.card?.sendToSlack() }
        let big: CGFloat = 38, gap: CGFloat = 10
        let row = [save, copy, share, slack]
        let rowWidth = CGFloat(row.count) * big + CGFloat(row.count - 1) * gap
        for (i, b) in row.enumerated() {
            b.frame = NSRect(x: frame.midX - rowWidth / 2 + CGFloat(i) * (big + gap), y: frame.midY - big / 2, width: big, height: big)
            b.layer?.cornerRadius = big / 2
        }
        buttons = [close, pin, edit, finder, save, copy, share, slack]
        buttons.forEach { $0.isHidden = true; addSubview($0) }
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Solid white chip with a dark symbol, so it stays readable on any screenshot (light, dark or busy).
    private func chip(_ b: NSButton, radius: CGFloat) {
        b.isBordered = false
        b.wantsLayer = true
        b.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.96).cgColor
        b.layer?.cornerRadius = radius
        b.layer?.shadowColor = NSColor.black.cgColor
        b.layer?.shadowOpacity = 0.35
        b.layer?.shadowRadius = 3
        b.layer?.shadowOffset = CGSize(width: 0, height: -1)
        b.contentTintColor = NSColor(white: 0.1, alpha: 1)
    }

    private func makeButton(_ symbol: String, tip: String, size: CGFloat = 12, action: @escaping () -> Void) -> NSButton {
        let b = ActionButton(action: action)
        b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)?
            .withSymbolConfiguration(.init(pointSize: size, weight: .semibold))
        b.imagePosition = .imageOnly
        b.toolTip = tip
        b.showsHandCursor = true
        chip(b, radius: 14)
        return b
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
        if let image {
            let s = image.size
            let fit = min(bounds.width / s.width, bounds.height / s.height)
            let r = NSRect(x: bounds.midX - s.width * fit / 2, y: bounds.midY - s.height * fit / 2,
                           width: s.width * fit, height: s.height * fit)
            image.draw(in: r)
        }
        if isVideo && !hovering, let play = NSImage(systemSymbolName: "play.circle.fill", accessibilityDescription: "Video")?
            .withSymbolConfiguration(.init(pointSize: 34, weight: .regular).applying(.init(paletteColors: [.white, .black.withAlphaComponent(0.45)]))) {
            let size = play.size
            play.draw(in: NSRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2, width: size.width, height: size.height))
        }
        if hovering {
            NSColor.black.withAlphaComponent(0.45).setFill()
            bounds.fill(using: .sourceOver)
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let card else { return }
        let m = NSMenu()
        m.addItem(ClosureMenuItem(title: "Copy") { card.copy() })
        m.addItem(ClosureMenuItem(title: "Save as…") { card.saveAs() })
        m.addItem(ClosureMenuItem(title: "Send to Slack…") { card.sendToSlack() })
        if !card.isVideo {
            m.addItem(ClosureMenuItem(title: "Create GitHub Issue…") { IssueWindow.show(shot: card.shot) })
            m.addItem(ClosureMenuItem(title: "Print…") { Printing.print(card.shot) })
            m.addItem(ClosureMenuItem(title: "Pin") { card.pin() })
            m.addItem(ClosureMenuItem(title: "Annotate") { card.annotate() })
        }
        m.addItem(.separator())
        m.addItem(ClosureMenuItem(title: "Show in Finder") { card.showInFinder() })
        m.addItem(ClosureMenuItem(title: "Close") { card.onClose?() })
        NSMenu.popUpContextMenu(m, with: event, for: self)
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }

    override func mouseDown(with event: NSEvent) {
        downEvent = event
        if event.clickCount == 2 { card?.annotate() }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let down = downEvent, let url = card?.fileForDrag() else { return }
        downEvent = nil
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        item.setDraggingFrame(bounds, contents: image)
        beginDraggingSession(with: [item], event: down, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        if operation != [], Prefs.shared.qaCloseAfterDrag { card?.onClose?() }
    }
}

/// NSButton with a closure, so the cards need no target/selector plumbing.
final class ActionButton: NSButton {
    /// Hand cursor over the button, used on the Quick Access cards.
    var showsHandCursor = false
    override func resetCursorRects() {
        if showsHandCursor { addCursorRect(bounds, cursor: .pointingHand) } else { super.resetCursorRects() }
    }

    private let handler: () -> Void
    init(action: @escaping () -> Void) {
        handler = action
        super.init(frame: .zero)
        target = self
        self.action = #selector(fire)
    }
    required init?(coder: NSCoder) { fatalError() }
    /// For actions that need the button itself, such as anchoring a share menu.
    var onClickWithSender: ((NSButton) -> Void)?
    @objc private func fire() {
        handler()
        onClickWithSender?(self)
    }
}
