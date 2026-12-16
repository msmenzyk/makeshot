import AppKit

/// makeshot:// links for scripts, Raycast, Shortcuts and agents.
/// Examples: makeshot://capture-area, makeshot://record, makeshot://annotate?path=/tmp/a.png
@MainActor
enum URLCommands {
    static let scheme = "makeshot"

    enum Command: Equatable {
        case action(HotKeyAction)
        case annotate(URL)
        case editVideo(URL)
        case settings
    }

    /// Parses a link without running it, so it can be tested.
    static func parse(_ url: URL) -> Command? {
        guard url.scheme?.lowercased() == scheme else { return nil }
        // Read the command from the text after "makeshot:", so "makeshot://x" and "makeshot:x" both work
        // the same on every macOS version (Foundation parses links without "//" differently across releases).
        var rest = url.absoluteString.dropFirst(scheme.count + 1)
        while rest.hasPrefix("/") { rest = rest.dropFirst() }
        let name = String(rest.prefix { $0 != "?" && $0 != "/" && $0 != "#" }).lowercased()
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        switch name {
        case "capture-area", "area": return .action(.area)
        case "capture-window", "window": return .action(.window)
        case "capture-fullscreen", "fullscreen": return .action(.fullscreen)
        case "capture-text", "ocr": return .action(.ocr)
        case "capture-previous", "previous-area": return .action(.previousArea)
        case "timer", "self-timer": return .action(.timer)
        case "record", "record-screen": return .action(.record)
        case "all-in-one": return .action(.allInOne)
        case "capture-agent", "agent": return .action(.agent)
        case "capture-scrolling", "scrolling": return .action(.scrolling)
        case "capture-multi-area", "multi-area": return .action(.multiArea)
        case "restore-last", "restore-last-capture": return .action(.restoreLast)
        case "history", "open-history": return .action(.openHistory)
        case "toggle-pins": return .action(.togglePins)
        case "close-pins": return .action(.closePins)
        case "pin-last": return .action(.pinLast)
        case "pin-image": return .action(.pinImage)
        case "capture-area-copy": return .action(.copyArea)
        case "capture-area-save": return .action(.saveArea)
        case "capture-area-annotate": return .action(.annotateArea)
        case "capture-area-pin": return .action(.pinArea)
        case "settings": return .settings
        case "annotate":
            guard let path = query.first(where: { $0.name == "path" })?.value, path.hasPrefix("/") else { return nil }
            return .annotate(URL(fileURLWithPath: path))
        case "edit-video":
            guard let path = query.first(where: { $0.name == "path" })?.value, path.hasPrefix("/") else { return nil }
            return .editVideo(URL(fileURLWithPath: path))
        default: return nil
        }
    }

    /// Asks once whether links may control MakeShot; any web page can try to open a makeshot:// link.
    /// "Don't Allow" is the default button and "Allow" has no key equivalent, so a stray Return can never grant it.
    static func allowed(for command: Command) -> Bool {
        let prefs = Prefs.shared
        if prefs.urlSchemeDecided { return prefs.urlSchemeAllowed }
        Focus.take()
        let alert = NSAlert()
        alert.messageText = "Allow makeshot:// links?"
        alert.informativeText = """
        A link asked MakeShot to \(describe(command)).

        If you allow it, every makeshot:// link can start captures and recordings and open images \
        in the editor from now on, not just this one. Allow it only if you set links up yourself \
        (a script, Raycast, Shortcuts or an AI agent). You can turn it off in Settings → General.
        """
        let deny = alert.addButton(withTitle: "Don't Allow")
        deny.keyEquivalent = "\r"
        let allow = alert.addButton(withTitle: "Allow")
        allow.keyEquivalent = ""
        let ok = alert.runModal() == .alertSecondButtonReturn
        prefs.urlSchemeAllowed = ok
        prefs.urlSchemeDecided = true
        return ok
    }

    static func describe(_ command: Command) -> String {
        switch command {
        case let .action(a): a.title.lowercased()
        // The file name comes from the link, so it stays out of the prompt.
        case .annotate: "open an image in the editor"
        case .editVideo: "open a video in the editor"
        case .settings: "open Settings"
        }
    }
}
