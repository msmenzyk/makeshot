import AppKit
import UniformTypeIdentifiers

// Settings added for CleanShot X parity (issue 92). Kept in one file so other branches
// that edit Prefs.swift do not collide with it.

/// File formats for saved screenshots. WebP is not offered: macOS ImageIO can read it but not write it.
enum ImageFormat: String, CaseIterable {
    case png, jpg, heic

    var title: String {
        switch self {
        case .png: "PNG"
        case .jpg: "JPEG"
        case .heic: "HEIC"
        }
    }

    var utType: UTType {
        switch self {
        case .png: .png
        case .jpg: .jpeg
        case .heic: .heic
        }
    }

    /// Format for a file name extension. Unknown extensions fall back to PNG.
    static func from(extension ext: String) -> ImageFormat {
        switch ext.lowercased() {
        case "jpg", "jpeg": .jpg
        case "heic", "heif": .heic
        default: .png
        }
    }
}

/// What "copy to clipboard" puts on the pasteboard when a file exists.
enum CopyMode: String, CaseIterable {
    case fileAndImage, imageOnly, fileOnly

    var title: String {
        switch self {
        case .fileAndImage: "File and image"
        case .imageOnly: "Image only"
        case .fileOnly: "File only"
        }
    }

    /// Which items to write. Without a file there is only the image to offer.
    func items(hasFile: Bool) -> (image: Bool, file: Bool) {
        guard hasFile else { return (true, false) }
        switch self {
        case .fileAndImage: return (true, true)
        case .imageOnly: return (true, false)
        case .fileOnly: return (false, true)
        }
    }
}

enum ShutterSound: String, CaseIterable {
    case grab, pop, tink, glass, hero, none

    var title: String { self == .grab ? "Default" : rawValue.capitalized }

    /// Name of the sound to play, or nil for silence.
    var soundName: String? {
        switch self {
        case .grab: "Grab"
        case .none: nil
        default: rawValue.capitalized
        }
    }
}

enum AutoCloseAction: String, CaseIterable {
    case close, saveAndClose
    var title: String { self == .close ? "Close" : "Save and close" }
}

/// The part of a recording area that is remembered between recordings.
struct RememberedArea: Codable, Equatable {
    var display: UInt32
    var rect: CGRect

    /// The area cut to a screen of `size`, or nil when too little of it is left to record.
    func clamped(to size: CGSize) -> CGRect? {
        let r = rect.intersection(CGRect(origin: .zero, size: size))
        return r.isNull || r.width < 8 || r.height < 8 ? nil : r
    }
}

/// Look of the click highlight and the key display in recordings.
struct OverlayLook: Equatable {
    var color: NSColor = .systemYellow
    var haloRadius: CGFloat = 22
    var rippleRadius: CGFloat = 26
    var keysScale: CGFloat = 1
    var keysAtTop = false

    static func colour(named name: String) -> NSColor {
        switch name {
        case "red": .systemRed
        case "blue": .systemBlue
        case "green": .systemGreen
        default: .systemYellow
        }
    }

    static func radiusScale(named size: String) -> CGFloat {
        switch size {
        case "small": 0.7
        case "large": 1.5
        default: 1
        }
    }

    init() {}

    init(color name: String, size: String, keysScale: Double, keysPosition: String) {
        color = OverlayLook.colour(named: name)
        let k = OverlayLook.radiusScale(named: size)
        haloRadius = 22 * k
        rippleRadius = 26 * k
        self.keysScale = CGFloat(min(2, max(0.6, keysScale)))
        keysAtTop = keysPosition == "top"
    }
}

/// How a GIF is made from a recording.
struct GifSettings: Equatable {
    var fps = 15
    /// Widest frame in pixels; 0 keeps the video size.
    var maxWidth = 800
    /// Drops frames that repeat the one before and shows the first longer.
    var optimize = true
    /// 0.1 to 1. Lower values shrink the frames, so the file gets smaller.
    var quality = 0.8

    /// Width of the GIF frames for a video `sourceWidth` pixels wide. Never upscales.
    func targetWidth(sourceWidth: CGFloat) -> CGFloat {
        let q = CGFloat(min(1, max(0.1, quality)))
        let base = maxWidth > 0 ? min(CGFloat(maxWidth), sourceWidth) : sourceWidth
        return max(16, (base * (0.5 + 0.5 * q)).rounded())
    }

    /// Groups equal neighbours: returns the index of each kept frame and how many frames it stands for.
    static func mergeRuns(_ hashes: [Int]) -> [(index: Int, count: Int)] {
        var runs: [(index: Int, count: Int)] = []
        for (i, h) in hashes.enumerated() {
            if let last = runs.last, hashes[last.index] == h {
                runs[runs.count - 1].count += 1
            } else {
                runs.append((i, 1))
            }
        }
        return runs
    }
}

/// Compares "v0.1.3" style versions, for the update check.
enum UpdateCheck {
    static let latestURL = URL(string: "https://api.github.com/repos/msmenzyk/makeshot/releases/latest")!
    static let releasesPage = URL(string: "https://github.com/msmenzyk/makeshot/releases/latest")!

    static func parts(_ version: String) -> [Int] {
        var v = version.trimmingCharacters(in: .whitespaces)
        if v.hasPrefix("v") || v.hasPrefix("V") { v.removeFirst() }
        v = String(v.prefix { $0.isNumber || $0 == "." })
        return v.split(separator: ".").map { Int($0) ?? 0 }
    }

    static func isNewer(_ latest: String, than current: String) -> Bool {
        let a = parts(latest), b = parts(current)
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    struct Release: Decodable {
        let tag_name: String
        let html_url: String
    }

    enum Result: Equatable {
        case newer(version: String, url: URL)
        case upToDate
        case failed(String)
    }

    static func decide(_ data: Data, current: String) -> Result {
        guard let release = try? JSONDecoder().decode(Release.self, from: data) else {
            return .failed("Unexpected answer from GitHub")
        }
        guard isNewer(release.tag_name, than: current) else { return .upToDate }
        return .newer(version: release.tag_name, url: URL(string: release.html_url) ?? releasesPage)
    }

    static func check(current: String) async -> Result {
        var request = URLRequest(url: latestURL, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                return .failed("GitHub answered \(http.statusCode)")
            }
            return decide(data, current: current)
        } catch let error as URLError {
            return .failed(error.localizedDescription)
        } catch {
            return .failed("Check failed")
        }
    }
}

extension Prefs {
    // MARK: Defaults

    func registerExtraDefaults() {
        d.register(defaults: [
            "showMenuBarIcon": true, "shutterSound": ShutterSound.grab.rawValue,
            "afterAnnotate": false, "afterPin": false,
            "recQuickAccess": true, "recCopy": false, "recSave": true, "recOpenEditor": false,
            "qaAutoCloseAction": AutoCloseAction.close.rawValue,
            "convertToSRGB": false, "selfTimerSeconds": 5,
            "recShowControls": true, "recRememberSelection": false,
            "clickColor": "yellow", "clickSize": "medium", "keysPosition": "bottom", "keysScale": 1.0,
            "gifFPS": 15, "gifMaxWidth": 800, "gifOptimize": true, "gifQuality": 0.8,
            "annotateSmooth": true, "annotateRememberBackground": false, "annotateBackgroundOpen": false,
            "annotateShadow": true, "showDockIcon": false,
            "copyMode": CopyMode.fileAndImage.rawValue, "keepHistoryDays": 0, "ocrLanguage": "auto",
            "allInOneRemember": false, "allInOneLast": "",
            "autoUpdateCheck": true, "hiddenIconInformed": false,
        ])
    }

    // MARK: General

    var showMenuBarIcon: Bool { get { d.bool(forKey: "showMenuBarIcon") } set { set(newValue, "showMenuBarIcon") } }
    var shutterSound: ShutterSound {
        get { ShutterSound(rawValue: d.string(forKey: "shutterSound") ?? "") ?? .grab }
        set { set(newValue.rawValue, "shutterSound") }
    }
    var afterAnnotate: Bool { get { d.bool(forKey: "afterAnnotate") } set { set(newValue, "afterAnnotate") } }
    var afterPin: Bool { get { d.bool(forKey: "afterPin") } set { set(newValue, "afterPin") } }
    var recQuickAccess: Bool { get { d.bool(forKey: "recQuickAccess") } set { set(newValue, "recQuickAccess") } }
    var recCopy: Bool { get { d.bool(forKey: "recCopy") } set { set(newValue, "recCopy") } }
    var recSave: Bool { get { d.bool(forKey: "recSave") } set { set(newValue, "recSave") } }
    var recOpenEditor: Bool { get { d.bool(forKey: "recOpenEditor") } set { set(newValue, "recOpenEditor") } }

    // MARK: Quick Access

    var qaAutoCloseAction: AutoCloseAction {
        get { AutoCloseAction(rawValue: d.string(forKey: "qaAutoCloseAction") ?? "") ?? .close }
        set { set(newValue.rawValue, "qaAutoCloseAction") }
    }

    // MARK: Screenshots

    var imageFormat: ImageFormat {
        get { ImageFormat(rawValue: format) ?? .png }
        set { format = newValue.rawValue }
    }
    var convertToSRGB: Bool { get { d.bool(forKey: "convertToSRGB") } set { set(newValue, "convertToSRGB") } }
    var selfTimerSeconds: Int { get { d.integer(forKey: "selfTimerSeconds") } set { set(newValue, "selfTimerSeconds") } }

    // MARK: Recording

    var recShowControls: Bool { get { d.bool(forKey: "recShowControls") } set { set(newValue, "recShowControls") } }
    var recRememberSelection: Bool { get { d.bool(forKey: "recRememberSelection") } set { set(newValue, "recRememberSelection") } }
    var clickColor: String { get { d.string(forKey: "clickColor") ?? "yellow" } set { set(newValue, "clickColor") } }
    var clickSize: String { get { d.string(forKey: "clickSize") ?? "medium" } set { set(newValue, "clickSize") } }
    var keysPosition: String { get { d.string(forKey: "keysPosition") ?? "bottom" } set { set(newValue, "keysPosition") } }
    var keysScale: Double { get { d.double(forKey: "keysScale") } set { set(newValue, "keysScale") } }
    var overlayLook: OverlayLook { OverlayLook(color: clickColor, size: clickSize, keysScale: keysScale, keysPosition: keysPosition) }

    var gifSettings: GifSettings {
        get {
            GifSettings(fps: d.integer(forKey: "gifFPS"), maxWidth: d.integer(forKey: "gifMaxWidth"),
                        optimize: d.bool(forKey: "gifOptimize"), quality: d.double(forKey: "gifQuality"))
        }
        set {
            set(newValue.fps, "gifFPS")
            set(newValue.maxWidth, "gifMaxWidth")
            set(newValue.optimize, "gifOptimize")
            set(newValue.quality, "gifQuality")
        }
    }

    private static let areaKey = "recLastArea"

    var rememberedArea: RememberedArea? {
        get { d.data(forKey: Prefs.areaKey).flatMap { try? JSONDecoder().decode(RememberedArea.self, from: $0) } }
        set { d.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: Prefs.areaKey) }
    }

    /// Where a new recording is written. With saving off it goes to the private history folder
    /// (when history is on) or the temporary folder, so the Save option really means "keep in the folder".
    func recordingURL() -> URL {
        let name = fileName(retina: false, ext: "mp4")
        if recSave { return Output.uniqueURL(Output.folder.appendingPathComponent(name)) }
        if keepHistory, let url = History.privateFileURL(for: name) { return url }
        return Output.uniqueURL(FileManager.default.temporaryDirectory.appendingPathComponent(name))
    }

    // MARK: Annotate

    var annotateSmooth: Bool { get { d.bool(forKey: "annotateSmooth") } set { set(newValue, "annotateSmooth") } }
    var annotateRememberBackground: Bool {
        get { d.bool(forKey: "annotateRememberBackground") } set { set(newValue, "annotateRememberBackground") }
    }
    var annotateBackgroundOpen: Bool { get { d.bool(forKey: "annotateBackgroundOpen") } set { set(newValue, "annotateBackgroundOpen") } }
    var annotateShadow: Bool { get { d.bool(forKey: "annotateShadow") } set { set(newValue, "annotateShadow") } }
    var showDockIcon: Bool { get { d.bool(forKey: "showDockIcon") } set { set(newValue, "showDockIcon") } }

    // MARK: Advanced

    var copyMode: CopyMode {
        get { CopyMode(rawValue: d.string(forKey: "copyMode") ?? "") ?? .fileAndImage }
        set { set(newValue.rawValue, "copyMode") }
    }
    /// Days a capture stays in the Recent Captures menu; 0 keeps them until the list is full.
    var keepHistoryDays: Int { get { d.integer(forKey: "keepHistoryDays") } set { set(newValue, "keepHistoryDays") } }
    var ocrLanguage: String { get { d.string(forKey: "ocrLanguage") ?? "auto" } set { set(newValue, "ocrLanguage") } }
    var allInOneRemember: Bool { get { d.bool(forKey: "allInOneRemember") } set { set(newValue, "allInOneRemember") } }
    var allInOneLast: String { get { d.string(forKey: "allInOneLast") ?? "" } set { set(newValue, "allInOneLast") } }

    // MARK: About

    var autoUpdateCheck: Bool { get { d.bool(forKey: "autoUpdateCheck") } set { set(newValue, "autoUpdateCheck") } }
    var lastUpdateCheck: Date? { get { d.object(forKey: "lastUpdateCheck") as? Date } set { set(newValue, "lastUpdateCheck") } }
    var lastUpdateNotified: String { get { d.string(forKey: "lastUpdateNotified") ?? "" } set { set(newValue, "lastUpdateNotified") } }
    var hiddenIconInformed: Bool { get { d.bool(forKey: "hiddenIconInformed") } set { set(newValue, "hiddenIconInformed") } }

    /// Settings that remember "do not ask again" answers; Reset All Warning Dialogs clears them.
    static let warningKeys = ["urlSchemeDecided", "hiddenIconInformed"]

    func resetWarningDialogs() {
        for key in Prefs.warningKeys { set(false, key) }
        // A link decision made earlier no longer counts: the next makeshot:// link asks again.
        set(false, "urlSchemeAllowed")
    }

    // MARK: Import from CleanShot X (settings added for parity)

    /// Reads the CleanShot X values that match the settings above. Returns the names of what was imported.
    /// Key names come from the CleanShot X binary and are not all verified on a Mac that uses them.
    func importExtraFromCleanShot(_ cs: UserDefaults) -> [String] {
        var done: [String] = []
        func bool(_ key: String) -> Bool? { cs.object(forKey: key) == nil ? nil : cs.bool(forKey: key) }
        func int(_ key: String) -> Int? { (cs.object(forKey: key) as? NSNumber)?.intValue }
        func double(_ key: String) -> Double? { (cs.object(forKey: key) as? NSNumber)?.doubleValue }

        if let v = bool("showMenuBarIcon") { showMenuBarIcon = v } else if let v = bool("hideMenuBarIcon") { showMenuBarIcon = !v }
        if let v = int("screenshotSound") { shutterSound = CleanShotMap.sound(v); done.append("sound") }
        if let codes = cs.array(forKey: "afterScreenshotActions") as? [Int] {
            afterAnnotate = codes.contains(3)
            afterPin = codes.contains(4)
        }
        if let codes = cs.array(forKey: "afterVideoActions") as? [Int] {
            recQuickAccess = codes.contains(0)
            recCopy = codes.contains(1)
            recSave = codes.contains(2)
            recOpenEditor = codes.contains(3)
            done.append("recording actions")
        }
        if let mode = int("popupAutoCloseMode") {
            let (seconds, action) = CleanShotMap.autoClose(mode: mode, interval: int("popupAutoCloseInterval") ?? 10)
            qaAutoClose = seconds
            if let action { qaAutoCloseAction = action }
            done.append("auto-close")
        }
        if let f = cs.string(forKey: "screenshotFormat"), let fmt = CleanShotMap.format(f) { imageFormat = fmt }
        if let v = bool("convertTosRGB") { convertToSRGB = v; done.append("sRGB") }
        if let v = bool("captureCursor") { captureCursor = v }
        if let v = bool("highlightClicks") { recordHighlightClicks = v }
        if let v = bool("showKeystrokes") { recordShowKeystrokes = v }
        if let v = bool("keystrokesDisplayAll") { recordShowAllKeys = v }
        if let v = int("gifFPS") { var g = gifSettings; g.fps = CleanShotMap.gifFPS(v); gifSettings = g; done.append("GIF") }
        if let v = int("gifMaxSize") { var g = gifSettings; g.maxWidth = max(0, v); gifSettings = g }
        if let v = double("gifQuality") { var g = gifSettings; g.quality = CleanShotMap.quality(v); gifSettings = g }
        if let v = bool("gifsicleOptimize") { var g = gifSettings; g.optimize = v; gifSettings = g }
        if let v = bool("annotateDrawShadow") { annotateShadow = v }
        if let v = bool("annotateRestoreBackgroundToolOpenState") { annotateRememberBackground = v }
        if let v = int("copyToClipboardPriority") { copyMode = CleanShotMap.copyMode(v); done.append("clipboard mode") }
        if let v = bool("textRecognitionKeepLineBreaks") { ocrKeepLineBreaks = v }
        if let v = bool("ocrDetectURLs") { ocrDetectLinks = v }
        if let lang = cs.string(forKey: "textRecognitionPrimaryLanguage") { ocrLanguage = CleanShotMap.ocrLanguage(lang) }
        if let v = bool("floatingOverlayRoundCorners") { pinRounded = v }
        if let v = bool("floatingOverlayDropShadow") { pinShadow = v }
        if let v = bool("floatingOverlayShowBorder") { pinBorder = v }
        // Only a "no" carries over. MakeShot asks for its own consent before it accepts links.
        if bool("allowURLSchemesAPI") == false { urlSchemeAllowed = false }
        if let v = bool("automaticallyCheckForUpdates") { autoUpdateCheck = v }
        return done
    }
}

/// Value translation from CleanShot X to MakeShot. Pure, so it can be tested without any defaults.
enum CleanShotMap {
    static let autoCloseSeconds = [10, 30, 60, 120, 300]

    static func sound(_ n: Int) -> ShutterSound {
        switch n {
        case 1: .pop
        case 2: .tink
        case 3: .glass
        case -1: .none
        default: .grab
        }
    }

    /// Mode 0 is off, 1 closes the card, 2 saves it first. The interval snaps to the nearest choice.
    static func autoClose(mode: Int, interval: Int) -> (seconds: Int, action: AutoCloseAction?) {
        guard mode > 0 else { return (0, nil) }
        let nearest = autoCloseSeconds.min { abs($0 - interval) < abs($1 - interval) } ?? 10
        return (nearest, mode == 2 ? .saveAndClose : .close)
    }

    static func format(_ s: String) -> ImageFormat? {
        switch s.lowercased() {
        case "png": .png
        case "jpg", "jpeg": .jpg
        case "heic", "heif": .heic
        default: nil
        }
    }

    static func gifFPS(_ n: Int) -> Int { [5, 10, 15, 20, 25, 30].min { abs($0 - n) < abs($1 - n) } ?? 15 }

    /// CleanShot may store quality as 0...1 or as a percentage.
    static func quality(_ v: Double) -> Double { min(1, max(0.1, v > 1 ? v / 100 : v)) }

    static func copyMode(_ n: Int) -> CopyMode {
        switch n {
        case 1: .imageOnly
        case 2: .fileOnly
        default: .fileAndImage
        }
    }

    static func ocrLanguage(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespaces)
        return t.isEmpty || t.lowercased() == "auto" || t.lowercased() == "automatic" ? "auto" : t
    }
}
