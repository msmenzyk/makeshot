import AppKit

/// What happens to a screenshot right after capture, before it is saved or copied.
struct OutputOptions: Equatable {
    var scaleTo1x = false
    var border = false
    /// Index into `Palette.backgrounds`, or nil for no background.
    var backgroundPreset: Int?
}

@MainActor
enum ShotProcessor {
    /// Size in pixels after scaling a Retina image down to 1x. Never smaller than 1 pixel.
    nonisolated static func size1x(width: Int, height: Int, scale: CGFloat) -> (width: Int, height: Int) {
        guard scale > 1 else { return (width, height) }
        return (max(1, Int((CGFloat(width) / scale).rounded())), max(1, Int((CGFloat(height) / scale).rounded())))
    }

    nonisolated private static func bitmap(_ w: Int, _ h: Int) -> CGContext? {
        CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    /// Retina image scaled down to 1 pixel per point. Returns nil if it is already 1x.
    nonisolated static func scaledTo1x(_ image: CGImage, scale: CGFloat) -> CGImage? {
        guard scale > 1 else { return nil }
        let (w, h) = size1x(width: image.width, height: image.height, scale: scale)
        guard let ctx = bitmap(w, h) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }

    /// The image with a thin border drawn inside its edge, so the size does not change.
    nonisolated static func bordered(_ image: CGImage, thickness: Int = 1) -> CGImage? {
        guard let ctx = bitmap(image.width, image.height) else { return nil }
        let full = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        ctx.draw(image, in: full)
        ctx.setStrokeColor(CGColor(gray: 0, alpha: 0.3))
        let t = CGFloat(thickness)
        ctx.setLineWidth(t)
        ctx.stroke(full.insetBy(dx: t / 2, dy: t / 2))
        return ctx.makeImage()
    }

    static func process(_ shot: Shot, _ o: OutputOptions) -> Shot {
        var image = shot.image, scale = shot.scale
        if o.scaleTo1x, let small = scaledTo1x(image, scale: scale) {
            image = small
            scale = 1
        }
        if o.border, let b = bordered(image) { image = b }
        if let preset = o.backgroundPreset, Palette.backgrounds.indices.contains(preset) {
            var state = DocState()
            state.bg.enabled = true
            state.bg.preset = preset
            if let framed = Renderer.export(image, state: state, scale: scale) { image = framed }
        }
        var out = Shot(image: image, scale: scale)
        out.skipsBackground = shot.skipsBackground
        // The raw window only matches when nothing above changed the pixels.
        if image === shot.image { out.windowRaw = shot.windowRaw }
        return out
    }

    /// Options from settings. Holding Shift while capturing skips the background.
    static func options(_ prefs: Prefs, skipBackground: Bool) -> OutputOptions {
        OutputOptions(scaleTo1x: prefs.scaleTo1x, border: prefs.shotBorder,
                      backgroundPreset: prefs.shotBackground && !skipBackground ? prefs.shotBackgroundPreset : nil)
    }

    static func process(_ shot: Shot) -> Shot {
        process(shot, options(Prefs.shared, skipBackground: shot.skipsBackground))
    }

    /// Text for the coordinates pill: top-left corner in pixels, plus the size when there is one.
    nonisolated static func coordinateLabel(x: Int, y: Int, size: (Int, Int)? = nil) -> String {
        guard let size else { return "\(x), \(y)" }
        return "\(x), \(y)  ·  \(size.0) × \(size.1)"
    }
}
