import AppKit
import ScreenCaptureKit

enum CaptureError: Error {
    case noDisplay
    case noWindow
}

/// Thin wrapper over ScreenCaptureKit stills.
enum Capture {
    static func displayID(of screen: NSScreen) -> CGDirectDisplayID {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
    }

    /// Full-resolution image of one screen, without the cursor and without Shot's own windows.
    static func screen(_ screen: NSScreen, cursor: Bool = false, hideDesktopIcons: Bool = false) async throws -> CGImage {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        // With a chosen wallpaper, the real one is left out and ours is drawn behind the capture.
        let wallpaper = WallpaperSettings.load()
        let covers = hideDesktopIcons && wallpaper.kind != .desktop
        let id = displayID(of: screen)
        guard let display = content.displays.first(where: { $0.displayID == id }) else { throw CaptureError.noDisplay }
        // Hide our own cards, pins and toasts, but keep an open MakeShot menu so it can be captured.
        let myPID = ProcessInfo.processInfo.processIdentifier
        // Hide only MakeShot's own overlays, cards, toasts and bars (all above the normal window layer).
        // Its normal windows (Settings, editor, About) and open menus can be captured like any other app.
        let mine = content.windows.filter {
            ($0.owningApplication?.processID == myPID && $0.windowLayer != 0 && $0.windowLayer != menuLayer)
                || (hideDesktopIcons && (isDesktopIcons($0) || (covers && isWallpaperWindow($0))))
        }
        let filter = SCContentFilter(display: display, excludingWindows: mine)
        let config = SCStreamConfiguration()
        let scale = screen.backingScaleFactor
        config.width = Int(CGFloat(display.width) * scale)
        config.height = Int(CGFloat(display.height) * scale)
        config.showsCursor = cursor
        config.captureResolution = .best
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        return covers ? Wallpaper.cover(image, settings: wallpaper, screen: screen) : image
    }

    /// A rectangle of a display, captured now. `rect` is in display points with a top-left origin.
    static func area(display id: CGDirectDisplayID, rect: CGRect, cursor: Bool = false, hideDesktopIcons: Bool = false) async throws -> Shot {
        guard let screen = NSScreen.screens.first(where: { displayID(of: $0) == id }) else { throw CaptureError.noDisplay }
        let image = try await self.screen(screen, cursor: cursor, hideDesktopIcons: hideDesktopIcons)
        let s = screen.backingScaleFactor
        let px = CGRect(x: rect.minX * s, y: rect.minY * s, width: rect.width * s, height: rect.height * s).integral
        guard let cropped = image.cropping(to: px) else { throw CaptureError.noDisplay }
        return Shot(image: cropped, scale: s)
    }

    /// One window on its own, with transparent corners and its shadow.
    static func window(id: CGWindowID, scale: CGFloat, shadow: Bool, cursor: Bool = false) async throws -> CGImage {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let window = content.windows.first(where: { $0.windowID == id }) else { throw CaptureError.noWindow }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let config = SCStreamConfiguration()
        config.width = Int(window.frame.width * scale)
        config.height = Int(window.frame.height * scale)
        config.showsCursor = cursor
        config.captureResolution = .best
        config.ignoreShadowsSingleWindow = !shadow
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }

    static let menuLayer = Int(CGWindowLevelForKey(.popUpMenuWindow))
    static let desktopIconLayer = Int(CGWindowLevelForKey(.desktopIconWindow))

    /// Finder's desktop icons live in their own windows on the desktop icon layer, above the wallpaper.
    static func isDesktopIcons(_ w: SCWindow) -> Bool {
        w.owningApplication?.bundleIdentifier == "com.apple.finder" && w.windowLayer == desktopIconLayer
    }

    /// The system wallpaper is drawn by the Dock in a window below the desktop icons.
    static func isWallpaperWindow(_ w: SCWindow) -> Bool {
        w.owningApplication?.bundleIdentifier == "com.apple.dock" && w.windowLayer < desktopIconLayer
    }

    /// Layers that window mode can pick: normal, floating and modal windows, and open menus.
    private static let pickableLayers: Set<Int> = [0, Int(CGWindowLevelForKey(.floatingWindow)),
                                                   Int(CGWindowLevelForKey(.modalPanelWindow)), menuLayer]

    /// App windows and open menus on screen, front to back, in Cocoa coordinates.
    static func visibleWindows() -> [(id: CGWindowID, frame: NSRect)] {
        guard let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] else { return [] }
        let myPID = ProcessInfo.processInfo.processIdentifier
        let mainHeight = NSScreen.screens.first?.frame.height ?? 0
        return info.compactMap { w in
            let layer = w[kCGWindowLayer as String] as? Int ?? -1
            // Our own overlays are skipped; our normal windows and an open MakeShot menu can be picked.
            guard pickableLayers.contains(layer),
                  (w[kCGWindowOwnerPID as String] as? Int32) != myPID || layer == menuLayer || layer == 0,
                  (w[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let id = w[kCGWindowNumber as String] as? CGWindowID,
                  let b = w[kCGWindowBounds as String] as? [String: CGFloat],
                  let x = b["X"], let y = b["Y"], let width = b["Width"], let height = b["Height"],
                  width > 20, height > 20 else { return nil }
            // CG uses a top-left origin on the main display; Cocoa uses bottom-left.
            return (id, NSRect(x: x, y: mainHeight - y - height, width: width, height: height))
        }
    }
}
