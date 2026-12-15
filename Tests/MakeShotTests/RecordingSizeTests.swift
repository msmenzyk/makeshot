import CoreGraphics
import Testing
@testable import MakeShot

@Suite struct RecordingSizeTests {
    private let area = CGSize(width: 1440, height: 900)

    @Test func originalKeepsSize() {
        let s = RecordingSize.pixels(points: area, scale: 2, retina: true, limit: .original)
        #expect(s.width == 2880 && s.height == 1800)
    }

    @Test func oneXIgnoresScale() {
        let s = RecordingSize.pixels(points: area, scale: 2, retina: false, limit: .original)
        #expect(s.width == 1440 && s.height == 900)
    }

    @Test func capsToBox() {
        let s = RecordingSize.pixels(points: area, scale: 2, retina: true, limit: .fullHD)
        #expect(s.height == 1080 && s.width == 1728)
    }

    @Test func neverScalesUp() {
        let s = RecordingSize.pixels(points: CGSize(width: 800, height: 600), scale: 1, retina: false, limit: .uhd4k)
        #expect(s.width == 800 && s.height == 600)
    }

    @Test func portraitIsCappedToo() {
        let s = RecordingSize.pixels(points: CGSize(width: 900, height: 1800), scale: 1, retina: false, limit: .hd)
        #expect(s.height == 1280 && s.width == 640)
    }

    @Test func sizesAreEven() {
        let s = RecordingSize.pixels(points: CGSize(width: 501, height: 333), scale: 1, retina: false, limit: .original)
        #expect(s.width % 2 == 0 && s.height % 2 == 0)
    }
}
