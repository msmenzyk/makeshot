// Draws the SuperShot app icon (variant B: tilted mtl.dev brackets) into an .iconset folder.
// Usage: swift scripts/make-icon.swift <out.iconset>
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "build/AppIcon.iconset")
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

let ink = CGColor(red: 0x0A / 255, green: 0x0A / 255, blue: 0x0A / 255, alpha: 1)
let pool = CGColor(red: 0x5B / 255, green: 0xB7 / 255, blue: 0xE2 / 255, alpha: 1) // mtl.dev pool-400

func draw(size px: Int) -> Data? {
    let s = CGFloat(px) / 1024
    guard let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    // Work in a 1024 canvas with a top-left origin, like the SVG mockup.
    ctx.scaleBy(x: s, y: s)
    ctx.translateBy(x: 0, y: 1024)
    ctx.scaleBy(x: 1, y: -1)

    // macOS icon grid: 824 pt body inside the 1024 canvas.
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: CGColor(gray: 0, alpha: 0.3))
    ctx.addPath(CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil))
    ctx.setFillColor(ink)
    ctx.fillPath()
    ctx.restoreGState()

    // Content is scaled to the body (824/1024) and turned 15° like the brackets in the mtl.dev logo.
    ctx.translateBy(x: 512, y: 512)
    ctx.rotate(by: -15 * .pi / 180)
    ctx.scaleBy(x: 824 / 1024, y: 824 / 1024)
    ctx.translateBy(x: -512, y: -512)

    ctx.setLineWidth(18)
    ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.35))
    ctx.setLineDash(phase: 0, lengths: [44, 30])
    ctx.stroke(CGRect(x: 300, y: 300, width: 424, height: 424))
    ctx.setLineDash(phase: 0, lengths: [])

    ctx.setLineWidth(104)
    ctx.setLineJoin(.miter)
    ctx.setStrokeColor(CGColor(gray: 1, alpha: 1))
    ctx.move(to: CGPoint(x: 222, y: 470)); ctx.addLine(to: CGPoint(x: 222, y: 222)); ctx.addLine(to: CGPoint(x: 470, y: 222))
    ctx.strokePath()
    ctx.setStrokeColor(pool)
    ctx.move(to: CGPoint(x: 802, y: 554)); ctx.addLine(to: CGPoint(x: 802, y: 802)); ctx.addLine(to: CGPoint(x: 554, y: 802))
    ctx.strokePath()

    guard let img = ctx.makeImage() else { return nil }
    return NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])
}

for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
        guard let data = draw(size: base * scale) else { fatalError("draw failed at \(base)x\(scale)") }
        FileManager.default.createFile(atPath: out.appendingPathComponent(name).path, contents: data)
    }
}
print("wrote \(out.path)")
