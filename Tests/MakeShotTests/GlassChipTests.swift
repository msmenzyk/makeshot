import AppKit
import Testing
@testable import MakeShot

@MainActor
struct GlassChipTests {
    private func chip(size: CGFloat = 38) -> GlassChip {
        let c = GlassChip(button: ActionButton {})
        c.frame = NSRect(x: 0, y: 0, width: size, height: size)
        c.layoutSubtreeIfNeeded()
        return c
    }

    /// The whole chip must be clickable, not only the symbol in the middle.
    @Test func buttonFillsTheChip() {
        let c = chip()
        let inChip = c.button.convert(c.button.bounds, to: c)
        #expect(abs(inChip.width - 38) < 0.5 && abs(inChip.height - 38) < 0.5)
        #expect(c.hitTest(NSPoint(x: 19, y: 19)) === c.button)
    }

    @Test func buttonShowsTheHandCursor() {
        #expect(chip().button.showsHandCursor)
    }

    @Test func symbolTurnsWhiteUnderTheMouse() {
        let c = chip()
        c.restColor = .systemRed
        #expect(c.button.contentTintColor == .systemRed)
        c.isHovered = true
        #expect(c.button.contentTintColor == .white)
        c.endHover()
        #expect(!c.isHovered)
        #expect(c.button.contentTintColor == .systemRed)
    }

    /// Every card button sits on a glass chip and stays hidden until the mouse is over the card.
    @Test func cardShowsChipsOnHover() {
        let card = CardView(frame: NSRect(x: 0, y: 0, width: 288, height: 180))
        let chips = card.subviews.compactMap { $0 as? GlassChip }
        #expect(chips.count == 9)
        #expect(chips.filter(\.isHidden).count == 9)
        card.hovering = true
        #expect(chips.filter(\.isHidden).isEmpty)
    }
}
