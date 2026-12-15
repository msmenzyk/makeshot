import AppKit

@MainActor
protocol CanvasDelegate: AnyObject {
    func canvasChanged()
    func canvasSelectionChanged()
    func canvasRequestsTool(_ tool: Tool)
    func canvasRequestsDone()
    func canvasRequestsCopy()
    func canvasRequestsPrint()
    func canvasRequestsAddCapture()
    func canvasRequestsAddFile()
    func canvasRequestsClose()
    func canvasRequestsZoom(_ command: String)
    func canvasRequestsSaveProject()
}

/// The drawing surface. Lives inside a magnifying NSScrollView, so its own units are points
/// (image pixels / scale) and zoom comes for free, including the text editor overlay.
final class AnnotateCanvas: NSView, NSTextViewDelegate {
    let shot: Shot
    /// Marks and crop come from here when a project is reopened.
    weak var delegate: CanvasDelegate?

    var state = DocState() {
        didSet { updateSize(); needsDisplay = true }
    }
    var tool: Tool = .arrow {
        didSet {
            commitText()
            if tool == .highlight { loadTextLinesIfNeeded() }
            if tool != .select && tool != oldValue { selectedID = nil }
            updateSize()
            window?.invalidateCursorRects(for: self)
            needsDisplay = true
        }
    }
    var style = MarkStyle()
    /// Locked canvas: look and pan only. No drawing, moving, deleting or tool changes.
    var isLocked = false {
        didSet { if isLocked { commitText(); selectedID = nil }; needsDisplay = true; delegate?.canvasSelectionChanged() }
    }
    /// Highlighter snaps to text lines (needs `textLines`).
    var smartHighlight = UserDefaults.standard.object(forKey: "annotateSmartHighlight") as? Bool ?? true {
        didSet { UserDefaults.standard.set(smartHighlight, forKey: "annotateSmartHighlight") }
    }
    /// Text line rectangles of the current base image, found with Vision. Nil until loaded.
    var textLines: [CGRect]?
    private var textLinesLoading = false
    var cropAspect = CropAspect.free
    private var spaceDown = false
    /// Grow the canvas for shapes outside the image. Read from Prefs when the editor opens.
    var autoExpand = Prefs.shared.annotateAutoExpand {
        didSet { updateSize(); needsDisplay = true }
    }
    /// Draw arrows from the end towards the start; the Option key flips it per arrow.
    var inverseArrow = Prefs.shared.annotateInverseArrow
    /// Copied shape, shared between editor windows.
    static var objectClipboard: Mark?
    var selectedID: UUID? {
        didSet { needsDisplay = true; delegate?.canvasSelectionChanged() }
    }

    private(set) var undoStack: [DocState] = []
    private(set) var redoStack: [DocState] = []
    private var lastCheckpointKey: String?
    private var lastCheckpointTime = Date.distantPast

    private enum Drag {
        case none
        case creating(UUID, CGPoint)
        case moving(UUID, CGPoint, Mark)
        case resizing(UUID, Int, Mark)
        case cropNew(CGPoint)
        case cropMove(CGPoint, CGRect)
        case cropResize(Int, CGRect)
        case panning(NSPoint)
    }
    private var drag: Drag = .none
    private var dragChanged = false

    private var textView: NSTextView?
    private var editingID: UUID?
    private var editingAnchor: CGPoint = .zero
    private var editingStyle = MarkStyle()

    init(shot: Shot) {
        self.shot = shot
        super.init(frame: .zero)
        updateSize()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    var scale: CGFloat { shot.scale }
    /// The picture marks are drawn on: the original, or the rotated and re-backgrounded one.
    var baseImage: CGImage { state.base ?? shot.image }
    var imageSize: CGSize { CGSize(width: baseImage.width, height: baseImage.height) }
    /// Size the export will have before the Resize tool is applied.
    var contentSize: CGSize { layout.size }
    var layout: DocLayout { DocLayout(imageSize: imageSize, state: state, scale: scale, editingCrop: tool == .crop, autoExpand: autoExpand) }
    var selected: Mark? { state.marks.first { $0.id == selectedID } }
    var isDirty: Bool { !undoStack.isEmpty }
    private var mag: CGFloat { enclosingScrollView?.magnification ?? 1 }
    private var tol: CGFloat { 5 * scale / mag }

    private func updateSize() {
        let s = layout.size
        let size = NSSize(width: s.width / scale, height: s.height / scale)
        if frame.size != size { setFrameSize(size) }
    }

    // MARK: Undo

    /// Saves the current state for undo. Calls with the same key within a second are merged,
    /// so a slider drag becomes one undo step.
    func checkpoint(key: String? = nil) {
        if let key, key == lastCheckpointKey, Date().timeIntervalSince(lastCheckpointTime) < 1 {
            lastCheckpointTime = Date()
            return
        }
        lastCheckpointKey = key
        lastCheckpointTime = Date()
        undoStack.append(state)
        redoStack.removeAll()
        delegate?.canvasChanged()
    }

    private func dropCheckpoint() {
        _ = undoStack.popLast()
        delegate?.canvasChanged()
    }

    func undo() {
        commitText()
        guard let prev = undoStack.popLast() else { return }
        redoStack.append(state)
        state = prev
        lastCheckpointKey = nil
        if selected == nil { selectedID = nil }
        delegate?.canvasChanged()
    }

    func redo() {
        commitText()
        guard let next = redoStack.popLast() else { return }
        undoStack.append(state)
        state = next
        lastCheckpointKey = nil
        delegate?.canvasChanged()
    }

    // MARK: Editing API used by the window

    func update(_ id: UUID, _ change: (inout Mark) -> Void) {
        guard let i = state.marks.firstIndex(where: { $0.id == id }) else { return }
        change(&state.marks[i])
    }

    /// Changes the current style and, if a shape is selected, that shape too.
    func applyStyle(key: String, _ change: (inout MarkStyle) -> Void) {
        change(&style)
        if let tv = textView {
            change(&editingStyle)
            styleTextView(tv)
        }
        guard let id = selectedID else { return }
        checkpoint(key: "style-\(key)-\(id)")
        update(id) { change(&$0.style) }
    }

    func updateBackground(key: String, _ change: (inout Background) -> Void) {
        checkpoint(key: "bg-\(key)")
        change(&state.bg)
        state.outputSize = nil // the padding changes the size, so an old resize no longer fits
    }

    // MARK: Rotate, flip, resize, window background

    func orient(_ o: Orientation) {
        commitText()
        guard !isLocked, let img = ImageOps.oriented(baseImage, o) else { return }
        checkpoint()
        let size = imageSize
        state.orient(o, from: size, scale: scale)
        state.base = img
        textLines = nil
        selectedID = nil
    }

    func setOutputSize(_ size: CGSize?) {
        checkpoint(key: "resize")
        state.outputSize = size
    }

    /// Whether the editor can swap the wallpaper behind a window screenshot.
    var canChangeWindowBackground: Bool { shot.windowRaw != nil && !state.transformed }

    /// Rebuilds a window screenshot with another background. The size stays the same, so marks stay where they are.
    func setWindowBackground(_ bg: WindowBackground?) {
        guard canChangeWindowBackground, let raw = shot.windowRaw else { return }
        guard let bg else {
            checkpoint()
            state.base = nil
            state.windowBackground = nil
            textLines = nil
            return
        }
        var s = WallpaperSettings.load()
        s.background = .wallpaper
        let composed = Wallpaper.compose(window: raw, scale: scale, settings: s, transparent: bg == .transparent, screen: NSScreen.main)
        checkpoint()
        state.base = composed
        state.windowBackground = bg
        textLines = nil
    }

    // MARK: Smart highlighter

    func loadTextLinesIfNeeded() {
        guard textLines == nil, !textLinesLoading else { return }
        textLinesLoading = true
        let image = baseImage
        Task { @MainActor in
            let lines = await SmartHighlight.lines(in: image)
            textLinesLoading = false
            if image === baseImage { textLines = lines }
        }
    }

    // MARK: Crop aspect

    /// Picks an aspect ratio. An existing crop (or the whole image) is fitted to it right away.
    func setCropAspect(_ a: CropAspect) {
        cropAspect = a
        guard a != .free, tool == .crop else { return }
        checkpoint()
        state.crop = a.fit(in: cropRect)
        state.outputSize = nil
    }

    func deleteSelected() {
        guard let id = selectedID else { return }
        checkpoint()
        state.marks.removeAll { $0.id == id }
        selectedID = nil
    }

    func duplicateSelected() {
        guard let m = selected else { return }
        checkpoint()
        let copy = m.duplicated(offset: 16 * scale, nextCounter: nextCounter)
        state.marks.append(copy)
        selectedID = copy.id
    }

    /// Copies the selected shape inside the editor. Returns false when nothing is selected.
    @discardableResult
    func copySelected() -> Bool {
        guard let m = selected else { return false }
        AnnotateCanvas.objectClipboard = m
        return true
    }

    func pasteObject() {
        guard let m = AnnotateCanvas.objectClipboard else { return }
        checkpoint()
        let copy = m.duplicated(offset: 16 * scale, nextCounter: nextCounter)
        AnnotateCanvas.objectClipboard = copy
        state.marks.append(copy)
        selectedID = copy.id
    }

    /// Adds a picture as a shape you can move, resize and delete. It is centred in the visible part of the
    /// image and shrunk to fit inside about 60% of it.
    func addImage(_ picture: Shot) {
        commitText()
        let area = layout.viewport
        let k = scale / picture.scale
        var w = CGFloat(picture.image.width) * k, h = CGFloat(picture.image.height) * k
        let fit = min(1, area.width * 0.6 / w, area.height * 0.6 / h)
        w *= fit; h *= fit
        checkpoint()
        let r = CGRect(x: area.midX - w / 2, y: area.midY - h / 2, width: w, height: h).integral
        let m = Mark(kind: .image(r, picture.image), style: style)
        state.marks.append(m)
        tool = .select
        selectedID = m.id
        delegate?.canvasRequestsTool(.select)
    }

    /// = and - step the size of the selected shape and of the current tool: small, medium, large.
    func stepSize(_ delta: Int) {
        guard (selected?.tool ?? tool).usesSize else { return }
        let next = min(2, max(0, style.size + delta))
        guard next != style.size else { return }
        applyStyle(key: "size") { $0.size = next }
        delegate?.canvasSelectionChanged()
    }

    /// Covers the given image rectangles with solid black boxes, as one undo step.
    /// Solid fills on purpose: blurred or pixelated text can sometimes be read back.
    func addRedactions(_ rects: [CGRect]) {
        guard !rects.isEmpty else { return }
        checkpoint()
        var style = MarkStyle()
        style.color = .black
        style.filled = true
        for r in rects { state.marks.append(Mark(kind: .rect(r), style: style)) }
        selectedID = nil
    }

    func resetCrop() {
        guard state.crop != nil else { return }
        checkpoint()
        state.crop = nil
    }

    private var nextCounter: Int {
        state.marks.reduce(0) { if case let .counter(_, n) = $1.kind { max($0, n) } else { $0 } } + 1
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let l = layout
        ctx.saveGState()
        ctx.scaleBy(x: 1 / scale, y: 1 / scale)
        Renderer.render(baseImage, state: state, layout: l, scale: scale, in: ctx, hide: editingID)
        if tool == .crop { drawCropOverlay(ctx, l) }
        if let m = selected, tool != .crop { drawSelection(m, ctx, l) }
        ctx.restoreGState()
    }

    private var handleSize: CGFloat { 9 * scale / mag }

    private func drawHandle(_ p: CGPoint, ctx: CGContext) {
        let r = CGRect(x: p.x - handleSize / 2, y: p.y - handleSize / 2, width: handleSize, height: handleSize)
        ctx.setFillColor(.white)
        ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
        ctx.setLineWidth(1.5 * scale / mag)
        ctx.fillEllipse(in: r)
        ctx.strokeEllipse(in: r)
    }

    private func drawSelection(_ m: Mark, _ ctx: CGContext, _ l: DocLayout) {
        ctx.saveGState()
        ctx.translateBy(x: l.dx, y: l.dy)
        let b = m.bounds(scale).insetBy(dx: -4 * scale / mag, dy: -4 * scale / mag)
        ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
        ctx.setLineWidth(1 * scale / mag)
        ctx.setLineDash(phase: 0, lengths: [4 * scale / mag, 3 * scale / mag])
        if m.handles().count != 2 { ctx.stroke(b) }
        ctx.setLineDash(phase: 0, lengths: [])
        m.handles().forEach { drawHandle($0, ctx: ctx) }
        ctx.restoreGState()
    }

    private var cropRect: CGRect { state.crop ?? CGRect(origin: .zero, size: imageSize) }

    private func drawCropOverlay(_ ctx: CGContext, _ l: DocLayout) {
        let c = cropRect
        let path = CGMutablePath()
        path.addRect(CGRect(origin: .zero, size: imageSize))
        path.addRect(c)
        ctx.addPath(path)
        ctx.setFillColor(CGColor(gray: 0, alpha: 0.55))
        ctx.fillPath(using: .evenOdd)
        // Rule of thirds, like any photo crop tool.
        ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.35))
        ctx.setLineWidth(1 * scale / mag)
        for i in 1...2 {
            let x = c.minX + c.width * CGFloat(i) / 3, y = c.minY + c.height * CGFloat(i) / 3
            ctx.strokeLineSegments(between: [CGPoint(x: x, y: c.minY), CGPoint(x: x, y: c.maxY),
                                             CGPoint(x: c.minX, y: y), CGPoint(x: c.maxX, y: y)])
        }
        ctx.setStrokeColor(.white)
        ctx.setLineWidth(2 * scale / mag)
        ctx.stroke(c)
        Geo.rectHandles(c).forEach { drawHandle($0, ctx: ctx) }
    }

    // MARK: Mouse

    private func imagePoint(_ event: NSEvent) -> CGPoint {
        let p = convert(event.locationInWindow, from: nil)
        return layout.toImage(CGPoint(x: p.x * scale, y: p.y * scale))
    }

    private func clampToImage(_ p: CGPoint) -> CGPoint {
        CGPoint(x: min(max(p.x, 0), imageSize.width), y: min(max(p.y, 0), imageSize.height))
    }

    private func handleIndex(at p: CGPoint, in points: [CGPoint]) -> Int? {
        points.firstIndex { hypot($0.x - p.x, $0.y - p.y) <= handleSize }
    }

    private func markAt(_ p: CGPoint) -> Mark? {
        state.marks.reversed().first { $0.hit(p, tol: tol, s: scale, strict: tool != .select) }
    }

    override func mouseDown(with event: NSEvent) {
        let wasEditing = textView != nil
        commitText()
        window?.makeFirstResponder(self)
        let p = imagePoint(event)
        dragChanged = false

        if spaceDown || isLocked {
            drag = .panning(event.locationInWindow)
            NSCursor.closedHand.set()
            return
        }
        if isLocked { return }
        if tool == .crop {
            checkpoint()
            if let h = handleIndex(at: p, in: Geo.rectHandles(cropRect)) {
                drag = .cropResize(h, cropRect)
            } else if cropRect.contains(p), state.crop != nil {
                drag = .cropMove(p, cropRect)
            } else {
                drag = .cropNew(clampToImage(p))
            }
            return
        }
        if tool == .background || tool == .resize { return }

        if let m = selected, let h = handleIndex(at: p, in: m.handles()) {
            checkpoint()
            drag = .resizing(m.id, h, m)
            return
        }
        if let m = markAt(p) {
            if event.clickCount == 2, case .text = m.kind { beginEditing(m); return }
            // Option+drag leaves the original in place and drags a copy.
            if event.modifierFlags.contains(.option) {
                checkpoint()
                let copy = m.duplicated(offset: 0, nextCounter: nextCounter)
                state.marks.append(copy)
                selectedID = copy.id
                syncStyle(from: copy)
                drag = .moving(copy.id, p, copy)
                return
            }
            selectedID = m.id
            syncStyle(from: m)
            checkpoint()
            drag = .moving(m.id, p, m)
            return
        }
        selectedID = nil
        // A click that only ends text editing should not also start a new text box.
        if wasEditing && tool == .text { return }

        switch tool {
        case .select, .crop, .background, .resize:
            return
        case .text:
            startText(at: p)
        case .counter:
            checkpoint()
            let m = Mark(kind: .counter(p, nextCounter), style: style)
            state.marks.append(m)
            selectedID = m.id
        default:
            checkpoint()
            var st = style
            if tool == .filledRect { st.filled = true }
            let m = Mark(kind: initialKind(at: p), style: st)
            state.marks.append(m)
            drag = .creating(m.id, p)
        }
    }

    private func initialKind(at p: CGPoint) -> Mark.Kind {
        let r = CGRect(origin: p, size: .zero)
        switch tool {
        case .arrow: return .arrow(p, p)
        case .line: return .line(p, p)
        case .ellipse: return .ellipse(r)
        case .pencil: return .pencil([p])
        case .highlight: return .highlight(r)
        case .pixelate: return .pixelate(r)
        case .spotlight: return .spotlight(r)
        default: return .rect(r)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let p = imagePoint(event)
        let shift = event.modifierFlags.contains(.shift)
        dragChanged = true
        switch drag {
        case .none:
            return
        case let .creating(id, start):
            update(id) { m in
                switch m.kind {
                case .arrow:
                    let end = shift ? Geo.snap45(from: start, to: p) : p
                    m.kind = inverseArrow != event.modifierFlags.contains(.option) ? .arrow(end, start) : .arrow(start, end)
                case .line: m.kind = .line(start, shift ? Geo.snap45(from: start, to: p) : p)
                case let .pencil(pts): m.kind = .pencil(pts + [p])
                default: m = m.with(rect: Geo.rect(start, p, square: shift))
                }
            }
        case let .moving(id, start, orig):
            var (dx, dy) = (p.x - start.x, p.y - start.y)
            if shift { (dx, dy) = Geo.lockAxis(dx, dy) }
            update(id) { $0 = orig.moved(dx, dy) }
        case let .resizing(id, h, orig):
            update(id) { $0 = orig.resized(handle: h, to: p, shift: shift) }
        case let .cropNew(start):
            if cropAspect == .free {
                state.crop = Geo.rect(start, clampToImage(p), square: shift)
            } else {
                state.crop = cropAspect.rect(anchor: start, to: p, in: CGRect(origin: .zero, size: imageSize))
            }
            state.outputSize = nil
        case let .panning(last):
            guard let clip = enclosingScrollView?.contentView else { return }
            let now = event.locationInWindow
            let k = 1 / (enclosingScrollView?.magnification ?? 1)
            // Dragging right moves the picture right, so the view scrolls left. The canvas is flipped, window y is not.
            var o = clip.bounds.origin
            o.x -= (now.x - last.x) * k
            o.y += (now.y - last.y) * k
            clip.scroll(to: clip.constrainBoundsRect(NSRect(origin: o, size: clip.bounds.size)).origin)
            enclosingScrollView?.reflectScrolledClipView(clip)
            drag = .panning(now)
        case let .cropMove(start, orig):
            let dx = min(max(p.x - start.x, -orig.minX), imageSize.width - orig.maxX)
            let dy = min(max(p.y - start.y, -orig.minY), imageSize.height - orig.maxY)
            state.crop = orig.offsetBy(dx: dx, dy: dy)
            state.outputSize = nil
        case let .cropResize(h, orig):
            state.crop = cropAspect.resize(orig, handle: h, to: p, in: CGRect(origin: .zero, size: imageSize))
            state.outputSize = nil
        }
    }

    override func mouseUp(with event: NSEvent) {
        defer { drag = .none; delegate?.canvasChanged() }
        switch drag {
        case .none:
            return
        case let .creating(id, _):
            guard let m = state.marks.first(where: { $0.id == id }) else { return }
            let b = m.bounds(scale)
            if !dragChanged || (b.width < 4 && b.height < 4) {
                state.marks.removeAll { $0.id == id }
                dropCheckpoint()
            } else if case let .highlight(r) = m.kind, smartHighlight, let lines = textLines {
                let snapped = SmartHighlight.snap(r, lines: lines)
                if !snapped.isEmpty, let i = state.marks.firstIndex(where: { $0.id == id }) {
                    let first = state.marks[i]
                    state.marks.remove(at: i)
                    var made: [Mark] = []
                    for (n, rect) in snapped.enumerated() {
                        var mk = first.with(rect: rect)
                        if n > 0 { mk.id = UUID() }
                        made.append(mk)
                    }
                    state.marks.insert(contentsOf: made, at: i)
                    selectedID = snapped.count == 1 ? id : nil
                } else {
                    selectedID = id
                }
            } else if tool != .pencil {
                selectedID = id
            }
        case .panning:
            updateCursorForState()
        case .moving, .resizing:
            if !dragChanged { dropCheckpoint() }
        case .cropNew, .cropMove, .cropResize:
            if !dragChanged { dropCheckpoint(); return }
            if let c = state.crop, c.width < 8 || c.height < 8 || c == CGRect(origin: .zero, size: imageSize) {
                state.crop = nil
            }
        }
    }

    private func syncStyle(from m: Mark) {
        style = m.style
        delegate?.canvasSelectionChanged()
    }

    // MARK: Cursor

    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect, .cursorUpdate], owner: self))
    }

    override func cursorUpdate(with event: NSEvent) { updateCursor(event) }
    override func mouseMoved(with event: NSEvent) { updateCursor(event) }

    private func updateCursorForState() {
        if spaceDown { NSCursor.openHand.set() }
    }

    private func updateCursor(_ event: NSEvent) {
        if spaceDown { NSCursor.openHand.set(); return }
        if isLocked { NSCursor.arrow.set(); return }
        let p = imagePoint(event)
        if tool == .crop {
            if handleIndex(at: p, in: Geo.rectHandles(cropRect)) != nil { NSCursor.crosshair.set() }
            else if state.crop != nil && cropRect.contains(p) { NSCursor.openHand.set() }
            else { NSCursor.crosshair.set() }
            return
        }
        if let m = selected, handleIndex(at: p, in: m.handles()) != nil { NSCursor.crosshair.set(); return }
        if markAt(p) != nil { NSCursor.openHand.set(); return }
        switch tool {
        case .select, .background, .resize: NSCursor.arrow.set()
        case .text: NSCursor.iBeam.set()
        default: NSCursor.crosshair.set()
        }
    }

    // MARK: Text

    private func startText(at p: CGPoint) {
        editingID = nil
        editingAnchor = p
        editingStyle = style
        showTextView("")
    }

    private func beginEditing(_ m: Mark) {
        guard case let .text(p, str) = m.kind else { return }
        editingID = m.id
        editingAnchor = p
        editingStyle = m.style
        selectedID = m.id
        showTextView(str)
        needsDisplay = true
    }

    private func showTextView(_ text: String) {
        let tv = NSTextView(frame: .zero)
        tv.delegate = self
        tv.isRichText = false
        tv.allowsUndo = true
        tv.string = text
        tv.textContainerInset = .zero
        tv.textContainer?.lineFragmentPadding = 0
        tv.textContainer?.widthTracksTextView = false
        tv.textContainer?.containerSize = NSSize(width: 1e6, height: 1e6)
        tv.isHorizontallyResizable = true
        tv.isVerticallyResizable = true
        tv.wantsLayer = true
        tv.layer?.borderColor = NSColor.controlAccentColor.cgColor
        tv.layer?.borderWidth = 1
        addSubview(tv)
        textView = tv
        styleTextView(tv)
        window?.makeFirstResponder(tv)
        tv.selectAll(nil)
    }

    private func styleTextView(_ tv: NSTextView) {
        let probe = Mark(kind: .text(editingAnchor, tv.string), style: editingStyle)
        let attrs = probe.textAttributes(1) // canvas units are points, so scale 1
        tv.font = attrs[.font] as? NSFont
        tv.textColor = attrs[.foregroundColor] as? NSColor
        tv.insertionPointColor = tv.textColor ?? .labelColor
        tv.backgroundColor = editingStyle.textFillsBox ? editingStyle.color : NSColor.white.withAlphaComponent(0.15)
        tv.drawsBackground = true
        resizeTextView(tv)
    }

    private func resizeTextView(_ tv: NSTextView) {
        guard let lm = tv.layoutManager, let tc = tv.textContainer else { return }
        lm.ensureLayout(for: tc)
        let used = lm.usedRect(for: tc)
        let font = tv.font ?? .systemFont(ofSize: 24)
        let origin = layout.toDoc(editingAnchor)
        let pad = Mark(kind: .text(.zero, ""), style: editingStyle).textPadding(1)
        tv.frame = NSRect(x: origin.x / scale + pad, y: origin.y / scale + pad,
                          width: max(used.width + 8, font.pointSize), height: max(used.height, font.pointSize * 1.2))
    }

    func textDidChange(_ notification: Notification) {
        if let tv = textView { resizeTextView(tv) }
    }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        // Enter places the text, ⇧Enter adds a new line, Esc places it too.
        if selector == #selector(insertNewline(_:)) || selector == #selector(cancelOperation(_:)) {
            commitText()
            window?.makeFirstResponder(self)
            return true
        }
        return false
    }

    func commitText() {
        guard let tv = textView else { return }
        textView = nil
        let text = tv.string.trimmingCharacters(in: .whitespacesAndNewlines)
        // The text view's typing undo actions point at its storage, which goes away with it.
        window?.undoManager?.removeAllActions(withTarget: tv.textStorage as Any)
        tv.removeFromSuperview()
        defer { editingID = nil; needsDisplay = true }
        if let id = editingID {
            checkpoint()
            if text.isEmpty {
                state.marks.removeAll { $0.id == id }
                selectedID = nil
            } else {
                update(id) { $0.kind = .text(editingAnchor, text); $0.style = editingStyle }
            }
        } else if !text.isEmpty {
            checkpoint()
            let m = Mark(kind: .text(editingAnchor, text), style: editingStyle)
            state.marks.append(m)
            selectedID = m.id
        }
    }

    // MARK: Keyboard

    override func keyUp(with event: NSEvent) {
        if event.keyCode == 49 { spaceDown = false; NSCursor.arrow.set() } else { super.keyUp(with: event) }
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 49, !event.isARepeat { spaceDown = true; NSCursor.openHand.set(); return } // Space pans
        if event.keyCode == 49 { return }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let cmd = flags.contains(.command), shift = flags.contains(.shift)
        let ch = event.charactersIgnoringModifiers?.lowercased() ?? ""

        if cmd {
            switch ch {
            case "z": shift ? redo() : undo()
            case "d": duplicateSelected()
            case "c": if !copySelected() { delegate?.canvasRequestsCopy() }
            case "v": pasteObject()
            case "p": delegate?.canvasRequestsPrint()
            case "s": delegate?.canvasRequestsSaveProject()
            case "[": orient(.rotateLeft)
            case "]": orient(.rotateRight)
            case "i": shift ? delegate?.canvasRequestsAddCapture() : delegate?.canvasRequestsAddFile()
            case "w": delegate?.canvasRequestsClose()
            case "+", "=", "-", "0", "1": delegate?.canvasRequestsZoom(ch)
            default: super.keyDown(with: event)
            }
            return
        }

        if isLocked {
            if Int(event.keyCode) == 53 { delegate?.canvasRequestsClose() }
            return
        }
        switch Int(event.keyCode) {
        case 51, 117: // Backspace, Delete
            deleteSelected()
        case 53: // Esc
            if selectedID != nil { selectedID = nil }
            else if tool == .crop { delegate?.canvasRequestsTool(.select) }
            else { delegate?.canvasRequestsClose() }
        case 36, 76: // Return
            if tool == .crop { delegate?.canvasRequestsTool(.select) }
            else if let m = selected, case .text = m.kind { beginEditing(m) }
            else { delegate?.canvasRequestsDone() }
        case 123, 124, 125, 126: // arrows nudge the selection
            guard let id = selectedID else { return }
            let step = (shift ? 10 : 1) * scale
            let d: (CGFloat, CGFloat) = [123: (-step, 0), 124: (step, 0), 125: (0, step), 126: (0, -step)][Int(event.keyCode)]!
            checkpoint(key: "nudge-\(id)")
            update(id) { $0 = $0.moved(d.0, d.1) }
        default:
            if ch == "=" || ch == "+" { stepSize(1) }
            else if ch == "-" { stepSize(-1) }
            else if !ch.isEmpty, let t = Tool.allCases.first(where: { $0.key == ch }) { delegate?.canvasRequestsTool(t) }
            else { super.keyDown(with: event) }
        }
    }
}
