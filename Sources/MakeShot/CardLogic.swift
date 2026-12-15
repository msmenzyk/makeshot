import AppKit

/// Detects a trackpad swipe down over a Quick Access card. Feed it every scroll event.
struct SwipeDownTracker {
    private var total: CGFloat = 0
    private var fired = false
    let threshold: CGFloat

    init(threshold: CGFloat = 40) { self.threshold = threshold }

    /// `delta` is the vertical scroll delta, `inverted` is true for natural scrolling.
    /// Returns true once per gesture, when the fingers have moved down far enough.
    mutating func add(delta: CGFloat, inverted: Bool, began: Bool) -> Bool {
        if began { total = 0; fired = false }
        guard !fired else { return false }
        total += inverted ? delta : -delta
        if total >= threshold { fired = true; return true }
        return false
    }
}

/// Keys that work while the mouse is over a Quick Access card.
enum CardShortcut: Equatable {
    case copy(keepOpen: Bool), save, close, annotate

    static func from(key: String?, command: Bool, option: Bool) -> CardShortcut? {
        guard command, let key = key?.lowercased() else { return nil }
        switch key {
        case "c": return .copy(keepOpen: option)
        case "s": return .save
        case "w": return .close
        case "e": return .annotate
        default: return nil
        }
    }
}

enum PinOpacity {
    static let minimum = 0.15

    /// New opacity after a two finger scroll. Scrolling up makes the pin more solid.
    static func after(scroll delta: CGFloat, from current: Double) -> Double {
        max(minimum, min(1, current + Double(delta) * 0.01))
    }
}
