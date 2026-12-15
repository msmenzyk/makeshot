import AppKit

/// Page split math for printing a tall image. Pure, so it can be tested.
enum PrintPaging {
    /// Scale that makes the image fit the page width. Never enlarges a small image.
    static func fitScale(imageWidth: CGFloat, pageWidth: CGFloat) -> CGFloat {
        guard imageWidth > 0, pageWidth > 0 else { return 1 }
        return min(1, pageWidth / imageWidth)
    }

    /// How many pages a content of this height needs (at least one).
    static func pageCount(contentHeight: CGFloat, pageHeight: CGFloat) -> Int {
        guard contentHeight > 0, pageHeight > 0 else { return 1 }
        // The small tolerance stops a rounding error from adding an empty last page.
        return max(1, Int(((contentHeight / pageHeight) - 0.0001).rounded(.up)))
    }

    /// The vertical slice of the content shown on a page (1-based), measured from the top.
    static func slice(page: Int, contentHeight: CGFloat, pageHeight: CGFloat) -> (y: CGFloat, height: CGFloat) {
        let y = CGFloat(max(1, page) - 1) * pageHeight
        return (y, max(0, min(pageHeight, contentHeight - y)))
    }
}

/// An image laid out for printing: scaled to the page width and cut into pages from the top.
final class PagedImageView: NSView {
    private let image: NSImage
    private let size: NSSize

    override var isFlipped: Bool { true }

    init(image: NSImage, size: NSSize) {
        self.image = image
        self.size = size
        super.init(frame: NSRect(origin: .zero, size: size))
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private var scale: CGFloat {
        let info = NSPrintOperation.current?.printInfo
        let pageW = info.map { $0.paperSize.width - $0.leftMargin - $0.rightMargin } ?? size.width
        return PrintPaging.fitScale(imageWidth: size.width, pageWidth: pageW)
    }

    private var pageHeight: CGFloat {
        let info = NSPrintOperation.current?.printInfo
        return info.map { $0.paperSize.height - $0.topMargin - $0.bottomMargin } ?? size.height
    }

    override func knowsPageRange(_ range: NSRangePointer) -> Bool {
        let k = scale
        frame = NSRect(x: 0, y: 0, width: size.width * k, height: size.height * k)
        range.pointee = NSRange(location: 1, length: PrintPaging.pageCount(contentHeight: frame.height, pageHeight: pageHeight))
        return true
    }

    override func rectForPage(_ page: Int) -> NSRect {
        let s = PrintPaging.slice(page: page, contentHeight: frame.height, pageHeight: pageHeight)
        return NSRect(x: 0, y: s.y, width: frame.width, height: s.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        image.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1)
    }
}

@MainActor
enum Printing {
    /// Prints an image over as many pages as it needs. Sheet on `window` when there is one.
    static func print(_ shot: Shot, in window: NSWindow? = nil) {
        let size = shot.pointSize
        let view = PagedImageView(image: NSImage(cgImage: shot.image, size: size), size: size)
        let info = NSPrintInfo.shared.copy() as? NSPrintInfo ?? NSPrintInfo.shared
        info.horizontalPagination = .fit
        info.isVerticallyCentered = false
        let op = NSPrintOperation(view: view, printInfo: info)
        if let window {
            op.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
        } else {
            Focus.take()
            op.run()
        }
    }
}
