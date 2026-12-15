import CoreGraphics
import Foundation
import Testing
@testable import MakeShot

private func solid(_ w: Int, _ h: Int, r: UInt8, g: UInt8, b: UInt8) -> CGImage {
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    return ctx.makeImage()!
}

private func pixel(_ image: CGImage, _ x: Int, _ y: Int) -> [UInt8] {
    var px = [UInt8](repeating: 0, count: 4)
    let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
    return px
}

@Suite struct PaddingMathTests {
    @Test func paddingGrowsEverySideByScaledPoints() {
        let l = PaddedLayout.make(windowPixels: CGSize(width: 400, height: 300), paddingPoints: 20, scale: 2)
        #expect(l.canvas == CGSize(width: 480, height: 380))
        #expect(l.windowRect == CGRect(x: 40, y: 40, width: 400, height: 300))
    }

    @Test func negativePaddingIsZero() {
        let l = PaddedLayout.make(windowPixels: CGSize(width: 10, height: 10), paddingPoints: -5, scale: 2)
        #expect(l.canvas == CGSize(width: 10, height: 10))
    }

    @Test func aspectFillCoversTheCanvas() {
        let r = PaddedLayout.aspectFill(source: CGSize(width: 200, height: 100), canvas: CGSize(width: 100, height: 100))
        #expect(r == CGRect(x: -50, y: 0, width: 200, height: 100))
        let t = PaddedLayout.aspectFill(source: CGSize(width: 100, height: 200), canvas: CGSize(width: 100, height: 100))
        #expect(t == CGRect(x: 0, y: -50, width: 100, height: 200))
    }
}

@Suite struct WallpaperComposeTests {
    @Test func colourBackgroundFillsThePadding() {
        var s = WallpaperSettings()
        s.kind = .color; s.colorHex = 0xFF0000; s.background = .wallpaper; s.padding = 10
        let out = Wallpaper.compose(window: solid(20, 20, r: 0, g: 0, b: 255), scale: 1, settings: s, transparent: false, screen: nil)
        #expect(out.width == 40 && out.height == 40)
        #expect(pixel(out, 2, 2) == [255, 0, 0, 255])
        #expect(pixel(out, 20, 20) == [0, 0, 255, 255])
    }

    @Test func transparentKeepsPaddingClear() {
        var s = WallpaperSettings()
        s.kind = .color; s.background = .wallpaper; s.padding = 10
        let out = Wallpaper.compose(window: solid(20, 20, r: 0, g: 0, b: 255), scale: 1, settings: s, transparent: true, screen: nil)
        #expect(out.width == 40)
        #expect(pixel(out, 2, 2)[3] == 0)
    }

    @Test func noPaddingAndTransparentReturnsTheSameImage() {
        let img = solid(20, 20, r: 1, g: 2, b: 3)
        let out = Wallpaper.compose(window: img, scale: 1, settings: WallpaperSettings(), transparent: false, screen: nil)
        #expect(out === img)
    }

    @Test func coverDrawsUnderTransparentPixels() {
        var s = WallpaperSettings()
        s.kind = .color; s.colorHex = 0x00FF00
        let clear = CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
        #expect(pixel(Wallpaper.cover(clear, settings: s, screen: nil), 1, 1) == [0, 255, 0, 255])
    }

    @Test func settingsRoundTripAndReset() {
        let d = UserDefaults(suiteName: "makeshot.test.wallpaper")!
        d.removePersistentDomain(forName: "makeshot.test.wallpaper")
        var s = WallpaperSettings()
        s.kind = .gradient; s.gradientIndex = 2; s.padding = 64; s.background = .wallpaper
        s.save(d)
        #expect(WallpaperSettings.load(d) == s)
        WallpaperSettings.reset(d)
        #expect(WallpaperSettings.load(d) == WallpaperSettings())
    }
}
