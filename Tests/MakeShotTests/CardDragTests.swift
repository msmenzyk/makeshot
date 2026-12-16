import AppKit
import Testing
@testable import MakeShot

@MainActor
struct CardDragTests {
    /// A card that is not the key window must still get the first press, or a drag needs a click first.
    @Test func cardTakesTheFirstPress() {
        let view = CardView(frame: NSRect(x: 0, y: 0, width: 240, height: 150))
        #expect(view.acceptsFirstMouse(for: nil))
    }
}
