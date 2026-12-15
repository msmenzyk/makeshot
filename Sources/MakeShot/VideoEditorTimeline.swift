import AppKit

enum VideoEditorTool { case select, cut }

/// Timeline: a ruler, the kept clips with thumbnails, and a playhead. Lives inside a horizontal scroll view.
final class VideoTimelineView: NSView {
    static let pad: CGFloat = 14
    private let rulerHeight: CGFloat = 22

    var model = VideoEditModel(sourceDuration: 0) { didSet { needsDisplay = true; updateWidth() } }
    var playhead = 0.0 { didSet { needsDisplay = true } }
    var tool = VideoEditorTool.select { didSet { window?.invalidateCursorRects(for: self) } }
    var pxPerSec: CGFloat = 80 { didSet { updateWidth(); needsDisplay = true } }
    /// Thumbnails taken from the source at `thumbInterval` spacing.
    var thumbs: [CGImage?] = [] { didSet { needsDisplay = true } }
    var thumbInterval = 1.0

    var onScrub: ((Double) -> Void)?
    var onSelect: ((Int?) -> Void)?
    var onSplit: ((Double) -> Void)?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { false }

    func time(atX x: CGFloat) -> Double { model.clamp(Double((x - Self.pad) / pxPerSec)) }
    func x(forTime t: Double) -> CGFloat { Self.pad + CGFloat(t) * pxPerSec }

    /// Width that fits the whole video into `width` points.
    func fitScale(for width: CGFloat) -> CGFloat {
        guard model.duration > 0 else { return 80 }
        return max(1, (width - 2 * Self.pad) / CGFloat(model.duration))
    }

    private func updateWidth() {
        let minW = enclosingScrollView?.contentSize.width ?? 0
        let h = enclosingScrollView?.contentSize.height ?? frame.height
        setFrameSize(NSSize(width: max(minW, x(forTime: model.duration) + Self.pad), height: h))
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: tool == .cut ? .crosshair : .arrow)
    }

    // MARK: Mouse

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let t = time(atX: p.x)
        if tool == .cut, p.y > rulerHeight {
            onSplit?(t)
            return
        }
        if p.y > rulerHeight { onSelect?(model.clipIndex(atEditTime: t)) } else { onSelect?(nil) }
        onScrub?(t)
    }

    override func mouseDragged(with event: NSEvent) {
        guard tool == .select || convert(event.locationInWindow, from: nil).y <= rulerHeight else { return }
        onScrub?(time(atX: convert(event.locationInWindow, from: nil).x))
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        NSColor(white: 0.13, alpha: 1).setFill()
        bounds.fill()
        drawRuler(dirtyRect)
        let top = rulerHeight + 6, h = max(20, bounds.height - top - 8)
        var start = 0.0
        for (i, clip) in model.clips.enumerated() {
            let r = NSRect(x: x(forTime: start), y: top, width: CGFloat(clip.duration) * pxPerSec, height: h)
            start += clip.duration
            guard r.intersects(dirtyRect) else { continue }
            drawClip(clip, in: r, selected: model.selected == i)
        }
        let px = x(forTime: playhead)
        NSColor.systemRed.setFill()
        NSRect(x: px - 1, y: 0, width: 2, height: bounds.height).fill()
        let head = NSBezierPath()
        head.move(to: NSPoint(x: px - 6, y: 0)); head.line(to: NSPoint(x: px + 6, y: 0)); head.line(to: NSPoint(x: px, y: 9)); head.close()
        head.fill()
    }

    private func drawClip(_ clip: VideoClip, in r: NSRect, selected: Bool) {
        let path = NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0), xRadius: 5, yRadius: 5)
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        NSColor(white: 0.22, alpha: 1).setFill()
        r.fill()
        if !thumbs.isEmpty {
            // Tiles as wide as the clip is tall (16:10), each showing the frame nearest to its source time.
            let tile = max(24, r.height * 1.6)
            var x = r.minX
            while x < r.maxX {
                let frac = Double((x + min(tile, r.maxX - x) / 2 - r.minX) / pxPerSec)
                let idx = min(thumbs.count - 1, max(0, Int(((clip.start + frac) / thumbInterval).rounded(.down))))
                if let img = thumbs[idx] {
                    NSImage(cgImage: img, size: .zero).draw(in: NSRect(x: x, y: r.minY, width: tile, height: r.height),
                                                             from: .zero, operation: .sourceOver, fraction: 1)
                }
                x += tile
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        (selected ? NSColor.systemYellow : NSColor(white: 0.5, alpha: 1)).setStroke()
        path.lineWidth = selected ? 3 : 1
        path.stroke()
        if selected {
            NSColor.systemYellow.withAlphaComponent(0.15).setFill()
            path.fill()
        }
    }

    private func drawRuler(_ dirty: NSRect) {
        let steps: [Double] = [0.1, 0.25, 0.5, 1, 2, 5, 10, 15, 30, 60, 120, 300, 600]
        let step = steps.first { CGFloat($0) * pxPerSec >= 70 } ?? 900
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular),
                                                    .foregroundColor: NSColor(white: 0.65, alpha: 1)]
        var t = 0.0
        NSColor(white: 0.4, alpha: 1).setFill()
        while t <= model.duration + step {
            let px = x(forTime: t)
            if px > dirty.minX - 60, px < dirty.maxX + 60 {
                NSRect(x: px, y: rulerHeight - 7, width: 1, height: 7).fill()
                NSString(string: Self.label(t)).draw(at: NSPoint(x: px + 3, y: 3), withAttributes: attrs)
            }
            t += step
        }
    }

    static func label(_ t: Double) -> String {
        let m = Int(t) / 60, s = t - Double(m * 60)
        return m > 0 ? String(format: "%d:%04.1f", m, s) : String(format: "%.1fs", s)
    }
}
