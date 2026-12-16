import AppKit
import ImageIO

/// Own pictures for the editor background. Each picked file is copied into Application Support,
/// so the background still works when the original moves or is deleted.
@MainActor
enum BackgroundImages {
    /// The style bar has room for a few thumbnails only.
    static let maxImages = 4
    /// Longest side kept in memory. A wallpaper can be far bigger than any screenshot needs.
    static let maxPixels = 4096

    private static var cache: [String: CGImage] = [:]

    nonisolated static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MakeShot/Backgrounds", isDirectory: true)
    }

    /// Stored pictures, oldest first.
    static func list(in dir: URL = folder) -> [URL] {
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.creationDateKey], options: [.skipsHiddenFiles])) ?? []
        func created(_ url: URL) -> Date { (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast }
        // Paths are rebuilt on `dir`, so they compare equal to the ones `add` returns even when `dir` sits behind a symlink.
        return files.sorted { (created($0), $0.lastPathComponent) < (created($1), $1.lastPathComponent) }
            .map { dir.appendingPathComponent($0.lastPathComponent) }
    }

    /// Copies a picture into the folder. Returns nil when the file is not an image or cannot be copied.
    /// The same file picked twice gives the stored copy back, and the oldest picture goes when the list is full.
    static func add(_ source: URL, to dir: URL = folder) -> URL? {
        let fm = FileManager.default
        guard let src = CGImageSourceCreateWithURL(source as CFURL, nil), CGImageSourceGetCount(src) > 0 else { return nil }
        guard (try? fm.createDirectory(at: dir, withIntermediateDirectories: true)) != nil else { return nil }
        if let same = list(in: dir).first(where: { fm.contentsEqual(atPath: $0.path, andPath: source.path) }) { return same }
        let target = Output.uniqueURL(dir.appendingPathComponent(source.lastPathComponent))
        guard (try? fm.copyItem(at: source, to: target)) != nil else { return nil }
        for old in list(in: dir).filter({ $0 != target }).dropLast(maxImages - 1) { remove(old) }
        return target
    }

    static func remove(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
        cache[url.path] = nil
    }

    /// The picture at `path`, scaled down to `maxPixels` and kept in memory. Nil when the file is gone or not an image.
    static func image(atPath path: String) -> CGImage? {
        if let hit = cache[path] { return hit }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: maxPixels]
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary) else { return nil }
        cache[path] = image
        return image
    }

    /// Where to draw a picture so it covers `size` fully and stays centred (aspect fill).
    nonisolated static func fillRect(image: CGSize, in size: CGSize) -> CGRect {
        guard image.width > 0, image.height > 0 else { return CGRect(origin: .zero, size: size) }
        let scale = max(size.width / image.width, size.height / image.height)
        let w = image.width * scale, h = image.height * scale
        return CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
    }
}
