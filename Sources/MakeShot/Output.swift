import AppKit
import UniformTypeIdentifiers

@MainActor
enum Output {
    static var folder: URL { Prefs.shared.saveFolder }

    /// The image in the sRGB colour space. Wide-gamut screens (P3) give colours that look dull in some apps.
    static func srgb(_ image: CGImage) -> CGImage {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), image.colorSpace?.name != space.name,
              let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return image }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return ctx.makeImage() ?? image
    }

    static func encode(_ image: CGImage, scale: CGFloat, type: UTType = .png, toSRGB: Bool? = nil) -> Data? {
        let image = toSRGB ?? Prefs.shared.convertToSRGB ? srgb(image) : image
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { return nil }
        // DPI metadata makes Retina shots open at their real size in Preview and browsers.
        let dpi = 72 * scale
        var props: [CFString: Any] = [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi]
        if type == .jpeg || type == .heic { props[kCGImageDestinationLossyCompressionQuality] = type == .jpeg ? Prefs.shared.jpegQuality : 0.9 }
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }

    static func fileName(for shot: Shot) -> String {
        Prefs.shared.fileName(retina: shot.scale > 1, app: CaptureContext.app, title: CaptureContext.title, counter: NameCounter.next)
    }

    /// Writes the image into the save folder (or `url`) and returns its URL.
    @discardableResult
    static func save(_ shot: Shot, to url: URL? = nil) -> URL? {
        let target = url ?? uniqueURL(folder.appendingPathComponent(fileName(for: shot)))
        defer { if url == nil { NameCounter.advance() } }
        let type = ImageFormat.from(extension: target.pathExtension).utType
        let fm = FileManager.default
        // createFile reports failure as a Bool, so no catch is needed here.
        try? fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let data = encode(shot.image, scale: shot.scale, type: type), fm.createFile(atPath: target.path, contents: data) else {
            NSLog("MakeShot: save failed: \(target.path)")
            Toast.show("Save failed: \(target.deletingLastPathComponent().path)")
            return nil
        }
        return target
    }

    /// Turns what the user typed into a safe file name with the given extension.
    /// Returns nil when nothing usable is left, so the caller keeps the default name.
    nonisolated static func sanitizedName(_ input: String, ext: String) -> String? {
        var stem = input.trimmingCharacters(in: .whitespacesAndNewlines)
        // Typing the extension is fine: keep one extension only.
        if !ext.isEmpty, stem.lowercased().hasSuffix("." + ext.lowercased()) { stem = String(stem.dropLast(ext.count + 1)) }
        let bad = CharacterSet(charactersIn: "/\\:\0").union(.controlCharacters)
        stem = stem.components(separatedBy: bad).joined(separator: "-")
        stem = stem.trimmingCharacters(in: CharacterSet(charactersIn: ". ").union(.whitespaces))
        guard !stem.isEmpty else { return nil }
        if stem.count > 150 { stem = String(stem.prefix(150)) }
        return ext.isEmpty ? stem : stem + "." + ext
    }

    /// Two captures in the same second must not overwrite each other.
    static func uniqueURL(_ url: URL) -> URL {
        var candidate = url
        var n = 2
        let base = url.deletingPathExtension().lastPathComponent, ext = url.pathExtension
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = url.deletingLastPathComponent().appendingPathComponent("\(base) (\(n)).\(ext)")
            n += 1
        }
        return candidate
    }

    /// Copies the image, the saved file, or both, as Settings → Advanced says. Without a file it is the image.
    static func copy(_ shot: Shot, file: URL? = nil, mode: CopyMode = .imageOnly) {
        let pb = NSPasteboard.general
        pb.clearContents()
        let hasFile = file.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        let what = mode.items(hasFile: hasFile)
        if what.file, let file { pb.writeObjects([file as NSURL]) }
        guard what.image, let data = encode(shot.image, scale: shot.scale) else { return }
        pb.addTypes([.png, .tiff], owner: nil)
        pb.setData(data, forType: .png)
        if let tiff = nsImage(shot).tiffRepresentation { pb.setData(tiff, forType: .tiff) }
    }

    static func copy(text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    static func nsImage(_ shot: Shot) -> NSImage {
        NSImage(cgImage: shot.image, size: shot.pointSize)
    }
}
