import AppKit

enum SelectMode { case area, window }

struct Shot {
    let image: CGImage
    let scale: CGFloat // pixels per point, used to keep drag and pin sizes right
    var pointSize: NSSize { NSSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale) }
}

/// Freezes every screen, shows a dimmed overlay and lets the user pick an area or a window.
/// Space switches between area and window mode, Esc cancels.
@MainActor
final class SelectionController {
    private var windows: [OverlayWindow] = []
    private var completion: ((Shot?) -> Void)?
    private var pickCompletion: (((NSScreen, CGRect)?) -> Void)?
    private static var current: SelectionController?

    /// Last area the user selected (display and rectangle in display points, top-left origin).
    /// Capture Previous Area and the self-timer reuse it.
    static var lastArea: (display: CGDirectDisplayID, rect: CGRect)?

    /// Lets the user pick an area or a window and returns its rectangle instead of an image.
    /// The rectangle is in display points with a top-left origin, as ScreenCaptureKit expects.
    static func pickRect(completion: @escaping ((NSScreen, CGRect)?) -> Void) {
        guard current == nil else { return }
        let c = SelectionController()
        current = c
        c.pickCompletion = completion
        Task { @MainActor in
            await c.show(mode: .area, allowWindowMode: true)
        }
    }

    static func start(mode: SelectMode, allowWindowMode: Bool = true, completion: @escaping (Shot?) -> Void) {
        guard current == nil else { return }
        let c = SelectionController()
        current = c
        c.completion = completion
        Task { @MainActor in
            await c.show(mode: mode, allowWindowMode: allowWindowMode)
        }
    }

    private func show(mode: SelectMode, allowWindowMode: Bool) async {
        var frozen: [(NSScreen, CGImage)] = []
        let cursor = Prefs.shared.captureCursor
        for screen in NSScreen.screens {
            do {
                frozen.append((screen, try await Capture.screen(screen, cursor: cursor)))
            } catch {
                NSLog("SuperShot: screen capture failed: \(error)")
                Toast.show("Screen capture failed. Check Screen Recording permission.")
                finish(nil)
                return
            }
        }
        let windowList = Capture.visibleWindows()
        for (screen, image) in frozen {
            let w = OverlayWindow(screen: screen, frozen: image, mode: mode, allowWindowMode: allowWindowMode, windows: windowList)
            w.onFinish = { [weak self] shot in self?.finish(shot) }
            w.onAreaChosen = { r in
                SelectionController.lastArea = (Capture.displayID(of: screen),
                                                CGRect(x: r.minX, y: screen.frame.height - r.maxY, width: r.width, height: r.height))
            }
            if pickCompletion != nil {
                w.view.picksRect = true
                w.onPick = { [weak self] r in
                    let rect = CGRect(x: r.minX, y: screen.frame.height - r.maxY, width: r.width, height: r.height)
                    self?.finishPick((screen, rect.intersection(CGRect(origin: .zero, size: screen.frame.size))))
                }
            }
            w.onModeChange = { [weak self] m in self?.windows.forEach { $0.view.mode = m } }
            windows.append(w)
        }
        NSApp.activate(ignoringOtherApps: true)
        for w in windows { w.orderFrontRegardless() }
        let mouse = NSEvent.mouseLocation
        (windows.first { $0.frame.contains(mouse) } ?? windows.first)?.makeKey()
    }

    private func finishPick(_ result: (NSScreen, CGRect)?) {
        let done = pickCompletion
        pickCompletion = nil
        finish(nil)
        done?(result)
    }

    private func finish(_ shot: Shot?) {
        if pickCompletion != nil { finishPick(nil); return }
        windows.forEach { $0.orderOut(nil) }
        windows.removeAll()
        let done = completion
        completion = nil
        SelectionController.current = nil
        done?(shot)
    }
}

final class OverlayWindow: NSWindow {
    let view: OverlayView
    var onFinish: ((Shot?) -> Void)?
    var onModeChange: ((SelectMode) -> Void)?
    var onPick: ((NSRect) -> Void)?
    var onAreaChosen: ((NSRect) -> Void)?

    init(screen: NSScreen, frozen: CGImage, mode: SelectMode, allowWindowMode: Bool, windows: [(id: CGWindowID, frame: NSRect)]) {
        view = OverlayView(frame: NSRect(origin: .zero, size: screen.frame.size))
        super.init(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        level = .screenSaver
        isOpaque = true
        hasShadow = false
        ignoresMouseEvents = false
        acceptsMouseMovedEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        setFrame(screen.frame, display: false)
        view.frozen = frozen
        view.scale = screen.backingScaleFactor
        view.screenOrigin = screen.frame.origin
        view.mode = mode
        view.allowWindowMode = allowWindowMode
        view.windows = windows
        view.owner = self
        contentView = view
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class OverlayView: NSView {
    var frozen: CGImage!
    var scale: CGFloat = 2
    var screenOrigin: NSPoint = .zero
    var mode: SelectMode = .area { didSet { needsDisplay = true } }
    var allowWindowMode = true
    var picksRect = false
    var windows: [(id: CGWindowID, frame: NSRect)] = []
    weak var owner: OverlayWindow?

    var start: NSPoint? // internal for tests
    var current: NSPoint?
    private var mouse: NSPoint?
    private var tracking: NSTrackingArea?

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeAlways, .inVisibleRect, .cursorUpdate], owner: self)
        addTrackingArea(t)
        tracking = t
    }

    override func cursorUpdate(with event: NSEvent) { NSCursor.crosshair.set() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    private var selection: NSRect? {
        guard let s = start, let c = current else { return nil }
        return NSRect(x: min(s.x, c.x), y: min(s.y, c.y), width: abs(s.x - c.x), height: abs(s.y - c.y))
    }

    /// Topmost window under the mouse, in this view's coordinates.
    private var hoveredWindow: (id: CGWindowID, rect: NSRect)? {
        guard let m = mouse else { return nil }
        let global = NSPoint(x: m.x + screenOrigin.x, y: m.y + screenOrigin.y)
        guard let w = windows.first(where: { $0.frame.contains(global) }) else { return nil }
        return (w.id, w.frame.offsetBy(dx: -screenOrigin.x, dy: -screenOrigin.y))
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.draw(frozen, in: bounds)
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.55).cgColor)

        let highlight: NSRect?
        switch mode {
        case .area: highlight = selection
        case .window: highlight = hoveredWindow?.rect
        }

        if let r = highlight, r.width > 0, r.height > 0 {
            let path = CGMutablePath()
            path.addRect(bounds)
            path.addRect(r)
            ctx.addPath(path)
            ctx.fillPath(using: .evenOdd)
            ctx.setStrokeColor(NSColor.white.cgColor)
            ctx.setLineWidth(1)
            ctx.stroke(r.insetBy(dx: -0.5, dy: -0.5))
            if mode == .area { drawSizeLabel(for: r) }
        } else {
            ctx.fill(bounds)
        }

        if mode == .area, selection == nil, let m = mouse {
            // Thin guides make it easier to start the drag on a pixel edge.
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.5).cgColor)
            ctx.setLineWidth(1 / scale)
            ctx.strokeLineSegments(between: [NSPoint(x: 0, y: m.y), NSPoint(x: bounds.width, y: m.y),
                                             NSPoint(x: m.x, y: 0), NSPoint(x: m.x, y: bounds.height)])
        }

        if allowWindowMode {
            let verb = picksRect ? "to record" : "to select"
            let hint = mode == .area ? "Drag \(verb) · Space: window · Esc: cancel" : "Click a window \(verb) · Space: area · Esc: cancel"
            drawPill(hint, at: NSPoint(x: bounds.midX, y: 40), centered: true)
        }
    }

    private func drawSizeLabel(for r: NSRect) {
        let text = "\(Int(r.width * scale)) × \(Int(r.height * scale))"
        var p = NSPoint(x: r.maxX + 8, y: r.minY - 30)
        if p.y < 8 { p.y = r.minY + 8 }
        if p.x > bounds.width - 120 { p.x = r.maxX - 120 }
        drawPill(text, at: p, centered: false)
    }

    private func drawPill(_ text: String, at p: NSPoint, centered: Bool) {
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
                                                    .foregroundColor: NSColor.white]
        let s = NSAttributedString(string: text, attributes: attrs)
        let size = s.size()
        let origin = centered ? NSPoint(x: p.x - size.width / 2, y: p.y) : p
        let box = NSRect(x: origin.x - 8, y: origin.y - 4, width: size.width + 16, height: size.height + 8)
        NSColor.black.withAlphaComponent(0.75).setFill()
        NSBezierPath(roundedRect: box, xRadius: 6, yRadius: 6).fill()
        s.draw(at: origin)
    }

    override func mouseMoved(with event: NSEvent) {
        mouse = convert(event.locationInWindow, from: nil)
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if mode == .area {
            start = p
            current = p
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard mode == .area else { return }
        current = convert(event.locationInWindow, from: nil)
        mouse = current
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        switch mode {
        case .area:
            guard let r = selection, r.width >= 3, r.height >= 3 else {
                start = nil; current = nil; needsDisplay = true
                return
            }
            owner?.onAreaChosen?(r)
            if picksRect { owner?.onPick?(r); return }
            owner?.onFinish?(cropFrozen(r))
        case .window:
            guard let w = hoveredWindow else { return }
            if picksRect { owner?.onPick?(w.rect); return }
            let s = scale, shadow = Prefs.shared.windowShadow, cursor = Prefs.shared.captureCursor
            let finish = owner?.onFinish
            // Taken now: an open menu closes as soon as SuperShot becomes active.
            let fallback = cropFrozen(w.rect)
            owner?.orderOut(nil)
            Task { @MainActor in
                if let img = try? await Capture.window(id: w.id, scale: s, shadow: shadow, cursor: cursor) {
                    finish?(Shot(image: img, scale: s))
                } else {
                    NSLog("SuperShot: live window capture failed, using the frozen screen")
                    finish?(fallback)
                }
            }
        }
    }

    /// Part of the frozen screen, `r` in view points.
    private func cropFrozen(_ r: NSRect) -> Shot? {
        let clipped = r.intersection(bounds)
        let px = CGRect(x: (clipped.minX * scale).rounded(), y: ((bounds.height - clipped.maxY) * scale).rounded(),
                        width: (clipped.width * scale).rounded(), height: (clipped.height * scale).rounded())
        return frozen.cropping(to: px).map { Shot(image: $0, scale: scale) }
    }

    override func keyDown(with event: NSEvent) {
        switch Int(event.keyCode) {
        case 53: // Esc
            owner?.onFinish?(nil)
        case 49 where allowWindowMode: // Space
            start = nil; current = nil
            owner?.onModeChange?(mode == .area ? .window : .area)
        default:
            super.keyDown(with: event)
        }
    }
}
