import AppKit
import CoreGraphics
import Testing
@testable import MakeShot

private func widePage() -> CGImage {
    let w = 1200, h = 160
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(gray: 1, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    var seed: UInt64 = 7
    for col in stride(from: 0, to: w, by: 14) {
        var y = 4
        while y < h - 10 {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            let hh = 3 + Int(seed >> 59)
            ctx.setFillColor(CGColor(gray: CGFloat(seed >> 60) / 30, alpha: 1))
            ctx.fill(CGRect(x: col, y: y, width: 8, height: hh))
            y += hh + 2 + Int((seed >> 40) & 3)
        }
    }
    return ctx.makeImage()!
}

private func slice(_ img: CGImage, left: Int, width: Int) -> CGImage {
    img.cropping(to: CGRect(x: left, y: 0, width: width, height: img.height))!
}

@Test func horizontalStitchingRebuildsThePage() throws {
    let full = widePage()
    let w = 300
    var s = Stitcher(first: slice(full, left: 0, width: w), axis: .horizontal)
    for left in [0, 120, 120, 260, 400, 640, 900] { s.add(slice(full, left: left, width: w)) }
    #expect(s.totalLength == 900 + w)
    let out = try #require(s.image())
    let expected = slice(full, left: 0, width: 900 + w)
    #expect(Stitcher.lineHashes(out, axis: .horizontal) == Stitcher.lineHashes(expected, axis: .horizontal))
}

@Test func axisDetection() {
    let full = widePage()
    #expect(Stitcher.detectAxis(previous: slice(full, left: 0, width: 300), next: slice(full, left: 100, width: 300)) == .horizontal)
    #expect(Stitcher.detectAxis(previous: slice(full, left: 0, width: 300), next: slice(full, left: 0, width: 300)) == nil)
}

@MainActor @Test func scrollStepIsAThirdOfTheArea() {
    #expect(ScrollingCapture.scrollStep(areaLength: 900) == 300)
    #expect(ScrollingCapture.scrollStep(areaLength: 30) == 20)
}

@Test func nameTokens() {
    #expect(NameTokens.expand("%a - %t", app: "Safari", title: "Docs / Home", counter: 1) == "Safari - Docs - Home")
    #expect(NameTokens.expand("Shot %n", app: nil, title: nil, counter: 7) == "Shot 7")
    #expect(NameTokens.expand("Shot %n3", app: nil, title: nil, counter: 7) == "Shot 007")
    #expect(NameTokens.expand("Shot %n3x", app: nil, title: nil, counter: 1234) == "Shot 1234x")
    #expect(NameTokens.expand("%t", app: "Notes", title: "", counter: 1) == "Notes")
    #expect(NameTokens.expand("100%", app: nil, title: nil, counter: 1) == "100%")
}

@MainActor @Test func fileNameUsesTokensAndDates() {
    let p = Prefs.shared
    let saved = (p.nameTemplate, p.format)
    defer { p.nameTemplate = saved.0; p.format = saved.1 }
    p.nameTemplate = "%a %y %n2"
    p.format = "png"
    #expect(p.fileName(retina: false, app: "Xcode", counter: 5) == "Xcode \(Calendar.current.component(.year, from: Date())) 05.png")
}

@Test func notchCropMath() {
    #expect(NotchCrop.keepRect(width: 3024, height: 1964, scale: 2, topInset: 32) == CGRect(x: 0, y: 64, width: 3024, height: 1900))
    #expect(NotchCrop.keepRect(width: 100, height: 100, scale: 2, topInset: 0) == nil)
    let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
    #expect(NotchCrop.isFullscreen(window: CGRect(x: 0, y: 32, width: 1512, height: 950), screen: screen, topInset: 32))
    #expect(!NotchCrop.isFullscreen(window: CGRect(x: 100, y: 100, width: 800, height: 600), screen: screen, topInset: 32))
    #expect(!NotchCrop.isFullscreen(window: CGRect(x: 0, y: 32, width: 1512, height: 950), screen: screen, topInset: 0))
}

@Test func arrowNudge() {
    #expect(ArrowNudge.delta(keyCode: 124, shift: false) == CGVector(dx: 1, dy: 0))
    #expect(ArrowNudge.delta(keyCode: 126, shift: true) == CGVector(dx: 0, dy: 10))
    #expect(ArrowNudge.delta(keyCode: 0, shift: false) == nil)
    let b = NSRect(x: 0, y: 0, width: 100, height: 100)
    #expect(ArrowNudge.moved(NSPoint(x: 99, y: 50), by: CGVector(dx: 10, dy: 0), in: b) == NSPoint(x: 100, y: 50))
}

@Test func qrUrlOnlyWebLinks() {
    #expect(OCR.qrURL(" https://example.com/a ") == URL(string: "https://example.com/a"))
    #expect(OCR.qrURL("javascript:alert(1)") == nil)
    #expect(OCR.qrURL("WIFI:S:net;;") == nil)
}
