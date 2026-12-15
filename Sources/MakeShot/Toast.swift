import AppKit

/// Small HUD at the bottom of the active screen that fades out by itself.
@MainActor
enum Toast {
    private static var panel: NSPanel?

    /// With `onClick`, the toast stays longer and opens something when clicked.
    static func show(_ text: String, onClick: (() -> Void)? = nil) {
        panel?.orderOut(nil)
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = .white
        label.sizeToFit()
        let size = NSSize(width: label.frame.width + 32, height: label.frame.height + 18)
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main!
        let frame = NSRect(x: screen.visibleFrame.midX - size.width / 2, y: screen.visibleFrame.minY + 60,
                           width: size.width, height: size.height)
        let p = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .statusBar
        p.isOpaque = false
        p.backgroundColor = .clear
        p.ignoresMouseEvents = onClick == nil
        let bg = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        bg.material = .hudWindow
        bg.state = .active
        bg.wantsLayer = true
        bg.layer?.cornerRadius = 10
        label.frame.origin = NSPoint(x: 16, y: 9)
        bg.addSubview(label)
        if let onClick {
            let button = NSButton(frame: bg.bounds)
            button.isTransparent = true
            button.target = ToastAction.shared
            button.action = #selector(ToastAction.fire)
            ToastAction.shared.handler = { onClick(); p.orderOut(nil) }
            bg.addSubview(button)
        }
        p.contentView = bg
        p.orderFrontRegardless()
        panel = p
        DispatchQueue.main.asyncAfter(deadline: .now() + (onClick == nil ? 1.8 : 6)) {
            guard panel === p else { return }
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.3; p.animator().alphaValue = 0 }) {
                p.orderOut(nil)
            }
        }
    }
}

@MainActor
final class ToastAction: NSObject {
    static let shared = ToastAction()
    var handler: (() -> Void)?
    @objc func fire() { handler?() }
}
