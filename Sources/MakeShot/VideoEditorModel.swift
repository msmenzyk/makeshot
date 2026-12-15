import AVFoundation

/// One kept piece of the source recording, in source seconds.
struct VideoClip: Equatable {
    var start: Double
    var end: Double
    var duration: Double { end - start }
}

/// The edit as a list of kept time ranges. No UI and no AVFoundation state, so it is easy to test.
/// "Edit time" is the time on the timeline after cuts; "source time" is the time in the original file.
struct VideoEditModel: Equatable {
    /// Pieces shorter than this (about one frame at 25 fps) are not allowed.
    static let minClip = 0.04

    let sourceDuration: Double
    private(set) var clips: [VideoClip]
    var selected: Int?

    init(sourceDuration: Double) {
        self.sourceDuration = max(0, sourceDuration)
        clips = [VideoClip(start: 0, end: max(0, sourceDuration))]
    }

    /// Length of the edited video.
    var duration: Double { clips.reduce(0) { $0 + $1.duration } }

    /// True once something was split or cut away.
    var isEdited: Bool { clips.count != 1 || clips[0].start != 0 || clips[0].end != sourceDuration }

    func clamp(_ t: Double) -> Double { min(max(t, 0), duration) }

    /// Edit time where clip `index` starts.
    func editStart(ofClip index: Int) -> Double {
        clips.prefix(index).reduce(0) { $0 + $1.duration }
    }

    /// The clip that plays at edit time `t`. The very end belongs to the last clip.
    func clipIndex(atEditTime t: Double) -> Int? {
        guard !clips.isEmpty, t >= 0, t <= duration else { return nil }
        var start = 0.0
        for (i, c) in clips.enumerated() {
            if t < start + c.duration || i == clips.count - 1 { return i }
            start += c.duration
        }
        return nil
    }

    func sourceTime(atEditTime t: Double) -> Double? {
        guard let i = clipIndex(atEditTime: t) else { return nil }
        return clips[i].start + (t - editStart(ofClip: i))
    }

    /// Edit times of every clip boundary, including 0 and the end.
    var edges: [Double] {
        var out = [0.0], total = 0.0
        for c in clips { total += c.duration; out.append(total) }
        return out
    }

    /// Nearest boundary strictly after / before `t`, or nil when there is none.
    func edge(after t: Double) -> Double? { edges.first { $0 > t + 1e-6 } }
    func edge(before t: Double) -> Double? { edges.last { $0 < t - 1e-6 } }

    /// Splits the clip under `t`. Refuses when a piece would be too short.
    @discardableResult
    mutating func split(atEditTime t: Double) -> Bool {
        guard let i = clipIndex(atEditTime: t) else { return false }
        let local = t - editStart(ofClip: i)
        let c = clips[i]
        guard local >= Self.minClip, c.duration - local >= Self.minClip else { return false }
        clips[i] = VideoClip(start: c.start, end: c.start + local)
        clips.insert(VideoClip(start: c.start + local, end: c.end), at: i + 1)
        selected = nil
        return true
    }

    /// Removes a clip and closes the gap. The last remaining clip cannot be deleted.
    @discardableResult
    mutating func deleteClip(_ index: Int) -> Bool {
        guard clips.indices.contains(index), clips.count > 1 else { return false }
        clips.remove(at: index)
        selected = nil
        return true
    }

    @discardableResult
    mutating func deleteSelected() -> Bool {
        guard let s = selected else { return false }
        return deleteClip(s)
    }

    /// Changes `t` by `frames` frames of `frameDuration` seconds, kept inside the video.
    func step(_ t: Double, frames: Int, frameDuration: Double) -> Double {
        clamp(t + Double(frames) * frameDuration)
    }
}

/// Builds the edited video from the kept ranges.
enum VideoEditComposition {
    static let timescale: CMTimeScale = 600

    static func make(asset: AVAsset, clips: [VideoClip]) async -> AVMutableComposition? {
        guard let tracks = try? await asset.load(.tracks) else { return nil }
        let comp = AVMutableComposition()
        var pairs: [(AVAssetTrack, AVMutableCompositionTrack)] = []
        for track in tracks where track.mediaType == .video || track.mediaType == .audio {
            guard let dst = comp.addMutableTrack(withMediaType: track.mediaType, preferredTrackID: kCMPersistentTrackID_Invalid) else { continue }
            if track.mediaType == .video, let t = try? await track.load(.preferredTransform) { dst.preferredTransform = t }
            pairs.append((track, dst))
        }
        guard !pairs.isEmpty else { return nil }
        var cursor = CMTime.zero
        for clip in clips {
            let range = CMTimeRange(start: CMTime(seconds: clip.start, preferredTimescale: timescale),
                                    duration: CMTime(seconds: clip.duration, preferredTimescale: timescale))
            for (src, dst) in pairs {
                // A track can be shorter than the video (audio that started late); skip it for that clip.
                try? dst.insertTimeRange(range, of: src, at: cursor)
            }
            cursor = cursor + range.duration
        }
        return comp
    }
}

/// What a key press in the editor means. Kept apart from the window so the key map can be tested.
enum VideoEditorAction: Equatable {
    case selectTool, cutTool, split, deleteSegment, zoomIn, zoomOut, fit
    case exportVideo, exportFrame, togglePlay
    case step(frames: Int), clipEdge(forward: Bool), startEnd(forward: Bool)

    /// `keyCode` for arrows (123 left, 124 right), `chars` is the key without modifiers, lowercase.
    static func from(keyCode: UInt16, chars: String, command: Bool, shift: Bool, option: Bool) -> VideoEditorAction? {
        if keyCode == 123 || keyCode == 124 {
            let fwd = keyCode == 124
            if command { return .startEnd(forward: fwd) }
            if option { return .clipEdge(forward: fwd) }
            return .step(frames: (shift ? 10 : 1) * (fwd ? 1 : -1))
        }
        if keyCode == 51 || keyCode == 117, !command { return .deleteSegment }
        if command {
            switch chars {
            case "b" where !shift: return .split
            case "=", "+": return .zoomIn
            case "-": return .zoomOut
            case "e": return shift ? .exportFrame : .exportVideo
            default: return nil
            }
        }
        if option { return nil }
        switch chars {
        case "v": return .selectTool
        case "b": return .cutTool
        case "z" where shift: return .fit
        case " ": return .togglePlay
        default: return nil
        }
    }
}
