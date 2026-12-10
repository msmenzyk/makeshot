import AppKit

/// A screenshot that floats above all windows. Drag to move, scroll to zoom,
/// double-click or Esc to close, ⌘C to copy.
@MainActor
final class PinWindow: NSPanel {
    private static var open: [PinWindow] = []
    private let shot: Shot
    private let baseSize: NSSize
    private var zoom: CGFloat = 1

    static func pin(_ shot: Shot) {
        let w = PinWindow(shot: shot)
        open.append(w)
        w.makeKeyAndOrderFront(nil)
    }

    private init(shot: Shot) {
        self.shot = shot
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main!
        var size = shot.pointSize
        let maxW = screen.visibleFrame.width * 0.6, maxH = screen.visibleFrame.height * 0.6
        let fit = min(1, maxW / size.width, maxH / size.height)
        size = NSSize(width: size.width * fit, height: size.height * fit)
        baseSize = size
        let frame = NSRect(x: screen.visibleFrame.midX - size.width / 2, y: screen.visibleFrame.midY - size.height / 2,
                           width: size.width, height: size.height)
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .floating
        isMovableByWindowBackground = true
        hasShadow = true
        isOpaque = false
        backgroundColor = .clear
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let iv = PinImageView(frame: NSRect(origin: .zero, size: size))
        iv.image = Output.nsImage(shot)
        iv.imageScaling = .scaleProportionallyUpOrDown
        iv.autoresizingMask = [.width, .height]
        iv.wantsLayer = true
        iv.layer?.borderColor = NSColor.white.withAlphaComponent(0.4).cgColor
        iv.layer?.borderWidth = 1
        iv.onDoubleClick = { [weak self] in self?.closePin() }
        contentView = iv
    }

    override var canBecomeKey: Bool { true }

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
        zoom = max(0.2, min(4, zoom * (1 + event.scrollingDeltaY * 0.01)))
        let newSize = NSSize(width: baseSize.width * zoom, height: baseSize.height * zoom)
        let f = frame
        setFrame(NSRect(x: f.midX - newSize.width / 2, y: f.midY - newSize.height / 2, width: newSize.width, height: newSize.height),
                 display: true)
    }
}

final class PinImageView: NSImageView {
    var onDoubleClick: (() -> Void)?
    override var mouseDownCanMoveWindow: Bool { true }
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { onDoubleClick?(); return }
        window?.performDrag(with: event)
    }
}
