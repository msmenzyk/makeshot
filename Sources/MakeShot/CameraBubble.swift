import AppKit
@preconcurrency import AVFoundation

/// A draggable webcam bubble. It is a normal window on screen, so the recording picks it up.
/// Click it to fill the recorded area with the camera, click again to go back.
/// Right-click for the shape (circle, square, rectangle) and to flip the picture.
@MainActor
final class CameraBubble {
    private let window: NSWindow
    private let session: AVCaptureSession
    private let view: BubbleView
    private let preview: AVCaptureVideoPreviewLayer
    private let area: NSRect
    private let base: CGFloat = 180
    private var shape = RecExtraPrefs.cameraShape
    private var fullScreen = false
    private var savedFrame = NSRect.zero

    var windowID: CGWindowID { CGWindowID(window.windowNumber) }

    /// Nil when there is no camera or the user has not allowed it.
    static func make(screen: NSScreen, near area: NSRect) -> CameraBubble? {
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized,
              let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device) else { return nil }
        let session = AVCaptureSession()
        session.sessionPreset = .medium
        guard session.canAddInput(input) else { return nil }
        session.addInput(input)
        return CameraBubble(session: session, screen: screen, area: area)
    }

    private init(session: AVCaptureSession, screen: NSScreen, area: NSRect) {
        self.session = session
        self.area = area
        let size = shape.size(base: base)
        // Bottom left corner of the recorded area, inside it.
        let origin = NSPoint(x: area.minX + 20, y: area.minY + 20)
        window = NSWindow(contentRect: NSRect(origin: origin, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.level = .statusBar
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        view = BubbleView(frame: NSRect(origin: .zero, size: size))
        view.wantsLayer = true
        view.layer?.masksToBounds = true
        view.layer?.borderWidth = 3
        view.layer?.borderColor = NSColor.white.cgColor
        preview = AVCaptureVideoPreviewLayer(session: session)
        preview.videoGravity = .resizeAspectFill
        view.layer?.addSublayer(preview)
        window.contentView = view
        view.onClick = { [weak self] in self?.toggleFullScreen() }
        view.menuProvider = { [weak self] in self?.makeMenu() ?? NSMenu() }
        applyLook()
    }

    private func applyLook() {
        let size = window.frame.size
        view.layer?.cornerRadius = fullScreen ? 0 : shape.cornerRadius(for: size)
        view.layer?.borderWidth = fullScreen ? 0 : 3
        preview.frame = CGRect(origin: .zero, size: size)
        // Mirror like a mirror, as in video calls, unless the user flipped it.
        preview.connection?.automaticallyAdjustsVideoMirroring = false
        preview.connection?.isVideoMirrored = RecExtraPrefs.cameraFlip
    }

    private func toggleFullScreen() {
        fullScreen.toggle()
        if fullScreen {
            savedFrame = window.frame
            window.setFrame(area, display: true)
        } else {
            window.setFrame(savedFrame, display: true)
        }
        applyLook()
    }

    private func setShape(_ new: CameraShape) {
        shape = new
        RecExtraPrefs.cameraShape = new
        guard !fullScreen else { return }
        // Keep the centre where it is.
        let c = NSPoint(x: window.frame.midX, y: window.frame.midY)
        let size = new.size(base: base)
        window.setFrame(NSRect(x: c.x - size.width / 2, y: c.y - size.height / 2, width: size.width, height: size.height), display: true)
        applyLook()
    }

    private func makeMenu() -> NSMenu {
        let m = NSMenu()
        for s in CameraShape.allCases {
            let i = NSMenuItem(title: s.label, action: #selector(BubbleView.pickShape(_:)), keyEquivalent: "")
            i.representedObject = s.rawValue
            i.state = s == shape ? .on : .off
            i.target = view
            m.addItem(i)
        }
        m.addItem(.separator())
        let flip = NSMenuItem(title: "Flip Camera", action: #selector(BubbleView.flip), keyEquivalent: "")
        flip.state = RecExtraPrefs.cameraFlip ? .off : .on
        flip.target = view
        m.addItem(flip)
        view.onShape = { [weak self] raw in if let s = CameraShape(rawValue: raw) { self?.setShape(s) } }
        view.onFlip = { [weak self] in
            RecExtraPrefs.cameraFlip.toggle()
            self?.applyLook()
        }
        return m
    }

    func show() {
        window.orderFrontRegardless()
        let s = session
        DispatchQueue.global(qos: .userInitiated).async { s.startRunning() }
    }

    func close() {
        let s = session
        DispatchQueue.global(qos: .userInitiated).async { s.stopRunning() }
        window.orderOut(nil)
    }
}

/// Moves the window by dragging, and tells a plain click apart from a drag.
final class BubbleView: NSView {
    var onClick: (() -> Void)?
    var onShape: ((String) -> Void)?
    var onFlip: (() -> Void)?
    var menuProvider: (() -> NSMenu)?
    private var downAt = NSPoint.zero
    private var originAtDown = NSPoint.zero
    private var dragged = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        downAt = NSEvent.mouseLocation
        originAtDown = window?.frame.origin ?? .zero
        dragged = false
    }

    override func mouseDragged(with event: NSEvent) {
        let now = NSEvent.mouseLocation
        let dx = now.x - downAt.x, dy = now.y - downAt.y
        if !dragged, hypot(dx, dy) < 4 { return }
        dragged = true
        window?.setFrameOrigin(NSPoint(x: originAtDown.x + dx, y: originAtDown.y + dy))
    }

    override func mouseUp(with event: NSEvent) {
        if !dragged { onClick?() }
    }

    override func menu(for event: NSEvent) -> NSMenu? { menuProvider?() }

    @objc func pickShape(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String { onShape?(raw) }
    }

    @objc func flip() { onFlip?() }
}
