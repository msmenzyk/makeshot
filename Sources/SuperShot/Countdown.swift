import AppKit

/// Big "3, 2, 1" in the middle of an area. Used by the self-timer and before recordings.
@MainActor
enum Countdown {
    private static var window: NSWindow?
    private static var timer: Timer?

    /// `rect` is in global Cocoa coordinates. Calls `done` when the count reaches zero.
    static func run(seconds: Int, centeredIn rect: NSRect, done: @escaping () -> Void) {
        cancel()
        let size = NSSize(width: 140, height: 140)
        let w = NSWindow(contentRect: NSRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2,
                                             width: size.width, height: size.height),
                         styleMask: .borderless, backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.level = .statusBar
        w.ignoresMouseEvents = true
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let label = NSTextField(labelWithString: "\(seconds)")
        label.font = .monospacedDigitSystemFont(ofSize: 72, weight: .bold)
        label.textColor = .white
        label.alignment = .center
        let bg = NSView(frame: NSRect(origin: .zero, size: size))
        bg.wantsLayer = true
        bg.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.65).cgColor
        bg.layer?.cornerRadius = size.width / 2
        label.frame = NSRect(x: 0, y: (size.height - 90) / 2, width: size.width, height: 90)
        bg.addSubview(label)
        w.contentView = bg
        w.orderFrontRegardless()
        window = w

        var left = seconds
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { t in
            MainActor.assumeIsolated {
                left -= 1
                if left <= 0 {
                    t.invalidate()
                    window?.orderOut(nil)
                    window = nil
                    // One run loop pass so the countdown is gone before the capture.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { done() }
                } else {
                    label.stringValue = "\(left)"
                    NSSound(named: "Tink")?.play()
                }
            }
        }
    }

    static func cancel() {
        timer?.invalidate()
        timer = nil
        window?.orderOut(nil)
        window = nil
    }
}
