import CoreGraphics
import Foundation
import Testing
@testable import MakeShot

@Test func imageFormatFromExtension() {
    #expect(ImageFormat.from(extension: "JPEG") == .jpg)
    #expect(ImageFormat.from(extension: "heic") == .heic)
    #expect(ImageFormat.from(extension: "png") == .png)
    #expect(ImageFormat.from(extension: "xyz") == .png)
}

@Test func copyModeDecidesItems() {
    #expect(CopyMode.fileAndImage.items(hasFile: true) == (true, true))
    #expect(CopyMode.imageOnly.items(hasFile: true) == (true, false))
    #expect(CopyMode.fileOnly.items(hasFile: true) == (false, true))
    // No file on disk: the image is all there is, whatever the mode says.
    #expect(CopyMode.fileOnly.items(hasFile: false) == (true, false))
}

@Test func versionCompare() {
    #expect(UpdateCheck.isNewer("v0.1.3", than: "0.1.2"))
    #expect(UpdateCheck.isNewer("0.2", than: "0.1.9"))
    #expect(UpdateCheck.isNewer("v1.0.0", than: "0.9.9"))
    #expect(!UpdateCheck.isNewer("v0.1.2", than: "0.1.2"))
    #expect(!UpdateCheck.isNewer("0.1.2", than: "0.1.10"))
    #expect(!UpdateCheck.isNewer("v0.1", than: "0.1.0"))
}

@Test func updateAnswerIsDecoded() {
    let json = Data(#"{"tag_name":"v0.9.0","html_url":"https://github.com/msmenzyk/makeshot/releases/tag/v0.9.0"}"#.utf8)
    #expect(UpdateCheck.decide(json, current: "0.1.2")
        == .newer(version: "v0.9.0", url: URL(string: "https://github.com/msmenzyk/makeshot/releases/tag/v0.9.0")!))
    #expect(UpdateCheck.decide(json, current: "0.9.0") == .upToDate)
    #expect(UpdateCheck.decide(Data("nope".utf8), current: "0.1.2") == .failed("Unexpected answer from GitHub"))
}

@Test func gifWidthAndMerging() {
    let g = GifSettings(fps: 15, maxWidth: 800, optimize: true, quality: 1)
    #expect(g.targetWidth(sourceWidth: 2000) == 800)
    #expect(g.targetWidth(sourceWidth: 400) == 400)
    #expect(GifSettings(maxWidth: 800, quality: 0.1).targetWidth(sourceWidth: 2000) == 440)
    #expect(GifSettings(maxWidth: 0, quality: 1).targetWidth(sourceWidth: 1234) == 1234)
    let runs = GifSettings.mergeRuns([1, 1, 1, 2, 3, 3, 1])
    #expect(runs.map(\.index) == [0, 3, 4, 6])
    #expect(runs.map(\.count) == [3, 1, 2, 1])
    #expect(GifSettings.mergeRuns([]).isEmpty)
}

@Test func rememberedAreaIsClamped() {
    let area = RememberedArea(display: 1, rect: CGRect(x: 100, y: 100, width: 500, height: 400))
    #expect(area.clamped(to: CGSize(width: 1000, height: 800)) == area.rect)
    #expect(area.clamped(to: CGSize(width: 300, height: 800)) == CGRect(x: 100, y: 100, width: 200, height: 400))
    #expect(area.clamped(to: CGSize(width: 104, height: 800)) == nil)
}

@MainActor @Test func historyExpiry() {
    let now = Date()
    #expect(!History.isExpired(now.addingTimeInterval(-90 * 86_400), days: 0, now: now))
    #expect(!History.isExpired(now.addingTimeInterval(-3600), days: 1, now: now))
    #expect(History.isExpired(now.addingTimeInterval(-2 * 86_400), days: 1, now: now))
}

@Test func ocrLanguagePreference() {
    #expect(OCR.languages(for: "auto") == nil)
    #expect(OCR.languages(for: "") == nil)
    #expect(OCR.languages(for: "pl-PL") == ["pl-PL"])
}

@Test func overlayLookFromSettings() {
    let look = OverlayLook(color: "red", size: "large", keysScale: 5, keysPosition: "top")
    #expect(look.haloRadius == 33)
    #expect(look.keysScale == 2) // clamped
    #expect(look.keysAtTop)
    #expect(OverlayLook(color: "?", size: "?", keysScale: 1, keysPosition: "bottom").haloRadius == 22)
}

@Test func cleanShotValueMapping() {
    #expect(CleanShotMap.autoClose(mode: 0, interval: 30).seconds == 0)
    #expect(CleanShotMap.autoClose(mode: 2, interval: 100) == (120, .saveAndClose))
    #expect(CleanShotMap.autoClose(mode: 1, interval: 7) == (10, .close))
    #expect(CleanShotMap.format("jpeg") == .jpg)
    #expect(CleanShotMap.format("webp") == nil)
    #expect(CleanShotMap.gifFPS(14) == 15)
    #expect(CleanShotMap.quality(80) == 0.8)
    #expect(CleanShotMap.quality(0.5) == 0.5)
    #expect(CleanShotMap.copyMode(2) == .fileOnly)
    #expect(CleanShotMap.ocrLanguage(" Automatic ") == "auto")
    #expect(CleanShotMap.ocrLanguage("pl-PL") == "pl-PL")
    #expect(CleanShotMap.sound(1) == .pop)
}

@MainActor @Test func srgbConversion() throws {
    let p3 = try #require(CGColorSpace(name: CGColorSpace.displayP3))
    let ctx = try #require(CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0, space: p3,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    ctx.setFillColor(CGColor(colorSpace: p3, components: [1, 0, 0, 1])!)
    ctx.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
    let image = try #require(ctx.makeImage())
    let converted = Output.srgb(image)
    #expect(converted.colorSpace?.name == CGColorSpace.sRGB)
    #expect(converted.width == 4)
    // Already sRGB: returned as is.
    #expect(Output.srgb(converted) === converted)
}

@MainActor @Test func heicAndJpegEncode() throws {
    let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
    let ctx = try #require(CGContext(data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    ctx.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.9, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
    let image = try #require(ctx.makeImage())
    for format in ImageFormat.allCases {
        let data = try #require(Output.encode(image, scale: 2, type: format.utType, toSRGB: true), "\(format) failed")
        #expect(data.count > 20)
    }
}

@MainActor @Test func cleanShotImportMapsParitySettings() throws {
    let suite = "dev.mtl.makeshot.test-\(UUID().uuidString)"
    let cs = try #require(UserDefaults(suiteName: suite))
    defer { cs.removePersistentDomain(forName: suite) }
    cs.set("heic", forKey: "screenshotFormat")
    cs.set(true, forKey: "convertTosRGB")
    cs.set([0, 1, 3, 4], forKey: "afterScreenshotActions")
    cs.set([0, 2, 3], forKey: "afterVideoActions")
    cs.set(2, forKey: "popupAutoCloseMode")
    cs.set(300, forKey: "popupAutoCloseInterval")
    cs.set(2, forKey: "copyToClipboardPriority")
    cs.set(false, forKey: "floatingOverlayShowBorder")
    cs.set(30, forKey: "gifFPS")
    cs.set(60, forKey: "gifQuality")
    cs.set("pl-PL", forKey: "textRecognitionPrimaryLanguage")
    cs.set(false, forKey: "automaticallyCheckForUpdates")
    cs.set(true, forKey: "annotateRestoreBackgroundToolOpenState")

    let p = Prefs.shared
    let done = p.importExtraFromCleanShot(cs)
    #expect(p.imageFormat == .heic)
    #expect(p.convertToSRGB)
    #expect(p.afterAnnotate && p.afterPin)
    #expect(p.recQuickAccess && !p.recCopy && p.recSave && p.recOpenEditor)
    #expect(p.qaAutoClose == 300 && p.qaAutoCloseAction == .saveAndClose)
    #expect(p.copyMode == .fileOnly)
    #expect(!p.pinBorder)
    #expect(p.gifSettings.fps == 30 && p.gifSettings.quality == 0.6)
    #expect(p.ocrLanguage == "pl-PL")
    #expect(!p.autoUpdateCheck)
    #expect(p.annotateRememberBackground)
    #expect(done.contains("auto-close") && done.contains("GIF"))

    // Values missing in CleanShot leave the current setting alone.
    p.copyMode = .imageOnly
    _ = p.importExtraFromCleanShot(UserDefaults(suiteName: suite + "-empty")!)
    #expect(p.copyMode == .imageOnly)
    UserDefaults.standard.removePersistentDomain(forName: suite + "-empty")
}

@MainActor @Test func resetWarningDialogsClearsDecisions() {
    let p = Prefs.shared
    p.urlSchemeDecided = true
    p.urlSchemeAllowed = true
    p.hiddenIconInformed = true
    p.resetWarningDialogs()
    #expect(!p.urlSchemeDecided && !p.urlSchemeAllowed && !p.hiddenIconInformed)
}
