import AppKit
import SwiftUI

/// Scrolling capture: pick an area, scroll it, and the frames are stitched into one tall image.
@MainActor
final class ScrollingCapture: ObservableObject {
    static let shared = ScrollingCapture()

    @Published private(set) var height = 0
    private var stitcher: Stitcher?
    private var timer: Timer?
    private var busy = false
    private var axis: ScrollAxis?       // nil until detected (direction "auto")
    private var pending: CGImage?       // first frame while the direction is unknown
    private var idleTicks = 0
    private var autoScrolling = false
    private var triedHorizontal = false
    @Published private(set) var hint = "Scroll down slowly"
    private var target: (display: CGDirectDisplayID, rect: CGRect, scale: CGFloat)?
    private var bar: NSPanel?
    private var frame: NSWindow?
    private var done: ((Shot?) -> Void)?

    var isRunning: Bool { timer != nil }

    func start(completion: @escaping (Shot?) -> Void) {
        guard !isRunning else { return }
        SelectionController.pickRect { [weak self] result in
            guard let self, let (screen, rect) = result, rect.width >= 40, rect.height >= 40 else { return }
            self.done = completion
            self.target = (Capture.displayID(of: screen), rect, screen.backingScaleFactor)
            self.height = 0
            self.stitcher = nil
            self.pending = nil
            self.idleTicks = 0
            self.triedHorizontal = false
            switch Prefs.shared.scrollDirection {
            case "vertical": self.axis = .vertical
            case "horizontal": self.axis = .horizontal
            default: self.axis = nil
            }
            self.autoScrolling = Prefs.shared.autoScroll && ScrollingCapture.ensureAccessibility()
            self.hint = self.autoScrolling ? "Scrolling for you" : (self.axis == .horizontal ? "Scroll sideways slowly" : "Scroll slowly")
            self.showChrome(screen: screen, rect: rect)
            self.timer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { _ in
                MainActor.assumeIsolated { ScrollingCapture.shared.tick() }
            }
        }
    }

    private func tick() {
        guard !busy, let t = target else { return }
        busy = true
        Task { @MainActor in
            defer { self.busy = false }
            guard let shot = try? await Capture.area(display: t.display, rect: t.rect) else { return }
            var moved = 0
            if self.stitcher == nil {
                if let axis = self.axis {
                    self.stitcher = Stitcher(first: shot.image, axis: axis)
                } else if let first = self.pending {
                    // Direction "auto": the first frame that moved decides.
                    if let found = Stitcher.detectAxis(previous: first, next: shot.image) {
                        self.axis = found
                        self.stitcher = Stitcher(first: first, axis: found)
                        moved = self.stitcher?.add(shot.image) ?? 0
                    }
                } else {
                    self.pending = shot.image
                }
            } else {
                moved = self.stitcher?.add(shot.image) ?? 0
            }
            self.height = Int(CGFloat(self.stitcher?.totalHeight ?? 0) / t.scale)
            if (self.stitcher?.totalHeight ?? 0) >= Stitcher.maxHeight { self.finish(); return }
            if self.autoScrolling { self.autoStep(moved: moved, target: t) }
        }
    }

    /// Asks for Accessibility (needed to post scroll events). Returns false when it is missing, and the user scrolls by hand.
    static func ensureAccessibility() -> Bool {
        if AXIsProcessTrusted() { return true }
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        Toast.show("Auto-scroll needs Accessibility. Allow MakeShot in System Settings, or scroll by hand.")
        return false
    }

    /// Posts one scroll step, or finishes when the content stopped moving.
    private func autoStep(moved: Int, target t: (display: CGDirectDisplayID, rect: CGRect, scale: CGFloat)) {
        idleTicks = moved > 0 ? 0 : idleTicks + 1
        if idleTicks >= 6 {
            // Nothing moved. With an unknown direction, try sideways once before giving up.
            if axis == nil, !triedHorizontal { triedHorizontal = true; idleTicks = 0 } else { finish(); return }
        }
        let horizontal = axis == .horizontal || (axis == nil && triedHorizontal)
        let step = ScrollingCapture.scrollStep(areaLength: horizontal ? t.rect.width : t.rect.height)
        let origin = CGDisplayBounds(t.display).origin
        let center = CGPoint(x: origin.x + t.rect.midX, y: origin.y + t.rect.midY)
        CGWarpMouseCursorPosition(center)
        let dy = horizontal ? 0 : -Int32(step), dx = horizontal ? -Int32(step) : 0
        CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0)?.post(tap: .cghidEventTap)
    }

    /// Scroll distance per step: about a third of the area, so frames overlap enough to stitch.
    static func scrollStep(areaLength: CGFloat) -> Int {
        max(Int(areaLength / 3), 20)
    }

    func finish() {
        let result = stitcher?.image().map { Shot(image: $0, scale: target?.scale ?? 2) }
        stop()
        done?(result)
        done = nil
    }

    func cancel() {
        stop()
        done = nil
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
        bar?.orderOut(nil)
        bar = nil
        frame?.orderOut(nil)
        frame = nil
        stitcher = nil
        pending = nil
        autoScrolling = false
    }

    private func showChrome(screen: NSScreen, rect: CGRect) {
        let f = screen.frame
        let area = NSRect(x: f.minX + rect.minX, y: f.minY + f.height - rect.maxY, width: rect.width, height: rect.height)
        let w = NSWindow(contentRect: area.insetBy(dx: -3, dy: -3), styleMask: .borderless, backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.ignoresMouseEvents = true
        w.level = .statusBar
        w.contentView = DashedFrame()
        w.orderFrontRegardless()
        frame = w

        let host = NSHostingView(rootView: ScrollingBar().environmentObject(self))
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        let vf = screen.visibleFrame
        var y = area.minY - size.height - 12
        if y < vf.minY { y = min(area.maxY + 12, vf.maxY - size.height) }
        let p = NSPanel(contentRect: NSRect(x: min(max(area.midX - size.width / 2, vf.minX + 8), vf.maxX - size.width - 8), y: y,
                                            width: size.width, height: size.height),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .statusBar
        p.contentView = host
        p.orderFrontRegardless()
        bar = p
    }
}

private struct ScrollingBar: View {
    @EnvironmentObject var sc: ScrollingCapture

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.down.to.line").foregroundStyle(Brand.pool)
            VStack(alignment: .leading, spacing: 1) {
                Text(sc.hint).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                Text("\(sc.height) pt captured").font(.system(size: 11, design: .monospaced)).foregroundStyle(Brand.zinc)
            }
            Button("Cancel") { sc.cancel() }.buttonStyle(.plain).foregroundStyle(.white.opacity(0.8))
            Button { sc.finish() } label: {
                Text("Done").font(.system(size: 12, weight: .semibold)).foregroundStyle(Brand.ink)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Brand.pool).clipShape(RoundedRectangle(cornerRadius: 7))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(Brand.ink.opacity(0.92))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.12)))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

private final class DashedFrame: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(rect: bounds.insetBy(dx: 1.5, dy: 1.5))
        path.lineWidth = 2
        path.setLineDash([6, 4], count: 2, phase: 0)
        NSColor.controlAccentColor.setStroke()
        path.stroke()
    }
}
