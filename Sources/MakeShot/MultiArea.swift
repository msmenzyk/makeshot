import AppKit
import CoreImage
import SwiftUI

/// How several picked areas become one image.
enum MultiAreaLayout: String, CaseIterable {
    case masked, stacked

    var title: String {
        switch self {
        case .masked: "Masked: areas keep their place, the rest is hidden"
        case .stacked: "Stacked: only the cut-outs, one under the other"
        }
    }

    /// One word for the hint in the selection overlay.
    var word: String { rawValue }

    var next: MultiAreaLayout { self == .masked ? .stacked : .masked }
}

/// What hides the rest of the screen in the masked layout.
enum MultiAreaMask: String, CaseIterable {
    case solid, blur

    var title: String {
        switch self {
        case .solid: "Solid colour"
        case .blur: "Blur"
        }
    }
}

/// Builds one image from several areas of a screen capture.
/// Areas are in image pixels with a top-left origin, in the order the user drew them.
enum MultiArea {
    /// mtl.dev ink, the mask and the stack background.
    static let ink = CGColor(srgbRed: 0x09 / 255.0, green: 0x09 / 255.0, blue: 0x0B / 255.0, alpha: 1)

    /// Whole pixels inside the image; areas that end up empty are dropped.
    static func clipped(_ areas: [CGRect], to image: CGImage) -> [CGRect] {
        let full = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        return areas.map { $0.integral.intersection(full) }.filter { !$0.isNull && $0.width >= 1 && $0.height >= 1 }
    }

    static func compose(_ image: CGImage, areas: [CGRect], layout: MultiAreaLayout, mask: MultiAreaMask, scale: CGFloat) -> CGImage? {
        switch layout {
        case .masked: masked(image, areas: areas, mask: mask, scale: scale)
        case .stacked: stacked(image, areas: areas, gap: (12 * scale).rounded(), padding: (12 * scale).rounded())
        }
    }

    /// The box around all areas. Only the areas show the screen; everything between them is masked.
    static func masked(_ image: CGImage, areas: [CGRect], mask: MultiAreaMask, scale: CGFloat) -> CGImage? {
        let rects = clipped(areas, to: image)
        guard let first = rects.first else { return nil }
        let box = rects.dropFirst().reduce(first) { $0.union($1) }
        guard let ctx = context(width: box.width, height: box.height) else { return nil }
        let whole = CGRect(x: 0, y: 0, width: box.width, height: box.height)
        ctx.setFillColor(ink)
        ctx.fill(whole)
        if mask == .blur, let crop = image.cropping(to: box), let soft = blurred(crop, radius: 18 * scale) {
            ctx.draw(soft, in: whole)
            // A darker rest makes the sharp areas stand out.
            ctx.setFillColor(CGColor(gray: 0, alpha: 0.35))
            ctx.fill(whole)
        }
        for r in rects {
            guard let part = image.cropping(to: r) else { continue }
            // CGContext starts at the bottom-left, the areas at the top-left.
            ctx.draw(part, in: CGRect(x: r.minX - box.minX, y: box.maxY - r.maxY, width: r.width, height: r.height))
        }
        return ctx.makeImage()
    }

    /// Only the cut-outs, one under the other in the order they were drawn, on an ink background.
    static func stacked(_ image: CGImage, areas: [CGRect], gap: CGFloat, padding: CGFloat) -> CGImage? {
        let rects = clipped(areas, to: image)
        guard let widest = rects.map(\.width).max() else { return nil }
        let height = rects.map(\.height).reduce(0, +) + gap * CGFloat(rects.count - 1) + padding * 2
        guard let ctx = context(width: widest + padding * 2, height: height) else { return nil }
        ctx.setFillColor(ink)
        ctx.fill(CGRect(x: 0, y: 0, width: widest + padding * 2, height: height))
        var top = padding
        for r in rects {
            if let part = image.cropping(to: r) {
                ctx.draw(part, in: CGRect(x: padding, y: height - top - r.height, width: r.width, height: r.height))
            }
            top += r.height + gap
        }
        return ctx.makeImage()
    }

    private static func context(width: CGFloat, height: CGFloat) -> CGContext? {
        guard width >= 1, height >= 1, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGContext(data: nil, width: Int(width), height: Int(height), bitsPerComponent: 8, bytesPerRow: 0,
                         space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    private static func blurred(_ image: CGImage, radius: CGFloat) -> CGImage? {
        let input = CIImage(cgImage: image)
        let soft = input.clampedToExtent().applyingGaussianBlur(sigma: radius).cropped(to: input.extent)
        return CIContext().createCGImage(soft, from: input.extent)
    }
}

extension Prefs {
    var multiAreaLayout: MultiAreaLayout {
        get { MultiAreaLayout(rawValue: d.string(forKey: "multiAreaLayout") ?? "") ?? .masked }
        set { set(newValue.rawValue, "multiAreaLayout") }
    }

    var multiAreaMask: MultiAreaMask {
        get { MultiAreaMask(rawValue: d.string(forKey: "multiAreaMask") ?? "") ?? .solid }
        set { set(newValue.rawValue, "multiAreaMask") }
    }
}

/// One section in Settings → Screenshots.
struct MultiAreaSettings: View {
    @EnvironmentObject var p: Prefs

    var body: some View {
        Section {
            Picker("Layout", selection: Binding(get: { p.multiAreaLayout }, set: { p.multiAreaLayout = $0 })) {
                ForEach(MultiAreaLayout.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            if p.multiAreaLayout == .masked {
                Picker("Hide the rest with", selection: Binding(get: { p.multiAreaMask }, set: { p.multiAreaMask = $0 })) {
                    ForEach(MultiAreaMask.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            }
        } header: {
            Text("Capture multiple areas")
        } footer: {
            Text("Drag to add each area, click an area to remove it, then press Enter. Press L while selecting to switch the layout. A solid colour is the safe choice for private data: a blur can still leak large text.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
