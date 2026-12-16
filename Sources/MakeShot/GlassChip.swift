import AppKit

/// Round glass chip that holds one icon button on a Quick Access card.
/// Liquid Glass on macOS 26, a dark blur before that. Ink glass with a white symbol at rest;
/// under the mouse the glass takes the accent colour and the cursor becomes a hand.
final class GlassChip: NSView {
    let button: ActionButton
    /// Symbol colour at rest. Red for Move to Trash.
    var restColor = NSColor.white { didSet { refresh() } }
    /// Glass colour under the mouse.
    var accent = Brand.nsPool { didSet { refresh() } }
    // Internal so previews and tests can show the hover look.
    var isHovered = false { didSet { refresh() } }

    private let backdrop: NSView
    /// Colour wash over the blur. Liquid Glass has its own tint, so this is nil on macOS 26.
    private let shade: NSView?

    init(button: ActionButton) {
        self.button = button
        if let glass = GlassChip.makeGlass(holding: button) {
            backdrop = glass
            shade = nil
        } else {
            let blur = NSVisualEffectView()
            blur.material = .hudWindow
            blur.blendingMode = .withinWindow
            blur.state = .active
            blur.wantsLayer = true
            blur.layer?.masksToBounds = true
            backdrop = blur
            let wash = NSView()
            wash.wantsLayer = true
            wash.layer?.masksToBounds = true
            shade = wash
        }
        super.init(frame: .zero)
        wantsLayer = true
        // Accent rim, so a dark chip does not sink into a dark screenshot.
        layer?.borderWidth = 1.5
        // Always the dark variant, so the chips look the same on light and dark systems.
        appearance = NSAppearance(named: .darkAqua)
        addSubview(backdrop)
        if let shade {
            addSubview(shade)
            addSubview(button)
            layer?.shadowColor = NSColor.black.cgColor
            layer?.shadowOpacity = 0.35
            layer?.shadowRadius = 3
            layer?.shadowOffset = CGSize(width: 0, height: -1)
        }
        button.isBordered = false
        button.showsHandCursor = true
        // activeAlways: the card belongs to a background app, so it is often not the key window.
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .cursorUpdate, .activeAlways, .inVisibleRect],
                                       owner: self))
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    // Liquid Glass needs the macOS 26 SDK to compile (it ships with the Swift 6.2 toolchain) and macOS 26 to run.
    // Older toolchains, such as the CI runner, build the blur path only.

    private static func makeGlass(holding button: NSView) -> NSView? {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.contentView = button
            return glass
        }
        #endif
        return nil
    }

    /// Sets the radius and the tint on Liquid Glass. Returns false on the blur path, which the caller styles itself.
    private func styleGlass(radius: CGFloat? = nil, tint: NSColor? = nil) -> Bool {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *), let glass = backdrop as? NSGlassEffectView {
            if let radius { glass.cornerRadius = radius }
            if let tint { glass.tintColor = tint }
            return true
        }
        #endif
        return false
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        let radius = min(newSize.width, newSize.height) / 2
        layer?.cornerRadius = radius
        backdrop.frame = bounds
        if !styleGlass(radius: radius) {
            backdrop.layer?.cornerRadius = radius
            shade?.frame = bounds
            shade?.layer?.cornerRadius = radius
            button.frame = bounds
            layer?.shadowPath = CGPath(ellipseIn: bounds, transform: nil)
        }
    }

    private func refresh() {
        let fill = isHovered ? accent : Brand.nsInk.withAlphaComponent(0.8)
        layer?.borderColor = (isHovered ? NSColor.white.withAlphaComponent(0.7) : accent).cgColor
        if !styleGlass(tint: fill) { shade?.layer?.backgroundColor = fill.cgColor }
        button.contentTintColor = isHovered ? .white : restColor
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        NSCursor.pointingHand.set()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        NSCursor.arrow.set()
    }

    override func cursorUpdate(with event: NSEvent) { NSCursor.pointingHand.set() }

    /// The card closed or hid under the mouse: no exit event comes, so put the arrow back here.
    func endHover() {
        guard isHovered else { return }
        isHovered = false
        NSCursor.arrow.set()
    }

    override func viewDidHide() {
        super.viewDidHide()
        endHover()
    }
}
