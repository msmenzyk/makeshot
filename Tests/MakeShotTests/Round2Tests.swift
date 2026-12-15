import AppKit
import Testing
@testable import MakeShot

// MARK: Rotate and flip

@Test func orientationMapsPoints() {
    let size = CGSize(width: 100, height: 40)
    #expect(Orientation.rotateRight.size(size) == CGSize(width: 40, height: 100))
    // Top-left goes to top-right when rotating right.
    #expect(Orientation.rotateRight.point(CGPoint(x: 0, y: 0), in: size) == CGPoint(x: 40, y: 0))
    #expect(Orientation.rotateLeft.point(CGPoint(x: 0, y: 0), in: size) == CGPoint(x: 0, y: 100))
    #expect(Orientation.flipH.point(CGPoint(x: 10, y: 5), in: size) == CGPoint(x: 90, y: 5))
    #expect(Orientation.flipV.point(CGPoint(x: 10, y: 5), in: size) == CGPoint(x: 10, y: 35))
    // Four right turns bring a rectangle back.
    var r = CGRect(x: 10, y: 5, width: 30, height: 20), s = size
    for _ in 0..<4 { r = Orientation.rotateRight.rect(r, in: s); s = Orientation.rotateRight.size(s) }
    #expect(r == CGRect(x: 10, y: 5, width: 30, height: 20))
}

@Test func rotatingTheImageMovesPixelsLikeTheMarks() {
    // Red block in the top-left of a 100x40 image.
    let ctx = CGContext(data: nil, width: 100, height: 40, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(NSColor.white.cgColor); ctx.fill(CGRect(x: 0, y: 0, width: 100, height: 40))
    ctx.setFillColor(NSColor.red.cgColor); ctx.fill(CGRect(x: 0, y: 30, width: 10, height: 10)) // top-left (bottom-left origin)
    let img = ctx.makeImage()!
    for o in Orientation.allCases {
        let out = ImageOps.oriented(img, o)!
        let size = o.size(CGSize(width: 100, height: 40))
        #expect(out.width == Int(size.width) && out.height == Int(size.height))
        let p = o.point(CGPoint(x: 5, y: 5), in: CGSize(width: 100, height: 40))
        #expect(pixel(out, Int(p.x), Int(p.y)).r > 200 && pixel(out, Int(p.x), Int(p.y)).g < 60, "\(o)")
    }
}

@MainActor @Test func rotatingTheCanvasMovesMarksAndIsOneUndoStep() {
    let h = CanvasHarness(width: 200, height: 100)
    let c = h.canvas
    c.tool = .rect
    h.drag(CGPoint(x: 10, y: 10), CGPoint(x: 50, y: 30))
    c.orient(.rotateRight)
    #expect(c.imageSize == CGSize(width: 100, height: 200))
    #expect(c.state.marks[0].rect == CGRect(x: 70, y: 10, width: 20, height: 40))
    c.undo()
    #expect(c.imageSize == CGSize(width: 200, height: 100))
    #expect(c.state.marks[0].rect == CGRect(x: 10, y: 10, width: 40, height: 20))
}

// MARK: Resize

@Test func resizeKeepsTheRatioWhenLocked() {
    let base = CGSize(width: 1000, height: 600)
    #expect(ResizeMath.linked(.width, value: 500, base: base, lock: true, current: base) == CGSize(width: 500, height: 300))
    #expect(ResizeMath.linked(.height, value: 300, base: base, lock: true, current: base) == CGSize(width: 500, height: 300))
    #expect(ResizeMath.linked(.width, value: 500, base: base, lock: false, current: base) == CGSize(width: 500, height: 600))
    #expect(ResizeMath.linked(.width, value: 0, base: base, lock: false, current: base).width == 1)
    #expect(ResizeMath.scale(2, from: 1000, to: 500) == 1)
    #expect(ResizeMath.scale(2, from: 1000, to: 100) == 1)
}

@MainActor @Test func exportHonoursTheOutputSize() {
    var st = DocState()
    st.outputSize = CGSize(width: 50, height: 25)
    let out = Renderer.export(makeImage(100, 50, .red), state: st, scale: 1)!
    #expect(out.width == 50 && out.height == 25)
}

// MARK: Smart highlighter

@Test func smartHighlightSnapsToTextLines() {
    let lines = [CGRect(x: 10, y: 10, width: 200, height: 14), CGRect(x: 10, y: 40, width: 200, height: 14)]
    // A rough drag over the first line, a bit too low and short.
    let one = SmartHighlight.snap(CGRect(x: 50, y: 14, width: 60, height: 12), lines: lines)
    #expect(one.count == 1)
    #expect(one[0].minY < 10 && one[0].maxY > 24 && one[0].maxY < 27)
    #expect(one[0].minX < 50 && one[0].maxX > 110 && one[0].maxX < 114)
    // Across both lines: whole lines.
    let two = SmartHighlight.snap(CGRect(x: 50, y: 12, width: 60, height: 40), lines: lines)
    #expect(two.count == 2 && two[0].width > 200)
    // Nothing under the drag: no change.
    #expect(SmartHighlight.snap(CGRect(x: 50, y: 100, width: 60, height: 12), lines: lines).isEmpty)
}

@MainActor @Test func highlighterUsesTextLinesWhenKnown() {
    let h = CanvasHarness(width: 300, height: 100)
    let c = h.canvas
    c.textLines = [CGRect(x: 20, y: 30, width: 200, height: 16)]
    c.tool = .highlight
    h.drag(CGPoint(x: 40, y: 34), CGPoint(x: 120, y: 52))
    guard case let .highlight(r)? = c.state.marks.first?.kind else { Issue.record("no highlight"); return }
    #expect(r.minY < 30 && r.maxY > 46 && r.maxY < 48)
    c.smartHighlight = false
    h.drag(CGPoint(x: 40, y: 70), CGPoint(x: 120, y: 90))
    #expect(c.state.marks.count == 2)
    c.smartHighlight = true
}

// MARK: Text styles, Black Out

@MainActor @Test func everyTextStyleRenders() {
    for style in 0..<Palette.textStyles.count {
        var st = DocState()
        var ms = MarkStyle()
        ms.textStyle = style
        ms.color = .black
        st.marks = [Mark(kind: .text(CGPoint(x: 10, y: 10), "Hi"), style: ms)]
        let out = Renderer.export(makeImage(200, 100, .white), state: st, scale: 1)
        #expect(out != nil)
    }
    #expect(Palette.textStyles.count >= 4)
    var ms = MarkStyle()
    ms.textStyle = 3
    let label = Mark(kind: .text(.zero, "Hello"), style: ms)
    let r = label.textRect(1)
    #expect(label.textCorner(r, 1) == r.height / 2) // a pill
    ms.textStyle = 2
    #expect(Mark(kind: .text(.zero, "Hello"), style: ms).textPadding(1) == 0)
}

@MainActor @Test func blackOutIsSolid() {
    var st = DocState()
    var ms = MarkStyle()
    ms.blackOut = true
    st.marks = [Mark(kind: .pixelate(CGRect(x: 20, y: 20, width: 40, height: 40)), style: ms)]
    let out = Renderer.export(makeImage(100, 100, .white), state: st, scale: 1)!
    #expect(pixel(out, 40, 40).r < 5)
    #expect(pixel(out, 90, 90).r > 250)
}

// MARK: Crop aspect

@Test func cropAspectRatios() {
    #expect(CropAspect.allCases.map(\.title) == ["Free", "1:1", "4:3", "16:9", "9:16", "5:4"])
    let full = CGRect(x: 0, y: 0, width: 400, height: 300)
    #expect(CropAspect.square.fit(in: full) == CGRect(x: 50, y: 0, width: 300, height: 300))
    #expect(CropAspect.r16x9.fit(in: full) == CGRect(x: 0, y: 38, width: 400, height: 225))
    #expect(CropAspect.free.fit(in: full) == full)
    // Dragging keeps the ratio and stays inside the image.
    let r = CropAspect.r4x3.rect(anchor: CGPoint(x: 100, y: 100), to: CGPoint(x: 700, y: 150), in: full)
    #expect(r.maxX <= 400 && r.maxY <= 300)
    #expect(abs(r.width / r.height - 4.0 / 3) < 0.01)
    let up = CropAspect.square.rect(anchor: CGPoint(x: 200, y: 200), to: CGPoint(x: 150, y: 100), in: full)
    #expect(up.width == up.height && up.maxX == 200 && up.maxY == 200)
    // Edge handle: the other side follows.
    let e = CropAspect.square.resize(CGRect(x: 100, y: 100, width: 100, height: 100), handle: 3, to: CGPoint(x: 250, y: 150), in: full)
    #expect(e.width == 150 && e.height == 150)
}

@MainActor @Test func pickingARatioFitsTheCrop() {
    let h = CanvasHarness(width: 400, height: 300)
    let c = h.canvas
    c.tool = .crop
    c.setCropAspect(.square)
    #expect(c.state.crop == CGRect(x: 50, y: 0, width: 300, height: 300))
    h.drag(CGPoint(x: 10, y: 10), CGPoint(x: 150, y: 80))
    let r = c.state.crop!
    #expect(abs(r.width - r.height) < 0.5)
}

// MARK: Interaction

@Test func shiftLocksTheMoveAxis() {
    #expect(Geo.lockAxis(10, 3) == (10, 0))
    #expect(Geo.lockAxis(-2, 9) == (0, 9))
}

@MainActor @Test func optionDragDuplicates() {
    let h = CanvasHarness()
    let c = h.canvas
    c.tool = .rect
    h.drag(CGPoint(x: 50, y: 50), CGPoint(x: 100, y: 90))
    c.tool = .select
    h.drag(CGPoint(x: 70, y: 60), CGPoint(x: 170, y: 60), option: true)
    #expect(c.state.marks.count == 2)
    #expect(c.state.marks[0].rect == CGRect(x: 50, y: 50, width: 50, height: 40))
    #expect(c.state.marks[1].rect == CGRect(x: 150, y: 50, width: 50, height: 40))
    #expect(c.state.marks[0].id != c.state.marks[1].id)
    c.undo()
    #expect(c.state.marks.count == 1)
}

@MainActor @Test func lockedCanvasIgnoresEdits() {
    let h = CanvasHarness()
    let c = h.canvas
    c.tool = .rect
    h.drag(CGPoint(x: 50, y: 50), CGPoint(x: 100, y: 90))
    c.isLocked = true
    h.drag(CGPoint(x: 120, y: 120), CGPoint(x: 200, y: 200))
    h.drag(CGPoint(x: 75, y: 70), CGPoint(x: 175, y: 70))
    h.key(51)
    #expect(c.state.marks.count == 1)
    #expect(c.state.marks[0].rect == CGRect(x: 50, y: 50, width: 50, height: 40))
    c.isLocked = false
    h.drag(CGPoint(x: 120, y: 120), CGPoint(x: 200, y: 200))
    #expect(c.state.marks.count == 2)
}

// MARK: Saved colours and backgrounds

@Test func savedColoursAndBackgrounds() {
    let d = UserDefaults(suiteName: "makeshot-test-\(UUID().uuidString)")!
    SavedStyles.addColor(0xFF0000, d)
    SavedStyles.addColor(0x00FF00, d)
    SavedStyles.addColor(0xFF0000, d)
    #expect(SavedStyles.colors(d) == [0xFF0000, 0x00FF00])
    for i in 0..<20 { SavedStyles.addColor(i, d) }
    #expect(SavedStyles.colors(d).count == SavedStyles.maxColors)
    SavedStyles.removeColor(19, d)
    #expect(!SavedStyles.colors(d).contains(19))

    SavedStyles.addBackground([0x112233, 0x445566], d)
    SavedStyles.addBackground([0x112233], d) // needs two stops
    #expect(SavedStyles.backgrounds(d) == [[0x112233, 0x445566]])
    SavedStyles.removeBackground(at: 0, d)
    #expect(SavedStyles.backgrounds(d).isEmpty)

    var bg = Background()
    #expect(bg.stops.count == 2)
    bg.custom = [0xFF0000, 0x0000FF]
    #expect(Palette.hexValue(of: bg.stops[0]) == 0xFF0000)
}

// MARK: Project files

@MainActor @Test func projectRoundTripKeepsMarksEditable() throws {
    var st = DocState()
    var s1 = MarkStyle(); s1.color = .systemGreen; s1.arrow = 4; s1.dash = 1; s1.size = 2
    var s2 = MarkStyle(); s2.textStyle = 3
    var s3 = MarkStyle(); s3.blackOut = true
    st.marks = [Mark(kind: .arrow(CGPoint(x: 1, y: 2), CGPoint(x: 30, y: 40)), style: s1),
                Mark(kind: .text(CGPoint(x: 5, y: 6), "Hello"), style: s2),
                Mark(kind: .counter(CGPoint(x: 9, y: 9), 4), style: MarkStyle()),
                Mark(kind: .pencil([CGPoint(x: 1, y: 1), CGPoint(x: 2, y: 3)]), style: MarkStyle()),
                Mark(kind: .pixelate(CGRect(x: 4, y: 4, width: 10, height: 10)), style: s3),
                Mark(kind: .image(CGRect(x: 0, y: 0, width: 8, height: 8), makeImage(8, 8, .blue)), style: MarkStyle())]
    st.crop = CGRect(x: 2, y: 2, width: 50, height: 40)
    st.bg.enabled = true
    st.bg.custom = [0x112233, 0x445566]
    st.base = makeImage(60, 80, .green)
    st.transformed = true
    st.outputSize = CGSize(width: 30, height: 40)
    var project = Project(base: makeImage(80, 60, .white), scale: 2, windowRaw: makeImage(10, 10, .red), state: st)
    project.locked = true
    project.resultSize = CGSize(width: 30, height: 40)

    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("makeshot-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("a.makeshot")
    #expect(ProjectStore.save(project, to: url))
    #expect(ProjectStore.save(project, to: url)) // saving over an old package works

    let back = try #require(ProjectStore.load(url))
    #expect(back.base.width == 80 && back.scale == 2 && back.locked)
    #expect(back.windowRaw?.width == 10)
    #expect(back.state.base?.width == 60)
    #expect(back.state.marks.count == 6)
    #expect(back.state.marks.map(\.id) == st.marks.map(\.id))
    #expect(back.state.marks[0].style.arrow == 4 && back.state.marks[0].style.dash == 1 && back.state.marks[0].style.size == 2)
    #expect(back.state.marks[1].style.textStyle == 3)
    #expect(back.state.marks[4].style.blackOut)
    if case let .text(p, t) = back.state.marks[1].kind { #expect(p == CGPoint(x: 5, y: 6) && t == "Hello") } else { Issue.record("text") }
    if case let .image(r, img) = back.state.marks[5].kind { #expect(r.width == 8 && img.width == 8) } else { Issue.record("image") }
    #expect(back.state.crop == st.crop)
    #expect(back.state.bg.custom == [0x112233, 0x445566] && back.state.bg.enabled)
    #expect(back.state.outputSize == CGSize(width: 30, height: 40) && back.state.transformed)
    #expect(Palette.hexValue(of: back.state.marks[0].style.color) == Palette.hexValue(of: .systemGreen))

    // Sidecars are found again by file path, but only while the picture size matches.
    let file = dir.appendingPathComponent("shot.png")
    ProjectStore.saveSidecar(project, for: file, in: dir)
    #expect(ProjectStore.project(for: file, resultSize: CGSize(width: 30, height: 40), in: dir) != nil)
    #expect(ProjectStore.project(for: file, resultSize: CGSize(width: 31, height: 40), in: dir) == nil)
    #expect(ProjectStore.project(for: dir.appendingPathComponent("other.png"), resultSize: CGSize(width: 30, height: 40), in: dir) == nil)
}

@Test func damagedProjectIsRejected() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("makeshot-test-\(UUID().uuidString).makeshot")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    #expect(ProjectStore.load(dir) == nil)
}

@MainActor @Test func windowShotsKeepTheRawImage() {
    var shot = Shot(image: makeImage(20, 20, .white), scale: 1)
    shot.windowRaw = makeImage(10, 10, .red)
    #expect(ShotProcessor.process(shot, OutputOptions()).windowRaw != nil)
    #expect(ShotProcessor.process(shot, OutputOptions(border: true)).windowRaw == nil)
    let c = AnnotateCanvas(shot: shot)
    #expect(c.canChangeWindowBackground)
    c.orient(.flipH)
    #expect(!c.canChangeWindowBackground)
}

// MARK: Safety

@MainActor @Test func hostileProjectJSONIsClamped() throws {
    let project = Project(base: makeImage(20, 20, .white), scale: 1, windowRaw: nil, state: DocState())
    var j = ProjectStore.json(for: project)
    var bad = ProjectJSON.MarkJSON(id: UUID().uuidString, kind: "rect",
                                   style: ProjectJSON.Style(color: .init(r: 0, g: 0, b: 0, a: 1), size: 99, textStyle: 99, arrow: -4, dash: 99, filled: false, blur: false, blackOut: false))
    bad.rect = .init(CGRect(x: 0, y: 0, width: Double.infinity, height: 5))
    var badPoint = bad
    badPoint.id = UUID().uuidString; badPoint.kind = "line"; badPoint.rect = nil
    badPoint.points = [.init(CGPoint(x: 1, y: 1)), .init(CGPoint(x: Double.nan, y: 2))]
    var good = bad
    good.id = UUID().uuidString; good.rect = .init(CGRect(x: 1, y: 1, width: 5, height: 5))
    j.marks = [bad, badPoint, good]
    j.crop = .init(CGRect(x: 0, y: 0, width: Double.nan, height: 5))
    j.bg.padding = 1e9; j.bg.radius = -50
    j.outputSize = [1e12, -3]
    let st = ProjectStore.state(from: j, images: [:], current: nil)
    #expect(st.marks.count == 1)
    #expect(st.marks[0].style.size == 2 && st.marks[0].style.textStyle == Palette.textStyles.count - 1 && st.marks[0].style.arrow == 0)
    #expect(st.crop == nil)
    #expect(st.bg.padding == 160 && st.bg.radius == 0)
    #expect(st.outputSize == CGSize(width: CGFloat(ResizeMath.limit), height: 1))
    j.outputSize = [Double.nan, 5]
    #expect(ProjectStore.state(from: j, images: [:], current: nil).outputSize == nil)

    // A bad scale rejects the whole file.
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("makeshot-test-\(UUID().uuidString).makeshot")
    defer { try? FileManager.default.removeItem(at: dir) }
    #expect(ProjectStore.save(project, to: dir))
    #expect(ProjectStore.load(dir) != nil)
    j.scale = Double.infinity
    let data = Data(#"{"version":1,"scale":1e999}"#.utf8)
    #expect(FileManager.default.createFile(atPath: dir.appendingPathComponent("project.json").path, contents: data))
    #expect(ProjectStore.load(dir) == nil)
}

@MainActor @Test func redactionKeepsNoSidecar() {
    var st = DocState()
    #expect(!ProjectStore.hidesContent(st))
    st.marks = [Mark(kind: .rect(CGRect(x: 0, y: 0, width: 5, height: 5)), style: MarkStyle())]
    #expect(!ProjectStore.hidesContent(st))
    var black = MarkStyle(); black.color = .black; black.filled = true
    #expect(ProjectStore.hidesContent(DocState(marks: [Mark(kind: .rect(CGRect(x: 0, y: 0, width: 5, height: 5)), style: black)])))
    var bo = MarkStyle(); bo.blackOut = true
    #expect(ProjectStore.hidesContent(DocState(marks: [Mark(kind: .pixelate(CGRect(x: 0, y: 0, width: 5, height: 5)), style: bo)])))

    // A stored sidecar is removed, and clearing deletes the rest.
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("makeshot-test-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    let p = Project(base: makeImage(10, 10, .white), scale: 1, windowRaw: nil, state: st)
    let file = dir.appendingPathComponent("a.png"), other = dir.appendingPathComponent("b.png")
    ProjectStore.saveSidecar(p, for: file, in: dir)
    ProjectStore.saveSidecar(p, for: other, in: dir)
    #expect(FileManager.default.fileExists(atPath: ProjectStore.sidecar(for: file, in: dir).path))
    ProjectStore.removeSidecar(for: file, in: dir)
    #expect(!FileManager.default.fileExists(atPath: ProjectStore.sidecar(for: file, in: dir).path))
    #expect(ProjectStore.clearSidecars(in: dir) == 1)
}
