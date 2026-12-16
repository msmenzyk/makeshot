import AppKit
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import MakeShot

@MainActor
struct BackgroundImageTests {
    /// Picture with a red top half and a blue bottom half, so a flipped draw is caught.
    private func twoTone(_ w: Int, _ h: Int) -> CGImage {
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h / 2)) // CGContext starts at the bottom
        ctx.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: h / 2, width: w, height: h - h / 2))
        return ctx.makeImage()!
    }

    private func write(_ image: CGImage, to url: URL) throws {
        let dest = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, image, nil)
        #expect(CGImageDestinationFinalize(dest))
    }

    private func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("makeshot-bg-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func fillRectCoversAndCentres() {
        let wide = BackgroundImages.fillRect(image: CGSize(width: 200, height: 100), in: CGSize(width: 100, height: 100))
        #expect(wide == CGRect(x: -50, y: 0, width: 200, height: 100))
        let tall = BackgroundImages.fillRect(image: CGSize(width: 100, height: 200), in: CGSize(width: 100, height: 100))
        #expect(tall == CGRect(x: 0, y: -50, width: 100, height: 200))
        let empty = BackgroundImages.fillRect(image: .zero, in: CGSize(width: 10, height: 10))
        #expect(empty == CGRect(x: 0, y: 0, width: 10, height: 10))
    }

    @Test func pictureCoversTheGradientTheRightWayUp() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("bg.png")
        try write(twoTone(200, 100), to: file)

        var st = DocState()
        st.bg = Background(enabled: true, preset: 0, padding: 30, radius: 0, shadow: false, image: file.path)
        let out = try #require(Renderer.export(makeImage(100, 60, .green), state: st, scale: 1))
        #expect(out.width == 160 && out.height == 120)
        for x in [1, 158] {
            let top = pixel(out, x, 1), bottom = pixel(out, x, 118)
            #expect(top.r > 200 && top.b < 60, "top at \(x) is \(top)")
            #expect(bottom.b > 200 && bottom.r < 60, "bottom at \(x) is \(bottom)")
        }
        #expect(pixel(out, 80, 60).g > 100) // the screenshot still sits in the middle
    }

    @Test func missingPictureFallsBackToTheGradient() throws {
        var st = DocState()
        st.bg = Background(enabled: true, preset: 0, padding: 30, radius: 0, shadow: false, image: "/nonexistent/makeshot-bg.png")
        let out = try #require(Renderer.export(makeImage(100, 60, .red), state: st, scale: 1))
        let topLeft = pixel(out, 1, 1)
        #expect(topLeft.b > 220 && topLeft.r > 110) // light pool blue of the first preset
    }

    @Test func addKeepsACopyAndDropsTheOldest() throws {
        let dir = try tempDir(), store = dir.appendingPathComponent("store")
        defer { try? FileManager.default.removeItem(at: dir) }
        var sources: [URL] = []
        for i in 0...BackgroundImages.maxImages {
            let url = dir.appendingPathComponent("pic\(i).png")
            try write(makeImage(10 + i, 10, .red), to: url)
            sources.append(url)
        }

        let first = try #require(BackgroundImages.add(sources[0], to: store))
        #expect(first.deletingLastPathComponent().lastPathComponent == "store")
        // The same file again gives the stored copy back, with no second file.
        #expect(BackgroundImages.add(sources[0], to: store) == first)
        #expect(BackgroundImages.list(in: store).count == 1)

        for url in sources.dropFirst() { #expect(BackgroundImages.add(url, to: store) != nil) }
        let names = BackgroundImages.list(in: store).map(\.lastPathComponent)
        #expect(names.count == BackgroundImages.maxImages)
        #expect(!names.contains("pic0.png"))
        #expect(names.contains("pic\(BackgroundImages.maxImages).png"))
    }

    @Test func addRejectsAFileThatIsNotAPicture() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let text = dir.appendingPathComponent("notes.txt")
        try Data("hello".utf8).write(to: text)
        #expect(BackgroundImages.add(text, to: dir.appendingPathComponent("store")) == nil)
    }

    @Test func removeDeletesTheFile() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("bg.png")
        try write(makeImage(10, 10, .red), to: file)
        #expect(BackgroundImages.image(atPath: file.path) != nil)
        BackgroundImages.remove(file)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(BackgroundImages.image(atPath: file.path) == nil)
    }

    /// A project file must not point the editor at any file on disk: only a bare name from our own folder counts.
    @Test func projectIgnoresPicturePathsOutsideTheFolder() {
        let project = Project(base: makeImage(20, 20, .white), scale: 1, windowRaw: nil, state: DocState())
        var j = ProjectStore.json(for: project)
        for hostile in ["/etc/hosts", "../../secret.png", "..", "", "sub/pic.png", "no-such-picture-\(UUID().uuidString).png"] {
            j.bg.image = hostile
            #expect(ProjectStore.state(from: j, images: [:], current: nil).bg.image == nil, "accepted \(hostile)")
        }
    }

    @Test func projectStoresOnlyTheFileName() {
        var st = DocState()
        st.bg.image = "/somewhere/else/sunset.png"
        let project = Project(base: makeImage(20, 20, .white), scale: 1, windowRaw: nil, state: st)
        #expect(ProjectStore.json(for: project).bg.image == "sunset.png")
    }
}
