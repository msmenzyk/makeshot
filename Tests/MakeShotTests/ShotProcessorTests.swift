import AppKit
import Testing
@testable import MakeShot

@MainActor
struct ShotProcessorTests {
    private func solid(_ w: Int, _ h: Int) -> CGImage {
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()!
    }

    private func pixel(_ image: CGImage, _ x: Int, _ y: Int) -> [UInt8] {
        let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let p = ctx.data!.assumingMemoryBound(to: UInt8.self)
        let i = (y * image.width + x) * 4
        return [p[i], p[i + 1], p[i + 2], p[i + 3]]
    }

    @Test func size1xHalvesRetina() {
        #expect(ShotProcessor.size1x(width: 200, height: 101, scale: 2) == (100, 51))
        #expect(ShotProcessor.size1x(width: 200, height: 100, scale: 1) == (200, 100))
        #expect(ShotProcessor.size1x(width: 1, height: 1, scale: 2) == (1, 1))
    }

    @Test func scalesToOneX() throws {
        let small = try #require(ShotProcessor.scaledTo1x(solid(200, 100), scale: 2))
        #expect(small.width == 100 && small.height == 50)
        #expect(ShotProcessor.scaledTo1x(solid(200, 100), scale: 1) == nil)
    }

    @Test func borderTouchesOnlyTheEdge() throws {
        let img = try #require(ShotProcessor.bordered(solid(10, 10)))
        #expect(img.width == 10 && img.height == 10)
        #expect(pixel(img, 0, 5)[0] < 255)
        #expect(pixel(img, 9, 5)[0] < 255)
        #expect(pixel(img, 5, 0)[0] < 255)
        #expect(pixel(img, 5, 5) == [255, 255, 255, 255])
    }

    @Test func processAppliesOptionsInOrder() {
        let shot = Shot(image: solid(200, 100), scale: 2)
        let plain = ShotProcessor.process(shot, OutputOptions())
        #expect(plain.image.width == 200 && plain.scale == 2)
        let one = ShotProcessor.process(shot, OutputOptions(scaleTo1x: true, border: true))
        #expect(one.image.width == 100 && one.scale == 1)
        let framed = ShotProcessor.process(shot, OutputOptions(backgroundPreset: 0))
        #expect(framed.image.width > 200)
        #expect(ShotProcessor.process(shot, OutputOptions(backgroundPreset: 99)).image.width == 200)
    }

    @Test func coordinateLabel() {
        #expect(ShotProcessor.coordinateLabel(x: 10, y: 20) == "10, 20")
        #expect(ShotProcessor.coordinateLabel(x: 10, y: 20, size: (300, 200)) == "10, 20  ·  300 × 200")
    }
}
