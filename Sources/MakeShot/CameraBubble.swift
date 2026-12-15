import AppKit
@preconcurrency import AVFoundation

/// A round, draggable webcam bubble. It is a normal window on screen, so the recording picks it up.
@MainActor
final class CameraBubble {
    private let window: NSWindow
    private let session: AVCaptureSession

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
        let d: CGFloat = 180
        // Bottom left corner of the recorded area, inside it.
        let origin = NSPoint(x: area.minX + 20, y: area.minY + 20)
        window = NSWindow(contentRect: NSRect(origin: origin, size: NSSize(width: d, height: d)),
                          styleMask: .borderless, backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.level = .statusBar
        window.isMovableByWindowBackground = true
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let view = NSView(frame: NSRect(x: 0, y: 0, width: d, height: d))
        view.wantsLayer = true
        view.layer?.cornerRadius = d / 2
        view.layer?.masksToBounds = true
        view.layer?.borderWidth = 3
        view.layer?.borderColor = NSColor.white.cgColor
        let preview = AVCaptureVideoPreviewLayer(session: session)
        preview.frame = view.bounds
        preview.videoGravity = .resizeAspectFill
        // Mirror like a mirror, as in video calls.
        preview.connection?.automaticallyAdjustsVideoMirroring = false
        preview.connection?.isVideoMirrored = true
        view.layer?.addSublayer(preview)
        window.contentView = view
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
