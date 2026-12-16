import AppKit
import CoreImage

enum Tool: String, CaseIterable {
    case select, arrow, line, rect, filledRect, ellipse, pencil, text, counter, highlight, pixelate, spotlight, crop, resize, background, image

    var symbol: String {
        switch self {
        case .select: "cursorarrow"
        case .arrow: "arrow.up.right"
        case .line: "line.diagonal"
        case .rect: "rectangle"
        case .filledRect: "rectangle.fill"
        case .ellipse: "circle"
        case .pencil: "scribble"
        case .text: "textformat"
        case .counter: "1.circle"
        case .highlight: "highlighter"
        case .pixelate: "mosaic"
        case .spotlight: "flashlight.on.fill"
        case .crop: "crop"
        case .resize: "arrow.up.left.and.arrow.down.right"
        case .background: "photo.artframe"
        case .image: "photo"
        }
    }

    var key: String {
        switch self {
        case .select: "v"
        case .arrow: "a"
        case .line: "l"
        case .rect: "r"
        case .filledRect: "f"
        case .ellipse: "o"
        case .pencil: "p"
        case .text: "t"
        case .counter: "n"
        case .highlight: "h"
        case .pixelate: "b"
        case .spotlight: "s"
        case .crop: "c"
        case .resize: "z"
        case .background: "g"
        case .image: "" // not a drawing tool: images come from ⌘I and ⇧⌘I
        }
    }

    var name: String {
        switch self {
        case .select: "Select"
        case .arrow: "Arrow"
        case .line: "Line"
        case .rect: "Rectangle"
        case .filledRect: "Filled Rectangle"
        case .ellipse: "Ellipse"
        case .pencil: "Pencil"
        case .text: "Text"
        case .counter: "Counter"
        case .highlight: "Highlighter"
        case .pixelate: "Pixelate / Blur"
        case .spotlight: "Spotlight"
        case .crop: "Crop"
        case .resize: "Resize"
        case .background: "Background"
        case .image: "Image"
        }
    }

    var usesColor: Bool { ![.select, .pixelate, .spotlight, .crop, .resize, .background, .image].contains(self) }
    var usesSize: Bool { [.arrow, .line, .rect, .ellipse, .pencil, .text, .counter].contains(self) }
}

struct MarkStyle {
    var color: NSColor = Palette.colors[0]
    var size = 1          // 0 small, 1 medium, 2 large
    var filled = false    // rectangle and ellipse
    var textStyle = 0     // 0 outline, 1 filled box, 2 plain, 3 rounded label, 4 frame
    var blur = false      // pixelate tool: false = pixelate, true = gaussian blur
    var blackOut = false  // pixelate tool: solid black box (wins over blur)
    var arrow = 0         // arrow head: 0 classic, 1 open, 2 double, 3 dot, 4 curved
    var dash = 0          // line, arrow, rectangle, ellipse: 0 solid, 1 dashed, 2 dotted

    /// Text styles that paint a solid box behind the text.
    var textFillsBox: Bool { textStyle == 1 || textStyle == 3 }
}

enum Palette {
    static let colors: [NSColor] = [
        NSColor(srgbRed: 0xFB / 255, green: 0x2C / 255, blue: 0x36 / 255, alpha: 1), // mtl.dev red
        .systemOrange,
        NSColor(srgbRed: 1, green: 0xD6 / 255, blue: 0x0A / 255, alpha: 1),
        .systemGreen,
        NSColor(srgbRed: 0x2F / 255, green: 0x9C / 255, blue: 0xCF / 255, alpha: 1), // mtl.dev pool
        .systemPurple,
        .black,
        .white,
    ]

    /// Spoken and shown names, same order as `colors`.
    static let names = ["Red", "Orange", "Yellow", "Green", "Blue", "Purple", "Black", "White"]

    static func name(of c: NSColor) -> String {
        colors.firstIndex(of: c).map { names[$0] } ?? "Custom"
    }

    /// Background presets: name and gradient stops (top-left to bottom-right).
    static let backgrounds: [(name: String, colors: [NSColor])] = [
        ("Pool", [hex(0x84CBED), hex(0x0A6690)]),
        ("Ink", [hex(0x3F3F46), hex(0x0A0A0A)]),
        ("Dawn", [hex(0xFBC2EB), hex(0xA6C1EE)]),
        ("Mint", [hex(0xD4FC79), hex(0x96E6A1)]),
        ("Sunset", [hex(0xF6D365), hex(0xFDA085)]),
        ("Paper", [hex(0xFFFFFF), hex(0xE4E4E7)]),
    ]

    static let textStyles = ["Outlined", "Filled box", "Plain", "Rounded label", "Frame"]
    static let redactStyles = ["Pixelate", "Blur", "Black Out"]
    static let arrowStyles = ["Classic", "Open", "Double ended", "Line with dot", "Curved"]
    static let dashStyles = ["Solid", "Dashed", "Dotted"]

    static func hex(_ v: Int) -> NSColor {
        NSColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }

    /// 0xRRGGBB of a colour in sRGB.
    static func hexValue(of c: NSColor) -> Int {
        guard let rgb = c.usingColorSpace(.sRGB) else { return 0 }
        let v = { (x: CGFloat) in Int((x * 255).rounded()) }
        return v(rgb.redComponent) << 16 | v(rgb.greenComponent) << 8 | v(rgb.blueComponent)
    }

    /// Black or white, whichever reads better on `c`.
    static func contrast(on c: NSColor) -> NSColor {
        guard let rgb = c.usingColorSpace(.sRGB) else { return .white }
        let lum = 0.299 * rgb.redComponent + 0.587 * rgb.greenComponent + 0.114 * rgb.blueComponent
        return lum > 0.65 ? .black : .white
    }
}

/// One annotation. Geometry is in image pixels with a top-left origin.
struct Mark {
    enum Kind {
        case arrow(CGPoint, CGPoint)
        case line(CGPoint, CGPoint)
        case rect(CGRect)
        case ellipse(CGRect)
        case pencil([CGPoint])
        case text(CGPoint, String)
        case counter(CGPoint, Int)
        case highlight(CGRect)
        case pixelate(CGRect)
        case spotlight(CGRect)
        case image(CGRect, CGImage)
    }

    var id = UUID()
    var kind: Kind
    var style: MarkStyle

    var tool: Tool {
        switch kind {
        case .arrow: .arrow
        case .line: .line
        case .rect: .rect
        case .ellipse: .ellipse
        case .pencil: .pencil
        case .text: .text
        case .counter: .counter
        case .highlight: .highlight
        case .pixelate: .pixelate
        case .spotlight: .spotlight
        case .image: .image
        }
    }

    // Sizes are given in points and multiplied by the image scale (pixels per point).
    func lineWidth(_ s: CGFloat) -> CGFloat { [3, 5, 9][style.size] * s }
    func fontSize(_ s: CGFloat) -> CGFloat { [16, 24, 36][style.size] * s }
    func counterRadius(_ s: CGFloat) -> CGFloat { [11, 15, 20][style.size] * s }

    var rect: CGRect? {
        switch kind {
        case let .rect(r), let .ellipse(r), let .highlight(r), let .pixelate(r), let .spotlight(r), let .image(r, _): r
        default: nil
        }
    }

    func with(rect r: CGRect) -> Mark {
        var m = self
        switch kind {
        case .rect: m.kind = .rect(r)
        case .ellipse: m.kind = .ellipse(r)
        case .highlight: m.kind = .highlight(r)
        case .pixelate: m.kind = .pixelate(r)
        case .spotlight: m.kind = .spotlight(r)
        case let .image(_, img): m.kind = .image(r, img)
        default: break
        }
        return m
    }

    /// Dash lengths for the line style, scaled with the line width. Dots are zero-length dashes with round caps.
    func dashPattern(_ s: CGFloat) -> [CGFloat] {
        let lw = lineWidth(s)
        switch style.dash {
        case 1: return [lw * 2.5, lw * 2]
        case 2: return [0.001, lw * 2.2]
        default: return []
        }
    }

    /// Control point of the curved arrow: the middle of the chord pushed sideways by a quarter of its length.
    static func curveControl(_ a: CGPoint, _ b: CGPoint) -> CGPoint {
        let dx = b.x - a.x, dy = b.y - a.y
        return CGPoint(x: (a.x + b.x) / 2 - dy * 0.25, y: (a.y + b.y) / 2 + dx * 0.25)
    }

    /// Points along an arrow, used for hit testing. Curved arrows follow the curve.
    func arrowPoints(_ a: CGPoint, _ b: CGPoint) -> [CGPoint] {
        guard style.arrow == 4 else { return [a, b] }
        let c = Mark.curveControl(a, b)
        return (0...16).map { (i: Int) -> CGPoint in
            let t: CGFloat = CGFloat(i) / 16
            let u: CGFloat = 1 - t
            // Quadratic Bezier weights, split up so the type checker stays fast.
            let wa: CGFloat = u * u, wc: CGFloat = 2 * u * t, wb: CGFloat = t * t
            let x: CGFloat = wa * a.x + wc * c.x + wb * b.x
            let y: CGFloat = wa * a.y + wc * c.y + wb * b.y
            return CGPoint(x: x, y: y)
        }
    }

    /// A copy with a new id, moved by `offset`. Counters get the next free number.
    func duplicated(offset: CGFloat, nextCounter: Int) -> Mark {
        var copy = moved(offset, offset)
        copy.id = UUID()
        if case let .counter(p, _) = copy.kind { copy.kind = .counter(p, nextCounter) }
        return copy
    }

    /// The mark after the whole image was rotated or flipped. Text and counters stay upright.
    func oriented(_ o: Orientation, in size: CGSize, _ s: CGFloat) -> Mark {
        var m = self
        func pt(_ p: CGPoint) -> CGPoint { o.point(p, in: size) }
        switch kind {
        case let .arrow(a, b): m.kind = .arrow(pt(a), pt(b))
        case let .line(a, b): m.kind = .line(pt(a), pt(b))
        case let .pencil(pts): m.kind = .pencil(pts.map(pt))
        case let .counter(p, n): m.kind = .counter(pt(p), n)
        case let .text(_, str):
            let b = textRect(s)
            let c = pt(CGPoint(x: b.midX, y: b.midY))
            m.kind = .text(CGPoint(x: c.x - b.width / 2, y: c.y - b.height / 2), str)
        case let .image(r, img): m.kind = .image(o.rect(r, in: size), ImageOps.oriented(img, o) ?? img)
        default: if let r = rect { m = with(rect: o.rect(r, in: size)) }
        }
        return m
    }

    // MARK: Text

    func textAttributes(_ s: CGFloat) -> [NSAttributedString.Key: Any] {
        var a: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: fontSize(s), weight: .bold)]
        switch style.textStyle {
        case 0:
            a[.foregroundColor] = style.color
            a[.strokeColor] = Palette.contrast(on: style.color) == .white ? NSColor.white : NSColor.black
            a[.strokeWidth] = -3.0
        case 1, 3:
            a[.foregroundColor] = Palette.contrast(on: style.color)
        default:
            a[.foregroundColor] = style.color
        }
        return a
    }

    func textPadding(_ s: CGFloat) -> CGFloat {
        switch style.textStyle {
        case 1, 4: fontSize(s) * 0.35
        case 3: fontSize(s) * 0.45
        default: 0
        }
    }

    /// Corner radius of the box behind the text. The rounded label is a pill.
    func textCorner(_ rect: CGRect, _ s: CGFloat) -> CGFloat {
        style.textStyle == 3 ? rect.height / 2 : textPadding(s) * 0.8
    }

    func textRect(_ s: CGFloat) -> CGRect {
        guard case let .text(p, str) = kind else { return .zero }
        let size = NSAttributedString(string: str.isEmpty ? " " : str, attributes: textAttributes(s))
            .boundingRect(with: CGSize(width: 1e6, height: 1e6), options: [.usesLineFragmentOrigin]).size
        let pad = textPadding(s)
        return CGRect(x: p.x, y: p.y, width: ceil(size.width) + pad * 2, height: ceil(size.height) + pad * 2)
    }

    // MARK: Geometry

    func bounds(_ s: CGFloat) -> CGRect {
        switch kind {
        case let .arrow(a, b) where style.arrow == 4:
            let pts = arrowPoints(a, b)
            let xs = pts.map(\.x), ys = pts.map(\.y)
            return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
        case let .arrow(a, b), let .line(a, b):
            return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
        case let .pencil(pts):
            let xs = pts.map(\.x), ys = pts.map(\.y)
            guard let x0 = xs.min(), let x1 = xs.max(), let y0 = ys.min(), let y1 = ys.max() else { return .zero }
            return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
        case .text:
            return textRect(s)
        case let .counter(p, _):
            let r = counterRadius(s)
            return CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)
        default:
            return rect ?? .zero
        }
    }

    /// `strict` (drawing tools): filled areas count only near their edge, so you can still draw on top of them.
    func hit(_ p: CGPoint, tol: CGFloat, s: CGFloat, strict: Bool) -> Bool {
        let t = tol + lineWidth(s) / 2
        switch kind {
        case let .arrow(a, b):
            let pts = arrowPoints(a, b)
            return zip(pts, pts.dropFirst()).contains { Geo.distance(p, $0, $1) <= t }
        case let .line(a, b):
            return Geo.distance(p, a, b) <= t
        case let .pencil(pts):
            return zip(pts, pts.dropFirst()).contains { Geo.distance(p, $0, $1) <= t }
        case .text, .counter:
            return bounds(s).insetBy(dx: -tol, dy: -tol).contains(p)
        case let .rect(r), let .ellipse(r):
            if style.filled || !strict { return r.insetBy(dx: -t, dy: -t).contains(p) }
            return r.insetBy(dx: -t, dy: -t).contains(p) && !r.insetBy(dx: t, dy: t).contains(p)
        case let .highlight(r), let .pixelate(r), let .spotlight(r), let .image(r, _):
            if !strict { return r.insetBy(dx: -t, dy: -t).contains(p) }
            return r.insetBy(dx: -t, dy: -t).contains(p) && !r.insetBy(dx: t, dy: t).contains(p)
        }
    }

    /// Resize handles: 8 for boxes, 2 end points for lines, none for the rest (they only move).
    func handles() -> [CGPoint] {
        switch kind {
        case let .arrow(a, b), let .line(a, b): return [a, b]
        default:
            guard let r = rect else { return [] }
            return Geo.rectHandles(r)
        }
    }

    func moved(_ dx: CGFloat, _ dy: CGFloat) -> Mark {
        var m = self
        func mv(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + dx, y: p.y + dy) }
        switch kind {
        case let .arrow(a, b): m.kind = .arrow(mv(a), mv(b))
        case let .line(a, b): m.kind = .line(mv(a), mv(b))
        case let .pencil(pts): m.kind = .pencil(pts.map(mv))
        case let .text(p, s): m.kind = .text(mv(p), s)
        case let .counter(p, n): m.kind = .counter(mv(p), n)
        default: if let r = rect { m = with(rect: r.offsetBy(dx: dx, dy: dy)) }
        }
        return m
    }

    func resized(handle: Int, to p: CGPoint, shift: Bool) -> Mark {
        var m = self
        switch kind {
        case let .arrow(a, b):
            m.kind = handle == 0 ? .arrow(shift ? Geo.snap45(from: b, to: p) : p, b) : .arrow(a, shift ? Geo.snap45(from: a, to: p) : p)
        case let .line(a, b):
            m.kind = handle == 0 ? .line(shift ? Geo.snap45(from: b, to: p) : p, b) : .line(a, shift ? Geo.snap45(from: a, to: p) : p)
        default:
            if let r = rect { m = with(rect: Geo.resize(r, handle: handle, to: p)) }
        }
        return m
    }
}

enum Geo {
    /// Shift while moving: keep only the larger of the two offsets.
    static func lockAxis(_ dx: CGFloat, _ dy: CGFloat) -> (CGFloat, CGFloat) {
        abs(dx) > abs(dy) ? (dx, 0) : (0, dy)
    }

    static func distance(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let len2 = dx * dx + dy * dy
        guard len2 > 0 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2))
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }

    static func rect(_ a: CGPoint, _ b: CGPoint, square: Bool = false) -> CGRect {
        var w = b.x - a.x, h = b.y - a.y
        if square {
            let side = max(abs(w), abs(h))
            w = w < 0 ? -side : side
            h = h < 0 ? -side : side
        }
        return CGRect(x: min(a.x, a.x + w), y: min(a.y, a.y + h), width: abs(w), height: abs(h))
    }

    static func snap45(from a: CGPoint, to b: CGPoint) -> CGPoint {
        let angle = atan2(b.y - a.y, b.x - a.x)
        let snapped = (angle / (.pi / 4)).rounded() * (.pi / 4)
        let len = hypot(b.x - a.x, b.y - a.y)
        return CGPoint(x: a.x + cos(snapped) * len, y: a.y + sin(snapped) * len)
    }

    /// Handle order: top-left, top, top-right, right, bottom-right, bottom, bottom-left, left.
    static func rectHandles(_ r: CGRect) -> [CGPoint] {
        [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.midX, y: r.minY), CGPoint(x: r.maxX, y: r.minY),
         CGPoint(x: r.maxX, y: r.midY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.midX, y: r.maxY),
         CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.minX, y: r.midY)]
    }

    static func resize(_ r: CGRect, handle: Int, to p: CGPoint) -> CGRect {
        var x0 = r.minX, y0 = r.minY, x1 = r.maxX, y1 = r.maxY
        switch handle {
        case 0: x0 = p.x; y0 = p.y
        case 1: y0 = p.y
        case 2: x1 = p.x; y0 = p.y
        case 3: x1 = p.x
        case 4: x1 = p.x; y1 = p.y
        case 5: y1 = p.y
        case 6: x0 = p.x; y1 = p.y
        case 7: x0 = p.x
        default: break
        }
        return CGRect(x: min(x0, x1), y: min(y0, y1), width: abs(x1 - x0), height: abs(y1 - y0))
    }
}

struct Background {
    var enabled = false
    var preset = 0
    var padding: CGFloat = 56 // points
    var radius: CGFloat = 10  // points
    var shadow = true
    /// Own gradient stops (0xRRGGBB). When set, they replace the preset.
    var custom: [Int]?
    /// Own picture (file path) that covers the gradient. The gradient shows again when the file is gone.
    var image: String?

    var stops: [NSColor] {
        if let custom, custom.count >= 2 { return custom.map(Palette.hex) }
        return Palette.backgrounds[min(max(preset, 0), Palette.backgrounds.count - 1)].colors
    }
}

/// Everything the user can undo.
struct DocState {
    var marks: [Mark] = []
    var crop: CGRect?
    var bg = Background()
    /// Base image after a rotate, flip or window background change. Nil means the picture the editor was opened with.
    var base: CGImage?
    /// True once the image was rotated or flipped.
    var transformed = false
    /// Window screenshot background chosen in the editor. Nil means as captured.
    var windowBackground: WindowBackground?
    /// Resize tool: exact output size in pixels. Nil means no resize.
    var outputSize: CGSize?

    /// Rotates or flips marks and crop. The caller supplies the new base image.
    mutating func orient(_ o: Orientation, from size: CGSize, scale s: CGFloat) {
        marks = marks.map { $0.oriented(o, in: size, s) }
        crop = crop.map { o.rect($0, in: size) }
        transformed = true
        outputSize = nil
    }
}

/// Maps image pixels to document pixels. The document is the visible part of the image plus the background padding.
struct DocLayout {
    let viewport: CGRect
    let pad: CGFloat

    /// With `autoExpand`, marks that reach past the image grow the document (only while there is no crop).
    init(imageSize: CGSize, state: DocState, scale: CGFloat, editingCrop: Bool, autoExpand: Bool = false) {
        let full = CGRect(origin: .zero, size: imageSize)
        var view = editingCrop ? full : (state.crop ?? full)
        if autoExpand, !editingCrop, state.crop == nil {
            for m in state.marks {
                view = view.union(m.bounds(scale).insetBy(dx: -m.lineWidth(scale) / 2, dy: -m.lineWidth(scale) / 2).integral)
            }
        }
        viewport = view
        pad = state.bg.enabled && !editingCrop ? (state.bg.padding * scale).rounded() : 0
    }

    var size: CGSize { CGSize(width: viewport.width + pad * 2, height: viewport.height + pad * 2) }
    var imageRect: CGRect { CGRect(x: pad, y: pad, width: viewport.width, height: viewport.height) }
    var dx: CGFloat { pad - viewport.minX }
    var dy: CGFloat { pad - viewport.minY }
    func toDoc(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + dx, y: p.y + dy) }
    func toImage(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x - dx, y: p.y - dy) }
}

/// Draws a document into a context with a top-left origin, in document pixels.
/// The editor and the export share it, so what you see is what you get.
@MainActor
enum Renderer {
    private static let ci = CIContext()
    private static var cache: [String: CGImage] = [:]

    static func render(_ original: CGImage, state: DocState, layout: DocLayout, scale s: CGFloat, in ctx: CGContext, hide: UUID? = nil) {
        let image = state.base ?? original
        let imageRect = layout.imageRect
        let radius = layout.pad > 0 ? state.bg.radius * s : 0

        if layout.pad > 0 {
            let stops = state.bg.stops.map(\.cgColor) as CFArray
            if let picture = state.bg.image.flatMap(BackgroundImages.image(atPath:)) {
                ctx.saveGState()
                ctx.clip(to: CGRect(origin: .zero, size: layout.size))
                let fill = BackgroundImages.fillRect(image: CGSize(width: picture.width, height: picture.height), in: layout.size)
                drawFlipped(picture, in: fill, ctx: ctx)
                ctx.restoreGState()
            } else if let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: stops, locations: nil) {
                ctx.drawLinearGradient(g, start: .zero, end: CGPoint(x: layout.size.width, y: layout.size.height),
                                       options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            }
            if state.bg.shadow {
                ctx.saveGState()
                ctx.setShadow(offset: CGSize(width: 0, height: -6 * s), blur: 28 * s, color: CGColor(gray: 0, alpha: 0.45))
                ctx.addPath(CGPath(roundedRect: imageRect, cornerWidth: radius, cornerHeight: radius, transform: nil))
                ctx.setFillColor(CGColor(gray: 0, alpha: 1))
                ctx.fillPath()
                ctx.restoreGState()
            }
        }

        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: imageRect, cornerWidth: radius, cornerHeight: radius, transform: nil))
        ctx.clip()
        if layout.viewport != CGRect(x: 0, y: 0, width: image.width, height: image.height), state.crop == nil {
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.fill(imageRect) // the grown part of the canvas is white
        }
        ctx.translateBy(x: layout.dx, y: layout.dy)
        drawFlipped(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height), ctx: ctx)
        ctx.restoreGState()

        ctx.saveGState()
        ctx.translateBy(x: layout.dx, y: layout.dy)
        var spotlightDone = false
        for m in state.marks where m.id != hide {
            if case .spotlight = m.kind {
                if !spotlightDone { drawSpotlights(state.marks, area: layout.viewport, s: s, ctx: ctx) }
                spotlightDone = true
                continue
            }
            draw(m, image: image, s: s, ctx: ctx)
        }
        ctx.restoreGState()
    }

    static func drawFlipped(_ image: CGImage, in r: CGRect, ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: 0, y: r.minY + r.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(image, in: r)
        ctx.restoreGState()
    }

    private static func drawSpotlights(_ marks: [Mark], area: CGRect, s: CGFloat, ctx: CGContext) {
        let path = CGMutablePath()
        path.addRect(area)
        for case let .spotlight(r) in marks.map(\.kind) {
            path.addPath(CGPath(roundedRect: r, cornerWidth: 8 * s, cornerHeight: 8 * s, transform: nil))
        }
        ctx.saveGState()
        ctx.addPath(path)
        ctx.setFillColor(CGColor(gray: 0, alpha: 0.6))
        ctx.fillPath(using: .evenOdd)
        ctx.restoreGState()
    }

    private static func shadow(_ ctx: CGContext, _ s: CGFloat) {
        // Settings → Annotate: "Draw shadow on objects". Read here because the renderer is static.
        guard UserDefaults.standard.object(forKey: "annotateShadow") as? Bool ?? true else { return }
        ctx.setShadow(offset: CGSize(width: 0, height: -1 * s), blur: 4 * s, color: CGColor(gray: 0, alpha: 0.35))
    }

    static func draw(_ m: Mark, image: CGImage, s: CGFloat, ctx: CGContext) {
        let lw = m.lineWidth(s)
        let color = m.style.color.cgColor
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setStrokeColor(color)
        ctx.setFillColor(color)
        ctx.setLineWidth(lw)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        switch m.kind {
        case let .arrow(a, b):
            drawArrow(m, a, b, s: s, ctx: ctx)
        case let .line(a, b):
            shadow(ctx, s)
            ctx.setLineDash(phase: 0, lengths: m.dashPattern(s))
            ctx.move(to: a)
            ctx.addLine(to: b)
            ctx.strokePath()
        case let .rect(r):
            shadow(ctx, s)
            if !m.style.filled { ctx.setLineDash(phase: 0, lengths: m.dashPattern(s)) }
            let path = CGPath(roundedRect: r, cornerWidth: min(4 * s, r.width / 2), cornerHeight: min(4 * s, r.height / 2), transform: nil)
            ctx.addPath(path)
            if m.style.filled { ctx.fillPath() } else { ctx.strokePath() }
        case let .ellipse(r):
            shadow(ctx, s)
            if !m.style.filled { ctx.setLineDash(phase: 0, lengths: m.dashPattern(s)) }
            if m.style.filled { ctx.fillEllipse(in: r) } else { ctx.strokeEllipse(in: r) }
        case let .pencil(pts):
            guard let first = pts.first else { return }
            shadow(ctx, s)
            ctx.move(to: first)
            if pts.count < 3 || !(UserDefaults.standard.object(forKey: "annotateSmooth") as? Bool ?? true) {
                pts.dropFirst().forEach { ctx.addLine(to: $0) }
            } else {
                // Quadratic curves through the mid points give a smooth line from jittery mouse input.
                for i in 1..<pts.count - 1 {
                    let mid = CGPoint(x: (pts[i].x + pts[i + 1].x) / 2, y: (pts[i].y + pts[i + 1].y) / 2)
                    ctx.addQuadCurve(to: mid, control: pts[i])
                }
                ctx.addLine(to: pts[pts.count - 1])
            }
            ctx.strokePath()
        case let .highlight(r):
            ctx.setBlendMode(.multiply)
            ctx.setFillColor(m.style.color.withAlphaComponent(0.45).cgColor)
            ctx.fill(r)
        case let .pixelate(r) where m.style.blackOut:
            ctx.setFillColor(CGColor(gray: 0, alpha: 1))
            ctx.fill(r)
        case let .pixelate(r):
            guard let img = obscured(image, rect: r, blur: m.style.blur, s: s) else { return }
            ctx.interpolationQuality = m.style.blur ? .high : .none
            drawFlipped(img, in: r.integral, ctx: ctx)
        case .spotlight:
            break // drawn together in drawSpotlights
        case let .image(r, img):
            ctx.interpolationQuality = .high
            drawFlipped(img, in: r, ctx: ctx)
        case let .text(p, str):
            let rect = m.textRect(s)
            let pad = m.textPadding(s)
            let corner = m.textCorner(rect, s)
            if m.style.textFillsBox {
                shadow(ctx, s)
                ctx.addPath(CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil))
                ctx.fillPath()
                ctx.setShadow(offset: .zero, blur: 0, color: nil)
            } else if m.style.textStyle == 4 {
                shadow(ctx, s)
                ctx.setLineWidth(max(2 * s, lw * 0.5))
                ctx.addPath(CGPath(roundedRect: rect.insetBy(dx: lw * 0.25, dy: lw * 0.25), cornerWidth: corner, cornerHeight: corner, transform: nil))
                ctx.strokePath()
                ctx.setShadow(offset: .zero, blur: 0, color: nil)
            }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
            NSAttributedString(string: str, attributes: m.textAttributes(s))
                .draw(with: CGRect(x: p.x + pad, y: p.y + pad, width: rect.width, height: rect.height), options: [.usesLineFragmentOrigin])
            NSGraphicsContext.restoreGraphicsState()
        case let .counter(p, n):
            let r = m.counterRadius(s)
            shadow(ctx, s)
            ctx.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
            ctx.setShadow(offset: .zero, blur: 0, color: nil)
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: r * 1.1, weight: .bold),
                                                        .foregroundColor: Palette.contrast(on: m.style.color)]
            let str = NSAttributedString(string: "\(n)", attributes: attrs)
            let size = str.size()
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
            str.draw(at: CGPoint(x: p.x - size.width / 2, y: p.y - size.height / 2))
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    private static func drawArrow(_ m: Mark, _ a: CGPoint, _ b: CGPoint, s: CGFloat, ctx: CGContext) {
        let lw = m.lineWidth(s)
        let len = hypot(b.x - a.x, b.y - a.y)
        guard len > 1 else { return }
        let st = m.style.arrow
        let curved = st == 4
        let ctrl = curved ? Mark.curveControl(a, b) : CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        // Direction the head points in at each end: along the chord, or along the curve tangent.
        let endAngle = curved ? atan2(b.y - ctrl.y, b.x - ctrl.x) : atan2(b.y - a.y, b.x - a.x)
        let startAngle = curved ? atan2(a.y - ctrl.y, a.x - ctrl.x) : atan2(a.y - b.y, a.x - b.x)
        let double = st == 2
        let head = min(max(lw * 3.2, 14 * s), len * (double ? 0.4 : 0.6))
        let spread: CGFloat = .pi / 6.5
        func back(_ tip: CGPoint, _ ang: CGFloat) -> CGPoint {
            CGPoint(x: tip.x - cos(ang) * head * 0.75, y: tip.y - sin(ang) * head * 0.75)
        }
        func wing(_ tip: CGPoint, _ ang: CGFloat, _ d: CGFloat) -> CGPoint {
            CGPoint(x: tip.x - cos(ang + d) * head, y: tip.y - sin(ang + d) * head)
        }
        func solidHead(_ tip: CGPoint, _ ang: CGFloat) {
            ctx.move(to: tip)
            ctx.addLine(to: wing(tip, ang, -spread))
            ctx.addLine(to: back(tip, ang))
            ctx.addLine(to: wing(tip, ang, spread))
            ctx.closePath()
            ctx.fillPath()
        }
        let open = st == 1, dot = st == 3
        let shaftStart = double ? back(a, startAngle) : a
        let shaftEnd = open || dot ? b : back(b, endAngle)

        shadow(ctx, s)
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        ctx.setLineDash(phase: 0, lengths: m.dashPattern(s))
        ctx.move(to: shaftStart)
        if curved { ctx.addQuadCurve(to: shaftEnd, control: ctrl) } else { ctx.addLine(to: shaftEnd) }
        ctx.strokePath()
        ctx.setLineDash(phase: 0, lengths: [])
        if open {
            ctx.move(to: wing(b, endAngle, -spread * 1.6))
            ctx.addLine(to: b)
            ctx.addLine(to: wing(b, endAngle, spread * 1.6))
            ctx.strokePath()
        } else if dot {
            let r = max(lw * 1.8, 5 * s)
            ctx.fillEllipse(in: CGRect(x: b.x - r, y: b.y - r, width: r * 2, height: r * 2))
        } else {
            solidHead(b, endAngle)
            if double { solidHead(a, startAngle) }
        }
        ctx.endTransparencyLayer()
    }

    /// Pixelated or blurred copy of a part of the image, cached because it is redrawn on every mouse move.
    private static func obscured(_ image: CGImage, rect: CGRect, blur: Bool, s: CGFloat) -> CGImage? {
        let r = rect.integral.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard r.width >= 2, r.height >= 2 else { return nil }
        let key = "\(ObjectIdentifier(image).hashValue)|\(r)|\(blur)"
        if let hit = cache[key] { return hit }
        if cache.count > 64 { cache.removeAll() }

        let result: CGImage?
        if blur {
            let ciRect = CGRect(x: r.minX, y: CGFloat(image.height) - r.maxY, width: r.width, height: r.height)
            let out = CIImage(cgImage: image).clampedToExtent().applyingGaussianBlur(sigma: 10 * s).cropped(to: ciRect)
            result = ci.createCGImage(out, from: ciRect)
        } else {
            guard let part = image.cropping(to: r) else { return nil }
            let block = max(6, 9 * s)
            let w = max(1, Int(r.width / block)), h = max(1, Int(r.height / block))
            guard let small = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                        space: CGColorSpaceCreateDeviceRGB(),
                                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            small.interpolationQuality = .medium
            small.draw(part, in: CGRect(x: 0, y: 0, width: w, height: h))
            result = small.makeImage()
        }
        cache[key] = result
        return result
    }

    static func export(_ original: CGImage, state: DocState, scale s: CGFloat, autoExpand: Bool = false) -> CGImage? {
        let image = state.base ?? original
        let layout = DocLayout(imageSize: CGSize(width: image.width, height: image.height), state: state, scale: s,
                               editingCrop: false, autoExpand: autoExpand)
        let w = Int(layout.size.width.rounded()), h = Int(layout.size.height.rounded())
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        render(image, state: state, layout: layout, scale: s, in: ctx)
        guard let out = ctx.makeImage() else { return nil }
        if let size = state.outputSize, size.width >= 1, size.height >= 1 {
            return ImageOps.resized(out, width: Int(size.width), height: Int(size.height)) ?? out
        }
        return out
    }
}
