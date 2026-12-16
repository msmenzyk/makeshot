import AppKit
import Testing
@testable import MakeShot

@MainActor
struct MultiAreaTests {
    /// 200 x 100 screen: red left half, blue right half.
    private func screen() -> CGImage { makeImage(200, 100, .blue, left: .red) }

    private func isInk(_ c: (r: Int, g: Int, b: Int)) -> Bool { c.r < 20 && c.g < 20 && c.b < 20 }

    @Test func maskedKeepsPlacesAndHidesTheRest() throws {
        // One area in the red half, one in the blue half, with a gap between them.
        let a = CGRect(x: 10, y: 10, width: 40, height: 30), b = CGRect(x: 150, y: 50, width: 30, height: 40)
        let out = try #require(MultiArea.masked(screen(), areas: [a, b], mask: .solid, scale: 1))
        // The image is the box around both areas.
        #expect(out.width == 170 && out.height == 80)
        let first = pixel(out, 20, 15), second = pixel(out, 155, 60)
        #expect(first.r > 200 && first.b < 60, "first area should be red, got \(first)")
        #expect(second.b > 200 && second.r < 60, "second area should be blue, got \(second)")
        // Between and around the areas the screen must not show.
        for (x, y) in [(90, 40), (20, 60), (155, 10), (60, 15)] {
            #expect(isInk(pixel(out, x, y)), "\(x),\(y) should be masked, got \(pixel(out, x, y))")
        }
    }

    @Test func blurMaskStillHidesTheColourEdge() throws {
        let a = CGRect(x: 10, y: 10, width: 20, height: 20), b = CGRect(x: 170, y: 70, width: 20, height: 20)
        let out = try #require(MultiArea.masked(screen(), areas: [a, b], mask: .blur, scale: 1))
        #expect(out.width == 180 && out.height == 80)
        // The areas stay sharp and bright.
        #expect(pixel(out, 5, 5).r > 200)
        // Outside them the picture is darker than the screen and the hard red/blue edge is smeared.
        let nearEdge = pixel(out, 88, 40)
        #expect(nearEdge.r < 200 && nearEdge.b < 200)
        #expect(nearEdge.r > 10 && nearEdge.b > 10, "the edge should be a mix of both colours, got \(nearEdge)")
    }

    @Test func stackedPutsCutOutsInDrawOrder() throws {
        // Drawn blue first, then red: the stack follows that order, not the place on screen.
        let blue = CGRect(x: 120, y: 0, width: 60, height: 20), red = CGRect(x: 0, y: 50, width: 30, height: 40)
        let out = try #require(MultiArea.stacked(screen(), areas: [blue, red], gap: 10, padding: 5))
        #expect(out.width == 70 && out.height == 80) // widest + padding, heights + gap + padding
        let top = pixel(out, 30, 10), bottom = pixel(out, 15, 50)
        #expect(top.b > 200 && top.r < 60, "first cut-out should be blue, got \(top)")
        #expect(bottom.r > 200 && bottom.b < 60, "second cut-out should be red, got \(bottom)")
        // Padding, the gap, and the space right of the narrow cut-out are background.
        for (x, y) in [(2, 2), (30, 29), (50, 50), (68, 78)] {
            #expect(isInk(pixel(out, x, y)), "\(x),\(y) should be background, got \(pixel(out, x, y))")
        }
    }

    @Test func areasOutsideTheScreenAreClippedOrDropped() throws {
        #expect(MultiArea.masked(screen(), areas: [], mask: .solid, scale: 1) == nil)
        #expect(MultiArea.stacked(screen(), areas: [CGRect(x: 500, y: 500, width: 10, height: 10)], gap: 0, padding: 0) == nil)
        let out = try #require(MultiArea.masked(screen(), areas: [CGRect(x: 180, y: 80, width: 100, height: 100)], mask: .solid, scale: 1))
        #expect(out.width == 20 && out.height == 20)
    }

    @Test func oneAreaMaskedIsAPlainCrop() throws {
        let out = try #require(MultiArea.compose(screen(), areas: [CGRect(x: 90, y: 0, width: 20, height: 10)],
                                                 layout: .masked, mask: .solid, scale: 1))
        #expect(out.width == 20 && out.height == 10)
        #expect(pixel(out, 2, 5).r > 200 && pixel(out, 17, 5).b > 200)
    }

    @Test func layoutToggleAndLink() {
        #expect(MultiAreaLayout.masked.next == .stacked && MultiAreaLayout.stacked.next == .masked)
        #expect(URLCommands.parse(URL(string: "makeshot://capture-multi-area")!) == .action(.multiArea))
        #expect(HotKeyAction.multiArea.defaultCombo != nil && !HotKeyAction.multiArea.isExtra)
    }

    // MARK: Overlay

    private func overlay() -> OverlayView {
        let v = OverlayView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        v.frozen = screen()
        v.scale = 1
        v.allowWindowMode = false
        v.showsMagnifier = false
        v.multi = true
        return v
    }

    private func event(_ type: NSEvent.EventType, _ p: NSPoint) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                           eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    private func drag(_ v: OverlayView, from a: NSPoint, to b: NSPoint) {
        v.mouseDown(with: event(.leftMouseDown, a))
        v.mouseDragged(with: event(.leftMouseDragged, b))
        v.mouseUp(with: event(.leftMouseUp, b))
    }

    @Test func dragsAddAreasAndAClickRemovesOne() {
        let v = overlay()
        drag(v, from: NSPoint(x: 10, y: 60), to: NSPoint(x: 50, y: 90))
        drag(v, from: NSPoint(x: 150, y: 10), to: NSPoint(x: 180, y: 50))
        #expect(v.areas == [NSRect(x: 10, y: 60, width: 40, height: 30), NSRect(x: 150, y: 10, width: 30, height: 40)])
        #expect(v.start == nil) // ready for the next drag

        // A click outside every area changes nothing; a click on the first area removes it.
        drag(v, from: NSPoint(x: 100, y: 50), to: NSPoint(x: 100, y: 50))
        #expect(v.areas.count == 2)
        drag(v, from: NSPoint(x: 20, y: 70), to: NSPoint(x: 20, y: 70))
        #expect(v.areas == [NSRect(x: 150, y: 10, width: 30, height: 40)])
    }

    @Test func overlayLightsEveryAreaAndDimsTheRest() {
        let v = overlay()
        v.areas = [NSRect(x: 10, y: 60, width: 40, height: 30), NSRect(x: 150, y: 10, width: 30, height: 40)]
        let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
        v.cacheDisplay(in: v.bounds, to: rep)
        let img = rep.cgImage!
        let k = CGFloat(img.width) / v.bounds.width
        func at(_ x: CGFloat, _ y: CGFloat) -> (r: Int, g: Int, b: Int) { pixel(img, Int(x * k), Int((v.bounds.height - y) * k)) }
        #expect(at(40, 70).r > 200)   // inside the first area: full red (away from the number badge)
        #expect(at(165, 20).b > 200)  // inside the second area: full blue
        #expect(at(80, 75).r < 160)   // red part outside the areas is dimmed
        #expect(at(120, 75).b < 160)  // blue part outside the areas is dimmed
    }

    @Test func areasBecomeOneShotInScreenPixels() throws {
        let v = overlay()
        v.scale = 2 // the 200 x 100 frozen image is a 100 x 50 point screen
        v.frame = NSRect(x: 0, y: 0, width: 100, height: 50)
        // View points start at the bottom-left: this is the top-left 20 x 10 points, so red.
        v.areas = [NSRect(x: 0, y: 40, width: 20, height: 10)]
        Prefs.shared.multiAreaLayout = .masked
        let shot = try #require(v.multiShot())
        #expect(shot.image.width == 40 && shot.image.height == 20 && shot.scale == 2)
        #expect(pixel(shot.image, 5, 5).r > 200)
    }
}
