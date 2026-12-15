import AppKit
import Testing
@testable import MakeShot

// MARK: Helpers

/// Solid image, or one with a coloured left half when `left` is given.
func makeImage(_ w: Int, _ h: Int, _ color: NSColor, left: NSColor? = nil) -> CGImage {
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(color.cgColor)
    ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    if let left {
        ctx.setFillColor(left.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: w / 2, height: h))
    }
    return ctx.makeImage()!
}

/// RGB (0...255) at a pixel, top-left origin.
func pixel(_ img: CGImage, _ x: Int, _ y: Int) -> (r: Int, g: Int, b: Int) {
    let rep = NSBitmapImageRep(cgImage: img)
    let c = rep.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!
    return (Int(c.redComponent * 255), Int(c.greenComponent * 255), Int(c.blueComponent * 255))
}

// MARK: Geometry

@Test func resizeFromEveryHandle() {
    let r = CGRect(x: 10, y: 10, width: 100, height: 50)
    #expect(Geo.resize(r, handle: 4, to: CGPoint(x: 210, y: 110)) == CGRect(x: 10, y: 10, width: 200, height: 100))
    #expect(Geo.resize(r, handle: 0, to: CGPoint(x: 0, y: 0)) == CGRect(x: 0, y: 0, width: 110, height: 60))
    #expect(Geo.resize(r, handle: 1, to: CGPoint(x: 999, y: 30)) == CGRect(x: 10, y: 30, width: 100, height: 30))
    // Dragging past the opposite edge flips the box instead of making it negative.
    #expect(Geo.resize(r, handle: 3, to: CGPoint(x: 0, y: 0)) == CGRect(x: 0, y: 10, width: 10, height: 50))
}

@Test func snapAndDistance() {
    let p = Geo.snap45(from: .zero, to: CGPoint(x: 100, y: 8))
    #expect(abs(p.y) < 0.001 && abs(p.x - 100.32) < 0.1)
    #expect(Geo.distance(CGPoint(x: 5, y: 5), .zero, CGPoint(x: 10, y: 0)) == 5)
    #expect(Geo.rect(.zero, CGPoint(x: 30, y: -10), square: true) == CGRect(x: 0, y: -30, width: 30, height: 30))
}

@Test func outlineRectIsHitOnlyNearItsEdgeWhileDrawing() {
    let m = Mark(kind: .rect(CGRect(x: 0, y: 0, width: 100, height: 100)), style: MarkStyle())
    #expect(m.hit(CGPoint(x: 1, y: 50), tol: 4, s: 1, strict: true))
    #expect(!m.hit(CGPoint(x: 50, y: 50), tol: 4, s: 1, strict: true))
    // With the select tool the whole box can be grabbed.
    #expect(m.hit(CGPoint(x: 50, y: 50), tol: 4, s: 1, strict: false))
    var filled = m
    filled.style.filled = true
    #expect(filled.hit(CGPoint(x: 50, y: 50), tol: 4, s: 1, strict: true))
}

@Test func moveAndResizeMarks() {
    let arrow = Mark(kind: .arrow(.zero, CGPoint(x: 10, y: 0)), style: MarkStyle())
    guard case let .arrow(a, b) = arrow.moved(5, 5).kind else { Issue.record("kind changed"); return }
    #expect(a == CGPoint(x: 5, y: 5) && b == CGPoint(x: 15, y: 5))
    guard case let .arrow(_, b2) = arrow.resized(handle: 1, to: CGPoint(x: 50, y: 50), shift: false).kind else { return }
    #expect(b2 == CGPoint(x: 50, y: 50))
    let box = Mark(kind: .pixelate(CGRect(x: 0, y: 0, width: 10, height: 10)), style: MarkStyle())
    #expect(box.resized(handle: 4, to: CGPoint(x: 40, y: 20), shift: false).rect == CGRect(x: 0, y: 0, width: 40, height: 20))
    #expect(box.handles().count == 8 && arrow.handles().count == 2)
}

// MARK: Layout and export

@Test func layoutWithCropAndBackgroundMapsBothWays() {
    var st = DocState()
    st.crop = CGRect(x: 100, y: 50, width: 200, height: 100)
    st.bg.enabled = true
    st.bg.padding = 20
    let l = DocLayout(imageSize: CGSize(width: 400, height: 300), state: st, scale: 2, editingCrop: false)
    #expect(l.size == CGSize(width: 280, height: 180))
    let p = CGPoint(x: 120, y: 70)
    #expect(l.toImage(l.toDoc(p)) == p)
    #expect(l.toDoc(CGPoint(x: 100, y: 50)) == CGPoint(x: 40, y: 40))
    // While the crop tool is active the whole image is shown, without background.
    let editing = DocLayout(imageSize: CGSize(width: 400, height: 300), state: st, scale: 2, editingCrop: true)
    #expect(editing.size == CGSize(width: 400, height: 300))
}

@MainActor @Test func exportCropsToTheChosenArea() {
    let img = makeImage(200, 100, .blue, left: .red)
    var st = DocState()
    st.crop = CGRect(x: 0, y: 0, width: 50, height: 40)
    let out = Renderer.export(img, state: st, scale: 1)!
    #expect(out.width == 50 && out.height == 40)
    #expect(pixel(out, 25, 20).r > 200) // left half is red
}

@MainActor @Test func backgroundGradientFillsTheCorners() {
    let img = makeImage(100, 60, .red)
    var st = DocState()
    st.bg = Background(enabled: true, preset: 0, padding: 30, radius: 0, shadow: false)
    let out = Renderer.export(img, state: st, scale: 1)!
    #expect(out.width == 160 && out.height == 120)
    // Every corner must be painted (it was dark before the fix), and close to the Pool preset colours.
    for (x, y) in [(1, 1), (158, 1), (1, 118), (158, 118)] {
        let c = pixel(out, x, y)
        #expect(c.r + c.g + c.b > 150, "corner \(x),\(y) is \(c)")
    }
    let topLeft = pixel(out, 1, 1)
    // Light pool blue at the top-left, dark pool blue at the bottom-right (colour space conversion moves values a little).
    let bottomRight = pixel(out, 158, 118)
    #expect(topLeft.b > 220 && topLeft.r > 110)
    #expect(bottomRight.r < 40 && bottomRight.b > 120 && bottomRight.b < 190)
    #expect(pixel(out, 80, 60).r > 200) // the screenshot sits in the middle
}

@MainActor @Test func marksAreDrawnInExport() {
    let img = makeImage(120, 120, .white)
    var st = DocState()
    var style = MarkStyle()
    style.color = .black
    style.filled = true
    st.marks = [Mark(kind: .rect(CGRect(x: 20, y: 20, width: 40, height: 40)), style: style)]
    let out = Renderer.export(img, state: st, scale: 1)!
    #expect(pixel(out, 40, 40).r < 40)
    #expect(pixel(out, 100, 100).r > 230)
}

@MainActor @Test func spotlightDarkensOnlyOutside() {
    let img = makeImage(100, 100, .white)
    var st = DocState()
    st.marks = [Mark(kind: .spotlight(CGRect(x: 30, y: 30, width: 40, height: 40)), style: MarkStyle())]
    let out = Renderer.export(img, state: st, scale: 1)!
    #expect(pixel(out, 50, 50).r > 230)
    #expect(pixel(out, 5, 5).r < 140)
}

@MainActor @Test func pixelateAndBlurChangeTheArea() {
    let img = makeImage(100, 100, .blue, left: .red)
    for blur in [false, true] {
        var st = DocState()
        var style = MarkStyle()
        style.blur = blur
        st.marks = [Mark(kind: .pixelate(CGRect(x: 25, y: 0, width: 50, height: 100)), style: style)]
        let out = Renderer.export(img, state: st, scale: 1)!
        // At the red/blue border the colours get mixed.
        let c = pixel(out, 50, 50)
        #expect(c.r > 20 && c.b > 20, "blur=\(blur) gave \(c)")
        #expect(pixel(out, 5, 50).r > 200) // outside the area nothing changes
    }
}

@MainActor @Test func textAndCounterRender() {
    let img = makeImage(300, 120, .white)
    var st = DocState()
    var style = MarkStyle()
    style.textStyle = 1
    style.color = .black
    st.marks = [Mark(kind: .text(CGPoint(x: 10, y: 10), "Hello"), style: style),
                Mark(kind: .counter(CGPoint(x: 250, y: 60), 3), style: style)]
    let out = Renderer.export(img, state: st, scale: 1)!
    #expect(pixel(out, 14, 14).r < 60)   // box behind the text
    #expect(pixel(out, 250, 50).r < 120 || pixel(out, 240, 60).r < 120) // counter disc
}

// MARK: Selection overlay

@MainActor @Test func areaSelectionIsAMask() {
    let v = OverlayView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
    v.frozen = makeImage(600, 400, .white)
    v.scale = 1
    v.allowWindowMode = false
    v.start = NSPoint(x: 100, y: 200)
    v.current = NSPoint(x: 300, y: 350)
    let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
    v.cacheDisplay(in: v.bounds, to: rep)
    let img = rep.cgImage!
    let k = CGFloat(img.width) / v.bounds.width
    func at(_ x: CGFloat, _ y: CGFloat) -> Int { pixel(img, Int(x * k), Int((v.bounds.height - y) * k)).r }
    #expect(at(200, 280) > 245)      // inside the selection: the real screen, not dimmed
    #expect(at(500, 100) < 140)      // outside: clearly dimmed
    #expect(at(500, 100) > 90)       // but still readable
}

// MARK: File names

@MainActor @Test func fileNameTemplate() {
    let p = Prefs.shared
    let saved = (p.nameTemplate, p.utcTime, p.retinaSuffix, p.format)
    defer { p.nameTemplate = saved.0; p.utcTime = saved.1; p.retinaSuffix = saved.2; p.format = saved.3 }
    p.nameTemplate = "Screenshot_%y%m%d%H%M%S"
    p.utcTime = true
    p.retinaSuffix = true
    p.format = "png"
    let date = Date(timeIntervalSince1970: 1_765_000_000) // 2025-12-06 05:46:40 UTC
    #expect(p.fileName(date: date, retina: true) == "Screenshot_20251206054640@2x.png")
    #expect(p.fileName(date: date, retina: false) == "Screenshot_20251206054640.png")
}

@MainActor @Test func overlayCoversTheWholeScreenIncludingTheMenuBar() throws {
    let screen = try #require(NSScreen.main)
    let w = OverlayWindow(screen: screen, frozen: makeImage(10, 10, .white), mode: .area, allowWindowMode: true, windows: [])
    w.orderFrontRegardless()
    defer { w.orderOut(nil) }
    #expect(w.frame == screen.frame, "overlay \(w.frame) vs screen \(screen.frame)")
}

@MainActor @Test func areaSelectionReportsItsRectangle() throws {
    let screen = try #require(NSScreen.main)
    let w = OverlayWindow(screen: screen, frozen: makeImage(10, 10, .white), mode: .area, allowWindowMode: true, windows: [])
    var chosen: NSRect?
    w.onAreaChosen = { chosen = $0 }
    w.onFinish = { _ in }
    func event(_ type: NSEvent.EventType, _ p: NSPoint) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber,
                           context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }
    w.view.mouseDown(with: event(.leftMouseDown, NSPoint(x: 100, y: 100)))
    w.view.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: 300, y: 250)))
    w.view.mouseUp(with: event(.leftMouseUp, NSPoint(x: 300, y: 250)))
    #expect(chosen == NSRect(x: 100, y: 100, width: 200, height: 150))
}

@MainActor @Test func countdownCallsBackWhenItReachesZero() async {
    await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
        Countdown.run(seconds: 1, centeredIn: NSRect(x: 0, y: 0, width: 200, height: 200)) { cont.resume() }
    }
}

@MainActor @Test func magnifierShowsTheAreaAroundTheCursorUpright() {
    // Left half red, right half blue; the lower half of the screen (CG bottom) also tinted green.
    let ctx = CGContext(data: nil, width: 600, height: 400, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(NSColor.red.cgColor); ctx.fill(CGRect(x: 0, y: 200, width: 300, height: 200))
    ctx.setFillColor(NSColor.blue.cgColor); ctx.fill(CGRect(x: 300, y: 200, width: 300, height: 200))
    ctx.setFillColor(NSColor.green.cgColor); ctx.fill(CGRect(x: 0, y: 0, width: 600, height: 200))
    let v = OverlayView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
    v.frozen = ctx.makeImage()!
    v.scale = 1
    v.allowWindowMode = false
    v.mouse = NSPoint(x: 300, y: 200)
    let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
    v.cacheDisplay(in: v.bounds, to: rep)
    let img = rep.cgImage!
    let k = CGFloat(img.width) / v.bounds.width
    func at(_ x: CGFloat, _ y: CGFloat) -> (r: Int, g: Int, b: Int) { pixel(img, Int(x * k), Int((v.bounds.height - y) * k)) }
    let l = v.loupeRect(for: v.mouse!)
    let upperLeft = at(l.minX + 40, l.maxY - 40), upperRight = at(l.maxX - 40, l.maxY - 40), lower = at(l.midX, l.minY + 25)
    #expect(upperLeft.r > 200 && upperLeft.b < 60, "upper left should be red, got \(upperLeft)")
    #expect(upperRight.b > 200 && upperRight.r < 60, "upper right should be blue, got \(upperRight)")
    #expect(lower.g > 200 && lower.r < 60, "lower part should be green, got \(lower)")
}

@MainActor @Test func keystrokeLabels() {
    func key(_ code: UInt16, _ chars: String, _ flags: NSEvent.ModifierFlags) -> String {
        RecordingOverlay.label(for: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                                     windowNumber: 0, context: nil, characters: chars,
                                                     charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!)
    }
    #expect(key(21, "4", [.command, .shift]) == "⇧⌘4")
    #expect(key(123, "", [.option]) == "⌥←")
    #expect(key(36, "\r", []) == "↩")
    #expect(key(0, "a", []) == "A")
}

@MainActor @Test func keystrokeDisplayKeepsTypingPrivate() {
    func e(_ code: UInt16, _ chars: String, _ flags: NSEvent.ModifierFlags) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                         characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!
    }
    #expect(RecordingOverlay.shouldShow(e(21, "4", [.command, .shift]), all: false, secureInput: false))
    #expect(RecordingOverlay.shouldShow(e(123, "", []), all: false, secureInput: false))
    #expect(!RecordingOverlay.shouldShow(e(0, "a", []), all: false, secureInput: false))
    #expect(!RecordingOverlay.shouldShow(e(0, "A", [.shift]), all: false, secureInput: false))
    #expect(RecordingOverlay.shouldShow(e(0, "a", []), all: true, secureInput: false))
    // Password fields turn on secure input: nothing is shown, not even shortcuts.
    #expect(!RecordingOverlay.shouldShow(e(21, "4", [.command]), all: true, secureInput: true))
}

@MainActor @Test func historyKeepsTheNewestAndSkipsMissingFiles() throws {
    let h = History.shared
    let saved = h.items
    defer { h.clear(); saved.reversed().forEach { h.add($0.url, video: $0.video, date: $0.date) } }
    h.clear()
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("history-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    var urls: [URL] = []
    for i in 0..<(History.limit + 3) {
        let u = dir.appendingPathComponent("shot\(i).png")
        try Data([1]).write(to: u)
        urls.append(u)
        h.add(u, video: false)
    }
    #expect(h.items.count == History.limit)
    #expect(h.items.first?.url == urls.last)
    try FileManager.default.removeItem(at: urls.last!)
    #expect(h.recent.first?.url == urls[urls.count - 2])
    // Adding the same file again moves it to the top instead of duplicating it.
    h.add(urls[urls.count - 3], video: false)
    #expect(h.items.filter { $0.url == urls[urls.count - 3] }.count == 1)
    #expect(h.items.first?.url == urls[urls.count - 3])
}

@MainActor @Test func urlCommandsParse() {
    #expect(URLCommands.parse(URL(string: "makeshot://capture-area")!) == .action(.area))
    #expect(URLCommands.parse(URL(string: "makeshot://record")!) == .action(.record))
    #expect(URLCommands.parse(URL(string: "MAKESHOT://Capture-Window")!) == .action(.window))
    #expect(URLCommands.parse(URL(string: "makeshot:all-in-one")!) == .action(.allInOne))
    #expect(URLCommands.parse(URL(string: "makeshot://annotate?path=/tmp/a%20b.png")!) == .annotate(URL(fileURLWithPath: "/tmp/a b.png")))
    // Relative paths and unknown commands are refused.
    #expect(URLCommands.parse(URL(string: "makeshot://annotate?path=a.png")!) == nil)
    #expect(URLCommands.parse(URL(string: "makeshot://rm-rf")!) == nil)
    #expect(URLCommands.parse(URL(string: "https://capture-area")!) == nil)
}

@MainActor @Test func privateHistoryFolderIsOwnerOnlyAndNotBackedUp() throws {
    let url = try #require(History.privateFileURL(for: "probe.png"))
    let dir = url.deletingLastPathComponent()
    let perms = try FileManager.default.attributesOfItem(atPath: dir.path)[.posixPermissions] as? Int
    #expect(perms == 0o700)
    #expect(try dir.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
}

@Test func ocrJoinsLinesAndRepairsLinks() {
    let lines = ["Read the docs at https: //example. com/start", "for the setup, then con-", "tinue with step two."]
    #expect(OCR.join(lines, keepLineBreaks: true) == lines.joined(separator: "\n"))
    let flat = OCR.join(lines, keepLineBreaks: false)
    #expect(flat == "Read the docs at https: //example. com/start for the setup, then continue with step two.")
    let fixed = OCR.fixLinks(flat)
    #expect(fixed.contains("https://example.com/start"))
    #expect(OCR.links(in: fixed).map(\.absoluteString) == ["https://example.com/start"])
    // A hyphen before a capital letter is a real dash, not a split word.
    #expect(OCR.join(["Kraków -", "Warszawa"], keepLineBreaks: false) == "Kraków - Warszawa")
}

@Test func ocrRecognisesRenderedText() async throws {
    let ctx = CGContext(data: nil, width: 600, height: 120, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(gray: 1, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: 600, height: 120))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    NSAttributedString(string: "Hello MakeShot 2026", attributes: [.font: NSFont.systemFont(ofSize: 44, weight: .medium)])
        .draw(at: CGPoint(x: 20, y: 35))
    NSGraphicsContext.restoreGraphicsState()
    let lines = try #require(await OCR.recognizeLines(ctx.makeImage()!))
    #expect(lines.joined().contains("MakeShot"))
}

@MainActor @Test func pinStyleFollowsSettingsAndMenuHasOptions() {
    let p = Prefs.shared
    let saved = (p.pinRounded, p.pinBorder, p.pinShadow, p.pinOpacity)
    defer { (p.pinRounded, p.pinBorder, p.pinShadow, p.pinOpacity) = saved }
    p.pinRounded = false; p.pinBorder = true; p.pinShadow = false; p.pinOpacity = 0.5
    let pin = PinWindow(shot: Shot(image: makeImage(200, 100, .red), scale: 1))
    #expect(pin.alphaValue == 0.5)
    #expect(!pin.hasShadow)
    #expect(pin.contentView?.layer?.cornerRadius == 0)
    #expect(pin.contentView?.layer?.borderWidth == 1)
    let titles = pin.optionsMenu().items.map(\.title)
    for t in ["Copy", "Save", "Save as…", "Copy Text (OCR)", "Annotate", "Rounded corners", "Border", "Shadow", "Opacity", "Lock (click-through)", "Close"] {
        #expect(titles.contains(t), "missing \(t)")
    }
}

@MainActor @Test func agentPathIsQuotedOnlyWhenNeeded() {
    #expect(AppDelegate.agentPath(URL(fileURLWithPath: "/tmp/shot.png")) == "/tmp/shot.png")
    #expect(AppDelegate.agentPath(URL(fileURLWithPath: "/tmp/Super Shot 1.png")) == "\"/tmp/Super Shot 1.png\"")
    #expect(URLCommands.parse(URL(string: "makeshot://capture-agent")!) == .action(.agent))
}

@Test func mcpToolResultsMapToContent() {
    let ok = MCPServer.toolResult(["ok": true, "path": "/tmp/a.png", "png_base64": "iVBORw0K"])
    let content = ok["content"] as? [[String: Any]] ?? []
    #expect(content.first?["type"] as? String == "image")
    #expect(content.first?["mimeType"] as? String == "image/png")
    #expect(content.last?["text"] as? String == "Saved to /tmp/a.png")
    let err = MCPServer.toolResult(["ok": false, "error": "Agent access is off."])
    #expect(err["isError"] as? Bool == true)
    #expect(MCPServer.tools.map { $0["name"] as? String } == ["capture_screen", "capture_window", "select_area", "latest_capture", "list_windows"])
}

@Test func redactorFindsSensitiveText() {
    let text = "Mail jane@example.com, key sk-ant-api03-AbCdEf123456GhIjKl, slack xoxb-1234-5678-abcdefghij, IBAN PL61 1090 1014 0000 0712 1981 2874, tel +48 600 700 800, server 10.0.0.12, total 1 299,00 zł on 12.03.2026"
    let kinds = Redactor.find(in: text).map(\.kind)
    for k in ["email", "key", "iban", "phone", "ip"] { #expect(kinds.contains(k), "missing \(k) in \(kinds)") }
    #expect(kinds.filter { $0 == "key" }.count == 2)
    // Prices and dates stay readable.
    let snippets = Redactor.find(in: text).map { String(text[$0.range]) }
    #expect(!snippets.contains { $0.contains("299") || $0.contains("2026") }, "\(snippets)")
}

@Test func redactorLocatesTextInAnImage() async {
    let ctx = CGContext(data: nil, width: 900, height: 160, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(gray: 1, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: 900, height: 160))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    NSAttributedString(string: "Contact: jane@example.com", attributes: [.font: NSFont.systemFont(ofSize: 40)])
        .draw(at: CGPoint(x: 20, y: 60))
    NSGraphicsContext.restoreGraphicsState()
    let rects = await Redactor.rects(in: ctx.makeImage()!)
    #expect(rects.count == 1)
    // The box covers the email on the right, not "Contact:" on the left, and sits on the text line.
    if let r = rects.first { #expect(r.minX > 150 && r.maxX < 700 && r.minY > 20 && r.maxY < 120, "\(r)") }
}

@MainActor @Test func agentsCannotTargetPasswordManagers() {
    #expect(AgentServer.isBlocked(app: "1Password", bundle: "com.1password.1password"))
    #expect(AgentServer.isBlocked(app: "Keychain Access", bundle: "com.apple.keychainaccess"))
    #expect(AgentServer.isBlocked(app: "Bitwarden", bundle: "com.bitwarden.desktop"))
    #expect(!AgentServer.isBlocked(app: "Google Chrome", bundle: "com.google.Chrome"))
}

@MainActor @Test func recordingMaskDimsOnlyOutsideTheArea() {
    let v = MaskView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
    v.hole = NSRect(x: 100, y: 100, width: 200, height: 100)
    let bg = NSView(frame: v.frame)
    bg.wantsLayer = true
    bg.layer?.backgroundColor = NSColor.white.cgColor
    bg.addSubview(v)
    let rep = bg.bitmapImageRepForCachingDisplay(in: bg.bounds)!
    bg.cacheDisplay(in: bg.bounds, to: rep)
    let img = rep.cgImage!
    let k = CGFloat(img.width) / 400
    func r(_ x: CGFloat, _ y: CGFloat) -> Int { pixel(img, Int(x * k), Int((300 - y) * k)).r }
    #expect(r(200, 150) > 245)          // inside: untouched
    #expect(r(20, 20) < 150)            // outside: dimmed
}

@Test func migrationCopiesSavedSettingsEvenWhenADefaultIsRegistered() throws {
    let oldName = "test.migration.old.\(UUID().uuidString)", newName = "test.migration.new.\(UUID().uuidString)"
    let d = UserDefaults.standard
    d.setPersistentDomain(["nameTemplate": "Screenshot_%y", "playSounds": false,
                           "NSStatusItem Preferred Position Item-0": 300.0, "NSWindow Frame X": "1 2 3 4"], forName: oldName)
    d.setPersistentDomain(["playSounds": true], forName: newName) // already saved in the new app: keep it
    defer { d.removePersistentDomain(forName: oldName); d.removePersistentDomain(forName: newName) }
    let target = try #require(UserDefaults(suiteName: newName))
    target.register(defaults: ["nameTemplate": "MakeShot %y"]) // registered default must not block the copy
    Migration.migrateDefaults(into: target, from: oldName, newName: newName)
    #expect(target.string(forKey: "nameTemplate") == "Screenshot_%y")
    #expect(target.bool(forKey: "playSounds") == true)
    #expect(target.double(forKey: "NSStatusItem Preferred Position Item-0") == 300)
    #expect(target.object(forKey: "NSWindow Frame X") == nil)
}
