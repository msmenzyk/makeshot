import AppKit
import Testing
@testable import MakeShot

@MainActor
struct CardLogicTests {
    /// 3 x 2 image: left half red, right half blue, so rotate and flip are visible.
    private func sample() -> CGImage {
        let ctx = CGContext(data: nil, width: 3, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 1, height: 2))
        ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 2, y: 0, width: 1, height: 2))
        return ctx.makeImage()!
    }

    /// RGB of a pixel, row 0 at the top.
    private func rgb(_ image: CGImage, _ x: Int, _ y: Int) -> [UInt8] {
        let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let p = ctx.data!.assumingMemoryBound(to: UInt8.self)
        let i = (y * image.width + x) * 4
        return [p[i], p[i + 1], p[i + 2]]
    }

    @Test func rotateClockwiseMovesLeftToTop() throws {
        let out = try #require(ShotProcessor.rotated(sample(), quarterTurns: 1))
        #expect(out.width == 2 && out.height == 3)
        #expect(rgb(out, 0, 0) == [255, 0, 0])
        #expect(rgb(out, 0, 2) == [0, 0, 255])
    }

    @Test func rotateCounterClockwiseMovesLeftToBottom() throws {
        let out = try #require(ShotProcessor.rotated(sample(), quarterTurns: -1))
        #expect(rgb(out, 0, 2) == [255, 0, 0])
        #expect(rgb(out, 0, 0) == [0, 0, 255])
    }

    @Test func rotateHalfTurnAndFullTurn() throws {
        let half = try #require(ShotProcessor.rotated(sample(), quarterTurns: 2))
        #expect(half.width == 3 && half.height == 2)
        #expect(rgb(half, 0, 0) == [0, 0, 255])
        let full = try #require(ShotProcessor.rotated(sample(), quarterTurns: 4))
        #expect(rgb(full, 0, 0) == [255, 0, 0], "got \(rgb(full, 0, 0)) \(rgb(full, 2, 0)) \(rgb(full, 1, 0))")
    }

    @Test func flipSwapsLeftAndRight() throws {
        let out = try #require(ShotProcessor.flippedHorizontally(sample()))
        #expect(out.width == 3 && out.height == 2)
        #expect(rgb(out, 0, 0) == [0, 0, 255])
        #expect(rgb(out, 2, 1) == [255, 0, 0])
    }

    @Test func scaleRetinaTo1x() throws {
        let out = try #require(ShotProcessor.scaledTo1x(sample(), scale: 2))
        #expect(out.width == 2 && out.height == 1)
    }

    @Test func swipeDownFiresOncePerGesture() {
        var t = SwipeDownTracker(threshold: 40)
        // Natural scrolling: fingers down gives positive deltas.
        let a = t.add(delta: 20, inverted: true, began: true)
        let b = t.add(delta: 25, inverted: true, began: false)
        let c = t.add(delta: 50, inverted: true, began: false)
        let d = t.add(delta: 60, inverted: true, began: true)
        #expect(!a && b && !c && d)
    }

    @Test func swipeUpOrWrongDirectionDoesNotFire() {
        var t = SwipeDownTracker(threshold: 40)
        let up = t.add(delta: -80, inverted: true, began: true)
        #expect(!up)
        var u = SwipeDownTracker(threshold: 40)
        // Classic scrolling: fingers down gives negative deltas.
        let down = u.add(delta: -50, inverted: false, began: true)
        #expect(down)
    }

    @Test func cardShortcuts() {
        #expect(CardShortcut.from(key: "c", command: true, option: false) == .copy(keepOpen: false))
        #expect(CardShortcut.from(key: "C", command: true, option: true) == .copy(keepOpen: true))
        #expect(CardShortcut.from(key: "s", command: true, option: false) == .save)
        #expect(CardShortcut.from(key: "w", command: true, option: false) == .close)
        #expect(CardShortcut.from(key: "e", command: true, option: false) == .annotate)
        #expect(CardShortcut.from(key: "c", command: false, option: false) == nil)
        #expect(CardShortcut.from(key: "x", command: true, option: false) == nil)
    }

    @Test func pinOpacityIsClamped() {
        #expect(PinOpacity.after(scroll: -500, from: 0.5) == PinOpacity.minimum)
        #expect(PinOpacity.after(scroll: 500, from: 0.5) == 1)
        #expect(abs(PinOpacity.after(scroll: 10, from: 0.5) - 0.6) < 0.0001)
    }
}
