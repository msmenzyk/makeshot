import AppKit
import Carbon.HIToolbox

struct KeyCombo: Codable, Equatable {
    var key: Int
    var mods: Int // Carbon modifier mask (cmdKey, shiftKey, optionKey, controlKey)

    var label: String {
        var s = ""
        if mods & controlKey != 0 { s += "⌃" }
        if mods & optionKey != 0 { s += "⌥" }
        if mods & shiftKey != 0 { s += "⇧" }
        if mods & cmdKey != 0 { s += "⌘" }
        return s + KeyCombo.keyName(key)
    }

    static func keyName(_ code: Int) -> String {
        let special: [Int: String] = [kVK_Space: "Space", kVK_Return: "↩", kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3",
                                      kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8"]
        if let s = special[code] { return s }
        let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource().takeRetainedValue()
        guard let ptr = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return "?" }
        let data = Unmanaged<CFData>.fromOpaque(ptr).takeUnretainedValue() as Data
        var dead: UInt32 = 0
        var chars = [UniChar](repeating: 0, count: 4)
        var len = 0
        data.withUnsafeBytes { raw in
            let layout = raw.bindMemory(to: UCKeyboardLayout.self).baseAddress!
            UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                           OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 4, &len, &chars)
        }
        return String(utf16CodeUnits: chars, count: len).uppercased()
    }

    static func carbonMods(_ flags: NSEvent.ModifierFlags) -> Int {
        var m = 0
        if flags.contains(.command) { m |= cmdKey }
        if flags.contains(.shift) { m |= shiftKey }
        if flags.contains(.option) { m |= optionKey }
        if flags.contains(.control) { m |= controlKey }
        return m
    }

    var cocoaMods: NSEvent.ModifierFlags {
        var f: NSEvent.ModifierFlags = []
        if mods & cmdKey != 0 { f.insert(.command) }
        if mods & shiftKey != 0 { f.insert(.shift) }
        if mods & optionKey != 0 { f.insert(.option) }
        if mods & controlKey != 0 { f.insert(.control) }
        return f
    }
}

enum HotKeyAction: String, CaseIterable, Identifiable {
    case area, window, fullscreen, ocr, record, previousArea, timer, allInOne, agent, scrolling, multiArea
    case qaSaveAll, qaCloseAll, qaToggle
    case restoreLast, openHistory, togglePins, closePins, pinLast, pinImage, copyArea, saveArea, annotateArea, pinArea
    var id: String { rawValue }

    /// Extra actions: no default key, and they sit in the "More Actions" menu.
    var isExtra: Bool {
        switch self {
        case .restoreLast, .openHistory, .togglePins, .closePins, .pinLast, .pinImage,
             .copyArea, .saveArea, .annotateArea, .pinArea, .qaSaveAll, .qaCloseAll, .qaToggle: true
        default: false
        }
    }

    var title: String {
        switch self {
        case .area: "Capture Area"
        case .window: "Capture Window"
        case .fullscreen: "Capture Full Screen"
        case .ocr: "Capture Text (OCR)"
        case .record: "Record Screen"
        case .previousArea: "Capture Previous Area"
        case .timer: "Self-Timer Capture"
        case .allInOne: "All-In-One"
        case .agent: "Capture for Agent (copy path)"
        case .scrolling: "Scrolling Capture"
        case .multiArea: "Capture Multiple Areas"
        case .qaSaveAll: "Save All Overlays"
        case .qaCloseAll: "Close All Overlays"
        case .qaToggle: "Hide or Show Overlays"
        case .restoreLast: "Restore Last Capture"
        case .openHistory: "Open Capture History"
        case .togglePins: "Toggle Pins Visibility"
        case .closePins: "Close All Pins"
        case .pinLast: "Pin Last Screenshot"
        case .pinImage: "Choose and Pin an Image…"
        case .copyArea: "Capture Area & Copy to Clipboard"
        case .saveArea: "Capture Area & Save"
        case .annotateArea: "Capture Area & Annotate"
        case .pinArea: "Capture Area & Pin"
        }
    }

    var symbol: String {
        switch self {
        case .area: "rectangle.dashed"
        case .window: "macwindow"
        case .fullscreen: "display"
        case .ocr: "text.viewfinder"
        case .record: "record.circle"
        case .previousArea: "arrow.counterclockwise.square"
        case .timer: "timer"
        case .allInOne: "square.grid.2x2"
        case .agent: "terminal"
        case .scrolling: "arrow.up.and.down.text.horizontal"
        case .multiArea: "rectangle.3.group"
        case .qaSaveAll: "square.and.arrow.down.on.square"
        case .qaCloseAll: "xmark.square"
        case .qaToggle: "eye.slash"
        case .restoreLast: "arrow.uturn.backward.square"
        case .openHistory: "clock.arrow.circlepath"
        case .togglePins: "eye"
        case .closePins: "pin.slash"
        case .pinLast: "pin"
        case .pinImage: "photo.badge.plus"
        case .copyArea: "doc.on.clipboard"
        case .saveArea: "square.and.arrow.down"
        case .annotateArea: "pencil.tip.crop.circle"
        case .pinArea: "pin.circle"
        }
    }

    var defaultCombo: KeyCombo? {
        // Same layout as CleanShot X. The macOS screenshot shortcuts must be off for ⇧⌘3 and ⇧⌘4.
        let m = cmdKey | shiftKey
        switch self {
        case .area: return KeyCombo(key: kVK_ANSI_4, mods: m)
        case .window: return KeyCombo(key: kVK_ANSI_W, mods: m)
        case .fullscreen: return KeyCombo(key: kVK_ANSI_3, mods: m)
        case .ocr: return KeyCombo(key: kVK_ANSI_2, mods: m)
        case .record: return KeyCombo(key: kVK_ANSI_5, mods: m)
        case .previousArea: return KeyCombo(key: kVK_ANSI_6, mods: m)
        case .timer, .qaSaveAll, .qaCloseAll, .qaToggle: return nil

        case .restoreLast, .openHistory, .togglePins, .closePins, .pinLast, .pinImage,
             .copyArea, .saveArea, .annotateArea, .pinArea: return nil
        case .allInOne: return KeyCombo(key: kVK_ANSI_1, mods: m)
        case .agent: return KeyCombo(key: kVK_ANSI_A, mods: m)
        case .scrolling: return KeyCombo(key: kVK_ANSI_7, mods: m)
        case .multiArea: return KeyCombo(key: kVK_ANSI_8, mods: m)
        }
    }
}

/// All user settings, stored in UserDefaults (domain dev.mtl.makeshot).
@MainActor
final class Prefs: ObservableObject {
    static let shared = Prefs()
    let d = UserDefaults.standard

    /// Fires after any change, so the app can re-register shortcuts.
    var onChange: (() -> Void)?

    private init() {
        d.register(defaults: [
            "afterQuickAccess": true, "afterCopy": true, "afterSave": true,
            "playSounds": true, "format": "png", "nameTemplate": "MakeShot %y-%m-%d at %H.%M.%S",
            "utcTime": false, "retinaSuffix": false, "askName": false, "windowShadow": false,
            "qaLeft": true, "qaCloseAfterDrag": true, "qaAutoClose": 0, "qaTop": false, "qaActiveScreen": true, "qaScale": 1.0, "qaCloseAfterSend": true,
            "recordCursor": true, "issueModel": "claude-haiku-5-5", "issueRepos": "", "lastIssueRepo": "", "agentAccess": false, "pinRounded": true, "pinBorder": true, "pinShadow": true, "pinOpacity": 1.0, "ocrKeepLineBreaks": true, "ocrDetectLinks": true, "keepHistory": true, "urlSchemeAllowed": false, "urlSchemeDecided": false, "recordSystemAudio": false, "recordMicrophone": false, "recordHighlightClicks": false, "recordShowKeystrokes": false, "recordShowAllKeys": false, "recordCountdown": 3, "captureCursor": false, "hideDesktopIcons": false, "showMagnifier": false, "recordFullResolution": false, "recordFPS": 60,
            "scaleTo1x": false, "shotBorder": false, "shotBackground": false, "shotBackgroundPreset": 0, "showCoordinates": false,
        ])
        d.register(defaults: ["recordMaxResolution": "original", "recordDim": true])
        registerExtraDefaults()
    }

    func set(_ value: Any?, _ key: String) {
        objectWillChange.send()
        d.set(value, forKey: key)
        onChange?()
    }

    var saveFolder: URL {
        get {
            d.string(forKey: "saveFolder").map { URL(fileURLWithPath: $0) }
                ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures/MakeShot")
        }
        set { set(newValue.path, "saveFolder") }
    }

    var afterQuickAccess: Bool { get { d.bool(forKey: "afterQuickAccess") } set { set(newValue, "afterQuickAccess") } }
    var afterCopy: Bool { get { d.bool(forKey: "afterCopy") } set { set(newValue, "afterCopy") } }
    var afterSave: Bool { get { d.bool(forKey: "afterSave") } set { set(newValue, "afterSave") } }
    var playSounds: Bool { get { d.bool(forKey: "playSounds") } set { set(newValue, "playSounds") } }
    var format: String { get { d.string(forKey: "format") ?? "png" } set { set(newValue, "format") } }
    var nameTemplate: String { get { d.string(forKey: "nameTemplate") ?? "" } set { set(newValue, "nameTemplate") } }
    var utcTime: Bool { get { d.bool(forKey: "utcTime") } set { set(newValue, "utcTime") } }
    var retinaSuffix: Bool { get { d.bool(forKey: "retinaSuffix") } set { set(newValue, "retinaSuffix") } }
    /// Ask for a file name after each capture (Enter saves it, Esc keeps the default).
    var askName: Bool { get { d.bool(forKey: "askName") } set { set(newValue, "askName") } }
    var windowShadow: Bool { get { d.bool(forKey: "windowShadow") } set { set(newValue, "windowShadow") } }
    var qaLeft: Bool { get { d.bool(forKey: "qaLeft") } set { set(newValue, "qaLeft") } }
    var qaCloseAfterDrag: Bool { get { d.bool(forKey: "qaCloseAfterDrag") } set { set(newValue, "qaCloseAfterDrag") } }
    /// Leave Finder's desktop icons out of screenshots; the wallpaper stays.
    var hideDesktopIcons: Bool { get { d.bool(forKey: "hideDesktopIcons") } set { set(newValue, "hideDesktopIcons") } }
    var scaleTo1x: Bool { get { d.bool(forKey: "scaleTo1x") } set { set(newValue, "scaleTo1x") } }
    var shotBorder: Bool { get { d.bool(forKey: "shotBorder") } set { set(newValue, "shotBorder") } }
    var shotBackground: Bool { get { d.bool(forKey: "shotBackground") } set { set(newValue, "shotBackground") } }
    var shotBackgroundPreset: Int { get { d.integer(forKey: "shotBackgroundPreset") } set { set(newValue, "shotBackgroundPreset") } }
    var showCoordinates: Bool { get { d.bool(forKey: "showCoordinates") } set { set(newValue, "showCoordinates") } }
    /// Keep the guide lines across the whole screen while dragging, not only before the drag starts.
    var crosshairMode: Bool { get { d.bool(forKey: "crosshairMode") } set { set(newValue, "crosshairMode") } }
    var showMagnifier: Bool { get { d.bool(forKey: "showMagnifier") } set { set(newValue, "showMagnifier") } }
    /// Include the mouse cursor in screenshots (off by default, like CleanShot X).
    var captureCursor: Bool { get { d.bool(forKey: "captureCursor") } set { set(newValue, "captureCursor") } }
    /// Seconds of 3, 2, 1 before a recording starts; 0 starts right away.
    var recordCountdown: Int { get { d.integer(forKey: "recordCountdown") } set { set(newValue, "recordCountdown") } }
    var recordHighlightClicks: Bool { get { d.bool(forKey: "recordHighlightClicks") } set { set(newValue, "recordHighlightClicks") } }
    /// Also show plain letters and digits, not only shortcuts. Off by default: typed text would end up in the video.
    var recordShowAllKeys: Bool { get { d.bool(forKey: "recordShowAllKeys") } set { set(newValue, "recordShowAllKeys") } }
    var recordShowKeystrokes: Bool { get { d.bool(forKey: "recordShowKeystrokes") } set { set(newValue, "recordShowKeystrokes") } }
    var recordSystemAudio: Bool { get { d.bool(forKey: "recordSystemAudio") } set { set(newValue, "recordSystemAudio") } }
    var recordMicrophone: Bool { get { d.bool(forKey: "recordMicrophone") } set { set(newValue, "recordMicrophone") } }
    /// makeshot:// links: asked once, then remembered.
    var urlSchemeAllowed: Bool { get { d.bool(forKey: "urlSchemeAllowed") } set { set(newValue, "urlSchemeAllowed") } }
    var urlSchemeDecided: Bool { get { d.bool(forKey: "urlSchemeDecided") } set { set(newValue, "urlSchemeDecided") } }
    /// Keep recent captures for the Recent Captures menu. With "Save to folder" off this writes a private copy.
    var keepHistory: Bool { get { d.bool(forKey: "keepHistory") } set { set(newValue, "keepHistory") } }
    var ocrKeepLineBreaks: Bool { get { d.bool(forKey: "ocrKeepLineBreaks") } set { set(newValue, "ocrKeepLineBreaks") } }
    var ocrDetectLinks: Bool { get { d.bool(forKey: "ocrDetectLinks") } set { set(newValue, "ocrDetectLinks") } }
    // Pinned screenshots, same defaults as CleanShot X (rounded, border, shadow).
    var pinRounded: Bool { get { d.bool(forKey: "pinRounded") } set { set(newValue, "pinRounded") } }
    var pinBorder: Bool { get { d.bool(forKey: "pinBorder") } set { set(newValue, "pinBorder") } }
    var pinShadow: Bool { get { d.bool(forKey: "pinShadow") } set { set(newValue, "pinShadow") } }
    var pinOpacity: Double { get { d.double(forKey: "pinOpacity") } set { set(newValue, "pinOpacity") } }
    /// Lets `MakeShot --mcp` (Claude Code, Codex) take screenshots through the app. Off by default.
    var agentAccess: Bool { get { d.bool(forKey: "agentAccess") } set { set(newValue, "agentAccess") } }
    /// Screenshot to GitHub issue: model, recent repos (owner/repo, newest first) and the last one used.
    var issueModel: String { get { d.string(forKey: "issueModel") ?? "claude-haiku-5-5" } set { set(newValue, "issueModel") } }
    var issueRepos: String { get { d.string(forKey: "issueRepos") ?? "" } set { set(newValue, "issueRepos") } }
    var lastIssueRepo: String { get { d.string(forKey: "lastIssueRepo") ?? "" } set { set(newValue, "lastIssueRepo") } }
    var issueRepoList: [String] {
        issueRepos.split(whereSeparator: { $0 == "," || $0 == "\n" || $0 == " " }).map(String.init).filter { $0.contains("/") }
    }
    func rememberIssueRepo(_ repo: String) {
        lastIssueRepo = repo
        issueRepos = ([repo] + issueRepoList.filter { $0 != repo }).prefix(10).joined(separator: ", ")
    }
    // Annotate editor (CleanShot X parity).
    var annotateAutoExpand: Bool { get { d.bool(forKey: "annotateAutoExpand") } set { set(newValue, "annotateAutoExpand") } }
    var annotateAlwaysOnTop: Bool { get { d.bool(forKey: "annotateAlwaysOnTop") } set { set(newValue, "annotateAlwaysOnTop") } }
    var annotateInverseArrow: Bool { get { d.bool(forKey: "annotateInverseArrow") } set { set(newValue, "annotateInverseArrow") } }
    var annotateColorNames: Bool { get { d.bool(forKey: "annotateColorNames") } set { set(newValue, "annotateColorNames") } }
    var recordCursor: Bool { get { d.bool(forKey: "recordCursor") } set { set(newValue, "recordCursor") } }
    /// Retina resolution makes files about four times bigger; off matches CleanShot's "downscale" default.
    var recordFullResolution: Bool { get { d.bool(forKey: "recordFullResolution") } set { set(newValue, "recordFullResolution") } }
    /// "original", "4k", "1080p" or "720p". See `RecordingSize`.
    var recordMaxResolution: String { get { d.string(forKey: "recordMaxResolution") ?? "original" } set { set(newValue, "recordMaxResolution") } }
    /// Mic and Mac sound stay as two tracks in the MP4 instead of being mixed into one.
    var recordSeparateTracks: Bool { get { d.bool(forKey: "recordSeparateTracks") } set { set(newValue, "recordSeparateTracks") } }
    var recordMono: Bool { get { d.bool(forKey: "recordMono") } set { set(newValue, "recordMono") } }
    var recordCamera: Bool { get { d.bool(forKey: "recordCamera") } set { set(newValue, "recordCamera") } }
    /// Dim the screen outside the recorded area.
    var recordDim: Bool { get { d.bool(forKey: "recordDim") } set { set(newValue, "recordDim") } }
    var recordFPS: Int { get { d.integer(forKey: "recordFPS") } set { set(newValue, "recordFPS") } }

    var qaTop: Bool { get { d.bool(forKey: "qaTop") } set { set(newValue, "qaTop") } }
    /// Show the cards on the screen where the cursor is, not always on the main screen.
    var qaActiveScreen: Bool { get { d.bool(forKey: "qaActiveScreen") } set { set(newValue, "qaActiveScreen") } }
    /// Card size factor, 1.0 is the default width.
    var qaScale: Double { get { QuickAccessLayout.clampedScale(d.double(forKey: "qaScale")) } set { set(newValue, "qaScale") } }
    var qaCloseAfterSend: Bool { get { d.bool(forKey: "qaCloseAfterSend") } set { set(newValue, "qaCloseAfterSend") } }
    /// Seconds before a Quick Access card closes by itself; 0 means never.
    var qaAutoClose: Int { get { d.integer(forKey: "qaAutoClose") } set { set(newValue, "qaAutoClose") } }

    func combo(_ a: HotKeyAction) -> KeyCombo? {
        guard let data = d.data(forKey: "hotkey.\(a.rawValue)") else { return a.defaultCombo }
        // An empty blob means the user cleared the shortcut.
        return data.isEmpty ? nil : try? JSONDecoder().decode(KeyCombo.self, from: data)
    }

    func setCombo(_ c: KeyCombo?, for a: HotKeyAction) {
        set(c.flatMap { try? JSONEncoder().encode($0) } ?? Data(), "hotkey.\(a.rawValue)")
    }

    /// File name from the template. Tokens: %y year, %m month, %d day, %H hour, %M minute, %S second.
    func fileName(date: Date = Date(), retina: Bool, ext: String? = nil, app: String? = nil, title: String? = nil, counter: Int? = nil) -> String {
        var cal = Calendar(identifier: .gregorian)
        if utcTime { cal.timeZone = TimeZone(identifier: "UTC")! }
        let c = cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        func two(_ n: Int?) -> String { String(format: "%02d", n ?? 0) }
        var name = nameTemplate.isEmpty ? "MakeShot %y%m%d%H%M%S" : nameTemplate
        let tokens = ["%y": String(c.year ?? 0), "%m": two(c.month), "%d": two(c.day),
                      "%H": two(c.hour), "%M": two(c.minute), "%S": two(c.second)]
        for (k, v) in tokens { name = name.replacingOccurrences(of: k, with: v) }
        name = NameTokens.expand(name, app: app, title: title, counter: counter ?? nameCounterStart)
        name = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: ".")
        return name + (retina && retinaSuffix ? "@2x" : "") + "." + (ext ?? imageFormat.rawValue)
    }

    // MARK: Import from CleanShot X

    static let cleanShotDomain = "pl.maketheweb.cleanshotx"
    static var cleanShotInstalled: Bool { UserDefaults(suiteName: cleanShotDomain)?.object(forKey: "exportPath") != nil }

    /// Copies the matching CleanShot X settings. Returns a short summary of what changed.
    @discardableResult
    func importFromCleanShot(includeShortcuts: Bool) -> [String] {
        guard let cs = UserDefaults(suiteName: Prefs.cleanShotDomain) else { return [] }
        var done: [String] = []
        if let path = cs.string(forKey: "exportPath") { saveFolder = URL(fileURLWithPath: path); done.append("folder") }
        if let parts = cs.array(forKey: "mediaNameTemplate") as? [String] { nameTemplate = parts.joined(); done.append("file name") }
        if cs.object(forKey: "useUTCTimezoneInFilename") != nil { utcTime = cs.bool(forKey: "useUTCTimezoneInFilename") }
        if cs.object(forKey: "add2xRetinaSuffix") != nil { retinaSuffix = cs.bool(forKey: "add2xRetinaSuffix") }
        if cs.object(forKey: "playSounds") != nil { playSounds = cs.bool(forKey: "playSounds"); done.append("sounds") }
        if cs.object(forKey: "popupOnLeftEdge") != nil { qaLeft = cs.bool(forKey: "popupOnLeftEdge") }
        if cs.object(forKey: "deletePopupAfterDragging") != nil { qaCloseAfterDrag = cs.bool(forKey: "deletePopupAfterDragging") }
        if cs.object(forKey: "recordComputerAudio") != nil { recordSystemAudio = cs.bool(forKey: "recordComputerAudio") }
        if cs.object(forKey: "captureWithoutDesktopIcons") != nil { hideDesktopIcons = cs.bool(forKey: "captureWithoutDesktopIcons") }
        if cs.object(forKey: "showCursorOnRecordings") != nil { recordCursor = cs.bool(forKey: "showCursorOnRecordings") }
        if cs.object(forKey: "downscaleRetinaVideos") != nil { recordFullResolution = !cs.bool(forKey: "downscaleRetinaVideos") }
        // CleanShot after-capture actions: 0 show Quick Access, 1 copy, 2 save.
        if let actions = cs.array(forKey: "afterScreenshotActions") as? [Int] {
            afterQuickAccess = actions.contains(0)
            afterCopy = actions.contains(1)
            afterSave = actions.contains(2)
            done.append("after-capture actions")
        }
        done += importExtraFromCleanShot(cs)
        if includeShortcuts {
            let map: [(String, HotKeyAction)] = [("LAVAtakeArea", .area), ("LAVAtakeWindow", .window),
                                                 ("LAVAtakeFullscreen", .fullscreen), ("LAVAtakeOCR", .ocr)]
            for (key, action) in map {
                guard let data = cs.data(forKey: key),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Int],
                      let k = obj["carbonKey"], let m = obj["carbonModifiers"] else { continue }
                setCombo(KeyCombo(key: k, mods: m), for: action)
            }
            done.append("shortcuts")
        }
        return done
    }
}
