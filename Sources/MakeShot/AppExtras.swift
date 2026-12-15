import AppKit

/// App-wide behaviour for the parity settings: menu bar icon, Dock icon and update checks.
@MainActor
enum AppExtras {
    static var statusItem: NSStatusItem?
    private static var recording = false

    /// Applies the menu bar and Dock settings. The menu bar icon stays visible while recording,
    /// because it is the stop button.
    static func apply(recording on: Bool? = nil) {
        if let on { recording = on }
        let prefs = Prefs.shared
        let visible = prefs.showMenuBarIcon || recording
        if let item = statusItem, item.isVisible != visible {
            item.isVisible = visible
            if !visible { informAboutHiddenIcon() }
        }
        let policy: NSApplication.ActivationPolicy = prefs.showDockIcon ? .regular : .accessory
        if NSApp.activationPolicy() != policy { NSApp.setActivationPolicy(policy) }
    }

    /// Said once, so nobody is locked out of Settings by hiding the icon. "Reset All Warning Dialogs" brings it back.
    private static func informAboutHiddenIcon() {
        let prefs = Prefs.shared
        guard !prefs.hiddenIconInformed, !recording else { return }
        prefs.hiddenIconInformed = true
        Focus.take()
        let alert = NSAlert()
        alert.messageText = "The menu bar icon is hidden"
        alert.informativeText = "Your shortcuts still work. To open Settings again, open MakeShot from Spotlight or the Applications folder."
        alert.runModal()
    }

    // MARK: Updates

    /// Checks at most once a day, and tells you once per new version.
    static func checkForUpdatesIfDue(now: Date = Date()) {
        let prefs = Prefs.shared
        guard prefs.autoUpdateCheck else { return }
        if let last = prefs.lastUpdateCheck, now.timeIntervalSince(last) < 86_400 { return }
        Task { @MainActor in
            prefs.lastUpdateCheck = Date()
            let result = await UpdateCheck.check(current: currentVersion)
            if case let .newer(version, _) = result, version != prefs.lastUpdateNotified {
                prefs.lastUpdateNotified = version
                show(result)
            }
        }
    }

    static var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
    }

    /// Manual check from Settings → About. Always answers.
    static func checkNow() async -> UpdateCheck.Result {
        let result = await UpdateCheck.check(current: currentVersion)
        Prefs.shared.lastUpdateCheck = Date()
        return result
    }

    static func show(_ result: UpdateCheck.Result) {
        guard case let .newer(version, url) = result else { return }
        Focus.take()
        let alert = NSAlert()
        alert.messageText = "MakeShot \(version) is available"
        alert.informativeText = "You have \(currentVersion). Open the release page to download it."
        alert.addButton(withTitle: "Open Release Page")
        alert.addButton(withTitle: "Later")
        if alert.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(url) }
    }
}
