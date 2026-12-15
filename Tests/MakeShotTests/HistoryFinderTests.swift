import AppKit
import Testing
import UniformTypeIdentifiers
@testable import MakeShot

@Suite @MainActor struct HistoryFinderTests {
    private func item(_ name: String, video: Bool = false) -> History.Item {
        History.Item(path: "/tmp/\(name)", date: Date(), video: video)
    }

    private var sample: [History.Item] {
        [item("MakeShot 2026-01-01 login page.png"), item("MakeShot 2026-01-02 café menu.png"),
         item("Recording login flow.mp4", video: true)]
    }

    @Test func filtersByKind() {
        #expect(History.filter(sample, kind: .all, query: "").count == 3)
        #expect(History.filter(sample, kind: .screenshots, query: "").count == 2)
        #expect(History.filter(sample, kind: .videos, query: "").map { $0.url.lastPathComponent } == ["Recording login flow.mp4"])
    }

    @Test func filtersByNameIgnoringCaseAndAccents() {
        #expect(History.filter(sample, kind: .all, query: "LOGIN").count == 2)
        #expect(History.filter(sample, kind: .all, query: "cafe").count == 1)
    }

    @Test func everyWordMustMatchAndKindCombines() {
        #expect(History.filter(sample, kind: .all, query: "login 01-01").count == 1)
        #expect(History.filter(sample, kind: .screenshots, query: "flow").isEmpty)
        #expect(History.filter(sample, kind: .all, query: "   ").count == 3)
    }

    @Test func openWithPicksTheEditor() {
        #expect(OpenWith.kind(of: .png) == .image)
        #expect(OpenWith.kind(of: .mpeg4Movie) == .video)
        #expect(OpenWith.kind(of: .pdf) == nil)
        #expect(OpenWith.kind(of: nil) == nil)
    }

    @Test func pageCountSplitsTallContent() {
        #expect(PrintPaging.pageCount(contentHeight: 500, pageHeight: 700) == 1)
        #expect(PrintPaging.pageCount(contentHeight: 700, pageHeight: 700) == 1)
        #expect(PrintPaging.pageCount(contentHeight: 701, pageHeight: 700) == 2)
        #expect(PrintPaging.pageCount(contentHeight: 2100, pageHeight: 700) == 3)
        #expect(PrintPaging.pageCount(contentHeight: 0, pageHeight: 700) == 1)
    }

    @Test func fitScaleShrinksButNeverEnlarges() {
        #expect(PrintPaging.fitScale(imageWidth: 1000, pageWidth: 500) == 0.5)
        #expect(PrintPaging.fitScale(imageWidth: 300, pageWidth: 500) == 1)
    }

    @Test func slicesCoverTheWholeImage() {
        let h: CGFloat = 1650, page: CGFloat = 700
        let n = PrintPaging.pageCount(contentHeight: h, pageHeight: page)
        let slices = (1...n).map { PrintPaging.slice(page: $0, contentHeight: h, pageHeight: page) }
        #expect(n == 3)
        #expect(slices[0].y == 0 && slices[0].height == 700)
        #expect(slices[2].y == 1400 && slices[2].height == 250)
        #expect(slices.reduce(0) { $0 + $1.height } == h)
    }
}
