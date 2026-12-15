import AppKit

/// Pure layout rules for the Quick Access cards, kept apart from AppKit windows so they can be tested.
enum QuickAccessLayout {
    static let scaleRange: ClosedRange<Double> = 0.75...1.5
    static let baseWidth: CGFloat = 288
    static let margin: CGFloat = 16
    static let spacing: CGFloat = 12

    static func clampedScale(_ scale: Double) -> Double {
        min(max(scale, scaleRange.lowerBound), scaleRange.upperBound)
    }

    /// Card size for an image with the given height / width ratio. The height keeps room for the action buttons.
    static func cardSize(aspect: CGFloat, scale: Double) -> NSSize {
        let s = CGFloat(clampedScale(scale))
        let w = baseWidth * s
        return NSSize(width: w, height: max(132, min(240 * s, w * aspect)))
    }

    /// Index of the screen that should hold the cards. 0 is the main screen.
    static func screenIndex(frames: [NSRect], mouse: NSPoint, followCursor: Bool) -> Int {
        guard followCursor else { return 0 }
        return frames.firstIndex { $0.contains(mouse) } ?? 0
    }

    /// Bottom left origins for cards (newest first). Cards stack away from the chosen edge.
    static func origins(sizes: [NSSize], in area: NSRect, left: Bool, top: Bool) -> [NSPoint] {
        var result: [NSPoint] = []
        var offset: CGFloat = margin
        for size in sizes {
            let x = left ? area.minX + margin : area.maxX - size.width - margin
            let y = top ? area.maxY - offset - size.height : area.minY + offset
            result.append(NSPoint(x: x, y: y))
            offset += size.height + spacing
        }
        return result
    }
}
