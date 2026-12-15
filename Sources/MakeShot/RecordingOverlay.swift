import AppKit
import ApplicationServices
import Carbon.HIToolbox
import QuartzCore

/// Transparent window over the recorded display that draws click ripples, a cursor halo and pressed keys.
/// The recorder lets exactly this window into the video, while all other MakeShot windows stay out.
@MainActor
final class RecordingOverlay {
    let window: NSWindow
    private let root = CALayer()
    private let halo = CAShapeLayer()
    private let keys = CATextLayer()
    private let keysBox = CALayer()
    private var monitors: [Any] = []
    private var keysHide: DispatchWorkItem?
    private let screenFrame: NSRect
    private let showClicks: Bool
    private let showKeys: Bool
    private let showAllKeys: Bool
    private let look: OverlayLook

    var windowID: CGWindowID { CGWindowID(window.windowNumber) }

    init(screen: NSScreen, clicks: Bool, keystrokes: Bool, allKeys: Bool = false, look: OverlayLook = OverlayLook()) {
        self.look = look
        screenFrame = screen.frame
        showAllKeys = allKeys
        showClicks = clicks
        showKeys = keystrokes
        window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.ignoresMouseEvents = true
        window.hasShadow = false
        window.level = .screenSaver
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        let view = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.wantsLayer = true
        view.layer = root
        window.contentView = view
        root.contentsScale = screen.backingScaleFactor

        let r = look.haloRadius
        halo.path = CGPath(ellipseIn: CGRect(x: -r, y: -r, width: r * 2, height: r * 2), transform: nil)
        halo.fillColor = look.color.withAlphaComponent(0.28).cgColor
        halo.strokeColor = look.color.withAlphaComponent(0.7).cgColor
        halo.lineWidth = 1.5
        halo.isHidden = !clicks
        root.addSublayer(halo)

        keysBox.backgroundColor = NSColor.black.withAlphaComponent(0.72).cgColor
        keysBox.cornerRadius = 12
        keysBox.opacity = 0
        keys.fontSize = 30
        keys.font = NSFont.systemFont(ofSize: 30, weight: .semibold)
        keys.foregroundColor = NSColor.white.cgColor
        keys.alignmentMode = .center
        keys.contentsScale = screen.backingScaleFactor
        keysBox.addSublayer(keys)
        root.addSublayer(keysBox)
    }

    /// Asks for Accessibility once, which macOS needs before an app may see key presses in other apps.
    static func keystrokePermission(prompt: Bool) -> Bool {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(opts)
    }

    func start() {
        window.orderFrontRegardless()
        moveHalo(to: NSEvent.mouseLocation)
        if showClicks {
            let mouse: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged]
            let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
            monitors.append(NSEvent.addGlobalMonitorForEvents(matching: mouse) { [weak self] _ in
                MainActor.assumeIsolated { self?.moveHalo(to: NSEvent.mouseLocation) }
            } as Any)
            monitors.append(NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] e in
                MainActor.assumeIsolated { self?.ripple(at: NSEvent.mouseLocation, right: e.type == .rightMouseDown) }
            } as Any)
            monitors.append(NSEvent.addLocalMonitorForEvents(matching: mouse.union(clicks)) { [weak self] e in
                MainActor.assumeIsolated {
                    self?.moveHalo(to: NSEvent.mouseLocation)
                    if e.type == .leftMouseDown || e.type == .rightMouseDown {
                        self?.ripple(at: NSEvent.mouseLocation, right: e.type == .rightMouseDown)
                    }
                }
                return e
            } as Any)
        }
        if showKeys, RecordingOverlay.keystrokePermission(prompt: true) {
            monitors.append(NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] e in
                MainActor.assumeIsolated {
                    guard let self, RecordingOverlay.shouldShow(e, all: self.showAllKeys) else { return }
                    self.show(keys: RecordingOverlay.label(for: e))
                }
            } as Any)
        }
    }

    func stop() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors.removeAll()
        window.orderOut(nil)
    }

    private func local(_ p: NSPoint) -> CGPoint { CGPoint(x: p.x - screenFrame.minX, y: p.y - screenFrame.minY) }

    private func moveHalo(to p: NSPoint) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        halo.position = local(p)
        CATransaction.commit()
    }

    func ripple(at p: NSPoint, right: Bool) {
        let ring = CAShapeLayer()
        let r = look.rippleRadius
        ring.path = CGPath(ellipseIn: CGRect(x: -r, y: -r, width: r * 2, height: r * 2), transform: nil)
        ring.fillColor = nil
        ring.strokeColor = (right ? NSColor.systemBlue : look.color).cgColor
        ring.lineWidth = 3
        ring.position = local(p)
        root.addSublayer(ring)
        let grow = CABasicAnimation(keyPath: "transform.scale")
        grow.fromValue = 0.3
        grow.toValue = 1.4
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        let group = CAAnimationGroup()
        group.animations = [grow, fade]
        group.duration = 0.45
        ring.opacity = 0
        ring.add(group, forKey: "ripple")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { ring.removeFromSuperlayer() }
    }

    func show(keys text: String) {
        guard !text.isEmpty else { return }
        let fontSize = 30 * look.keysScale
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: fontSize, weight: .semibold)]
        let size = (text as NSString).size(withAttributes: attrs)
        let box = CGSize(width: size.width + 40, height: size.height + 20)
        keys.fontSize = fontSize
        keys.font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
        let boxY = look.keysAtTop ? screenFrame.height - box.height - 70 : 70
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        keys.string = text
        keysBox.frame = CGRect(x: (screenFrame.width - box.width) / 2, y: boxY, width: box.width, height: box.height)
        keys.frame = CGRect(x: 0, y: 10, width: box.width, height: size.height)
        keysBox.opacity = 1
        CATransaction.commit()
        keysHide?.cancel()
        let hide = DispatchWorkItem { [weak self] in self?.keysBox.opacity = 0 }
        keysHide = hide
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4, execute: hide)
    }

    static let specialKeys: Set<UInt16> = [36, 48, 49, 51, 53, 117, 123, 124, 125, 126, 116, 121, 115, 119]

    /// Keeps typed text out of recordings: nothing while macOS has secure input on (password fields),
    /// and by default only shortcuts (⌘, ⌃ or ⌥ held) and special keys such as arrows, ↩ and ⎋.
    static func shouldShow(_ e: NSEvent, all: Bool, secureInput: Bool = IsSecureEventInputEnabled()) -> Bool {
        if secureInput { return false }
        if all { return true }
        let f = e.modifierFlags
        return f.contains(.command) || f.contains(.control) || f.contains(.option) || specialKeys.contains(e.keyCode)
    }

    /// "⌘⇧4", "⌥←", "A", "↩" and so on.
    static func label(for e: NSEvent) -> String {
        var s = ""
        let f = e.modifierFlags
        if f.contains(.control) { s += "⌃" }
        if f.contains(.option) { s += "⌥" }
        if f.contains(.shift) { s += "⇧" }
        if f.contains(.command) { s += "⌘" }
        let special: [UInt16: String] = [36: "↩", 48: "⇥", 49: "Space", 51: "⌫", 53: "⎋", 117: "⌦",
                                         123: "←", 124: "→", 125: "↓", 126: "↑", 116: "⇞", 121: "⇟", 115: "↖", 119: "↘"]
        if let name = special[e.keyCode] { return s + name }
        let ch = (e.charactersIgnoringModifiers ?? "").uppercased()
        return s + ch
    }
}
