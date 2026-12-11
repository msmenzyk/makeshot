import CoreGraphics

/// Joins frames of a scrolling area into one tall image.
/// Each new frame is compared with the previous one row by row to find how far the content moved up.
struct Stitcher {
    let width: Int
    let height: Int
    private(set) var segments: [CGImage] = []
    private var lastRows: [UInt64] = []
    private(set) var totalHeight = 0
    static let maxHeight = 20_000

    init(first: CGImage) {
        width = first.width
        height = first.height
        segments = [first]
        lastRows = Stitcher.rowHashes(first)
        totalHeight = first.height
    }

    /// Adds a frame. Returns the number of new rows (0 when nothing moved or no match was found).
    @discardableResult
    mutating func add(_ frame: CGImage) -> Int {
        guard frame.width == width, frame.height == height, totalHeight < Stitcher.maxHeight else { return 0 }
        let rows = Stitcher.rowHashes(frame)
        guard let dy = Stitcher.offset(previous: lastRows, next: rows), dy > 0 else { return 0 }
        let take = min(dy, Stitcher.maxHeight - totalHeight)
        // The new content is the bottom `dy` rows of the frame.
        guard let strip = frame.cropping(to: CGRect(x: 0, y: height - dy, width: width, height: take)) else { return 0 }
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
    static func rowHashes(_ image: CGImage) -> [UInt64] {
        let w = image.width, h = image.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return [] }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = ctx.data else { return [] }
        let px = data.bindMemory(to: UInt32.self, capacity: w * h)
        var out = [UInt64](repeating: 0, count: h)
        for y in 0..<h {
            // Bitmap memory starts at the top row.
            let row = px + y * w
            var hash: UInt64 = 1469598103934665603
            // Top 4 bits of each channel only, so tiny colour shifts while scrolling still match.
            let first = row[0] & 0xF0F0_F0F0
            var flat = true
            var x = 0
            while x < w {
                let v = row[x] & 0xF0F0_F0F0
                if v != first { flat = false }
                hash = (hash ^ UInt64(v)) &* 1099511628211
                x += 1
            }
            out[y] = flat ? (hash & ~1) : (hash | 1)
        }
        return out
    }

    /// The tall image, top to bottom.
    func image() -> CGImage? {
        guard let ctx = CGContext(data: nil, width: width, height: totalHeight, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        var top = 0
        for seg in segments {
            // CG draws from the bottom, so each segment's y is measured from the bottom of the canvas.
            ctx.draw(seg, in: CGRect(x: 0, y: totalHeight - top - seg.height, width: seg.width, height: seg.height))
            top += seg.height
        }
        return ctx.makeImage()
    }
}
