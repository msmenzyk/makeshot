import AppKit
import CryptoKit
import UniformTypeIdentifiers

/// An editable capture: the pictures plus every mark, saved as a `.makeshot` folder (a package).
/// Inside: `project.json`, `base.png`, optional `current.png` (after rotate, flip or a new window background),
/// optional `window.png` (the raw window shot) and `images/<id>.png` for pictures added to the canvas.
struct Project {
    var base: CGImage
    var scale: CGFloat
    var windowRaw: CGImage?
    var state: DocState
    var locked = false
    /// Pixel size of the exported result, used to check that a stored project still matches its file.
    var resultSize: CGSize = .zero
}

// MARK: Codable form

struct ProjectJSON: Codable {
    struct Color: Codable { var r, g, b, a: Double }
    struct Style: Codable {
        var color: Color
        var size, textStyle, arrow, dash: Int
        var filled, blur, blackOut: Bool
    }
    struct Rect: Codable {
        var x, y, w, h: Double
        init(_ r: CGRect) { x = r.minX; y = r.minY; w = r.width; h = r.height }
        var cg: CGRect { CGRect(x: x, y: y, width: w, height: h) }
    }
    struct Pt: Codable {
        var x, y: Double
        init(_ p: CGPoint) { x = p.x; y = p.y }
        var cg: CGPoint { CGPoint(x: x, y: y) }
    }
    struct MarkJSON: Codable {
        var id: String
        var kind: String
        var points: [Pt] = []
        var rect: Rect?
        var text: String?
        var number: Int?
        var style: Style
    }
    struct Bg: Codable {
        var enabled: Bool
        var preset: Int
        var padding, radius: Double
        var shadow: Bool
        var custom: [Int]?
        /// File name of an own picture in the Backgrounds folder.
        var image: String?
    }

    var version = 1
    var scale: Double
    var marks: [MarkJSON]
    var crop: Rect?
    var bg: Bg
    var hasCurrent: Bool
    var hasWindow: Bool
    var transformed: Bool
    var windowBackground: String?
    var outputSize: [Double]?
    var locked: Bool
    var resultWidth: Int
    var resultHeight: Int
}

enum ProjectError: Error {
    case missingFile(String)
    case badImage(String)
    case unsupportedVersion(Int)
}

enum ProjectStore {
    static let ext = "makeshot"
    static var type: UTType { UTType(filenameExtension: ext, conformingTo: .package) ?? .package }

    // MARK: Conversion

    static func json(for p: Project) -> ProjectJSON {
        func color(_ c: NSColor) -> ProjectJSON.Color {
            let rgb = c.usingColorSpace(.sRGB) ?? .black
            return .init(r: rgb.redComponent, g: rgb.greenComponent, b: rgb.blueComponent, a: rgb.alphaComponent)
        }
        let marks = p.state.marks.map { m -> ProjectJSON.MarkJSON in
            let st = ProjectJSON.Style(color: color(m.style.color), size: m.style.size, textStyle: m.style.textStyle,
                                       arrow: m.style.arrow, dash: m.style.dash, filled: m.style.filled,
                                       blur: m.style.blur, blackOut: m.style.blackOut)
            var j = ProjectJSON.MarkJSON(id: m.id.uuidString, kind: m.tool.rawValue, style: st)
            switch m.kind {
            case let .arrow(a, b), let .line(a, b): j.points = [.init(a), .init(b)]
            case let .pencil(pts): j.points = pts.map(ProjectJSON.Pt.init)
            case let .text(pt, s): j.points = [.init(pt)]; j.text = s
            case let .counter(pt, n): j.points = [.init(pt)]; j.number = n
            case let .image(r, _): j.rect = .init(r)
            default: j.rect = m.rect.map(ProjectJSON.Rect.init)
            }
            return j
        }
        let bg = p.state.bg
        return ProjectJSON(scale: Double(p.scale), marks: marks, crop: p.state.crop.map(ProjectJSON.Rect.init),
                           bg: .init(enabled: bg.enabled, preset: bg.preset, padding: Double(bg.padding), radius: Double(bg.radius),
                                     shadow: bg.shadow, custom: bg.custom,
                                     image: bg.image.map { URL(fileURLWithPath: $0).lastPathComponent }),
                           hasCurrent: p.state.base != nil, hasWindow: p.windowRaw != nil, transformed: p.state.transformed,
                           windowBackground: p.state.windowBackground?.rawValue,
                           outputSize: p.state.outputSize.map { [Double($0.width), Double($0.height)] },
                           locked: p.locked, resultWidth: Int(p.resultSize.width), resultHeight: Int(p.resultSize.height))
    }

    /// Marks need their pictures from the package, so images are passed in by id.
    static func state(from j: ProjectJSON, images: [String: CGImage], current: CGImage?) -> DocState {
        var st = DocState()
        for m in j.marks {
            guard let tool = Tool(rawValue: m.kind), let id = UUID(uuidString: m.id) else { continue }
            var style = MarkStyle()
            style.color = NSColor(srgbRed: m.style.color.r, green: m.style.color.g, blue: m.style.color.b, alpha: m.style.color.a)
            style.size = min(max(m.style.size, 0), 2)
            style.textStyle = min(max(m.style.textStyle, 0), Palette.textStyles.count - 1)
            style.arrow = min(max(m.style.arrow, 0), Palette.arrowStyles.count - 1)
            style.dash = min(max(m.style.dash, 0), Palette.dashStyles.count - 1)
            style.filled = m.style.filled
            style.blur = m.style.blur
            style.blackOut = m.style.blackOut
            let pts = m.points.map(\.cg)
            let r = m.rect?.cg ?? .zero
            // A damaged or hostile file must not put NaN or infinity into the geometry.
            guard pts.allSatisfy({ $0.x.isFinite && $0.y.isFinite }), finite(r) else { continue }
            let kind: Mark.Kind
            switch tool {
            case .arrow where pts.count == 2: kind = .arrow(pts[0], pts[1])
            case .line where pts.count == 2: kind = .line(pts[0], pts[1])
            case .pencil: kind = .pencil(pts)
            case .text where pts.count == 1: kind = .text(pts[0], m.text ?? "")
            case .counter where pts.count == 1: kind = .counter(pts[0], m.number ?? 1)
            case .rect: kind = .rect(r)
            case .ellipse: kind = .ellipse(r)
            case .highlight: kind = .highlight(r)
            case .pixelate: kind = .pixelate(r)
            case .spotlight: kind = .spotlight(r)
            case .image:
                guard let img = images[m.id] else { continue }
                kind = .image(r, img)
            default: continue
            }
            st.marks.append(Mark(id: id, kind: kind, style: style))
        }
        if let c = j.crop?.cg, finite(c), c.width >= 1, c.height >= 1 { st.crop = c }
        // Same ranges as the sliders in the Background tool.
        let padding = j.bg.padding.isFinite ? min(max(j.bg.padding, 0), 160) : 56
        let radius = j.bg.radius.isFinite ? min(max(j.bg.radius, 0), 32) : 10
        let custom = j.bg.custom.flatMap { $0.count >= 2 && $0.allSatisfy { (0...0xFFFFFF).contains($0) } ? $0 : nil }
        // Only a bare file name from our own folder: a project must not point the editor at any file on disk.
        let picture = j.bg.image.flatMap { name -> String? in
            guard !name.isEmpty, name == URL(fileURLWithPath: name).lastPathComponent, name != "..", name != "." else { return nil }
            let path = BackgroundImages.folder.appendingPathComponent(name).path
            return FileManager.default.fileExists(atPath: path) ? path : nil
        }
        st.bg = Background(enabled: j.bg.enabled, preset: min(max(j.bg.preset, 0), Palette.backgrounds.count - 1),
                           padding: CGFloat(padding), radius: CGFloat(radius), shadow: j.bg.shadow, custom: custom,
                           image: picture)
        st.base = current
        st.transformed = j.transformed
        st.windowBackground = j.windowBackground.flatMap(WindowBackground.init)
        if let o = j.outputSize, o.count == 2, o.allSatisfy(\.isFinite) {
            let limit = Double(ResizeMath.limit)
            st.outputSize = CGSize(width: min(max(o[0].rounded(), 1), limit), height: min(max(o[1].rounded(), 1), limit))
        }
        return st
    }

    private static func finite(_ r: CGRect) -> Bool {
        [r.minX, r.minY, r.width, r.height].allSatisfy(\.isFinite)
    }

    /// True when the edit hides something with pixelate, blur, Black Out or a solid black box.
    /// The original pixels under such a mark must not be stored.
    static func hidesContent(_ state: DocState) -> Bool {
        state.marks.contains { m in
            switch m.kind {
            case .pixelate: true
            case .rect: m.style.filled && Palette.hexValue(of: m.style.color) == 0
            default: false
            }
        }
    }

    // MARK: Files

    private static func png(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }

    private static func readImage(_ url: URL) -> CGImage? {
        CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
    }

    /// Writes the package, replacing an older one at `url`. Returns false when anything could not be written.
    @discardableResult
    static func save(_ p: Project, to url: URL) -> Bool {
        let fm = FileManager.default
        let tmp = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).tmp-\(UUID().uuidString)")
        guard (try? fm.createDirectory(at: tmp.appendingPathComponent("images"), withIntermediateDirectories: true)) != nil
        else { return false }
        func write(_ image: CGImage, _ name: String) -> Bool {
            guard let data = png(image) else { return false }
            return fm.createFile(atPath: tmp.appendingPathComponent(name).path, contents: data)
        }
        var ok = write(p.base, "base.png")
        if let cur = p.state.base { ok = ok && write(cur, "current.png") }
        if let raw = p.windowRaw { ok = ok && write(raw, "window.png") }
        for m in p.state.marks {
            if case let .image(_, img) = m.kind { ok = ok && write(img, "images/\(m.id.uuidString).png") }
        }
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard ok, let data = try? enc.encode(json(for: p)),
              fm.createFile(atPath: tmp.appendingPathComponent("project.json").path, contents: data) else {
            try? fm.removeItem(at: tmp)
            return false
        }
        // Swap the finished package in only now, so a failed save never destroys the old one.
        if fm.fileExists(atPath: url.path) {
            return (try? fm.replaceItemAt(url, withItemAt: tmp)) != nil
        }
        return (try? fm.moveItem(at: tmp, to: url)) != nil
    }

    /// Reads a package. Returns nil when it is missing, damaged or from a newer version.
    static func load(_ url: URL) -> Project? {
        guard let data = try? Data(contentsOf: url.appendingPathComponent("project.json")),
              let j = try? JSONDecoder().decode(ProjectJSON.self, from: data), j.version <= 1,
              j.scale.isFinite, j.scale >= 1, j.scale <= 8,
              let base = readImage(url.appendingPathComponent("base.png")) else { return nil }
        var images: [String: CGImage] = [:]
        let dir = url.appendingPathComponent("images")
        for f in (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] {
            if let img = readImage(f) { images[f.deletingPathExtension().lastPathComponent] = img }
        }
        let current = j.hasCurrent ? readImage(url.appendingPathComponent("current.png")) : nil
        let raw = j.hasWindow ? readImage(url.appendingPathComponent("window.png")) : nil
        var p = Project(base: base, scale: CGFloat(j.scale), windowRaw: raw,
                        state: state(from: j, images: images, current: current))
        p.locked = j.locked
        p.resultSize = CGSize(width: j.resultWidth, height: j.resultHeight)
        return p
    }

    // MARK: Sidecars for saved captures

    static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MakeShot/Projects", isDirectory: true)
    }

    /// Where the editable project of an exported file is kept, so Quick Access and history can reopen it.
    static func sidecar(for file: URL, in dir: URL = folder) -> URL {
        let digest = SHA256.hash(data: Data(file.standardizedFileURL.path.utf8))
        let name = digest.prefix(12).map { String(format: "%02x", $0) }.joined()
        return dir.appendingPathComponent("\(name).\(ext)", isDirectory: true)
    }

    /// The stored project for `file`, when it still matches the picture of the file.
    static func project(for file: URL, resultSize: CGSize, in dir: URL = folder) -> Project? {
        guard let p = load(sidecar(for: file, in: dir)), p.resultSize == resultSize else { return nil }
        return p
    }

    static func saveSidecar(_ p: Project, for file: URL, in dir: URL = folder, keep: Int = 40) {
        guard (try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)) != nil else { return }
        save(p, to: sidecar(for: file, in: dir))
        prune(keep: keep, in: dir)
    }

    static func removeSidecar(for file: URL, in dir: URL = folder) {
        try? FileManager.default.removeItem(at: sidecar(for: file, in: dir))
    }

    /// Deletes every stored sidecar project. Returns how many were removed.
    @discardableResult
    static func clearSidecars(in dir: URL = folder) -> Int {
        let fm = FileManager.default
        let items = ((try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == ext }
        for u in items { try? fm.removeItem(at: u) }
        return items.count
    }

    /// Keeps the newest `keep` sidecar projects so the folder does not grow for ever.
    static func prune(keep: Int, in dir: URL = folder) {
        let fm = FileManager.default
        let items = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let projects = items.filter { $0.pathExtension == ext }
            .map { ($0, (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) }
            .sorted { $0.1 > $1.1 }
        for (url, _) in projects.dropFirst(keep) { try? fm.removeItem(at: url) }
    }
}
