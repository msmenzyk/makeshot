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
        card.onResized = { [weak self] in self?.layout() }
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
        // A dot on the newest card, only when there is more than one card to tell apart.
        for (i, card) in cards.enumerated() { card.setNewest(i == 0 && cards.count > 1) }
    }

    /// Swipe down on a card: hide all cards until the next capture or the hide shortcut.
    func hideTemporarily() {
        guard hasCards, !hidden else { return }
        toggleHidden()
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
    /// The card size changed (rotate), so the stack must be laid out again.
    var onResized: (() -> Void)?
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

    func setNewest(_ on: Bool) { thumb.isNewest = on }

    func copy(keepOpen: Bool = false) {
        if isVideo, let file {
            // Apps like Slack and Finder take the file itself from the clipboard.
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects([file as NSURL])
            Toast.show("Video file copied to clipboard")
        } else {
            Output.copy(shot, file: file, mode: Prefs.shared.copyMode)
            Toast.show("Copied to clipboard")
        }
        if !keepOpen { onClose?() }
    }

    // MARK: Image edits from the right-click menu

    /// Replaces the image, resizes the card to the new shape and keeps the saved file in step.
    private func apply(_ image: CGImage?, scale: CGFloat? = nil) {
        guard let image else { Toast.show("Could not change the image"); return }
        shot = Shot(image: image, scale: scale ?? shot.scale, skipsBackground: shot.skipsBackground)
        if let file, FileManager.default.fileExists(atPath: file.path) { Output.save(shot, to: file) }
        let size = QuickCard.size(for: shot)
        thumb.frame = NSRect(origin: .zero, size: size)
        setContentSize(size)
        thumb.layoutButtons()
        thumb.image = Output.nsImage(shot)
        thumb.needsDisplay = true
        onResized?()
    }

    func rotate(clockwise: Bool = true) {
        apply(ShotProcessor.rotated(shot.image, quarterTurns: clockwise ? 1 : -1))
    }

    func flipHorizontally() { apply(ShotProcessor.flippedHorizontally(shot.image)) }

    var canScaleTo1x: Bool { !isVideo && shot.scale > 1 }

    func scaleTo1x() {
        guard canScaleTo1x else { return }
        apply(ShotProcessor.scaledTo1x(shot.image, scale: shot.scale), scale: 1)
    }

    func moveToTrash() {
        if let file, FileManager.default.fileExists(atPath: file.path) {
            guard (try? FileManager.default.trashItem(at: file, resultingItemURL: nil)) != nil else {
                Toast.show("Could not move to Trash")
                return
            }
            Toast.show("Moved to Trash")
        } else {
            Toast.show("Discarded")
        }
        onClose?()
    }

    func openInMail() {
        guard let url = fileForDrag() else { return }
        guard let service = NSSharingService(named: .composeEmail), service.canPerform(withItems: [url]) else {
            Toast.show("No mail app found")
            return
        }
        service.perform(withItems: [url])
    }

    func printImage() {
        guard !isVideo else { return }
        let view = NSImageView(frame: NSRect(origin: .zero, size: shot.pointSize))
        view.image = Output.nsImage(shot)
        view.imageScaling = .scaleProportionallyUpOrDown
        Focus.take()
        NSPrintOperation(view: view).run()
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
            if (try? FileManager.default.copyItem(at: file, to: url)) != nil { Toast.show("Saved \(url.lastPathComponent)"); onClose?() }
            else { Toast.show("Save failed") }
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png, .jpeg, .heic]
        panel.nameFieldStringValue = file?.lastPathComponent ?? Output.fileName(for: shot)
        panel.directoryURL = Output.folder
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if Output.save(shot, to: url) != nil { Toast.show("Saved \(url.lastPathComponent)"); onClose?() }
    }

    /// Writes the card to the save folder. Returns false when it failed.
    func saveToFolder() -> Bool {
        if isVideo, let file {
            let target = Output.uniqueURL(Output.folder.appendingPathComponent(file.lastPathComponent))
            return (try? FileManager.default.copyItem(at: file, to: target)) != nil
        }
        return Output.save(shot) != nil
    }

    func pin() { PinWindow.pin(shot); Toast.show("Pinned to the screen"); onClose?() }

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
        Annotator.open(shot, file: file) { [weak self] edited in
            guard let self else { return }
            self.shot = edited
            // Keep the saved file and the clipboard in step with the edited image.
            if let file = self.file { Output.save(edited, to: file) }
            Output.copy(edited)
            Toast.show("Copied to clipboard")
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
    var hovering = false { didSet { (buttons + [trashButton].compactMap { $0 }).forEach { $0.isHidden = !hovering }; needsDisplay = true } }
    private var buttons: [NSButton] = []
    private(set) var trashButton: NSButton?
    private var downEvent: NSEvent?
    private var swipe = SwipeDownTracker()
    /// Subtle dot on the newest card.
    var isNewest = false { didSet { needsDisplay = true } }

    private let isVideo: Bool

    init(frame: NSRect, video: Bool = false) {
        isVideo = video
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = true
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self))
        let close = makeButton("xmark", tip: "Close") { [weak self] in self?.card?.onClose?() }
        let pin = video
            ? makeButton("photo.stack", tip: "Export GIF") { [weak self] in self?.card?.exportGIF() }
            : makeButton("pin.fill", tip: "Pin") { [weak self] in self?.card?.pin() }
        let edit = video
            ? makeButton("scissors", tip: "Edit video") { [weak self] in self?.card?.annotate() }
            : makeButton("pencil.tip", tip: "Annotate") { [weak self] in self?.card?.annotate() }
        let finder = makeButton("folder.fill", tip: "Show in Finder") { [weak self] in self?.card?.showInFinder() }
        // Middle row: round icon buttons with tooltips, so the screenshot stays visible.
        let copy = makeButton("doc.on.doc", tip: "Copy", size: 15) { [weak self] in self?.card?.copy() }
        let save = makeButton("square.and.arrow.down", tip: "Save as…", size: 15) { [weak self] in self?.card?.saveAs() }
        let share = makeButton("square.and.arrow.up", tip: "Share…", size: 15) {}
        (share as? ActionButton)?.onClickWithSender = { [weak self] sender in self?.card?.share(from: sender) }
        let slack = makeButton("paperplane", tip: "Send to Slack…", size: 15) { [weak self] in self?.card?.sendToSlack() }
        buttons = [close, pin, edit, finder, save, copy, share, slack]
        // Next to Close, red so it is not hit by mistake. The file goes to the Trash, so it can be put back.
        let trash = makeButton("trash", tip: "Move to Trash") { [weak self] in self?.card?.moveToTrash() }
        trash.contentTintColor = .systemRed
        trashButton = trash
        (buttons + [trash]).forEach { $0.isHidden = true; addSubview($0) }
        layoutButtons()
    }

    /// Corner buttons and the middle row, placed for the current card size.
    func layoutButtons() {
        guard buttons.count == 8 else { return }
        let d: CGFloat = 28, m: CGFloat = 7
        let (close, pin, edit, finder) = (buttons[0], buttons[1], buttons[2], buttons[3])
        close.frame = NSRect(x: m, y: bounds.height - d - m, width: d, height: d)
        trashButton?.frame = NSRect(x: m + d + 6, y: bounds.height - d - m, width: d, height: d)
        pin.frame = NSRect(x: bounds.width - d - m, y: bounds.height - d - m, width: d, height: d)
        edit.frame = NSRect(x: bounds.width - d - m, y: m, width: d, height: d)
        finder.frame = NSRect(x: m, y: m, width: d, height: d)
        let big: CGFloat = 38, gap: CGFloat = 10
        let row = Array(buttons[4...])
        let rowWidth = CGFloat(row.count) * big + CGFloat(row.count - 1) * gap
        for (i, b) in row.enumerated() {
            b.frame = NSRect(x: bounds.midX - rowWidth / 2 + CGFloat(i) * (big + gap), y: bounds.midY - big / 2, width: big, height: big)
            b.layer?.cornerRadius = big / 2
        }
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
        if isNewest && !hovering {
            let r = NSRect(x: bounds.midX - 3, y: bounds.maxY - 12, width: 6, height: 6)
            NSColor.white.withAlphaComponent(0.85).setFill()
            NSBezierPath(ovalIn: r).fill()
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
        if !card.isVideo {
            m.addItem(.separator())
            m.addItem(ClosureMenuItem(title: "Rotate") { card.rotate() })
            m.addItem(ClosureMenuItem(title: "Flip Horizontally") { card.flipHorizontally() })
            if card.canScaleTo1x { m.addItem(ClosureMenuItem(title: "Scale Retina to 1x") { card.scaleTo1x() }) }
        }
        m.addItem(.separator())
        m.addItem(ClosureMenuItem(title: "Show in Finder") { card.showInFinder() })
        m.addItem(ClosureMenuItem(title: "Open in Mail") { card.openInMail() })
        m.addItem(ClosureMenuItem(title: "Move to Trash") { card.moveToTrash() })
        m.addItem(.separator())
        m.addItem(ClosureMenuItem(title: "Close") { card.onClose?() })
        m.addItem(ClosureMenuItem(title: "Close All") { QuickAccess.shared.closeAll() })
        NSMenu.popUpContextMenu(m, with: event, for: self)
    }

    // MARK: Hover shortcuts and swipe

    override var acceptsFirstResponder: Bool { true }

    override func mouseEntered(with event: NSEvent) {
        hovering = true
        // The card must be key to receive ⌘C, ⌘S, ⌘W and ⌘E while the mouse is over it.
        window?.makeKey()
        window?.makeFirstResponder(self)
    }

    override func mouseExited(with event: NSEvent) { hovering = false }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard hovering, let card, let action = CardShortcut.from(
            key: event.charactersIgnoringModifiers, command: event.modifierFlags.contains(.command),
            option: event.modifierFlags.contains(.option)) else { return false }
        switch action {
        case .copy(let keepOpen): card.copy(keepOpen: keepOpen)
        case .save: card.saveAs()
        case .close: card.onClose?()
        case .annotate: card.annotate()
        }
        return true
    }

    /// Two finger swipe down on the trackpad hides all cards for now.
    override func scrollWheel(with event: NSEvent) {
        guard event.hasPreciseScrollingDeltas else { return }
        let began = event.phase.contains(.began) || event.phase.contains(.mayBegin)
        if swipe.add(delta: event.scrollingDeltaY, inverted: event.isDirectionInvertedFromDevice, began: began) {
            QuickAccess.shared.hideTemporarily()
        }
    }

    /// The card is a panel in a background app, so it is often not the key window.
    /// Without this the first press only focuses the card and a drag needs a click first.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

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
