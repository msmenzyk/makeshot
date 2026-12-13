import AppKit

/// Screen Recording permission: check it and send the user straight to the right System Settings pane.
@MainActor
enum ScreenPermission {
    static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!
    private static var asking = false

    static var granted: Bool { CGPreflightScreenCaptureAccess() }

    static func openSettings() { NSWorkspace.shared.open(settingsURL) }

    /// Called when a capture fails. Without the permission it asks to open Settings, otherwise it shows `fallback`.
    static func captureFailed(_ fallback: String = "Screen capture failed.") {
        if granted { Toast.show(fallback) } else { ask() }
    }

    /// Explains what is missing and offers to open the Screen & System Audio Recording pane.
    static func ask() {
        guard !asking else { return }
        asking = true
        defer { asking = false }
        // Adds MakeShot to the list in System Settings, so the user only has to switch it on.
        CGRequestScreenCaptureAccess()
        let alert = NSAlert()
        alert.messageText = "MakeShot needs Screen Recording permission"
        alert.informativeText = "Switch on MakeShot in System Settings → Privacy & Security → Screen & System Audio Recording, then open MakeShot again."
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Later")
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn { openSettings() }
    }
}
