import AppKit
import SwiftUI

/// What fills the space behind a window screenshot, or covers the desktop when icons are hidden.
enum WallpaperKind: String, CaseIterable {
    case desktop, color, gradient, image
}

enum WindowBackground: String {
    case wallpaper, transparent
}

/// Wallpaper and window screenshot settings. Stored in UserDefaults next to the other prefs.
struct WallpaperSettings: Equatable {
    var kind: WallpaperKind = .desktop
    var colorHex = 0x84CBED
    var gradientIndex = 0
    var imagePath = ""
    var background: WindowBackground = .transparent
    var padding = 0.0

    static let paddingRange = 0.0...200.0
    private static let keys = ["wallpaperKind", "wallpaperColor", "wallpaperGradient", "wallpaperImage", "windowBackground", "windowPadding"]

    static func load(_ d: UserDefaults = .standard) -> WallpaperSettings {
        var s = WallpaperSettings()
        s.kind = d.string(forKey: "wallpaperKind").flatMap(WallpaperKind.init) ?? s.kind
        if d.object(forKey: "wallpaperColor") != nil { s.colorHex = d.integer(forKey: "wallpaperColor") }
        s.gradientIndex = min(max(d.integer(forKey: "wallpaperGradient"), 0), Palette.backgrounds.count - 1)
        s.imagePath = d.string(forKey: "wallpaperImage") ?? ""
        s.background = d.string(forKey: "windowBackground").flatMap(WindowBackground.init) ?? s.background
        if d.object(forKey: "windowPadding") != nil { s.padding = d.double(forKey: "windowPadding") }
        s.padding = min(max(s.padding, paddingRange.lowerBound), paddingRange.upperBound)
        return s
    }

    func save(_ d: UserDefaults = .standard) {
        d.set(kind.rawValue, forKey: "wallpaperKind")
        d.set(colorHex, forKey: "wallpaperColor")
        d.set(gradientIndex, forKey: "wallpaperGradient")
        d.set(imagePath, forKey: "wallpaperImage")
        d.set(background.rawValue, forKey: "windowBackground")
        d.set(padding, forKey: "windowPadding")
    }

    static func reset(_ d: UserDefaults = .standard) {
        keys.forEach { d.removeObject(forKey: $0) }
    }
}

/// Size maths for a window with padding around it. Pure, so it can be tested.
struct PaddedLayout: Equatable {
    var canvas: CGSize
    var windowRect: CGRect

    /// `padding` is in points; the canvas grows by that much on every side, rounded to whole pixels.
    static func make(windowPixels: CGSize, paddingPoints: Double, scale: CGFloat) -> PaddedLayout {
        let pad = (CGFloat(max(0, paddingPoints)) * scale).rounded()
        return PaddedLayout(canvas: CGSize(width: windowPixels.width + 2 * pad, height: windowPixels.height + 2 * pad),
                            windowRect: CGRect(origin: CGPoint(x: pad, y: pad), size: windowPixels))
    }

    /// Rectangle that fills `canvas` with a source of `source` size, keeping the aspect ratio and cropping the overflow.
    static func aspectFill(source: CGSize, canvas: CGSize) -> CGRect {
        guard source.width > 0, source.height > 0 else { return CGRect(origin: .zero, size: canvas) }
        let k = max(canvas.width / source.width, canvas.height / source.height)
        let w = source.width * k, h = source.height * k
        return CGRect(x: (canvas.width - w) / 2, y: (canvas.height - h) / 2, width: w, height: h)
    }
}

enum Wallpaper {
    private static let space = CGColorSpace(name: CGColorSpace.sRGB)!

    /// The picture macOS shows on `screen`, when there is one.
    static func desktopImage(for screen: NSScreen?) -> CGImage? {
        guard let screen = screen ?? NSScreen.main,
              let url = NSWorkspace.shared.desktopImageURL(for: screen),
              let image = NSImage(contentsOf: url) else { return nil }
        return image.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    /// Fills `rect` of `ctx` with the chosen wallpaper. Returns false when nothing was drawn (needs the real desktop).
    @discardableResult
    static func fill(_ s: WallpaperSettings, in ctx: CGContext, size: CGSize, screen: NSScreen?) -> Bool {
        switch s.kind {
        case .desktop:
            guard let img = desktopImage(for: screen) else { return false }
            ctx.draw(img, in: PaddedLayout.aspectFill(source: CGSize(width: img.width, height: img.height), canvas: size))
        case .color:
            ctx.setFillColor(Palette.hex(s.colorHex).cgColor)
            ctx.fill(CGRect(origin: .zero, size: size))
        case .gradient:
            let preset = Palette.backgrounds[min(max(s.gradientIndex, 0), Palette.backgrounds.count - 1)]
            let stops = preset.colors.map { $0.usingColorSpace(.sRGB)?.cgColor ?? $0.cgColor } as CFArray
            guard let g = CGGradient(colorsSpace: space, colors: stops, locations: nil) else { return false }
            // Top-left to bottom-right, like the editor.
            ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: size.height), end: CGPoint(x: size.width, y: 0), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        case .image:
            guard let img = NSImage(contentsOfFile: s.imagePath)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return false }
            ctx.draw(img, in: PaddedLayout.aspectFill(source: CGSize(width: img.width, height: img.height), canvas: size))
        }
        return true
    }

    private static func context(_ size: CGSize) -> CGContext? {
        let ctx = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        ctx?.interpolationQuality = .high
        return ctx
    }

    /// A window shot with padding and, unless `transparent`, the wallpaper behind it. Returns `image` when there is nothing to add.
    static func compose(window image: CGImage, scale: CGFloat, settings s: WallpaperSettings, transparent: Bool, screen: NSScreen?) -> CGImage {
        let wantsBackground = s.background == .wallpaper && !transparent
        guard wantsBackground || s.padding > 0 else { return image }
        let layout = PaddedLayout.make(windowPixels: CGSize(width: image.width, height: image.height), paddingPoints: s.padding, scale: scale)
        guard let ctx = context(layout.canvas) else { return image }
        if wantsBackground { fill(s, in: ctx, size: layout.canvas, screen: screen) }
        ctx.draw(image, in: layout.windowRect)
        return ctx.makeImage() ?? image
    }

    /// Puts the wallpaper behind a screen capture whose own wallpaper window was left out.
    static func cover(_ image: CGImage, settings s: WallpaperSettings, screen: NSScreen?) -> CGImage {
        let size = CGSize(width: image.width, height: image.height)
        guard s.kind != .desktop, let ctx = context(size) else { return image }
        fill(s, in: ctx, size: size, screen: screen)
        ctx.draw(image, in: CGRect(origin: .zero, size: size))
        return ctx.makeImage() ?? image
    }
}

/// Settings model for the Wallpaper and Window screenshots sections.
@MainActor
final class WallpaperModel: ObservableObject {
    @Published var settings = WallpaperSettings.load() { didSet { settings.save() } }
}

/// Two sections for the Screenshots tab: Wallpaper and Window screenshots.
struct WallpaperSections: View {
    @EnvironmentObject var p: Prefs
    @StateObject private var model = WallpaperModel()

    private var color: Binding<Color> {
        Binding(get: { Color(nsColor: Palette.hex(model.settings.colorHex)) },
                set: { c in
                    guard let rgb = NSColor(c).usingColorSpace(.sRGB) else { return }
                    let v = { (x: CGFloat) in Int((x * 255).rounded()) }
                    model.settings.colorHex = v(rgb.redComponent) << 16 | v(rgb.greenComponent) << 8 | v(rgb.blueComponent)
                })
    }

    var body: some View {
        Section("Wallpaper") {
            Picker("Wallpaper", selection: $model.settings.kind) {
                Text("Desktop wallpaper").tag(WallpaperKind.desktop)
                Text("Solid colour").tag(WallpaperKind.color)
                Text("Gradient").tag(WallpaperKind.gradient)
                Text("Image").tag(WallpaperKind.image)
            }
            switch model.settings.kind {
            case .desktop: EmptyView()
            case .color: ColorPicker("Colour", selection: color, supportsOpacity: false)
            case .gradient:
                Picker("Gradient", selection: $model.settings.gradientIndex) {
                    ForEach(Array(Palette.backgrounds.enumerated()), id: \.offset) { Text($0.element.name).tag($0.offset) }
                }
            case .image:
                LabeledContent("Image") {
                    Text(model.settings.imagePath.isEmpty ? "None" : (model.settings.imagePath as NSString).lastPathComponent)
                        .foregroundStyle(.secondary)
                    Button("Choose…") { chooseImage() }
                }
            }
            Text("Used behind window screenshots and when desktop icons are hidden.")
                .font(.caption).foregroundStyle(.secondary)
        }
        Section("Window screenshots") {
            Picker("Background", selection: $model.settings.background) {
                Text("With wallpaper").tag(WindowBackground.wallpaper)
                Text("Transparent").tag(WindowBackground.transparent)
            }
            LabeledContent("Padding") {
                Slider(value: $model.settings.padding, in: WallpaperSettings.paddingRange, step: 1)
                Text("\(Int(model.settings.padding)) pt").monospacedDigit().frame(width: 52, alignment: .trailing)
            }
            Toggle("Capture window shadow", isOn: Binding(get: { p.windowShadow }, set: { p.windowShadow = $0 }))
            Text("Hold Shift while capturing for a transparent background.")
                .font(.caption).foregroundStyle(.secondary)
            Button("Reset Defaults") {
                WallpaperSettings.reset()
                model.settings = WallpaperSettings.load()
                p.windowShadow = false
            }
        }
    }

    private func chooseImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url { model.settings.imagePath = url.path }
    }
}
