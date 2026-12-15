import CoreGraphics

/// Pixel size of a recording: Retina or 1x, then capped by the "Max resolution" setting.
enum RecordingSize {
    enum Limit: String, CaseIterable {
        case original, uhd4k = "4k", fullHD = "1080p", hd = "720p"

        var label: String {
            switch self {
            case .original: "Original"
            case .uhd4k: "4K"
            case .fullHD: "1080p"
            case .hd: "720p"
            }
        }

        /// Longest and shortest side allowed, so portrait areas are capped the same way as landscape ones.
        var box: (long: CGFloat, short: CGFloat)? {
            switch self {
            case .original: nil
            case .uhd4k: (3840, 2160)
            case .fullHD: (1920, 1080)
            case .hd: (1280, 720)
            }
        }
    }

    /// Size in pixels, always even (H.264 needs it). Never scales up.
    static func pixels(points: CGSize, scale: CGFloat, retina: Bool, limit: Limit) -> (width: Int, height: Int) {
        let px = retina ? scale : 1
        var w = points.width * px
        var h = points.height * px
        if let box = limit.box {
            let long = max(w, h), short = min(w, h)
            let f = min(1, box.long / long, box.short / short)
            w *= f
            h *= f
        }
        func even(_ v: CGFloat) -> Int { max(2, Int(v.rounded()) & ~1) }
        return (even(w), even(h))
    }
}
