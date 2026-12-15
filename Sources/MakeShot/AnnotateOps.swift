import AppKit
import Vision

// Pure helpers for the second round of editor features. No UI in here, so they are easy to test.

/// Rotate or flip the whole document.
enum Orientation: String, CaseIterable {
    case rotateRight, rotateLeft, flipH, flipV

    var title: String {
        switch self {
        case .rotateRight: "Rotate Right"
        case .rotateLeft: "Rotate Left"
        case .flipH: "Flip Horizontal"
        case .flipV: "Flip Vertical"
        }
    }

    /// Size of the image after the change.
    func size(_ s: CGSize) -> CGSize {
        switch self {
        case .rotateRight, .rotateLeft: CGSize(width: s.height, height: s.width)
        case .flipH, .flipV: s
        }
    }

    /// Where a point of an image of size `s` ends up.
    func point(_ p: CGPoint, in s: CGSize) -> CGPoint {
        switch self {
        case .rotateRight: CGPoint(x: s.height - p.y, y: p.x)
        case .rotateLeft: CGPoint(x: p.y, y: s.width - p.x)
        case .flipH: CGPoint(x: s.width - p.x, y: p.y)
        case .flipV: CGPoint(x: p.x, y: s.height - p.y)
        }
    }

    func rect(_ r: CGRect, in s: CGSize) -> CGRect {
        let a = point(CGPoint(x: r.minX, y: r.minY), in: s), b = point(CGPoint(x: r.maxX, y: r.maxY), in: s)
        return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }
}

enum ImageOps {
    /// The image rotated or flipped. Pixels are copied, never resampled.
    static func oriented(_ image: CGImage, _ o: Orientation) -> CGImage? {
        let size = o.size(CGSize(width: image.width, height: image.height))
        guard let ctx = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let w = CGFloat(image.width), h = CGFloat(image.height)
        // The context has a bottom-left origin, so right and left swap against the top-left maths above.
        switch o {
        case .rotateRight:
            ctx.translateBy(x: 0, y: size.height)
            ctx.rotate(by: -.pi / 2)
        case .rotateLeft:
            ctx.translateBy(x: size.width, y: 0)
            ctx.rotate(by: .pi / 2)
        case .flipH:
            ctx.translateBy(x: w, y: 0)
            ctx.scaleBy(x: -1, y: 1)
        case .flipV:
            ctx.translateBy(x: 0, y: h)
            ctx.scaleBy(x: 1, y: -1)
        }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }

    /// The image scaled to an exact pixel size.
    static func resized(_ image: CGImage, width: Int, height: Int) -> CGImage? {
        guard width > 0, height > 0, width != image.width || height != image.height else { return image }
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()
    }
}

/// Crop aspect ratios, like CleanShot X.
enum CropAspect: String, CaseIterable {
    case free, square, r4x3, r16x9, r9x16, r5x4

    var title: String {
        switch self {
        case .free: "Free"
        case .square: "1:1"
        case .r4x3: "4:3"
        case .r16x9: "16:9"
        case .r9x16: "9:16"
        case .r5x4: "5:4"
        }
    }

    /// Width divided by height, or nil for a free crop.
    var ratio: CGFloat? {
        switch self {
        case .free: nil
        case .square: 1
        case .r4x3: 4.0 / 3
        case .r16x9: 16.0 / 9
        case .r9x16: 9.0 / 16
        case .r5x4: 5.0 / 4
        }
    }

    /// Shifts `r` so it lies inside `bounds`. It is shrunk first when it is too big.
    static func clamp(_ r: CGRect, in bounds: CGRect) -> CGRect {
        var out = r
        out.size.width = min(out.width, bounds.width)
        out.size.height = min(out.height, bounds.height)
        out.origin.x = min(max(out.minX, bounds.minX), bounds.maxX - out.width)
        out.origin.y = min(max(out.minY, bounds.minY), bounds.maxY - out.height)
        return out
    }

    /// Largest centred rectangle with this ratio inside `area` (the current crop, or the whole image).
    func fit(in area: CGRect) -> CGRect {
        guard let ratio else { return area }
        var w = area.width, h = w / ratio
        if h > area.height { h = area.height; w = h * ratio }
        return CGRect(x: (area.midX - w / 2).rounded(), y: (area.midY - h / 2).rounded(), width: w.rounded(), height: h.rounded())
    }

    /// Rectangle from a fixed corner to the pointer, with this ratio, kept inside `bounds`.
    func rect(anchor a: CGPoint, to p: CGPoint, in bounds: CGRect) -> CGRect {
        let sx: CGFloat = p.x < a.x ? -1 : 1, sy: CGFloat = p.y < a.y ? -1 : 1
        var w = abs(p.x - a.x), h = abs(p.y - a.y)
        if let ratio {
            if w > h * ratio { h = w / ratio } else { w = h * ratio }
        }
        let maxW = sx > 0 ? bounds.maxX - a.x : a.x - bounds.minX
        let maxH = sy > 0 ? bounds.maxY - a.y : a.y - bounds.minY
        let k = min(1, w > 0 ? maxW / w : 1, h > 0 ? maxH / h : 1)
        w *= k; h *= k
        return CGRect(x: sx > 0 ? a.x : a.x - w, y: sy > 0 ? a.y : a.y - h, width: w, height: h)
    }

    /// Crop rectangle after dragging `handle` (Geo.rectHandles order) to `p`.
    func resize(_ r: CGRect, handle: Int, to p: CGPoint, in bounds: CGRect) -> CGRect {
        let q = CGPoint(x: min(max(p.x, bounds.minX), bounds.maxX), y: min(max(p.y, bounds.minY), bounds.maxY))
        guard let ratio else { return Geo.resize(r, handle: handle, to: q) }
        switch handle {
        case 0: return rect(anchor: CGPoint(x: r.maxX, y: r.maxY), to: q, in: bounds)
        case 2: return rect(anchor: CGPoint(x: r.minX, y: r.maxY), to: q, in: bounds)
        case 4: return rect(anchor: CGPoint(x: r.minX, y: r.minY), to: q, in: bounds)
        case 6: return rect(anchor: CGPoint(x: r.maxX, y: r.minY), to: q, in: bounds)
        case 1, 5:
            let h = max(1, handle == 1 ? r.maxY - q.y : q.y - r.minY), w = h * ratio
            return CropAspect.clamp(CGRect(x: r.midX - w / 2, y: handle == 1 ? r.maxY - h : r.minY, width: w, height: h), in: bounds)
        default:
            let w = max(1, handle == 3 ? q.x - r.minX : r.maxX - q.x), h = w / ratio
            return CropAspect.clamp(CGRect(x: handle == 3 ? r.minX : r.maxX - w, y: r.midY - h / 2, width: w, height: h), in: bounds)
        }
    }
}

/// Output size of the Resize tool.
enum ResizeMath {
    enum Axis { case width, height }
    static let limit = 20_000

    /// New output size after the user typed `value` into one field. With `lock`, the other side follows `base`'s ratio.
    static func linked(_ axis: Axis, value: Int, base: CGSize, lock: Bool, current: CGSize) -> CGSize {
        let v = min(max(value, 1), limit)
        guard base.width > 0, base.height > 0 else { return current }
        switch axis {
        case .width:
            let h = lock ? Int((CGFloat(v) * base.height / base.width).rounded()) : Int(current.height)
            return CGSize(width: v, height: min(max(h, 1), limit))
        case .height:
            let w = lock ? Int((CGFloat(v) * base.width / base.height).rounded()) : Int(current.width)
            return CGSize(width: min(max(w, 1), limit), height: v)
        }
    }

    /// Pixels per point after resizing: the screen scale follows the width, but never drops below 1.
    static func scale(_ scale: CGFloat, from oldWidth: Int, to newWidth: Int) -> CGFloat {
        guard oldWidth > 0, newWidth > 0 else { return scale }
        return max(1, (scale * CGFloat(newWidth) / CGFloat(oldWidth)).rounded())
    }
}

/// Smart highlighter: snaps a dragged rectangle to the text lines under it.
enum SmartHighlight {
    /// Highlight rectangles for a drag. Empty when no text line is under it, so the caller keeps the free drag.
    /// One line keeps the dragged start and end; several lines are covered edge to edge.
    static func snap(_ drag: CGRect, lines: [CGRect]) -> [CGRect] {
        let hit = lines.filter { line in
            guard line.height > 0 else { return false }
            let i = line.intersection(drag)
            return !i.isNull && i.width > 0 && i.height / line.height >= 0.4
        }.sorted { $0.minY < $1.minY }
        guard !hit.isEmpty else { return [] }
        if hit.count == 1, let line = hit.first {
            let x0 = max(drag.minX, line.minX), x1 = min(drag.maxX, line.maxX)
            return [CGRect(x: x0, y: line.minY, width: x1 - x0, height: line.height).insetBy(dx: -2, dy: -1)]
        }
        return hit.map { $0.insetBy(dx: -2, dy: -1) }
    }

    /// Text lines of an image in image pixels with a top-left origin.
    static func lines(in image: CGImage) async -> [CGRect] {
        await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .fast
            request.usesLanguageCorrection = false
            guard (try? VNImageRequestHandler(cgImage: image).perform([request])) != nil else { return [] }
            let w = CGFloat(image.width), h = CGFloat(image.height)
            return (request.results ?? []).map { obs in
                let b = obs.boundingBox
                return CGRect(x: b.minX * w, y: (1 - b.maxY) * h, width: b.width * w, height: b.height * h)
            }
        }.value
    }
}

/// Colours and background presets the user saved, kept in UserDefaults.
enum SavedStyles {
    static let colorsKey = "annotateCustomColors"
    static let backgroundsKey = "annotateSavedBackgrounds"
    static let maxColors = 8
    static let maxBackgrounds = 6

    static func colors(_ d: UserDefaults = .standard) -> [Int] {
        (d.array(forKey: colorsKey) as? [Int]) ?? []
    }

    /// Newest first, no duplicates, at most `maxColors`.
    static func addColor(_ hex: Int, _ d: UserDefaults = .standard) {
        var list = colors(d).filter { $0 != hex }
        list.insert(hex, at: 0)
        d.set(Array(list.prefix(maxColors)), forKey: colorsKey)
    }

    static func removeColor(_ hex: Int, _ d: UserDefaults = .standard) {
        d.set(colors(d).filter { $0 != hex }, forKey: colorsKey)
    }

    /// Each preset is a list of gradient stops as 0xRRGGBB values.
    static func backgrounds(_ d: UserDefaults = .standard) -> [[Int]] {
        (d.array(forKey: backgroundsKey) as? [[Int]]) ?? []
    }

    static func addBackground(_ stops: [Int], _ d: UserDefaults = .standard) {
        guard stops.count >= 2 else { return }
        var list = backgrounds(d).filter { $0 != stops }
        list.insert(stops, at: 0)
        d.set(Array(list.prefix(maxBackgrounds)), forKey: backgroundsKey)
    }

    static func removeBackground(at index: Int, _ d: UserDefaults = .standard) {
        var list = backgrounds(d)
        guard list.indices.contains(index) else { return }
        list.remove(at: index)
        d.set(list, forKey: backgroundsKey)
    }
}
