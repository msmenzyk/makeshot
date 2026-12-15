import AppKit
import Testing
@testable import MakeShot

@Suite struct QuickAccessLayoutTests {
    @Test func scaleIsClamped() {
        #expect(QuickAccessLayout.clampedScale(0.1) == 0.75)
        #expect(QuickAccessLayout.clampedScale(9) == 1.5)
        #expect(QuickAccessLayout.clampedScale(1) == 1)
    }

    @Test func cardSizeScalesWidthAndKeepsMinHeight() {
        let normal = QuickAccessLayout.cardSize(aspect: 0.5, scale: 1)
        #expect(normal.width == 288)
        #expect(normal.height == 144)
        let flat = QuickAccessLayout.cardSize(aspect: 0.1, scale: 1.5)
        #expect(flat.width == 432)
        #expect(flat.height == 132)
    }

    @Test func screenFollowsCursorOrStaysOnMain() {
        let frames = [NSRect(x: 0, y: 0, width: 100, height: 100), NSRect(x: 100, y: 0, width: 100, height: 100)]
        #expect(QuickAccessLayout.screenIndex(frames: frames, mouse: NSPoint(x: 150, y: 50), followCursor: true) == 1)
        #expect(QuickAccessLayout.screenIndex(frames: frames, mouse: NSPoint(x: 150, y: 50), followCursor: false) == 0)
        #expect(QuickAccessLayout.screenIndex(frames: frames, mouse: NSPoint(x: 900, y: 900), followCursor: true) == 0)
    }

    @Test func originsStackFromTheChosenCorner() {
        let area = NSRect(x: 0, y: 0, width: 1000, height: 800)
        let sizes = [NSSize(width: 200, height: 100), NSSize(width: 200, height: 100)]
        let bl = QuickAccessLayout.origins(sizes: sizes, in: area, left: true, top: false)
        #expect(bl == [NSPoint(x: 16, y: 16), NSPoint(x: 16, y: 128)])
        let tr = QuickAccessLayout.origins(sizes: sizes, in: area, left: false, top: true)
        #expect(tr == [NSPoint(x: 784, y: 684), NSPoint(x: 784, y: 572)])
    }
}
