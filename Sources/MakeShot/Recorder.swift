import AVFoundation
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

enum RecorderError: Error {
    case noDisplay
    case writerFailed
}

/// Records part of a display to an H.264 MP4 with ScreenCaptureKit and AVAssetWriter.
/// Sample buffers arrive on `queue`; all writer state is touched only there.
final class Recorder: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let queue = DispatchQueue(label: "dev.mtl.makeshot.recorder")
    private var stream: SCStream?
    private var writer: AVAssetWriter?
    private var input: AVAssetWriterInput?
    private var systemAudio: AVAssetWriterInput?
    private var micAudio: AVAssetWriterInput?
    private var sessionStarted = false
    // Pause support: frames are dropped while paused, and later frames are shifted back by the paused time.
    private var paused = false
    private var pausedAt: CMTime?
    private var offset = CMTime.zero
    /// Final place of the file.
    let url: URL
    /// The file is written here first, and moved to `url` when it is finished. A crash leaves it behind for recovery.
    let workURL: URL
    /// Microphone level for the meter (0...1) and a one-time hint that the microphone gives no sound. Called on the recorder queue.
    var onMicLevel: (@Sendable (Float) -> Void)?
    var onMicSilent: (@Sendable () -> Void)?
    private var silence = SilenceWatch()
    private var lastLevelAt = CMTime.zero

    init(url: URL, workURL: URL = RecordingRecovery.newWorkURL()) {
        self.url = url
        self.workURL = workURL
    }

    struct Options {
        var cursor = true
        var fullResolution = false
        var fps = 60
        var systemAudio = false
        var microphone = false
        var maxResolution = RecordingSize.Limit.original
        var mono = false
        var separateTracks = false
    }

    /// True when the file has both a system audio and a microphone track that still need mixing.
    private(set) var needsMixdown = false

    private static func audioInput(channels: Int) -> AVAssetWriterInput {
        let i = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: channels,
            AVEncoderBitRateKey: 160_000 / 2 * channels,
        ])
        i.expectsMediaDataInRealTime = true
        return i
    }

    /// `rect` is in display points with a top-left origin.
    /// `include` lists MakeShot windows that should appear in the video anyway (the click and keystroke overlay).
    func start(screen displayID: CGDirectDisplayID, scale: CGFloat, rect: CGRect, options: Options,
               include: [CGWindowID] = []) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else { throw RecorderError.noDisplay }
        // Our own windows (the frame around the area, toasts) never end up in the video.
        let me = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        let excepted = content.windows.filter { include.contains($0.windowID) }
        let filter = SCContentFilter(display: display, excludingApplications: me, exceptingWindows: excepted)

        let size = RecordingSize.pixels(points: rect.size, scale: scale, retina: options.fullResolution, limit: options.maxResolution)
        let channels = options.mono ? 1 : 2
        let config = SCStreamConfiguration()
        config.sourceRect = rect
        config.width = Int(size.width)
        config.height = Int(size.height)
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(options.fps))
        config.showsCursor = options.cursor
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.colorSpaceName = CGColorSpace.sRGB
        config.queueDepth = 6
        if options.systemAudio {
            config.capturesAudio = true
            config.excludesCurrentProcessAudio = true
            config.sampleRate = 48_000
            config.channelCount = channels
        }
        if options.microphone { config.captureMicrophone = true }

        let writer = try AVAssetWriter(outputURL: workURL, fileType: .mp4)
        // Fragments are written every few seconds, so a file left by a crash can still be played and recovered.
        writer.movieFragmentInterval = CMTime(seconds: 5, preferredTimescale: 600)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: config.width,
            AVVideoHeightKey: config.height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: max(2_000_000, config.width * config.height * 4),
                AVVideoExpectedSourceFrameRateKey: options.fps,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            ],
        ])
        input.expectsMediaDataInRealTime = true
        guard writer.canAdd(input) else { throw RecorderError.writerFailed }
        writer.add(input)
        if options.systemAudio {
            let a = Recorder.audioInput(channels: channels)
            if writer.canAdd(a) { writer.add(a); systemAudio = a }
        }
        if options.microphone {
            let a = Recorder.audioInput(channels: channels)
            if writer.canAdd(a) { writer.add(a); micAudio = a }
        }
        needsMixdown = systemAudio != nil && micAudio != nil && !options.separateTracks
        guard writer.startWriting() else { throw writer.error ?? RecorderError.writerFailed }
        self.writer = writer
        self.input = input

        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        if options.systemAudio { try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue) }
        if options.microphone { try stream.addStreamOutput(self, type: .microphone, sampleHandlerQueue: queue) }
        try await stream.startCapture()
        self.stream = stream
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
        if type == .microphone { meter(sb) }
        if type == .audio || type == .microphone {
            appendAudio(sb, to: type == .audio ? systemAudio : micAudio)
            return
        }
        guard type == .screen, sb.isValid,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let raw = attachments.first?[.status] as? Int,
              SCFrameStatus(rawValue: raw) == .complete,
              let writer, let input else { return }
        if paused { return }
        if !sessionStarted {
            writer.startSession(atSourceTime: sb.presentationTimeStamp)
            sessionStarted = true
        }
        guard input.isReadyForMoreMediaData else { return }
        if offset == .zero {
            input.append(sb)
        } else if let shifted = Recorder.shift(sb, by: offset) {
            input.append(shifted)
        }
    }

    /// Reports the microphone level about 15 times a second, and warns once when the first seconds are silent.
    private func meter(_ sb: CMSampleBuffer) {
        guard sb.isValid, let rms = AudioLevel.rms(of: sb) else { return }
        let t = sb.presentationTimeStamp
        if (t - lastLevelAt).seconds > 0.066 || t < lastLevelAt {
            lastLevelAt = t
            onMicLevel?(AudioLevel.meter(rms: rms))
        }
        if silence.feed(rms: rms, seconds: sb.duration.seconds.isFinite ? sb.duration.seconds : 0) { onMicSilent?() }
    }

    private static func now() -> CMTime { CMClockGetTime(CMClockGetHostTimeClock()) }

    /// Copy of a sample buffer with its timing moved earlier by `offset`.
    /// Audio is kept only once the video has started, so both begin together; paused audio is dropped too.
    private func appendAudio(_ sb: CMSampleBuffer, to input: AVAssetWriterInput?) {
        guard let input, sb.isValid, sessionStarted, !paused, input.isReadyForMoreMediaData else { return }
        if offset == .zero {
            input.append(sb)
        } else if let shifted = Recorder.shift(sb, by: offset) {
            input.append(shifted)
        }
    }

    /// Copy of a sample buffer with every sample's timing moved earlier by `offset` (works for video and audio).
    private static func shift(_ sb: CMSampleBuffer, by offset: CMTime) -> CMSampleBuffer? {
        var count: CMItemCount = 0
        CMSampleBufferGetSampleTimingInfoArray(sb, entryCount: 0, arrayToFill: nil, entriesNeededOut: &count)
        var timings = [CMSampleTimingInfo](repeating: CMSampleTimingInfo(), count: max(count, 1))
        if count > 0 {
            CMSampleBufferGetSampleTimingInfoArray(sb, entryCount: count, arrayToFill: &timings, entriesNeededOut: &count)
        } else {
            timings[0] = CMSampleTimingInfo(duration: sb.duration, presentationTimeStamp: sb.presentationTimeStamp, decodeTimeStamp: .invalid)
        }
        for i in timings.indices {
            timings[i].presentationTimeStamp = timings[i].presentationTimeStamp - offset
            if timings[i].decodeTimeStamp.isValid { timings[i].decodeTimeStamp = timings[i].decodeTimeStamp - offset }
        }
        var out: CMSampleBuffer?
        CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: sb, sampleTimingEntryCount: timings.count,
                                              sampleTimingArray: &timings, sampleBufferOut: &out)
        return out
    }

    func setPaused(_ on: Bool) {
        queue.async { [self] in
            guard on != paused else { return }
            paused = on
            if on {
                pausedAt = Recorder.now()
            } else if let at = pausedAt {
                offset = offset + (Recorder.now() - at)
                pausedAt = nil
            }
        }
    }

    /// Stops and throws the file away.
    func cancel() async {
        if let stream { try? await stream.stopCapture() }
        stream = nil
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            queue.async { [self] in
                writer?.cancelWriting()
                try? FileManager.default.removeItem(at: workURL)
                cont.resume()
            }
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        NSLog("MakeShot: recording stopped with error: \(error)")
    }

    /// Stops and finishes the file. Returns nil when nothing was recorded.
    func stop() async -> URL? {
        if let stream { try? await stream.stopCapture() }
        stream = nil
        return await withCheckedContinuation { cont in
            queue.async { [self] in
                guard let writer, let input, sessionStarted else {
                    self.writer?.cancelWriting()
                    try? FileManager.default.removeItem(at: workURL)
                    cont.resume(returning: nil)
                    return
                }
                // ScreenCaptureKit only sends frames when the screen changes; end the video now,
                // so a still screen at the end is not cut off.
                let end = (pausedAt ?? Recorder.now()) - offset
                writer.endSession(atSourceTime: end)
                input.markAsFinished()
                systemAudio?.markAsFinished()
                micAudio?.markAsFinished()
                writer.finishWriting { [url, workURL] in
                    guard writer.status == .completed else { cont.resume(returning: nil); return }
                    // Only now does the file leave the recovery folder.
                    let fm = FileManager.default
                    try? fm.removeItem(at: url)
                    cont.resume(returning: (try? fm.moveItem(at: workURL, to: url)) != nil ? url : workURL)
                }
            }
        }
    }
}

/// Video helpers: audio mixdown, thumbnail and GIF export.
enum VideoTools {
    /// Mixes all audio tracks of a recording into one, so players that only play the first track
    /// (Slack, browsers) still hear both the Mac and the microphone. Replaces the file; returns false on failure.
    static func mixAudioTracks(_ url: URL) async -> Bool {
        let asset = AVURLAsset(url: url)
        guard let tracks = try? await asset.load(.tracks),
              let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else { return false }
        let audio = tracks.filter { $0.mediaType == .audio }
        guard audio.count > 1 else { return true }
        let mix = AVMutableAudioMix()
        mix.inputParameters = audio.map { AVMutableAudioMixInputParameters(track: $0) }
        session.audioMix = mix
        let tmp = url.deletingLastPathComponent().appendingPathComponent(".mix-\(UUID().uuidString).mp4")
        guard (try? await session.export(to: tmp, as: .mp4)) != nil else {
            try? FileManager.default.removeItem(at: tmp)
            return false
        }
        guard (try? FileManager.default.replaceItemAt(url, withItemAt: tmp)) != nil else { return false }
        return true
    }

    static func thumbnail(_ url: URL) async -> CGImage? {
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 960, height: 960)
        return try? await gen.image(at: .zero).image
    }

    /// Writes an animated GIF next to the video. The defaults match CleanShot X: 15 fps, at most 800 px wide.
    static func gif(from url: URL, settings: GifSettings = GifSettings()) async -> URL? {
        let asset = AVURLAsset(url: url)
        guard let duration = try? await asset.load(.duration), duration.seconds > 0 else { return nil }
        let fps = max(1, settings.fps)
        let size = (try? await asset.loadTracks(withMediaType: .video).first?.load(.naturalSize)) ?? CGSize(width: 800, height: 600)
        let width = settings.targetWidth(sourceWidth: max(1, size.width))
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: width, height: width * 4)
        gen.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 60)
        gen.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 60)

        let count = max(1, Int(duration.seconds * Double(fps)))
        let times = (0..<count).map { CMTime(seconds: Double($0) / Double(fps), preferredTimescale: 600) }
        var frames: [CGImage] = []
        for await result in gen.images(for: times) {
            if let image = try? result.image { frames.append(image) }
        }
        // Frames that repeat the one before are dropped and the first one stays on screen longer.
        let runs = settings.optimize
            ? GifSettings.mergeRuns(frames.map(pixelHash))
            : frames.indices.map { (index: $0, count: 1) }
        let out = url.deletingPathExtension().appendingPathExtension("gif")
        // ImageIO needs the exact frame count up front, so the frames are collected first.
        guard !frames.isEmpty,
              let dest = CGImageDestinationCreateWithURL(out as CFURL, UTType.gif.identifier as CFString, runs.count, nil)
        else { return nil }
        CGImageDestinationSetProperties(dest, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        for run in runs {
            let props = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: Double(run.count) / Double(fps)]] as CFDictionary
            CGImageDestinationAddImage(dest, frames[run.index], props)
        }
        return CGImageDestinationFinalize(dest) ? out : nil
    }

    /// Hash of the pixels, to spot frames that did not change.
    static func pixelHash(_ image: CGImage) -> Int {
        var hasher = Hasher()
        hasher.combine(image.width)
        hasher.combine(image.height)
        if let data = image.dataProvider?.data { hasher.combine(data as Data) }
        return hasher.finalize()
    }
}
