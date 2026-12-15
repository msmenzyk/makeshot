import AppKit
import AVFoundation
import AVKit
import UniformTypeIdentifiers

/// Window that forwards editor keys before the usual key handling.
private final class VideoEditorWindow: NSWindow {
    var onAction: ((VideoEditorAction) -> Bool)?

    private func action(for event: NSEvent) -> VideoEditorAction? {
        let f = event.modifierFlags
        return VideoEditorAction.from(keyCode: event.keyCode, chars: event.charactersIgnoringModifiers?.lowercased() ?? "",
                                      command: f.contains(.command), shift: f.contains(.shift), option: f.contains(.option))
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.contains(.command), let a = action(for: event), onAction?(a) == true { return true }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if let a = action(for: event), onAction?(a) == true { return }
        super.keyDown(with: event)
    }
}

/// A simple video editor: preview, a timeline with split and delete, and export of the result.
@MainActor
final class VideoEditorController: NSObject, NSWindowDelegate {
    private static var open: [VideoEditorController] = []

    /// Opens the editor for a recording. Shows a toast when the file cannot be read.
    static func open(_ url: URL) {
        if let existing = open.first(where: { $0.url == url }) { existing.window.makeKeyAndOrderFront(nil); Focus.take(); return }
        Task { @MainActor in
            let asset = AVURLAsset(url: url)
            guard FileManager.default.fileExists(atPath: url.path),
                  let dur = try? await asset.load(.duration).seconds, dur.isFinite, dur > 0,
                  let video = try? await asset.loadTracks(withMediaType: .video).first else {
                Toast.show("Can't open \(url.lastPathComponent)")
                return
            }
            let fps = (try? await video.load(.nominalFrameRate)) ?? 30
            let c = VideoEditorController(url: url, asset: asset, duration: dur, fps: fps > 0 ? Double(fps) : 30)
            open.append(c)
            c.show()
        }
    }

    let url: URL
    private let asset: AVURLAsset
    private let frameDuration: Double
    private var model: VideoEditModel
    private var playhead = 0.0
    private var tool = VideoEditorTool.select
    private var generation = 0

    private let player = AVPlayer()
    private let playerView = AVPlayerView()
    private let timeline = VideoTimelineView()
    private let scroll = NSScrollView()
    private let timeLabel = NSTextField(labelWithString: "")
    private var toolButtons: [VideoEditorTool: NSButton] = [:]
    private var timeObserver: Any?
    private let window: VideoEditorWindow

    private init(url: URL, asset: AVURLAsset, duration: Double, fps: Double) {
        self.url = url
        self.asset = asset
        frameDuration = 1 / fps
        model = VideoEditModel(sourceDuration: duration)
        window = VideoEditorWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 640),
                                   styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        super.init()
        window.title = "Video Editor · \(url.lastPathComponent)"
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 720, height: 460)
        window.delegate = self
        window.onAction = { [weak self] in self?.perform($0) ?? false }
        buildContent()
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] t in
            MainActor.assumeIsolated { self?.playerTick(t) }
        }
        timeline.model = model
        timeline.thumbInterval = max(0.5, duration / 60)
        loadThumbnails(duration: duration)
        rebuildPlayer()
    }

    private func show() {
        window.center()
        Focus.take()
        window.makeKeyAndOrderFront(nil)
        scroll.layoutSubtreeIfNeeded()
        fit()
    }

    // MARK: Layout

    private func buildContent() {
        playerView.player = player
        playerView.controlsStyle = .none
        playerView.translatesAutoresizingMaskIntoConstraints = false

        func button(_ symbol: String, _ tip: String, _ action: Selector) -> NSButton {
            let b = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: tip) ?? NSImage(), target: self, action: action)
            b.bezelStyle = .texturedRounded
            b.toolTip = tip
            return b
        }
        let select = button("cursorarrow", "Selection tool (V)", #selector(selectToolClicked))
        let cut = button("scissors", "Cut tool (B)", #selector(cutToolClicked))
        toolButtons = [.select: select, .cut: cut]
        let bar = NSStackView(views: [
            select, cut,
            button("square.split.2x1", "Split at playhead (⌘B)", #selector(splitClicked)),
            button("trash", "Delete selected segment (⌫)", #selector(deleteClicked)),
            NSBox.spacer(),
            button("minus.magnifyingglass", "Zoom out (⌘-)", #selector(zoomOutClicked)),
            button("plus.magnifyingglass", "Zoom in (⌘=)", #selector(zoomInClicked)),
            button("arrow.left.and.right", "Fit timeline (⇧Z)", #selector(fitClicked)),
            NSBox.spacer(),
            button("photo", "Export current frame as image (⇧⌘E)", #selector(exportFrameClicked)),
            button("square.and.arrow.up", "Export video (⌘E)", #selector(exportVideoClicked)),
        ])
        bar.orientation = .horizontal
        bar.spacing = 8
        bar.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
        bar.translatesAutoresizingMaskIntoConstraints = false

        timeLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        timeLabel.alignment = .center
        timeLabel.translatesAutoresizingMaskIntoConstraints = false

        scroll.documentView = timeline
        scroll.hasHorizontalScroller = true
        scroll.hasVerticalScroller = false
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        timeline.onScrub = { [weak self] t in self?.seek(to: t) }
        timeline.onSelect = { [weak self] i in
            guard let self else { return }
            self.model.selected = i
            self.timeline.model = self.model
        }
        timeline.onSplit = { [weak self] t in self?.split(at: t) }

        let root = NSView()
        [bar, playerView, timeLabel, scroll].forEach(root.addSubview)
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: root.topAnchor),
            bar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            playerView.topAnchor.constraint(equalTo: bar.bottomAnchor),
            playerView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            playerView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            timeLabel.topAnchor.constraint(equalTo: playerView.bottomAnchor, constant: 6),
            timeLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            timeLabel.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: timeLabel.bottomAnchor, constant: 6),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            scroll.heightAnchor.constraint(equalToConstant: 120),
        ])
        window.contentView = root
        updateToolButtons()
        updateLabel()
    }

    // MARK: Actions

    /// Returns true when the key was used.
    private func perform(_ a: VideoEditorAction) -> Bool {
        switch a {
        case .selectTool: setTool(.select)
        case .cutTool: setTool(.cut)
        case .split: split(at: playhead)
        case .deleteSegment: deleteSelected()
        case .zoomIn: zoom(by: 1.5)
        case .zoomOut: zoom(by: 1 / 1.5)
        case .fit: fit()
        case .exportVideo: exportVideo()
        case .exportFrame: exportFrame()
        case .togglePlay: player.rate == 0 ? player.play() : player.pause()
        case let .step(frames):
            player.pause()
            seek(to: model.step(playhead, frames: frames, frameDuration: frameDuration))
        case let .clipEdge(forward):
            player.pause()
            if let t = forward ? model.edge(after: playhead) : model.edge(before: playhead) { seek(to: t) }
        case let .startEnd(forward):
            player.pause()
            seek(to: forward ? model.duration : 0)
        }
        return true
    }

    @objc private func selectToolClicked() { _ = perform(.selectTool) }
    @objc private func cutToolClicked() { _ = perform(.cutTool) }
    @objc private func splitClicked() { _ = perform(.split) }
    @objc private func deleteClicked() { _ = perform(.deleteSegment) }
    @objc private func zoomInClicked() { _ = perform(.zoomIn) }
    @objc private func zoomOutClicked() { _ = perform(.zoomOut) }
    @objc private func fitClicked() { _ = perform(.fit) }
    @objc private func exportVideoClicked() { _ = perform(.exportVideo) }
    @objc private func exportFrameClicked() { _ = perform(.exportFrame) }

    private func setTool(_ t: VideoEditorTool) {
        tool = t
        timeline.tool = t
        updateToolButtons()
    }

    private func updateToolButtons() {
        for (t, b) in toolButtons { b.state = t == tool ? .on : .off; b.setButtonType(.pushOnPushOff) }
    }

    private func split(at t: Double) {
        player.pause()
        guard model.split(atEditTime: t) else { Toast.show("Too close to a cut"); return }
        playhead = t
        modelChanged()
    }

    private func deleteSelected() {
        player.pause()
        guard model.selected != nil else { Toast.show("Select a segment first"); return }
        guard model.deleteSelected() else { Toast.show("Can't delete the only segment"); return }
        playhead = model.clamp(playhead)
        modelChanged()
    }

    private func zoom(by f: CGFloat) {
        let center = scroll.contentView.bounds.midX
        let t = timeline.time(atX: center)
        timeline.pxPerSec = min(2000, max(timeline.fitScale(for: scroll.contentSize.width) / 4, timeline.pxPerSec * f))
        timeline.layoutSubtreeIfNeeded()
        scroll.contentView.scroll(to: NSPoint(x: max(0, timeline.x(forTime: t) - scroll.contentSize.width / 2), y: 0))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    private func fit() {
        timeline.pxPerSec = timeline.fitScale(for: scroll.contentSize.width)
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    // MARK: Playback

    private func seek(to t: Double) {
        playhead = model.clamp(t)
        player.seek(to: CMTime(seconds: playhead, preferredTimescale: VideoEditComposition.timescale), toleranceBefore: .zero, toleranceAfter: .zero)
        timeline.playhead = playhead
        updateLabel()
        keepPlayheadVisible()
    }

    private func playerTick(_ t: CMTime) {
        guard player.rate != 0 else { return }
        playhead = model.clamp(t.seconds)
        if playhead >= model.duration - 0.001 { player.pause() }
        timeline.playhead = playhead
        updateLabel()
        keepPlayheadVisible()
    }

    private func keepPlayheadVisible() {
        let x = timeline.x(forTime: playhead)
        let visible = scroll.contentView.bounds
        if x < visible.minX + 10 || x > visible.maxX - 10 {
            timeline.scrollToVisible(NSRect(x: x - 40, y: 0, width: 200, height: 1))
        }
    }

    private func updateLabel() {
        let frame = Int((playhead / frameDuration).rounded())
        timeLabel.stringValue = "\(VideoTimelineView.label(playhead)) / \(VideoTimelineView.label(model.duration))   frame \(frame)"
    }

    private func modelChanged() {
        timeline.model = model
        timeline.playhead = playhead
        updateLabel()
        rebuildPlayer()
    }

    /// Preview is the real result: the player plays a composition of the kept ranges.
    private func rebuildPlayer() {
        generation += 1
        let gen = generation, clips = model.clips, at = playhead
        Task { @MainActor in
            guard let comp = await VideoEditComposition.make(asset: asset, clips: clips), gen == generation else { return }
            player.replaceCurrentItem(with: AVPlayerItem(asset: comp))
            player.seek(to: CMTime(seconds: at, preferredTimescale: VideoEditComposition.timescale), toleranceBefore: .zero, toleranceAfter: .zero) { _ in }
        }
    }

    private func loadThumbnails(duration: Double) {
        let interval = timeline.thumbInterval
        let count = max(1, Int((duration / interval).rounded(.up)))
        let asset = self.asset
        Task { @MainActor in
            let gen = AVAssetImageGenerator(asset: asset)
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 240, height: 240)
            gen.requestedTimeToleranceBefore = CMTime(seconds: interval, preferredTimescale: 600)
            gen.requestedTimeToleranceAfter = CMTime(seconds: interval, preferredTimescale: 600)
            var out = [CGImage?](repeating: nil, count: count)
            for i in 0..<count {
                let t = CMTime(seconds: min(duration - 0.01, (Double(i) + 0.5) * interval), preferredTimescale: 600)
                out[i] = try? await gen.image(at: max(.zero, t)).image
                if i % 6 == 5 || i == count - 1 { timeline.thumbs = out }
            }
        }
    }

    // MARK: Export

    private func exportVideo() {
        player.pause()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.mpeg4Movie]
        let base = url.deletingPathExtension().lastPathComponent
        panel.nameFieldStringValue = "\(base) edited.mp4"
        panel.directoryURL = url.deletingLastPathComponent()
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        let clips = model.clips
        Toast.show("Exporting…")
        Task { @MainActor in
            guard let comp = await VideoEditComposition.make(asset: asset, clips: clips),
                  let session = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHighestQuality) else {
                Toast.show("Export failed")
                return
            }
            try? FileManager.default.removeItem(at: dest)
            guard (try? await session.export(to: dest, as: .mp4)) != nil else { Toast.show("Export failed"); return }
            // Same fix as after a recording: one mixed audio track plays everywhere.
            _ = await VideoTools.mixAudioTracks(dest)
            if Prefs.shared.keepHistory { History.shared.add(dest, video: true) }
            if let poster = await VideoTools.thumbnail(dest) {
                QuickAccess.shared.showVideo(dest, poster: Shot(image: poster, scale: 2))
            }
            Toast.show("Exported \(dest.lastPathComponent)")
        }
    }

    private func exportFrame() {
        player.pause()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        let frame = Int((playhead / frameDuration).rounded())
        panel.nameFieldStringValue = "\(url.deletingPathExtension().lastPathComponent) frame \(frame).png"
        panel.directoryURL = Output.folder
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        // Read the frame from the source file, at the source time that belongs to the playhead.
        guard let src = model.sourceTime(atEditTime: playhead) else { return }
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.requestedTimeToleranceBefore = .zero
        gen.requestedTimeToleranceAfter = .zero
        Task { @MainActor in
            guard let img = try? await gen.image(at: CMTime(seconds: src, preferredTimescale: VideoEditComposition.timescale)).image,
                  let d = CGImageDestinationCreateWithURL(dest as CFURL, UTType.png.identifier as CFString, 1, nil) else {
                Toast.show("Frame export failed")
                return
            }
            CGImageDestinationAddImage(d, img, nil)
            Toast.show(CGImageDestinationFinalize(d) ? "Saved \(dest.lastPathComponent)" : "Frame export failed")
        }
    }

    // MARK: Window

    func windowWillClose(_ notification: Notification) {
        player.pause()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        Self.open.removeAll { $0 === self }
    }
}

private extension NSBox {
    /// Flexible gap in a stack view.
    static func spacer() -> NSView {
        let v = NSView()
        v.setContentHuggingPriority(.init(1), for: .horizontal)
        return v
    }
}
