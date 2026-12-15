import AppKit
import UniformTypeIdentifiers

/// The last captures and recordings, so they can be reopened after their card is gone.
@MainActor
final class History {
    static let shared = History()
    /// How many captures are kept. The menu shows only the newest `menuLimit`.
    static let limit = 200
    static let menuLimit = 15
    static let didChange = Notification.Name("MakeShotHistoryDidChange")

    struct Item: Codable, Equatable {
        let path: String
        let date: Date
        let video: Bool
        var url: URL { URL(fileURLWithPath: path) }
    }

    private let key = "history"
    private(set) var items: [Item] = []

    /// Where captures go when "Save to folder" is off, so history still has a file to reopen.
    static var privateFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MakeShot/History", isDirectory: true)
    }

    /// A free file name in the private folder, which is created owner-only (0700) and kept out of backups.
    static func privateFileURL(for name: String) -> URL? {
        var dir = privateFolder
        let fm = FileManager.default
        guard (try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])) != nil
        else { return nil }
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? dir.setResourceValues(values)
        return Output.uniqueURL(dir.appendingPathComponent(name))
    }

    private init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let list = try? JSONDecoder().decode([Item].self, from: data) { items = list }
        // Prefs is created lazily and History.init runs on the main actor, so this is safe at launch.
        pruneExpired()
    }

    /// True when an item is older than `days` days. 0 means captures never expire.
    static func isExpired(_ date: Date, days: Int, now: Date = Date()) -> Bool {
        days > 0 && now.timeIntervalSince(date) > Double(days) * 86_400
    }

    /// Items whose files still exist and are not expired, newest first.
    var recent: [Item] {
        let days = Prefs.shared.keepHistoryDays
        return items.filter { FileManager.default.fileExists(atPath: $0.path) && !History.isExpired($0.date, days: days) }
    }

    /// Forgets expired items and deletes their private copies.
    func pruneExpired() {
        let days = Prefs.shared.keepHistoryDays
        let old = items.filter { History.isExpired($0.date, days: days) }
        guard !old.isEmpty else { return }
        for item in old where item.path.hasPrefix(History.privateFolder.path) {
            try? FileManager.default.removeItem(at: item.url)
        }
        items.removeAll { item in old.contains(item) }
        persist()
    }

    func add(_ url: URL, video: Bool, date: Date = Date()) {
        items.removeAll { $0.path == url.path }
        items.insert(Item(path: url.path, date: date, video: video), at: 0)
        // Files in the private folder belong to history; drop the ones that fall off the list.
        for old in items.dropFirst(History.limit) where old.path.hasPrefix(History.privateFolder.path) {
            try? FileManager.default.removeItem(at: old.url)
        }
        items = Array(items.prefix(History.limit))
        persist()
    }

    func clear() {
        for item in items where item.path.hasPrefix(History.privateFolder.path) {
            try? FileManager.default.removeItem(at: item.url)
        }
        items = []
        persist()
    }

    /// Moves the files to the Trash and forgets them.
    func trash(_ list: [Item]) {
        for item in list {
            do { try FileManager.default.trashItem(at: item.url, resultingItemURL: nil) }
            catch { Toast.show("Can't delete \(item.url.lastPathComponent)") }
        }
        items.removeAll { item in list.contains(item) }
        persist()
    }

    private func persist() {
        UserDefaults.standard.set(try? JSONEncoder().encode(items), forKey: key)
        NotificationCenter.default.post(name: History.didChange, object: nil)
    }

    /// Opens an item again in a Quick Access card.
    static func reopen(_ item: Item) {
        if item.video {
            Task { @MainActor in
                guard let poster = await VideoTools.thumbnail(item.url) else { NSWorkspace.shared.open(item.url); return }
                QuickAccess.shared.showVideo(item.url, poster: Shot(image: poster, scale: 2))
            }
            return
        }
        guard let src = CGImageSourceCreateWithURL(item.url as CFURL, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return }
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
        let dpi = props?[kCGImagePropertyDPIWidth] as? CGFloat ?? 144
        QuickAccess.shared.show(Shot(image: img, scale: max(1, (dpi / 72).rounded())), file: item.url)
    }

    /// Small square thumbnail for the menu.
    static func thumbnail(_ item: Item, size: CGFloat = 36) -> NSImage? {
        if item.video { return NSImage(systemSymbolName: "film", accessibilityDescription: nil) }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                     kCGImageSourceThumbnailMaxPixelSize: size * 2,
                                     kCGImageSourceCreateThumbnailWithTransform: true]
        guard let src = CGImageSourceCreateWithURL(item.url as CFURL, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        let w = CGFloat(cg.width), h = CGFloat(cg.height), k = size / max(w, h)
        return NSImage(cgImage: cg, size: NSSize(width: w * k * 1, height: h * k * 1))
    }
}

/// Which editor opens a file that Finder hands to MakeShot.
enum OpenWith {
    enum Kind { case image, video }

    static func kind(of type: UTType?) -> Kind? {
        guard let type else { return nil }
        if type.conforms(to: .movie) { return .video }
        if type.conforms(to: .image) { return .image }
        return nil
    }
}
