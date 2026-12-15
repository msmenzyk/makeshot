import AppKit
import SwiftUI

/// Starts and stops screen recordings, shows the frame and the control bar, and reports state to the menu bar.
@MainActor
final class RecordingController: ObservableObject {
    static let shared = RecordingController()

    private var recorder: Recorder?
    private var frameWindow: NSWindow?
    private var barPanel: NSPanel?
    private var area: (screen: NSScreen, rect: CGRect)?
    private var overlay: RecordingOverlay?
    private var camera: CameraBubble?
    private let wakeLock = WakeLock()
    private var barMoveObserver: NSObjectProtocol?
    /// Microphone level 0...1 for the meter in the control bar.
    @Published private(set) var micLevel: Float = 0
    var showsMicMeter: Bool { Prefs.shared.recordMicrophone }

    /// Time recorded so far, without pauses.
    private var recordedBefore: TimeInterval = 0
    private var runningSince: Date?
    @Published private(set) var isPaused = false
    /// Bumped every second while recording, so the bar redraws its clock.
    @Published private(set) var tick = 0
    private var clock: Timer?

    /// Called with true when recording starts and false when it stops.
    var onStateChange: ((Bool) -> Void)?

    var isRecording: Bool { recorder != nil }

    var elapsed: String {
        let total = recordedBefore + (runningSince.map { Date().timeIntervalSince($0) } ?? 0)
        let s = Int(total)
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    func toggle() {
        if isRecording { stop() } else { pickAndStart() }
    }

    func pickAndStart() {
        guard !isRecording else { return }
        // Remembered area: reuse it, unless ⌥ is held to pick a new one.
        if Prefs.shared.recRememberSelection, !NSEvent.modifierFlags.contains(.option), let last = Prefs.shared.rememberedArea,
           let screen = NSScreen.screens.first(where: { Capture.displayID(of: $0) == last.display }),
           let rect = last.clamped(to: screen.frame.size) {
            area = (screen, rect)
            showFrame(screen: screen, rect: rect)
            showConfirm(screen: screen, rect: rect)
            return
        }
        SelectionController.pickRect { [weak self] result in
            guard let self, let (screen, rect) = result, rect.width >= 8, rect.height >= 8 else { return }
            self.area = (screen, rect)
            Prefs.shared.rememberedArea = RememberedArea(display: Capture.displayID(of: screen), rect: rect)
            // The mask shows what will be recorded; nothing starts until the user confirms.
            self.showFrame(screen: screen, rect: rect)
            self.showConfirm(screen: screen, rect: rect)
        }
    }

    /// Called from the confirm bar: count down (if set), then record.
    func confirmStart() {
        guard let (screen, rect) = area, !isRecording else { return }
        hideConfirm()
        let seconds = Prefs.shared.recordCountdown
        if seconds > 0 {
            Countdown.run(seconds: seconds, centeredIn: globalRect(screen, rect)) { self.start() }
        } else {
            start()
        }
    }

    /// Called from the confirm bar: drop the area without recording.
    func cancelBeforeStart() {
        hideConfirm()
        hideChrome()
        area = nil
    }

    private var confirmPanel: NSPanel?

    private func showConfirm(screen: NSScreen, rect: CGRect) {
        let host = NSHostingView(rootView: ConfirmBar().environmentObject(self))
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        let p = KeyPanel(contentRect: NSRect(origin: barOrigin(screen: screen, rect: rect, size: size), size: size),
                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .statusBar
        p.closesOnResign = false
        p.contentView = host
        p.onKey = { [weak self] e in
            switch e.keyCode {
            case 36, 76: self?.confirmStart(); return true // Return
            case 53: self?.cancelBeforeStart(); return true // Esc
            default: return self?.nudgeArea(e) ?? false
            }
        }
        Focus.take()
        p.makeKeyAndOrderFront(nil)
        confirmPanel = p
    }

    /// Arrow keys move the chosen area, Shift resizes it, ⌥ makes the step 10 points.
    private func nudgeArea(_ e: NSEvent) -> Bool {
        guard let (screen, rect) = area, AreaNudge.keys[e.keyCode] != nil else { return false }
        let step: CGFloat = e.modifierFlags.contains(.option) ? 10 : 1
        let moved = AreaNudge.apply(rect, key: e.keyCode, shift: e.modifierFlags.contains(.shift), step: step, in: screen.frame.size)
        guard moved != rect else { return true }
        area = (screen, moved)
        Prefs.shared.rememberedArea = RememberedArea(display: Capture.displayID(of: screen), rect: moved)
        showFrame(screen: screen, rect: moved)
        return true
    }

    private func hideConfirm() {
        confirmPanel?.orderOut(nil)
        confirmPanel = nil
        // Back to the app being recorded, so the user can work in it right away.
        Focus.restore(after: 0.05)
    }

    private func start() {
        guard let (screen, rect) = area else { return }
        let prefs = Prefs.shared
        let url = prefs.recordingURL()
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let rec = Recorder(url: url)
        recorder = rec
        micLevel = 0
        if prefs.recordMicrophone {
            if MicCheck.isMutedOrZero() { Toast.show("The microphone is muted or its volume is zero") }
            rec.onMicLevel = { level in
                DispatchQueue.main.async { MainActor.assumeIsolated { RecordingController.shared.pushMicLevel(level) } }
            }
            rec.onMicSilent = {
                DispatchQueue.main.async { MainActor.assumeIsolated { Toast.show("No sound from the microphone. Is it muted?") } }
            }
        }
        if frameWindow == nil { showFrame(screen: screen, rect: rect) }
        let options = Recorder.Options(cursor: prefs.recordCursor, fullResolution: prefs.recordFullResolution, fps: prefs.recordFPS,
                                       systemAudio: prefs.recordSystemAudio, microphone: prefs.recordMicrophone,
                                       maxResolution: RecordingSize.Limit(rawValue: prefs.recordMaxResolution) ?? .original,
                                       mono: prefs.recordMono, separateTracks: prefs.recordSeparateTracks)
        let displayID = Capture.displayID(of: screen)
        let scale = screen.backingScaleFactor
        var include: [CGWindowID] = []
        if prefs.recordHighlightClicks || prefs.recordShowKeystrokes {
            let o = RecordingOverlay(screen: screen, clicks: prefs.recordHighlightClicks, keystrokes: prefs.recordShowKeystrokes,
                                     allKeys: prefs.recordShowAllKeys, look: prefs.overlayLook)
            o.start()
            overlay = o
            include = [o.windowID]
        }
        if prefs.recordCamera, let bubble = CameraBubble.make(screen: screen, near: globalRect(screen, rect)) {
            bubble.show()
            camera = bubble
            include.append(bubble.windowID)
        }
        Task { @MainActor in
            // Give the overlay window a moment to show up in ScreenCaptureKit's window list.
            if !include.isEmpty { try? await Task.sleep(for: .milliseconds(150)) }
            // try? keeps this free of a broad catch; ScreenCaptureKit logs the reason itself.
            guard (try? await rec.start(screen: displayID, scale: scale, rect: rect, options: options, include: include)) != nil else {
                self.recorder = nil
                await rec.cancel()
                self.hideChrome()
                ScreenPermission.captureFailed("Recording failed.")
                return
            }
            self.recordedBefore = 0
            self.runningSince = Date()
            self.isPaused = false
            self.startClock()
            self.wakeLock.begin()
            // Without the bar, stop with the shortcut or the red button in the menu bar.
            if prefs.recShowControls { self.showBar(screen: screen, rect: rect) }
            self.onStateChange?(true)
            if prefs.playSounds { NSSound(named: "Tink")?.play() }
        }
    }

    func stop() {
        guard let rec = finishSession() else { return }
        Task { @MainActor in
            guard let url = await rec.stop() else { Toast.show("Nothing was recorded"); return }
            if rec.needsMixdown {
                Toast.show("Mixing audio…")
                if !(await VideoTools.mixAudioTracks(url)) { Toast.show("Audio mixing failed, the file keeps two audio tracks") }
            }
            let prefs = Prefs.shared
            if prefs.keepHistory { History.shared.add(url, video: true) }
            if prefs.recCopy {
                // Apps like Slack and Finder take the file itself from the clipboard.
                NSPasteboard.general.clearContents()
                NSPasteboard.general.writeObjects([url as NSURL])
            }
            if prefs.recOpenEditor { VideoEditorController.open(url) }
            if !prefs.recQuickAccess {
                Toast.show(prefs.recSave ? "Saved \(url.lastPathComponent)" : "Recording finished")
            } else if let poster = await VideoTools.thumbnail(url) {
                QuickAccess.shared.showVideo(url, poster: Shot(image: poster, scale: 2))
            } else {
                Toast.show("Saved \(url.lastPathComponent)")
            }
        }
    }

    func togglePause() {
        guard let rec = recorder else { return }
        isPaused.toggle()
        rec.setPaused(isPaused)
        if isPaused {
            recordedBefore += runningSince.map { Date().timeIntervalSince($0) } ?? 0
            runningSince = nil
        } else {
            runningSince = Date()
        }
        tick += 1
    }

    /// Throws the current take away and starts again on the same area.
    func restart() {
        guard let rec = finishSession(keepArea: true) else { return }
        Task { @MainActor in
            await rec.cancel()
            self.start()
        }
    }

    /// Stops and deletes the recording.
    func cancel() {
        guard let rec = finishSession() else { return }
        Task { @MainActor in
            await rec.cancel()
            Toast.show("Recording discarded")
        }
    }

    private func finishSession(keepArea: Bool = false) -> Recorder? {
        guard let rec = recorder else { return nil }
        recorder = nil
        runningSince = nil
        clock?.invalidate()
        clock = nil
        wakeLock.end()
        micLevel = 0
        hideChrome()
        if !keepArea { area = nil }
        onStateChange?(false)
        return rec
    }

    /// Rises at once, falls slowly, so the meter is easy to read.
    private func pushMicLevel(_ level: Float) {
        guard isRecording else { return }
        micLevel = max(level, micLevel * 0.85)
    }

    private func startClock() {
        clock?.invalidate()
        clock = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            MainActor.assumeIsolated { RecordingController.shared.tick += 1 }
        }
    }

    /// Same actions as the control bar, for a right-click on the menu bar item.
    func menu(target: AnyObject) -> NSMenu {
        let m = NSMenu()
        func add(_ title: String, _ symbol: String, _ sel: Selector) {
            let i = NSMenuItem(title: title, action: sel, keyEquivalent: "")
            i.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            i.target = target
            m.addItem(i)
        }
        add("Stop and Save", "stop.fill", #selector(RecordingMenuTarget.stopRecording))
        add(isPaused ? "Resume" : "Pause", isPaused ? "play.fill" : "pause.fill", #selector(RecordingMenuTarget.pauseRecording))
        add("Restart", "arrow.counterclockwise", #selector(RecordingMenuTarget.restartRecording))
        m.addItem(.separator())
        add("Cancel and Discard", "trash", #selector(RecordingMenuTarget.cancelRecording))
        return m
    }

    // MARK: Frame and control bar

    private func globalRect(_ screen: NSScreen, _ rect: CGRect) -> NSRect {
        let f = screen.frame
        return NSRect(x: f.minX + rect.minX, y: f.minY + f.height - rect.maxY, width: rect.width, height: rect.height)
    }

    /// Dims everything outside the recorded area for the whole recording. Clicks pass through,
    /// and MakeShot's own windows are left out of the video, so the mask is never recorded.
    private func showFrame(screen: NSScreen, rect: CGRect) {
        frameWindow?.orderOut(nil)
        let w = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.ignoresMouseEvents = true
        w.level = .statusBar
        w.hasShadow = false
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        let mask = MaskView(frame: NSRect(origin: .zero, size: screen.frame.size))
        mask.dim = Prefs.shared.recordDim
        let g = globalRect(screen, rect)
        mask.hole = g.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
        w.contentView = mask
        w.orderFrontRegardless()
        frameWindow = w
    }

    /// Control bar under the area, or above it when there is no room below. Not recorded: MakeShot's windows are excluded.
    /// Under the area, or above it when there is no room below, or inside at the bottom for a full-screen area.
    private func barOrigin(screen: NSScreen, rect: CGRect, size: NSSize) -> NSPoint {
        let area = globalRect(screen, rect)
        let vf = screen.visibleFrame
        var y = area.minY - size.height - 12
        if y < vf.minY { y = area.maxY + 12 }
        if y + size.height > vf.maxY { y = area.minY + 12 }
        let x = min(max(area.midX - size.width / 2, vf.minX + 8), vf.maxX - size.width - 8)
        return NSPoint(x: x, y: y)
    }

    private func showBar(screen: NSScreen, rect: CGRect) {
        let host = NSHostingView(rootView: RecordingBar().environmentObject(self))
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        // The bar can be dragged by its background. Where the user left it is remembered.
        var origin = barOrigin(screen: screen, rect: rect, size: size)
        if let saved = RecExtraPrefs.barOrigin, let target = NSScreen.screens.first(where: { $0.frame.contains(saved) }) {
            origin = BarPlacement.clamp(saved, size: size, in: target.visibleFrame)
        }
        let p = NSPanel(contentRect: NSRect(origin: origin, size: size),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .statusBar
        p.isMovableByWindowBackground = true
        barMoveObserver = NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: p, queue: .main) { n in
            MainActor.assumeIsolated { if let w = n.object as? NSWindow { RecExtraPrefs.barOrigin = w.frame.origin } }
        }
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.contentView = host
        p.orderFrontRegardless()
        barPanel = p
    }

    private func hideChrome() {
        overlay?.stop()
        overlay = nil
        camera?.close()
        camera = nil
        frameWindow?.orderOut(nil)
        frameWindow = nil
        barPanel?.orderOut(nil)
        barPanel = nil
        if let o = barMoveObserver { NotificationCenter.default.removeObserver(o) }
        barMoveObserver = nil
    }
}

/// Selectors for the right-click menu on the menu bar item.
@MainActor @objc protocol RecordingMenuTarget {
    func stopRecording()
    func pauseRecording()
    func restartRecording()
    func cancelRecording()
}

struct RecordingBar: View {
    @EnvironmentObject var rc: RecordingController

    var body: some View {
        HStack(spacing: 6) {
            HStack(spacing: 6) {
                Circle().fill(rc.isPaused ? Color.orange : Color.red).frame(width: 9, height: 9)
                Text(rc.elapsed)
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white)
                    .id(rc.tick)
            }
            .padding(.horizontal, 8)
            if rc.showsMicMeter { MicMeter(level: rc.micLevel) }
            BarIcon(symbol: rc.isPaused ? "play.fill" : "pause.fill", help: rc.isPaused ? "Resume" : "Pause") { rc.togglePause() }
            BarIcon(symbol: "arrow.counterclockwise", help: "Restart") { rc.restart() }
            BarIcon(symbol: "trash", help: "Cancel and discard") { rc.cancel() }
            Button { rc.stop() } label: {
                Label("Stop", systemImage: "stop.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .fixedSize()
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(Color.red)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .help("Stop and save")
        }
        .padding(6)
        .background(Brand.ink.opacity(0.92))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.12)))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

/// Small horizontal level meter for the microphone.
struct MicMeter: View {
    let level: Float

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "mic.fill").font(.system(size: 10)).foregroundStyle(Brand.zinc)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.15))
                GeometryReader { g in
                    Capsule().fill(level > 0.9 ? Color.red : Color.green).frame(width: g.size.width * CGFloat(level))
                }
            }
            .frame(width: 44, height: 5)
        }
        .help("Microphone level")
    }
}

private struct BarIcon: View {
    let symbol: String
    let help: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(hover ? Brand.pool : .white)
                .frame(width: 30, height: 30)
                .background(hover ? Color.white.opacity(0.08) : .clear)
                .clipShape(RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { hover = $0 }
    }
}

/// Dimmed screen with the recorded area left clear and a dashed red edge around it.
final class MaskView: NSView {
    var hole: NSRect = .zero { didSet { needsDisplay = true } }
    var dim = true

    override func draw(_ dirtyRect: NSRect) {
        let dim = NSBezierPath(rect: bounds)
        dim.append(NSBezierPath(rect: hole))
        dim.windingRule = .evenOdd
        if self.dim {
            NSColor.black.withAlphaComponent(0.5).setFill()
            dim.fill()
        }
        let edge = NSBezierPath(rect: hole.insetBy(dx: -1.5, dy: -1.5))
        edge.lineWidth = 2
        edge.setLineDash([6, 4], count: 2, phase: 0)
        NSColor.systemRed.setStroke()
        edge.stroke()
    }
}

/// Shown after the area is picked: nothing records until Record (or Return) is pressed.
struct ConfirmBar: View {
    @EnvironmentObject var rc: RecordingController

    var body: some View {
        HStack(spacing: 10) {
            Text("Record this area?").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
            Button("Cancel") { rc.cancelBeforeStart() }.buttonStyle(.plain).foregroundStyle(.white.opacity(0.8))
            Button { rc.confirmStart() } label: {
                Label("Record", systemImage: "record.circle.fill")
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(.white).fixedSize()
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(Color.red).clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            Text("↩ record · esc cancel · arrows move, ⇧ resize").font(.system(size: 10)).foregroundStyle(Brand.zinc)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(Brand.ink.opacity(0.92))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.12)))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}
