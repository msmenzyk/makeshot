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
    private let queue = DispatchQueue(label: "dev.mtl.supershot.recorder")
    private var stream: SCStream?
    private var writer: AVAssetWriter?
    private var input: AVAssetWriterInput?
    private var sessionStarted = false
    // Pause support: frames are dropped while paused, and later frames are shifted back by the paused time.
    private var paused = false
    private var pausedAt: CMTime?
    private var offset = CMTime.zero
    let url: URL

    init(url: URL) {
        self.url = url
    }

    struct Options {
        var cursor = true
        var fullResolution = false
        var fps = 60
    }

    /// `rect` is in display points with a top-left origin.
    /// `include` lists SuperShot windows that should appear in the video anyway (the click and keystroke overlay).
    func start(screen displayID: CGDirectDisplayID, scale: CGFloat, rect: CGRect, options: Options,
               include: [CGWindowID] = []) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else { throw RecorderError.noDisplay }
        // Our own windows (the frame around the area, toasts) never end up in the video.
        let me = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        let excepted = content.windows.filter { include.contains($0.windowID) }
        let filter = SCContentFilter(display: display, excludingApplications: me, exceptingWindows: excepted)

        let pxScale = options.fullResolution ? scale : 1
        // H.264 needs even dimensions.
        func even(_ v: CGFloat) -> Int { max(2, Int((v * pxScale).rounded()) & ~1) }
        let config = SCStreamConfiguration()
        config.sourceRect = rect
        config.width = even(rect.width)
        config.height = even(rect.height)
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(options.fps))
        config.showsCursor = options.cursor
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.colorSpaceName = CGColorSpace.sRGB
        config.queueDepth = 6

        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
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
        guard writer.startWriting() else { throw writer.error ?? RecorderError.writerFailed }
        self.writer = writer
        self.input = input

        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        try await stream.startCapture()
        self.stream = stream
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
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

    private static func now() -> CMTime { CMClockGetTime(CMClockGetHostTimeClock()) }

    /// Copy of a sample buffer with its timing moved earlier by `offset`.
    private static func shift(_ sb: CMSampleBuffer, by offset: CMTime) -> CMSampleBuffer? {
        var timing = CMSampleTimingInfo(duration: sb.duration, presentationTimeStamp: sb.presentationTimeStamp - offset,
                                        decodeTimeStamp: .invalid)
        var out: CMSampleBuffer?
        CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: sb, sampleTimingEntryCount: 1,
                                              sampleTimingArray: &timing, sampleBufferOut: &out)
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
                try? FileManager.default.removeItem(at: url)
                cont.resume()
            }
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        NSLog("SuperShot: recording stopped with error: \(error)")
    }

    /// Stops and finishes the file. Returns nil when nothing was recorded.
    func stop() async -> URL? {
        if let stream { try? await stream.stopCapture() }
        stream = nil
        return await withCheckedContinuation { cont in
            queue.async { [self] in
                guard let writer, let input, sessionStarted else {
                    self.writer?.cancelWriting()
                    try? FileManager.default.removeItem(at: url)
                    cont.resume(returning: nil)
                    return
                }
                // ScreenCaptureKit only sends frames when the screen changes; end the video now,
                // so a still screen at the end is not cut off.
                let end = (pausedAt ?? Recorder.now()) - offset
                writer.endSession(atSourceTime: end)
                input.markAsFinished()
                writer.finishWriting { [url] in
                    cont.resume(returning: writer.status == .completed ? url : nil)
                }
            }
        }
    }
}

/// Video helpers: thumbnail and GIF export.
enum VideoTools {
    static func thumbnail(_ url: URL) async -> CGImage? {
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 960, height: 960)
        return try? await gen.image(at: .zero).image
    }

    /// Writes an animated GIF next to the video. Defaults match CleanShot X: 15 fps, at most 800 px wide.
    static func gif(from url: URL, fps: Int = 15, maxWidth: CGFloat = 800) async -> URL? {
        let asset = AVURLAsset(url: url)
        guard let duration = try? await asset.load(.duration), duration.seconds > 0 else { return nil }
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: maxWidth, height: maxWidth * 4)
        gen.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 60)
        gen.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 60)

        let count = max(1, Int(duration.seconds * Double(fps)))
        let times = (0..<count).map { CMTime(seconds: Double($0) / Double(fps), preferredTimescale: 600) }
        var frames: [CGImage] = []
        for await result in gen.images(for: times) {
            if let image = try? result.image { frames.append(image) }
        }
        // ImageIO needs the exact frame count up front, so the frames are collected first.
        let out = url.deletingPathExtension().appendingPathExtension("gif")
        guard !frames.isEmpty,
              let dest = CGImageDestinationCreateWithURL(out as CFURL, UTType.gif.identifier as CFString, frames.count, nil)
        else { return nil }
        CGImageDestinationSetProperties(dest, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        let frameProps = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 1.0 / Double(fps)]] as CFDictionary
        frames.forEach { CGImageDestinationAddImage(dest, $0, frameProps) }
        return CGImageDestinationFinalize(dest) ? out : nil
    }
}
