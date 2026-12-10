import AppKit

/// Start and stop screen recordings, show the frame around the recorded area and report state to the menu bar.
@MainActor
final class RecordingController {
    static let shared = RecordingController()

    private var recorder: Recorder?
    private var frameWindow: NSWindow?
    private(set) var startedAt: Date?
    /// Called with true when recording starts and false when it stops.
    var onStateChange: ((Bool) -> Void)?

    var isRecording: Bool { recorder != nil }

    var elapsed: String {
        guard let startedAt else { return "0:00" }
        let s = Int(Date().timeIntervalSince(startedAt))
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    func toggle() {
        if isRecording { stop() } else { pickAndStart() }
    }

    func pickAndStart() {
        guard !isRecording else { return }
        SelectionController.pickRect { [weak self] result in
            guard let self, let (screen, rect) = result, rect.width >= 8, rect.height >= 8 else { return }
            self.start(screen: screen, rect: rect)
        }
    }

    private func start(screen: NSScreen, rect: CGRect) {
        let prefs = Prefs.shared
        let url = Output.uniqueURL(Output.folder.appendingPathComponent(prefs.fileName(retina: false, ext: "mp4")))
        try? FileManager.default.createDirectory(at: Output.folder, withIntermediateDirectories: true)
        let rec = Recorder(url: url)
        recorder = rec
        showFrame(screen: screen, rect: rect)
        let options = Recorder.Options(cursor: prefs.recordCursor, fullResolution: prefs.recordFullResolution, fps: prefs.recordFPS)
        let displayID = Capture.displayID(of: screen)
        let scale = screen.backingScaleFactor
        Task { @MainActor in
            // try? keeps this free of a broad catch; the reason is logged by ScreenCaptureKit itself.
            guard (try? await rec.start(screen: displayID, scale: scale, rect: rect, options: options)) != nil else {
                self.recorder = nil
                self.hideFrame()
                Toast.show("Recording failed. Check Screen Recording permission.")
                return
            }
            self.startedAt = Date()
            self.onStateChange?(true)
            if prefs.playSounds { NSSound(named: "Tink")?.play() }
        }
    }

    func stop() {
        guard let rec = recorder else { return }
        recorder = nil
        startedAt = nil
        hideFrame()
        onStateChange?(false)
        Task { @MainActor in
            guard let url = await rec.stop() else { Toast.show("Nothing was recorded"); return }
            let poster = await VideoTools.thumbnail(url)
            if let poster {
                QuickAccess.shared.showVideo(url, poster: Shot(image: poster, scale: 2))
            } else {
                Toast.show("Saved \(url.lastPathComponent)")
            }
        }
    }

    // MARK: Frame around the recorded area

    private func showFrame(screen: NSScreen, rect: CGRect) {
        let f = screen.frame
        let cocoa = NSRect(x: f.minX + rect.minX, y: f.minY + f.height - rect.maxY, width: rect.width, height: rect.height)
        let w = NSWindow(contentRect: cocoa.insetBy(dx: -3, dy: -3), styleMask: .borderless, backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.ignoresMouseEvents = true
        w.level = .statusBar
        w.hasShadow = false
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        w.contentView = FrameView()
        w.orderFrontRegardless()
        frameWindow = w
    }

    private func hideFrame() {
        frameWindow?.orderOut(nil)
        frameWindow = nil
    }
}

/// Dashed red line just outside the recorded area. SuperShot's own windows are excluded from the video.
private final class FrameView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(rect: bounds.insetBy(dx: 1.5, dy: 1.5))
        path.lineWidth = 2
        path.setLineDash([6, 4], count: 2, phase: 0)
        NSColor.systemRed.setStroke()
        path.stroke()
    }
}
