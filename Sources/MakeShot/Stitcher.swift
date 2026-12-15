import CoreGraphics

enum ScrollAxis: String { case vertical, horizontal }

/// Joins frames of a scrolling area into one tall (or wide) image.
/// Each new frame is compared with the previous one line by line (rows, or columns for a horizontal scroll)
/// to find how far the content moved.
struct Stitcher {
    let width: Int
    let height: Int
    let axis: ScrollAxis
    private(set) var segments: [CGImage] = []
    private var lastRows: [UInt64] = []
    /// Total length along the scroll axis, in pixels.
    private(set) var totalHeight = 0
    var totalLength: Int { totalHeight }
    static let maxHeight = 20_000

    init(first: CGImage, axis: ScrollAxis = .vertical) {
        width = first.width
        height = first.height
        self.axis = axis
        segments = [first]
        lastRows = Stitcher.lineHashes(first, axis: axis)
        totalHeight = axis == .vertical ? first.height : first.width
    }


    /// Adds a frame. Returns the number of new rows (0 when nothing moved or no match was found).
    @discardableResult
    mutating func add(_ frame: CGImage) -> Int {
        guard frame.width == width, frame.height == height, totalHeight < Stitcher.maxHeight else { return 0 }
        let rows = Stitcher.lineHashes(frame, axis: axis)
        guard let dy = Stitcher.offset(previous: lastRows, next: rows), dy > 0 else { return 0 }
        let take = min(dy, Stitcher.maxHeight - totalHeight)
        // The new content is the last `dy` lines of the frame (bottom rows, or right columns).
        let area = axis == .vertical ? CGRect(x: 0, y: height - dy, width: width, height: take)
                                     : CGRect(x: width - dy, y: 0, width: take, height: height)
        guard let strip = frame.cropping(to: area) else { return 0 }
        segments.append(strip)
        totalHeight += take
        lastRows = rows
        return take
    }

    /// How many rows the content moved up between two frames, or nil when they do not line up.
    /// Rows that are the same colour all the way across (blank space) match anywhere, so they don't count.
    static func offset(previous a: [UInt64], next b: [UInt64]) -> Int? {
        let h = a.count
        guard h == b.count, h > 8 else { return nil }
        if a == b { return 0 }
        var best: (dy: Int, score: Double) = (0, 0)
        for dy in 1..<(h - 4) {
            let overlap = h - dy
            var matched = 0, informative = 0
            for i in 0..<overlap where a[i + dy] & 1 == 1 {
                informative += 1
                if a[i + dy] == b[i] { matched += 1 }
            }
            guard informative >= max(4, overlap / 10) else { continue }
            let score = Double(matched) / Double(informative)
            if score > best.score + 0.0001 { best = (dy, score) }
        }
        return best.score >= 0.85 ? best.dy : nil
    }

    /// One hash per row. The lowest bit is set when the row has detail (not one flat colour).
    static func rowHashes(_ image: CGImage) -> [UInt64] { lineHashes(image, axis: .vertical) }

    /// One hash per row (vertical scroll) or per column (horizontal scroll).
    static func lineHashes(_ image: CGImage, axis: ScrollAxis) -> [UInt64] {
        let w = image.width, h = image.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return [] }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = ctx.data else { return [] }
        let px = data.bindMemory(to: UInt32.self, capacity: w * h)
        let lines = axis == .vertical ? h : w, count = axis == .vertical ? w : h
        let step = axis == .vertical ? 1 : w
        var out = [UInt64](repeating: 0, count: lines)
        for l in 0..<lines {
            // Bitmap memory starts at the top row.
            let start = px + (axis == .vertical ? l * w : l)
            var hash: UInt64 = 1469598103934665603
            // Top 4 bits of each channel only, so tiny colour shifts while scrolling still match.
            let first = start[0] & 0xF0F0_F0F0
            var flat = true
            var i = 0
            while i < count {
                let v = start[i * step] & 0xF0F0_F0F0
                if v != first { flat = false }
                hash = (hash ^ UInt64(v)) &* 1099511628211
                i += 1
            }
            out[l] = flat ? (hash & ~1) : (hash | 1)
        }
        return out
    }

    /// The joined image: top to bottom, or left to right for a horizontal scroll.
    func image() -> CGImage? {
        let w = axis == .vertical ? width : totalHeight, h = axis == .vertical ? totalHeight : height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        var pos = 0
        for seg in segments {
            if axis == .vertical {
                // CG draws from the bottom, so each segment's y is measured from the bottom of the canvas.
                ctx.draw(seg, in: CGRect(x: 0, y: h - pos - seg.height, width: seg.width, height: seg.height))
                pos += seg.height
            } else {
                ctx.draw(seg, in: CGRect(x: pos, y: 0, width: seg.width, height: seg.height))
                pos += seg.width
            }
        }
        return ctx.makeImage()
    }

    /// Which way the content moved between two frames, or nil when it did not move or does not line up.
    /// Used by automatic direction detection.
    static func detectAxis(previous: CGImage, next: CGImage) -> ScrollAxis? {
        guard previous.width == next.width, previous.height == next.height else { return nil }
        let v = offset(previous: lineHashes(previous, axis: .vertical), next: lineHashes(next, axis: .vertical)) ?? 0
        let h = offset(previous: lineHashes(previous, axis: .horizontal), next: lineHashes(next, axis: .horizontal)) ?? 0
        // A vertical scroll leaves every column different, so only one axis should match. If both match, the bigger move wins.
        if v > 0, h == 0 { return .vertical }
        if h > 0, v == 0 { return .horizontal }
        if v > 0, h > 0 { return v >= h ? .vertical : .horizontal }
        return nil
    }
}
