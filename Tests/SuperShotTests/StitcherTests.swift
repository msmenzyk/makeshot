import CoreGraphics
import Testing
@testable import SuperShot

/// A tall "page" with text-like stripes, then windows into it as if the user scrolled.
private func page(width: Int = 200, height: Int = 1200) -> CGImage {
    let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(gray: 1, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    var seed: UInt64 = 42
    for line in stride(from: 0, to: height, by: 14) {
        // Each "line of text" is a few dark blocks of pseudo-random width; blank rows in between.
        var x = 4
        while x < width - 10 {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            let w = 3 + Int(seed >> 59)
            ctx.setFillColor(CGColor(gray: CGFloat(seed >> 60) / 30, alpha: 1))
            ctx.fill(CGRect(x: x, y: line, width: w, height: 8))
            x += w + 2 + Int((seed >> 40) & 3)
        }
    }
    return ctx.makeImage()!
}

private func window(_ img: CGImage, top: Int, height: Int) -> CGImage {
    img.cropping(to: CGRect(x: 0, y: top, width: img.width, height: height))!
}

@Test func stitchingRebuildsThePage() throws {
    let full = page()
    let h = 300
    var s = Stitcher(first: window(full, top: 0, height: h))
    for top in [0, 120, 120, 260, 400, 401, 640, 900] { s.add(window(full, top: top, height: h)) }
    #expect(s.totalHeight == 900 + h)
    let out = try #require(s.image())
    let expected = window(full, top: 0, height: 900 + h)
    #expect(Stitcher.rowHashes(out) == Stitcher.rowHashes(expected))
}

@Test func unrelatedFramesAreIgnored() {
    let full = page()
    var s = Stitcher(first: window(full, top: 0, height: 300))
    // A frame from somewhere else entirely (the user jumped or switched tabs) does not line up.
    let other = page(width: 200, height: 1200).cropping(to: CGRect(x: 0, y: 0, width: 200, height: 300))!
    let flipped = CGContext(data: nil, width: 200, height: 300, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    flipped.translateBy(x: 200, y: 0)
    flipped.scaleBy(x: -1, y: 1)
    flipped.draw(other, in: CGRect(x: 0, y: 0, width: 200, height: 300))
    #expect(s.add(flipped.makeImage()!) == 0)
    #expect(s.totalHeight == 300)
}

@Test func blankAreasDoNotFakeAMatch() {
    let rows = [UInt64](repeating: 0x10, count: 100) // all flat rows
    #expect(Stitcher.offset(previous: rows, next: rows) == 0)
    var b = rows
    b[50] = 0x11
    #expect(Stitcher.offset(previous: rows, next: b) == nil)
}

@Test func smallColourShiftsStillMatch() {
    let full = page()
    let a = window(full, top: 0, height: 300)
    // The same page, a little brighter (as colour correction or dithering might do), scrolled by 90 rows.
    let ctx = CGContext(data: nil, width: 200, height: 300, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(window(full, top: 90, height: 300), in: CGRect(x: 0, y: 0, width: 200, height: 300))
    let data = ctx.data!.bindMemory(to: UInt8.self, capacity: 200 * 300 * 4)
    for i in 0..<(200 * 300 * 4) where i % 4 != 3 && data[i] % 16 < 15 { data[i] &+= 1 }
    var s = Stitcher(first: a)
    #expect(s.add(ctx.makeImage()!) == 90)
}
