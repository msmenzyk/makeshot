import AVFoundation
import AppKit
import CoreAudio
import IOKit.pwr_mgt

/// Pure helpers and small system wrappers for the recording extras (issue 96).
/// Settings for these live in `UserDefaults` under the `rec96` keys, so Prefs.swift stays untouched.
enum RecExtraPrefs {
    static let d = UserDefaults.standard
    static var cameraShape: CameraShape {
        get { CameraShape(rawValue: d.string(forKey: "recCameraShape") ?? "") ?? .circle }
        set { d.set(newValue.rawValue, forKey: "recCameraShape") }
    }
    /// Mirrored like a video call by default.
    static var cameraFlip: Bool {
        get { d.object(forKey: "recCameraFlip") as? Bool ?? true }
        set { d.set(newValue, forKey: "recCameraFlip") }
    }
    static var aspect: AspectRatio {
        get { AspectRatio(rawValue: d.string(forKey: "recAspect") ?? "") ?? .free }
        set { d.set(newValue.rawValue, forKey: "recAspect") }
    }
    static var barOrigin: CGPoint? {
        get { (d.string(forKey: "recBarOrigin")).flatMap(BarPlacement.decode) }
        set { d.set(newValue.map(BarPlacement.encode), forKey: "recBarOrigin") }
    }
}

// MARK: Aspect ratio

/// Fixed shape of the area while selecting it.
enum AspectRatio: String, CaseIterable {
    case free, square, wide, classic, tall

    var label: String {
        switch self {
        case .free: "Free"
        case .square: "1:1"
        case .wide: "16:9"
        case .classic: "4:3"
        case .tall: "9:16"
        }
    }

    /// Width divided by height, nil for a free area.
    var value: CGFloat? {
        switch self {
        case .free: nil
        case .square: 1
        case .wide: 16.0 / 9
        case .classic: 4.0 / 3
        case .tall: 9.0 / 16
        }
    }

    var next: AspectRatio {
        let all = AspectRatio.allCases
        return all[(all.firstIndex(of: self)! + 1) % all.count]
    }

    /// The drag end point so that the box from `start` has the ratio. The longer side wins, the sign of each side is kept.
    static func constrain(start: CGPoint, to p: CGPoint, ratio: CGFloat) -> CGPoint {
        let dx = p.x - start.x, dy = p.y - start.y
        let sx: CGFloat = dx < 0 ? -1 : 1, sy: CGFloat = dy < 0 ? -1 : 1
        var w = abs(dx), h = abs(dy)
        if w / max(h, 0.0001) > ratio { h = w / ratio } else { w = h * ratio }
        return CGPoint(x: start.x + sx * w, y: start.y + sy * h)
    }
}

// MARK: Moving and resizing the area with the keyboard

enum AreaNudge {
    /// Arrow key codes: left, right, down, up.
    static let keys: [UInt16: (dx: CGFloat, dy: CGFloat)] = [123: (-1, 0), 124: (1, 0), 125: (0, 1), 126: (0, -1)]

    /// `rect` has a top-left origin (display points). An arrow moves the area, Shift changes its size
    /// (right and down grow it). The result stays inside `bounds` and never gets smaller than 8 points.
    static func apply(_ rect: CGRect, key: UInt16, shift: Bool, step: CGFloat, in bounds: CGSize) -> CGRect {
        guard let dir = keys[key] else { return rect }
        var r = rect
        if shift {
            r.size.width = min(max(8, r.width + dir.dx * step), bounds.width - r.minX)
            r.size.height = min(max(8, r.height + dir.dy * step), bounds.height - r.minY)
        } else {
            r.origin.x = min(max(0, r.minX + dir.dx * step), bounds.width - r.width)
            r.origin.y = min(max(0, r.minY + dir.dy * step), bounds.height - r.height)
        }
        return r
    }
}

// MARK: Camera shape

enum CameraShape: String, CaseIterable {
    case circle, square, rectangle

    var label: String { rawValue.capitalized }

    func size(base: CGFloat) -> CGSize {
        self == .rectangle ? CGSize(width: base * 4 / 3, height: base * 3 / 4) : CGSize(width: base, height: base)
    }

    func cornerRadius(for size: CGSize) -> CGFloat {
        self == .circle ? min(size.width, size.height) / 2 : 14
    }
}

// MARK: Control bar position

enum BarPlacement {
    static func encode(_ p: CGPoint) -> String { "\(Int(p.x)),\(Int(p.y))" }

    static func decode(_ s: String) -> CGPoint? {
        let parts = s.split(separator: ",").compactMap { Double($0) }
        return parts.count == 2 ? CGPoint(x: parts[0], y: parts[1]) : nil
    }

    /// Moves a remembered origin back into a visible frame (a screen may have been unplugged).
    static func clamp(_ origin: CGPoint, size: CGSize, in visible: CGRect) -> CGPoint {
        CGPoint(x: min(max(origin.x, visible.minX), max(visible.minX, visible.maxX - size.width)),
                y: min(max(origin.y, visible.minY), max(visible.minY, visible.maxY - size.height)))
    }
}

// MARK: Audio level

enum AudioLevel {
    /// Root mean square of samples in -1...1.
    static func rms(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        return (samples.reduce(0) { $0 + $1 * $1 } / Float(samples.count)).squareRoot()
    }

    /// 0...1 for the meter: -60 dB and lower is empty, 0 dB is full.
    static func meter(rms: Float) -> Float {
        guard rms > 0 else { return 0 }
        return min(1, max(0, (20 * log10(rms) + 60) / 60))
    }

    /// Level of one microphone buffer (Float32 or Int16 PCM), or nil for other formats.
    static func rms(of sb: CMSampleBuffer) -> Float? {
        guard let fd = CMSampleBufferGetFormatDescription(sb),
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(fd)?.pointee,
              asbd.mFormatID == kAudioFormatLinearPCM else { return nil }
        var needed = 0
        CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sb, bufferListSizeNeededOut: &needed, bufferListOut: nil, bufferListSize: 0,
            blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, blockBufferOut: nil)
        guard needed > 0 else { return nil }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: needed, alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        let list = raw.bindMemory(to: AudioBufferList.self, capacity: 1)
        var block: CMBlockBuffer?
        let status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sb, bufferListSizeNeededOut: nil, bufferListOut: list, bufferListSize: needed,
            blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, blockBufferOut: &block)
        guard status == noErr else { return nil }
        let isFloat = asbd.mFormatFlags & kAudioFormatFlagIsFloat != 0
        var sum: Float = 0
        var count = 0
        for buffer in UnsafeMutableAudioBufferListPointer(list) {
            guard let data = buffer.mData else { continue }
            if isFloat, asbd.mBitsPerChannel == 32 {
                let n = Int(buffer.mDataByteSize) / 4
                let p = data.bindMemory(to: Float.self, capacity: n)
                for i in 0..<n { sum += p[i] * p[i] }
                count += n
            } else if !isFloat, asbd.mBitsPerChannel == 16 {
                let n = Int(buffer.mDataByteSize) / 2
                let p = data.bindMemory(to: Int16.self, capacity: n)
                for i in 0..<n { let v = Float(p[i]) / 32768; sum += v * v }
                count += n
            } else {
                return nil
            }
        }
        return count > 0 ? (sum / Float(count)).squareRoot() : nil
    }
}

/// Decides, from the first seconds of microphone audio, that the microphone gives no sound.
struct SilenceWatch {
    var window: Double = 3
    var threshold: Float = 0.0005
    private var heard: Double = 0
    private var done = false

    init(window: Double = 3, threshold: Float = 0.0005) {
        self.window = window
        self.threshold = threshold
    }

    /// Feed one buffer. Returns true exactly once: when `window` seconds passed and nothing was above the threshold.
    mutating func feed(rms: Float, seconds: Double) -> Bool {
        guard !done else { return false }
        if rms > threshold { done = true; return false }
        heard += seconds
        if heard >= window { done = true; return true }
        return false
    }
}

/// Reads the mute switch and the volume of the default microphone.
enum MicCheck {
    static func isMutedOrZero() -> Bool {
        var id = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id) == noErr,
              id != kAudioObjectUnknown else { return false }
        func value(_ selector: AudioObjectPropertySelector) -> Float? {
            var a = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioDevicePropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
            guard AudioObjectHasProperty(id, &a) else { return nil }
            var v: Float32 = 0
            var s = UInt32(MemoryLayout<Float32>.size)
            return AudioObjectGetPropertyData(id, &a, 0, nil, &s, &v) == noErr ? v : nil
        }
        func flag(_ selector: AudioObjectPropertySelector) -> Bool? {
            var a = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioDevicePropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
            guard AudioObjectHasProperty(id, &a) else { return nil }
            var v: UInt32 = 0
            var s = UInt32(MemoryLayout<UInt32>.size)
            return AudioObjectGetPropertyData(id, &a, 0, nil, &s, &v) == noErr ? v != 0 : nil
        }
        return flag(kAudioDevicePropertyMute) == true || value(kAudioDevicePropertyVolumeScalar) == 0
    }
}

// MARK: Keep the display awake

/// Holds a power assertion while recording so the display and the Mac do not go to sleep.
@MainActor
final class WakeLock {
    private var id = IOPMAssertionID(0)

    func begin() {
        guard id == 0 else { return }
        let r = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                                            IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                            "MakeShot is recording the screen" as CFString, &id)
        if r != kIOReturnSuccess { id = 0 }
    }

    func end() {
        guard id != 0 else { return }
        IOPMAssertionRelease(id)
        id = 0
    }
}

// MARK: Crash recovery

/// Recordings are written to a temp folder and moved to their place when they finish.
/// A file still in that folder at launch is an unfinished recording.
enum RecordingRecovery {
    static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MakeShot/Recovery", isDirectory: true)
    }

    static func newWorkURL(in dir: URL = folder) -> URL {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("recording-\(UUID().uuidString).mp4")
    }

    /// Unfinished recordings, oldest first. Empty files are removed: there is nothing to recover.
    static func unfinished(in dir: URL = folder) -> [URL] {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        let files = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys)) ?? []
        var found: [(URL, Date)] = []
        for f in files where f.pathExtension == "mp4" {
            let v = try? f.resourceValues(forKeys: Set(keys))
            if (v?.fileSize ?? 0) < 1024 { try? fm.removeItem(at: f); continue }
            found.append((f, v?.contentModificationDate ?? .distantPast))
        }
        return found.sorted { $0.1 < $1.1 }.map(\.0)
    }

    /// Asks once at launch what to do with each unfinished recording.
    @MainActor static func offer() {
        let files = unfinished()
        guard !files.isEmpty else { return }
        Task { @MainActor in
            for f in files { await offer(f) }
        }
    }

    @MainActor private static func offer(_ file: URL) async {
        let asset = AVURLAsset(url: file)
        let seconds = (try? await asset.load(.duration).seconds) ?? 0
        let playable = seconds.isFinite && seconds > 0
        let alert = NSAlert()
        alert.messageText = "MakeShot found an unfinished recording"
        alert.informativeText = playable
            ? "MakeShot closed during a recording of about \(Int(seconds)) seconds. You can save what was recorded."
            : "MakeShot closed during a recording, and the file cannot be played. You can remove it."
        if playable { alert.addButton(withTitle: "Recover") }
        alert.addButton(withTitle: "Discard")
        alert.addButton(withTitle: "Ask Later")
        NSApp.activate(ignoringOtherApps: true)
        let answer = alert.runModal()
        let first = NSApplication.ModalResponse.alertFirstButtonReturn
        if playable, answer == first {
            await recover(file, asset: asset)
        } else if (playable && answer == .alertSecondButtonReturn) || (!playable && answer == first) {
            try? FileManager.default.removeItem(at: file)
        }
    }

    /// Writes a finished MP4 from the partial file, then removes the partial file.
    @MainActor private static func recover(_ file: URL, asset: AVURLAsset) async {
        let dest = Prefs.shared.recordingURL()
        try? FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough),
              (try? await session.export(to: dest, as: .mp4)) != nil else {
            Toast.show("Recovery failed, the file is kept in \(file.deletingLastPathComponent().path)")
            return
        }
        try? FileManager.default.removeItem(at: file)
        Toast.show("Recovered \(dest.lastPathComponent)")
        if Prefs.shared.keepHistory { History.shared.add(dest, video: true) }
        NSWorkspace.shared.activateFileViewerSelecting([dest])
    }
}
