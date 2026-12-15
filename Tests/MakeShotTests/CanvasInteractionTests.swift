import AppKit
import Testing
@testable import MakeShot

/// Drives the real editor canvas with synthetic mouse and key events in an off-screen window.
@MainActor
final class CanvasHarness {
    let window: NSWindow
    let canvas: AnnotateCanvas

    init(width: Int = 400, height: Int = 300) {
        let shot = Shot(image: makeImage(width, height, .white), scale: 1)
        canvas = AnnotateCanvas(shot: shot)
        window = NSWindow(contentRect: NSRect(x: -3000, y: -3000, width: 600, height: 500),
                          styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 500))
        window.contentView!.addSubview(canvas)
    }

    private func event(_ type: NSEvent.EventType, _ p: CGPoint, shift: Bool = false, option: Bool = false, clicks: Int = 1) -> NSEvent {
        var flags: NSEvent.ModifierFlags = shift ? .shift : []
        if option { flags.insert(.option) }
        let loc = canvas.convert(p, to: nil)
        return NSEvent.mouseEvent(with: type, location: loc, modifierFlags: flags, timestamp: 0,
                                  windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                  clickCount: clicks, pressure: 1)!
    }

    /// Press at `from`, drag through a mid point to `to`, release.
    func drag(_ from: CGPoint, _ to: CGPoint, shift: Bool = false, option: Bool = false) {
        canvas.mouseDown(with: event(.leftMouseDown, from, shift: shift, option: option))
        canvas.mouseDragged(with: event(.leftMouseDragged, CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2), shift: shift, option: option))
        canvas.mouseDragged(with: event(.leftMouseDragged, to, shift: shift, option: option))
        canvas.mouseUp(with: event(.leftMouseUp, to, shift: shift, option: option))
    }

    func click(_ p: CGPoint) {
        canvas.mouseDown(with: event(.leftMouseDown, p))
        canvas.mouseUp(with: event(.leftMouseUp, p))
    }

    func key(_ code: UInt16, _ chars: String = "", cmd: Bool = false, shift: Bool = false) {
        var flags: NSEvent.ModifierFlags = []
        if cmd { flags.insert(.command) }
        if shift { flags.insert(.shift) }
        let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                 windowNumber: window.windowNumber, context: nil, characters: chars,
                                 charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!
        canvas.keyDown(with: e)
    }

    var rects: [CGRect] { canvas.state.marks.compactMap(\.rect) }
}

@MainActor @Test func drawMoveResizeUndo() {
    let h = CanvasHarness()
    h.canvas.tool = .rect

    h.drag(CGPoint(x: 50, y: 50), CGPoint(x: 150, y: 120))
    #expect(h.rects == [CGRect(x: 50, y: 50, width: 100, height: 70)])
    #expect(h.canvas.selectedID != nil, "a new shape is selected")

    // Grab the left edge away from its handles and move it.
    h.drag(CGPoint(x: 50, y: 62), CGPoint(x: 70, y: 82))
    #expect(h.rects == [CGRect(x: 70, y: 70, width: 100, height: 70)])

    // Pull the bottom-right handle.
    h.drag(CGPoint(x: 170, y: 140), CGPoint(x: 220, y: 180))
    #expect(h.rects == [CGRect(x: 70, y: 70, width: 150, height: 110)])

    h.key(6, "z", cmd: true)
    #expect(h.rects == [CGRect(x: 70, y: 70, width: 100, height: 70)])
    h.key(6, "z", cmd: true, shift: true)
    #expect(h.rects == [CGRect(x: 70, y: 70, width: 150, height: 110)])
}

@MainActor @Test func clickWithoutDragAddsNothingAndLeavesNoUndoStep() {
    let h = CanvasHarness()
    h.canvas.tool = .arrow
    h.click(CGPoint(x: 100, y: 100))
    #expect(h.canvas.state.marks.isEmpty)
    #expect(!h.canvas.isDirty)
}

@MainActor @Test func drawingInsideAnOutlineBoxStillDraws() {
    let h = CanvasHarness()
    h.canvas.tool = .rect
    h.drag(CGPoint(x: 20, y: 20), CGPoint(x: 300, y: 250))
    h.canvas.tool = .arrow
    h.drag(CGPoint(x: 100, y: 100), CGPoint(x: 200, y: 150))
    #expect(h.canvas.state.marks.count == 2)
}

@MainActor @Test func deleteDuplicateAndNudge() {
    let h = CanvasHarness()
    h.canvas.tool = .rect
    h.drag(CGPoint(x: 50, y: 50), CGPoint(x: 100, y: 100))
    h.key(2, "d", cmd: true)
    #expect(h.canvas.state.marks.count == 2)
    h.key(124) // right arrow
    #expect(h.rects.last == CGRect(x: 67, y: 66, width: 50, height: 50))
    h.key(51) // backspace
    #expect(h.canvas.state.marks.count == 1)
}

@MainActor @Test func shiftDrawsASquare() {
    let h = CanvasHarness()
    h.canvas.tool = .ellipse
    h.drag(CGPoint(x: 10, y: 10), CGPoint(x: 110, y: 50), shift: true)
    #expect(h.rects.first?.width == h.rects.first?.height)
}

@MainActor @Test func counterNumbersGoUp() {
    let h = CanvasHarness()
    h.canvas.tool = .counter
    h.click(CGPoint(x: 50, y: 50))
    h.click(CGPoint(x: 150, y: 50))
    let numbers = h.canvas.state.marks.compactMap { if case let .counter(_, n) = $0.kind { n } else { nil } }
    #expect(numbers == [1, 2])
}

@MainActor @Test func cropNewMoveResizeAndReset() {
    let h = CanvasHarness()
    h.canvas.tool = .crop
    h.drag(CGPoint(x: 100, y: 100), CGPoint(x: 300, y: 200))
    #expect(h.canvas.state.crop == CGRect(x: 100, y: 100, width: 200, height: 100))
    // Move inside; it must stay within the image.
    h.drag(CGPoint(x: 200, y: 150), CGPoint(x: 400, y: 150))
    #expect(h.canvas.state.crop == CGRect(x: 200, y: 100, width: 200, height: 100))
    // Resize from the top-left handle.
    h.drag(CGPoint(x: 200, y: 100), CGPoint(x: 150, y: 50))
    #expect(h.canvas.state.crop == CGRect(x: 150, y: 50, width: 250, height: 150))
    h.canvas.resetCrop()
    #expect(h.canvas.state.crop == nil)
    // Grabbing the image corner is the corner handle of the full-image crop.
    h.drag(CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 100))
    #expect(h.canvas.state.crop == CGRect(x: 100, y: 100, width: 300, height: 200))
    h.canvas.resetCrop()
    // After leaving the crop tool the canvas shrinks to the crop.
    h.drag(CGPoint(x: 50, y: 50), CGPoint(x: 150, y: 150))
    h.canvas.tool = .select
    #expect(h.canvas.frame.size == NSSize(width: 100, height: 100))
}

@MainActor @Test func backgroundGrowsTheCanvasAndStyleAppliesToSelection() {
    let h = CanvasHarness()
    h.canvas.updateBackground(key: "t") { $0.enabled = true; $0.padding = 40 }
    #expect(h.canvas.frame.size == NSSize(width: 480, height: 380))
    h.canvas.tool = .rect
    // With padding, canvas point (90, 90) is image point (50, 50).
    h.drag(CGPoint(x: 90, y: 90), CGPoint(x: 140, y: 140))
    #expect(h.rects == [CGRect(x: 50, y: 50, width: 50, height: 50)])
    h.canvas.applyStyle(key: "size") { $0.size = 2 }
    #expect(h.canvas.state.marks.first?.style.size == 2)
}

@MainActor @Test func redactionsAreSolidAndOneUndoStep() {
    let h = CanvasHarness()
    h.canvas.addRedactions([CGRect(x: 10, y: 10, width: 50, height: 20), CGRect(x: 100, y: 40, width: 80, height: 20)])
    #expect(h.canvas.state.marks.count == 2)
    #expect(h.canvas.state.marks.allSatisfy { $0.style.filled && $0.style.color == .black })
    let out = Renderer.export(h.canvas.shot.image, state: h.canvas.state, scale: 1)!
    // Fully covered: the box is black all the way through, nothing of the white image shows.
    #expect(pixel(out, 35, 20).r < 10 && pixel(out, 140, 50).r < 10)
    h.key(6, "z", cmd: true)
    #expect(h.canvas.state.marks.isEmpty)
}

@MainActor @Test func filledRectangleToolDrawsAFilledBox() {
    let h = CanvasHarness()
    h.key(3, "f")
    #expect(Tool.filledRect.key == "f")
    h.canvas.tool = .filledRect
    h.drag(CGPoint(x: 20, y: 20), CGPoint(x: 120, y: 90))
    guard let m = h.canvas.state.marks.first, case .rect = m.kind else { Issue.record("no rect"); return }
    #expect(m.style.filled)
    // Filled boxes can be grabbed in the middle while drawing.
    #expect(m.hit(CGPoint(x: 70, y: 55), tol: 4, s: 1, strict: true))
}

@MainActor @Test func canvasGrowsForShapesOutsideTheImage() {
    let h = CanvasHarness()
    h.canvas.autoExpand = true
    h.canvas.tool = .rect
    h.drag(CGPoint(x: 300, y: 200), CGPoint(x: 460, y: 340))
    #expect(h.canvas.layout.size.width >= 460 && h.canvas.layout.size.height >= 340)
    #expect(h.canvas.frame.size.width >= 460)
    // Off by default: the canvas stays the size of the image.
    let plain = DocLayout(imageSize: CGSize(width: 400, height: 300), state: h.canvas.state, scale: 1, editingCrop: false)
    #expect(plain.size == CGSize(width: 400, height: 300))
    // The export has the grown size and a white filled extension.
    let img = makeImage(400, 300, .black)
    let out = Renderer.export(img, state: h.canvas.state, scale: 1, autoExpand: true)
    #expect(out != nil && out!.width >= 460 && out!.height >= 340)
    if let out { let p = pixel(out, out.width - 1, 5); #expect(p.r > 250 && p.g > 250 && p.b > 250, "\(p) \(out.width)x\(out.height)") }
}

@MainActor @Test func inverseArrowDirectionAndOptionFlip() {
    let h = CanvasHarness()
    h.canvas.tool = .arrow
    h.drag(CGPoint(x: 10, y: 10), CGPoint(x: 100, y: 10))
    h.drag(CGPoint(x: 10, y: 50), CGPoint(x: 100, y: 50), option: true)
    h.canvas.inverseArrow = true
    h.drag(CGPoint(x: 10, y: 90), CGPoint(x: 100, y: 90))
    h.drag(CGPoint(x: 10, y: 130), CGPoint(x: 100, y: 130), option: true)
    let ends = h.canvas.state.marks.compactMap { m -> CGFloat? in if case let .arrow(_, b) = m.kind { b.x } else { nil } }
    #expect(ends == [100, 10, 10, 100])
}

@MainActor @Test func plusAndMinusChangeToolSize() {
    let h = CanvasHarness()
    h.canvas.tool = .arrow
    h.canvas.style.size = 1
    h.key(24, "=")
    #expect(h.canvas.style.size == 2)
    h.key(24, "=")
    #expect(h.canvas.style.size == 2)
    h.key(27, "-")
    h.key(27, "-")
    h.key(27, "-")
    #expect(h.canvas.style.size == 0)
    // A selected shape changes too, as one undo step per burst.
    h.canvas.tool = .rect
    h.drag(CGPoint(x: 20, y: 20), CGPoint(x: 100, y: 80))
    h.key(24, "=")
    #expect(h.canvas.state.marks[0].style.size == 1)
}

@MainActor @Test func copyAndPasteAnObject() {
    let h = CanvasHarness()
    h.canvas.tool = .rect
    h.drag(CGPoint(x: 20, y: 20), CGPoint(x: 100, y: 80))
    #expect(h.canvas.selected != nil)
    h.key(8, "c", cmd: true)
    h.key(9, "v", cmd: true)
    #expect(h.canvas.state.marks.count == 2)
    #expect(h.rects[1] == h.rects[0].offsetBy(dx: 16, dy: 16))
    #expect(h.canvas.selected?.id == h.canvas.state.marks[1].id)
}

@Test func colourNamesMatchThePalette() {
    #expect(Palette.names.count == Palette.colors.count)
    #expect(Palette.name(of: Palette.colors[0]) == "Red")
    #expect(Palette.name(of: NSColor(srgbRed: 0.1, green: 0.2, blue: 0.3, alpha: 1)) == "Custom")
}

// MARK: Images, arrow styles, line styles

@MainActor @Test func addedImageCanBeSelectedMovedResizedAndDeleted() {
    let h = CanvasHarness()
    h.canvas.addImage(Shot(image: makeImage(100, 50, .red), scale: 1))
    guard let m = h.canvas.selected, case .image = m.kind, let r = m.rect else { Issue.record("no image mark"); return }
    // Centred in the image.
    #expect(r == CGRect(x: 150, y: 125, width: 100, height: 50))
    // Move with the select tool.
    h.drag(CGPoint(x: 200, y: 150), CGPoint(x: 220, y: 160))
    #expect(h.canvas.selected?.rect == r.offsetBy(dx: 20, dy: 10))
    // Resize from the bottom right handle.
    let br = h.canvas.selected!.handles()[4]
    h.drag(br, CGPoint(x: br.x + 30, y: br.y + 30))
    #expect(h.canvas.selected?.rect?.width == 130)
    h.key(51, "\u{7f}")
    #expect(h.canvas.state.marks.isEmpty)
    h.canvas.undo()
    #expect(h.canvas.state.marks.count == 1)
}

@MainActor @Test func largeAddedImageIsShrunkToFit() {
    let h = CanvasHarness()
    h.canvas.addImage(Shot(image: makeImage(1000, 500, .blue), scale: 1))
    let r = h.canvas.selected!.rect!
    #expect(r.width <= 240 && abs(r.width / r.height - 2) < 0.05)
}

@MainActor @Test func imageIsRenderedIntoTheExport() {
    var state = DocState()
    state.marks = [Mark(kind: .image(CGRect(x: 10, y: 10, width: 20, height: 20), makeImage(20, 20, .red)), style: MarkStyle())]
    let out = Renderer.export(makeImage(100, 100, .white), state: state, scale: 1)!
    let inside = pixel(out, 20, 20), outside = pixel(out, 60, 60)
    #expect(inside.r > 200 && inside.g < 60)
    #expect(outside.g > 200)
}

@MainActor @Test func arrowStylesDrawDifferentShapes() {
    func render(_ style: Int) -> CGImage {
        var st = MarkStyle()
        st.arrow = style
        st.color = .black
        var state = DocState()
        state.marks = [Mark(kind: .arrow(CGPoint(x: 20, y: 60), CGPoint(x: 180, y: 60)), style: st)]
        return Renderer.export(makeImage(200, 120, .white), state: state, scale: 1)!
    }
    func dark(_ img: CGImage, _ x: Int, _ y: Int) -> Bool { pixel(img, x, y).r < 100 }
    let classic = render(0), open = render(1), double = render(2), dot = render(3), curved = render(4)
    // Near the start point only the double ended arrow has a head (wide), the others only the thin shaft.
    #expect(dark(double, 30, 56) && !dark(classic, 30, 56))
    // The open head is a V, so the middle of the head area is empty.
    #expect(dark(classic, 168, 56) && !dark(open, 168, 56))
    // The dot is round and wider than the shaft.
    #expect(dark(dot, 180, 54))
    // The curved arrow bends away from the straight line.
    #expect(!dark(curved, 100, 60) && (0..<120).contains { dark(curved, 100, $0) })
}

@MainActor @Test func curvedArrowIsHitOnItsCurve() {
    var st = MarkStyle()
    st.arrow = 4
    let m = Mark(kind: .arrow(CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0)), style: st)
    let c = m.arrowPoints(CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0))[8]
    #expect(m.hit(c, tol: 2, s: 1, strict: true))
    #expect(!m.hit(CGPoint(x: 50, y: 0), tol: 2, s: 1, strict: true))
    #expect(m.bounds(1).height > 10)
}

@MainActor @Test func lineStylesBreakTheStroke() {
    func row(_ dash: Int) -> [Bool] {
        var st = MarkStyle()
        st.dash = dash
        st.color = .black
        var state = DocState()
        state.marks = [Mark(kind: .line(CGPoint(x: 10, y: 30), CGPoint(x: 190, y: 30)), style: st)]
        let img = Renderer.export(makeImage(200, 60, .white), state: state, scale: 1)!
        return (12..<188).map { pixel(img, $0, 30).r < 128 }
    }
    #expect(row(0).allSatisfy { $0 })
    #expect(row(1).contains(false) && row(1).contains(true))
    let dots = row(2)
    #expect(dots.contains(false) && dots.contains(true))
    #expect(row(1).filter { $0 }.count > dots.filter { $0 }.count)
    // Rectangles and ellipses follow the same style.
    var st = MarkStyle()
    st.dash = 1
    st.color = .black
    var state = DocState()
    state.marks = [Mark(kind: .rect(CGRect(x: 10, y: 10, width: 180, height: 40)), style: st)]
    let img = Renderer.export(makeImage(200, 60, .white), state: state, scale: 1)!
    #expect((12..<188).contains { pixel(img, $0, 10).r > 200 })
}

@MainActor @Test func imageToolKeyDoesNotSelectATool() {
    let h = CanvasHarness()
    h.canvas.tool = .rect
    h.key(0, "")
    #expect(h.canvas.tool == .rect)
}
