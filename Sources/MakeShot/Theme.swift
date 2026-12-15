import AppKit
import SwiftUI

/// mtl.dev brand colours and fonts, shared by About and Settings.
enum Brand {
    static let ink = Color(red: 0x09 / 255, green: 0x09 / 255, blue: 0x0B / 255)
    static let pool = Color(red: 0x5B / 255, green: 0xB7 / 255, blue: 0xE2 / 255) // pool-400
    static let zinc = Color(red: 0xA1 / 255, green: 0xA1 / 255, blue: 0xAA / 255)
    static let line = Color.white.opacity(0.14)
    static let panel = Color.white.opacity(0.04)

    static let nsPool = NSColor(srgbRed: 0x5B / 255, green: 0xB7 / 255, blue: 0xE2 / 255, alpha: 1)
    static let nsInk = NSColor(srgbRed: 0x09 / 255, green: 0x09 / 255, blue: 0x0B / 255, alpha: 1)

    /// Oswald is not bundled, so use the system condensed bold, which looks close.
    static func display(_ size: CGFloat) -> Font {
        Font(NSFont.systemFont(ofSize: size, weight: .bold, width: .condensed))
    }
}

extension View {
    /// Dark MTL look for a Settings pane built on a grouped Form.
    func mtlPane() -> some View {
        self.formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .background(Brand.ink)
            .tint(Brand.pool)
    }
}
