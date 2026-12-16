import AppKit

enum SelectMode { case area, window }

struct Shot {
    let image: CGImage
    let scale: CGFloat // pixels per point, used to keep drag and pin sizes right
    var skipsBackground = false // Shift held while capturing
    var clipboardOnly = false // Ctrl held when the selection ended: copy, no file
    /// Window shot without wallpaper (padding kept transparent), so the editor can change the background later.
    var windowRaw: CGImage?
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

    /// With `multi`, each drag adds an area and Enter gives one image built from all of them (see MultiArea).
    static func start(mode: SelectMode, allowWindowMode: Bool = true, multi: Bool = false, completion: @escaping (Shot?) -> Void) {
        guard current == nil else { return }
        let c = SelectionController()
        current = c
        c.completion = completion
        Task { @MainActor in
            await c.show(mode: mode, allowWindowMode: allowWindowMode, multi: multi)
        }
    }

    private func show(mode: SelectMode, allowWindowMode: Bool, multi: Bool = false) async {
        var frozen: [(NSScreen, CGImage)] = []
        let cursor = Prefs.shared.captureCursor, hideIcons = Prefs.shared.hideDesktopIcons
        for screen in NSScreen.screens {
            do {
                frozen.append((screen, try await Capture.screen(screen, cursor: cursor, hideDesktopIcons: hideIcons)))
            } catch {
                NSLog("MakeShot: screen capture failed: \(error)")
                ScreenPermission.captureFailed()
                finish(nil)
                return
            }
        }
        let windowList = Capture.visibleWindows()
        for (screen, image) in frozen {
            let w = OverlayWindow(screen: screen, frozen: image, mode: mode, allowWindowMode: allowWindowMode, windows: windowList)
            w.onFinish = { [weak self] shot in self?.finish(shot) }
            w.view.multi = multi
            w.onMultiDone = { [weak self] in self?.finishMulti() }
            w.onAreaChosen = { r in
                SelectionController.lastArea = (Capture.displayID(of: screen),
                                                CGRect(x: r.minX, y: screen.frame.height - r.maxY, width: r.width, height: r.height))
            }
            if pickCompletion != nil {
                w.view.picksRect = true
                w.view.showsMagnifier = false
                w.onPick = { [weak self] r in
                    let rect = CGRect(x: r.minX, y: screen.frame.height - r.maxY, width: r.width, height: r.height)
                    self?.finishPick((screen, rect.intersection(CGRect(origin: .zero, size: screen.frame.size))))
                }
            }
            w.onModeChange = { [weak self] m in self?.windows.forEach { $0.view.mode = m } }
            windows.append(w)
        }
        Focus.take()
        for w in windows { w.orderFrontRegardless() }
        let mouse = NSEvent.mouseLocation
        (windows.first { $0.frame.contains(mouse) } ?? windows.first)?.makeKey()
    }

    /// Enter in multi-area mode. The areas of one screen make the image: the key screen first.
    private func finishMulti() {
        let withAreas = windows.filter { !$0.view.areas.isEmpty }
        guard let source = withAreas.first(where: \.isKeyWindow) ?? withAreas.first else { NSSound.beep(); return }
        finish(source.view.multiShot())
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
        Focus.restore()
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
    var onMultiDone: (() -> Void)?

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
        view.showsMagnifier = Prefs.shared.showMagnifier
        view.showsCoordinates = Prefs.shared.showCoordinates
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
    var mode: SelectMode = .area {
        didSet {
            needsDisplay = true
            window?.invalidateCursorRects(for: self)
            currentCursor.set()
        }
    }
    var allowWindowMode = true
    var picksRect = false
    /// Multi-area mode: each drag adds an area, a click on an area removes it, Enter finishes.
    var multi = false
    var areas: [NSRect] = [] // internal for tests
    var windows: [(id: CGWindowID, frame: NSRect)] = []
    weak var owner: OverlayWindow?

    var start: NSPoint? // internal for tests
    var current: NSPoint?
    var mouse: NSPoint? // internal for tests
    var showsMagnifier = true
    var showsCoordinates = false
    private var tracking: NSTrackingArea?

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeAlways, .inVisibleRect, .cursorUpdate], owner: self)
        addTrackingArea(t)
        tracking = t
    }

    override func cursorUpdate(with event: NSEvent) { currentCursor.set() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: currentCursor) }

    /// Crosshair for an area, a camera for a window (like the macOS screenshot tool).
    private var currentCursor: NSCursor { mode == .window ? Self.cameraCursor : .crosshair }

    /// A dark camera symbol on a white outline, so it reads on light and dark windows.
    static let cameraCursor: NSCursor = {
        let size = NSSize(width: 28, height: 24)
        let config = NSImage.SymbolConfiguration(pointSize: 18, weight: .semibold)
        guard let symbol = NSImage(systemSymbolName: "camera.fill", accessibilityDescription: "Capture window")?
            .withSymbolConfiguration(config) else { return .crosshair }
        let image = NSImage(size: size, flipped: false) { rect in
            let r = NSRect(x: (rect.width - symbol.size.width) / 2, y: (rect.height - symbol.size.height) / 2,
                           width: symbol.size.width, height: symbol.size.height)
            // White outline: the symbol drawn in white a little around, then the dark symbol on top.
            for (dx, dy) in [(-1.5, 0.0), (1.5, 0.0), (0.0, -1.5), (0.0, 1.5)] {
                tinted(symbol, .white).draw(in: r.offsetBy(dx: dx, dy: dy))
            }
            tinted(symbol, NSColor(white: 0.12, alpha: 1)).draw(in: r)
            return true
        }
        return NSCursor(image: image, hotSpot: NSPoint(x: size.width / 2, y: size.height / 2))
    }()

    private static func tinted(_ image: NSImage, _ color: NSColor) -> NSImage {
        NSImage(size: image.size, flipped: false) { rect in
            image.draw(in: rect)
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
    }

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

        if multi {
            drawAreas(ctx)
        } else if let r = highlight, r.width > 0, r.height > 0 {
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

        if mode == .area, selection == nil || Prefs.shared.crosshairMode, let m = mouse {
            // Thin guides make it easier to start the drag on a pixel edge.
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.5).cgColor)
            ctx.setLineWidth(1 / scale)
            ctx.strokeLineSegments(between: [NSPoint(x: 0, y: m.y), NSPoint(x: bounds.width, y: m.y),
                                             NSPoint(x: m.x, y: 0), NSPoint(x: m.x, y: bounds.height)])
        }

        if mode == .area, showsMagnifier, let m = mouse { drawMagnifier(at: m, ctx: ctx) }
        if mode == .area, showsCoordinates, selection == nil, !showsMagnifier, let m = mouse {
            drawPill(ShotProcessor.coordinateLabel(x: Int(m.x * scale), y: Int((bounds.height - m.y) * scale)),
                     at: NSPoint(x: min(m.x + 16, bounds.width - 90), y: max(m.y - 32, 8)), centered: false)
        }

        if multi {
            let count = areas.isEmpty ? "" : " \(areas.count)"
            drawPill("Drag to add an area · Click an area to remove it · L: \(Prefs.shared.multiAreaLayout.word) · Enter: capture\(count) · Esc: cancel",
                     at: NSPoint(x: bounds.midX, y: 40), centered: true)
        } else if allowWindowMode {
            let verb = picksRect ? "to record" : "to select"
            let ratio = picksRect && mode == .area ? " · R: ratio \(RecExtraPrefs.aspect.label) · ⇧: 1:1" : ""
            let hint = mode == .area ? "Drag \(verb)\(ratio) · Space: window · Esc: cancel" : "Click a window \(verb) · Space: area · Esc: cancel"
            drawPill(hint, at: NSPoint(x: bounds.midX, y: 40), centered: true)
        }
    }

    /// Multi-area mode: the whole screen is dimmed, and every area (plus the one being dragged) shows through.
    private func drawAreas(_ ctx: CGContext) {
        ctx.fill(bounds)
        let dragged = selection.flatMap { $0.width > 0 && $0.height > 0 ? $0 : nil }
        let lit = areas + [dragged].compactMap { $0 }
        guard !lit.isEmpty else { return }
        ctx.saveGState()
        ctx.clip(to: lit)
        ctx.draw(frozen, in: bounds)
        ctx.restoreGState()
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.setLineWidth(1)
        for r in lit { ctx.stroke(r.insetBy(dx: -0.5, dy: -0.5)) }
        // The number is the place of the area in a stacked image.
        for (i, r) in areas.enumerated() { drawPill("\(i + 1)", at: NSPoint(x: r.minX + 12, y: r.maxY - 26), centered: false) }
        if let dragged { drawSizeLabel(for: dragged) }
    }

    /// One image from all areas, built as Settings → Screenshots says.
    func multiShot() -> Shot? {
        let prefs = Prefs.shared
        return MultiArea.compose(frozen, areas: areas.map(pixelRect), layout: prefs.multiAreaLayout, mask: prefs.multiAreaMask, scale: scale)
            .map { Shot(image: $0, scale: scale) }
    }

    private func drawSizeLabel(for r: NSRect) {
        let size = (Int(r.width * scale), Int(r.height * scale))
        let text = showsCoordinates
            ? ShotProcessor.coordinateLabel(x: Int(r.minX * scale), y: Int((bounds.height - r.maxY) * scale), size: size)
            : "\(size.0) × \(size.1)"
        var p = NSPoint(x: r.maxX + 8, y: r.minY - 30)
        if p.y < 8 { p.y = r.minY + 8 }
        if p.x > bounds.width - 120 { p.x = r.maxX - 120 }
        drawPill(text, at: p, centered: false)
    }

    static let loupeSize: CGFloat = 128
    static let loupeZoom: CGFloat = 8 // points per screen pixel inside the loupe

    /// Where the loupe goes: below-right of the cursor, flipped to stay on screen.
    func loupeRect(for m: NSPoint) -> NSRect {
        let size = OverlayView.loupeSize, gap: CGFloat = 24
        var x = m.x + gap, y = m.y - gap - size
        if x + size > bounds.maxX { x = m.x - gap - size }
        if y < bounds.minY + 30 { y = m.y + gap }
        return NSRect(x: x, y: y, width: size, height: size)
    }

    /// Zoomed view of the frozen screen around the cursor, with a pixel grid and the cursor pixel marked.
    private func drawMagnifier(at m: NSPoint, ctx: CGContext) {
        let r = loupeRect(for: m)
        let pixels = Int(OverlayView.loupeSize / OverlayView.loupeZoom) | 1 // odd, so one pixel sits in the middle
        let cx = Int(m.x * scale), cy = Int((bounds.height - m.y) * scale)
        let src = CGRect(x: cx - pixels / 2, y: cy - pixels / 2, width: pixels, height: pixels)
        let cell = r.width / CGFloat(pixels)

        ctx.saveGState()
        let circle = CGPath(ellipseIn: r, transform: nil)
        ctx.addPath(circle)
        ctx.clip()
        ctx.setFillColor(NSColor.black.cgColor)
        ctx.fill(r)
        // Pixels outside the screen stay black; the visible part is drawn where it belongs in the grid.
        let clipped = src.intersection(CGRect(x: 0, y: 0, width: frozen.width, height: frozen.height))
        if !clipped.isNull, let part = frozen.cropping(to: clipped) {
            let dx = (clipped.minX - src.minX) * cell, dyTop = (clipped.minY - src.minY) * cell
            let dest = CGRect(x: r.minX + dx, y: r.maxY - dyTop - clipped.height * cell,
                              width: clipped.width * cell, height: clipped.height * cell)
            ctx.interpolationQuality = .none
            ctx.draw(part, in: dest)
        }
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.12).cgColor)
        ctx.setLineWidth(0.5)
        for i in 1..<pixels {
            let o = CGFloat(i) * cell
            ctx.strokeLineSegments(between: [CGPoint(x: r.minX + o, y: r.minY), CGPoint(x: r.minX + o, y: r.maxY),
                                             CGPoint(x: r.minX, y: r.minY + o), CGPoint(x: r.maxX, y: r.minY + o)])
        }
        let mid = CGFloat(pixels / 2) * cell
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.setLineWidth(1.5)
        ctx.stroke(CGRect(x: r.minX + mid, y: r.minY + mid, width: cell, height: cell))
        ctx.restoreGState()

        ctx.addPath(circle)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.9).cgColor)
        ctx.setLineWidth(2)
        ctx.strokePath()
        drawPill("\(cx), \(cy)", at: NSPoint(x: r.midX, y: r.minY - 26), centered: true)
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
        // The window under the frozen overlay can reset the cursor, so set ours again on each move.
        currentCursor.set()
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
        var p = convert(event.locationInWindow, from: nil)
        // Recording: Shift keeps 1:1, otherwise the ratio picked with R (see RecExtraPrefs.aspect).
        if picksRect, let s = start, let ratio = event.modifierFlags.contains(.shift) ? 1 : RecExtraPrefs.aspect.value {
            p = AspectRatio.constrain(start: s, to: p, ratio: ratio)
        }
        current = p
        mouse = current
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        switch mode {
        case .area:
            if multi {
                // A real drag adds an area. A click (no drag) on an area removes the top one under the mouse.
                let p = convert(event.locationInWindow, from: nil)
                if let r = selection, r.width >= 3, r.height >= 3 {
                    areas.append(r.intersection(bounds))
                } else if let i = areas.lastIndex(where: { $0.contains(p) }) {
                    areas.remove(at: i)
                }
                start = nil; current = nil; needsDisplay = true
                return
            }
            guard let r = selection, r.width >= 3, r.height >= 3 else {
                start = nil; current = nil; needsDisplay = true
                return
            }
            owner?.onAreaChosen?(r)
            if picksRect { owner?.onPick?(r); return }
            var shot = cropFrozen(r)
            shot?.skipsBackground = event.modifierFlags.contains(.shift)
            shot?.clipboardOnly = event.modifierFlags.contains(.control)
            owner?.onFinish?(shot)
        case .window:
            guard let w = hoveredWindow else { return }
            if picksRect { owner?.onPick?(w.rect); return }
            let s = scale, shadow = Prefs.shared.windowShadow, cursor = Prefs.shared.captureCursor
            let transparent = event.modifierFlags.contains(.shift) // Shift: no wallpaper behind the window
            let windowScreen = owner?.screen
            let finish = owner?.onFinish
            let skip = event.modifierFlags.contains(.shift)
            // Taken now: an open menu closes as soon as MakeShot becomes active.
            let fallback = cropFrozen(w.rect)
            owner?.orderOut(nil)
            Task { @MainActor in
                if let img = try? await Capture.window(id: w.id, scale: s, shadow: shadow, cursor: cursor) {
                    let composed = Wallpaper.compose(window: img, scale: s, settings: WallpaperSettings.load(), transparent: transparent, screen: windowScreen)
                    var shot = Shot(image: composed, scale: s)
                    shot.skipsBackground = skip
                    shot.windowRaw = img
                    finish?(shot)
                } else {
                    NSLog("MakeShot: live window capture failed, using the frozen screen")
                    var shot = fallback
                    shot?.skipsBackground = skip
                    finish?(shot)
                }
            }
        }
    }

    /// Part of the frozen screen, `r` in view points.
    private func cropFrozen(_ r: NSRect) -> Shot? {
        frozen.cropping(to: pixelRect(r)).map { Shot(image: $0, scale: scale) }
    }

    /// `r` in view points as a rectangle in frozen-image pixels (top-left origin).
    private func pixelRect(_ r: NSRect) -> CGRect {
        let clipped = r.intersection(bounds)
        return CGRect(x: (clipped.minX * scale).rounded(), y: ((bounds.height - clipped.maxY) * scale).rounded(),
                      width: (clipped.width * scale).rounded(), height: (clipped.height * scale).rounded())
    }

    /// Arrow keys move the cursor (and the selection corner while dragging) by 1 point, 10 with Shift.
    private func nudge(keyCode: Int, shift: Bool) {
        guard mode == .area, let v = ArrowNudge.delta(keyCode: keyCode, shift: shift) else { return }
        let base = mouse ?? convert(window?.mouseLocationOutsideOfEventStream ?? .zero, from: nil)
        let p = ArrowNudge.moved(base, by: v, in: bounds)
        mouse = p
        if start != nil { current = p }
        // Move the real pointer too. CG wants global coordinates with a top-left origin.
        let primaryHeight = NSScreen.screens.first?.frame.height ?? bounds.height
        CGWarpMouseCursorPosition(CGPoint(x: p.x + screenOrigin.x, y: primaryHeight - (p.y + screenOrigin.y)))
        needsDisplay = true
    }

    override func keyDown(with event: NSEvent) {
        switch Int(event.keyCode) {
        case 53: // Esc
            owner?.onFinish?(nil)
        case 36 where multi, 76 where multi: // Return, Enter
            owner?.onMultiDone?()
        case 51 where multi, 117 where multi: // Delete: drop the last area
            if !areas.isEmpty { areas.removeLast() }
            needsDisplay = true
        case 37 where multi: // L: next layout
            Prefs.shared.multiAreaLayout = Prefs.shared.multiAreaLayout.next
            needsDisplay = true
        case 15 where picksRect && mode == .area: // R: next aspect ratio
            RecExtraPrefs.aspect = RecExtraPrefs.aspect.next
            needsDisplay = true
        case 49 where allowWindowMode: // Space
            start = nil; current = nil
            owner?.onModeChange?(mode == .area ? .window : .area)
        case let code where ArrowNudge.delta(keyCode: code, shift: false) != nil:
            nudge(keyCode: code, shift: event.modifierFlags.contains(.shift))
        default:
            super.keyDown(with: event)
        }
    }
}
