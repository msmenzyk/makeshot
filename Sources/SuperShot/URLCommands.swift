import AppKit

/// supershot:// links for scripts, Raycast, Shortcuts and agents.
/// Examples: supershot://capture-area, supershot://record, supershot://annotate?path=/tmp/a.png
@MainActor
enum URLCommands {
    static let scheme = "supershot"

    enum Command: Equatable {
        case action(HotKeyAction)
        case annotate(URL)
        case settings
    }

    /// Parses a link without running it, so it can be tested.
    static func parse(_ url: URL) -> Command? {
        guard url.scheme?.lowercased() == scheme else { return nil }
        // Read the command from the text after "supershot:", so "supershot://x" and "supershot:x" both work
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
        case "settings": return .settings
        case "annotate":
            guard let path = query.first(where: { $0.name == "path" })?.value, path.hasPrefix("/") else { return nil }
            return .annotate(URL(fileURLWithPath: path))
        default: return nil
        }
    }

    /// Asks once whether links may control SuperShot; any web page can try to open a supershot:// link.
    static func allowed() -> Bool {
        let prefs = Prefs.shared
        if prefs.urlSchemeDecided { return prefs.urlSchemeAllowed }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Allow supershot:// links?"
        alert.informativeText = "Scripts, Raycast, Shortcuts and AI agents can start captures and recordings with links. Web pages can try too, but your browser asks first. You can change this in Settings → General."
        alert.addButton(withTitle: "Allow")
        alert.addButton(withTitle: "Don't Allow")
        let ok = alert.runModal() == .alertFirstButtonReturn
        prefs.urlSchemeAllowed = ok
        prefs.urlSchemeDecided = true
        return ok
    }
}
