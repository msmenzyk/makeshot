import AppKit

/// Which captures the history window lists.
enum HistoryKind: Int, CaseIterable {
    case all, screenshots, videos
}

extension History {
    /// Filters by type and by words in the file name. Every word must appear, case and accents ignored.
    nonisolated static func filter(_ items: [Item], kind: HistoryKind, query: String) -> [Item] {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        return items.filter { item in
            switch kind {
            case .all: break
            case .screenshots: if item.video { return false }
            case .videos: if !item.video { return false }
            }
            let name = item.url.lastPathComponent
            return words.allSatisfy { name.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
    }
}

/// One cell of the history grid: a thumbnail and the file name.
final class HistoryCell: NSCollectionViewItem {
    static let id = NSUserInterfaceItemIdentifier("HistoryCell")
    private let thumb = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private var path = ""

    override func loadView() {
        let v = NSView(frame: NSRect(x: 0, y: 0, width: 170, height: 150))
        v.wantsLayer = true
        v.layer?.cornerRadius = 8
        thumb.imageScaling = .scaleProportionallyUpOrDown
        thumb.frame = NSRect(x: 8, y: 30, width: 154, height: 112)
        label.font = .systemFont(ofSize: 11)
        label.alignment = .center
        label.lineBreakMode = .byTruncatingMiddle
        label.frame = NSRect(x: 6, y: 6, width: 158, height: 16)
        v.addSubview(thumb)
        v.addSubview(label)
        view = v
    }

    override var isSelected: Bool {
        didSet { view.layer?.backgroundColor = isSelected ? NSColor.selectedContentBackgroundColor.withAlphaComponent(0.35).cgColor : nil }
    }

    func configure(_ item: History.Item) {
        path = item.path
        label.stringValue = item.url.lastPathComponent
        thumb.image = History.thumbnail(item, size: 154)
        guard item.video else { return }
        Task { @MainActor in
            guard let poster = await VideoTools.thumbnail(item.url), path == item.path else { return }
            thumb.image = NSImage(cgImage: poster, size: NSSize(width: poster.width, height: poster.height))
        }
    }
}

/// The Capture History window: a grid with a type filter, a name search and actions for the selection.
@MainActor
final class HistoryWindowController: NSObject, NSCollectionViewDataSource, NSCollectionViewDelegate, NSSearchFieldDelegate {
    static let shared = HistoryWindowController()
    static func show() { shared.present() }

    private var window: NSWindow?
    private let grid = NSCollectionView()
    private let search = NSSearchField()
    private let kindControl = NSSegmentedControl(labels: ["All", "Screenshots", "Videos"], trackingMode: .selectOne,
                                                 target: nil, action: nil)
    private let countLabel = NSTextField(labelWithString: "")
    private var buttons: [NSButton] = []
    private(set) var shown: [History.Item] = []
    private var observer: NSObjectProtocol?

    private func present() {
        Focus.take()
        if window == nil { build() }
        reload()
        window?.makeKeyAndOrderFront(nil)
    }

    private func build() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 520),
                         styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        w.title = "Capture History"
        w.isReleasedWhenClosed = false
        w.minSize = NSSize(width: 560, height: 360)
        w.setFrameAutosaveName("HistoryWindow")
        let content = NSView(frame: w.contentLayoutRect)
        content.autoresizingMask = [.width, .height]
        w.contentView = content

        kindControl.selectedSegment = 0
        kindControl.target = self
        kindControl.action = #selector(filterChanged)
        search.placeholderString = "Search file names"
        search.delegate = self

        let layout = NSCollectionViewFlowLayout()
        layout.itemSize = NSSize(width: 170, height: 150)
        layout.minimumInteritemSpacing = 8
        layout.minimumLineSpacing = 8
        layout.sectionInset = NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
        grid.collectionViewLayout = layout
        grid.isSelectable = true
        grid.allowsMultipleSelection = true
        grid.dataSource = self
        grid.delegate = self
        grid.register(HistoryCell.self, forItemWithIdentifier: HistoryCell.id)
        let click = NSClickGestureRecognizer(target: self, action: #selector(doubleClicked(_:)))
        click.numberOfClicksRequired = 2
        click.delaysPrimaryMouseButtonEvents = false
        grid.addGestureRecognizer(click)
        let scroll = NSScrollView()
        scroll.documentView = grid
        scroll.hasVerticalScroller = true

        let actions: [(String, String, Selector)] = [
            ("Restore to Quick Access", "arrow.uturn.backward.circle", #selector(restore)),
            ("Annotate", "pencil.tip", #selector(openSelected)),
            ("Pin", "pin", #selector(pinSelected)),
            ("Show in Finder", "folder", #selector(showInFinder)),
            ("Delete", "trash", #selector(deleteSelected)),
        ]
        buttons = actions.map { title, symbol, sel in
            let b = NSButton(title: title, image: NSImage(systemSymbolName: symbol, accessibilityDescription: title) ?? NSImage(),
                             target: self, action: sel)
            b.imagePosition = .imageLeading
            b.bezelStyle = .rounded
            return b
        }
        countLabel.textColor = .secondaryLabelColor
        countLabel.font = .systemFont(ofSize: 11)

        let top = NSStackView(views: [kindControl, search])
        top.spacing = 10
        search.widthAnchor.constraint(greaterThanOrEqualToConstant: 200).isActive = true
        let bottom = NSStackView(views: buttons + [countLabel])
        bottom.spacing = 8
        for v in [top, scroll, bottom] {
            v.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(v)
        }
        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo: content.topAnchor, constant: 10),
            top.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            top.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            scroll.topAnchor.constraint(equalTo: top.bottomAnchor, constant: 10),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottom.topAnchor, constant: -10),
            bottom.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            bottom.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -10),
        ])
        window = w
        observer = NotificationCenter.default.addObserver(forName: History.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
    }

    func reload() {
        let kind = HistoryKind(rawValue: kindControl.selectedSegment) ?? .all
        shown = History.filter(History.shared.recent, kind: kind, query: search.stringValue)
        grid.reloadData()
        updateButtons()
    }

    private var selectedItems: [History.Item] {
        grid.selectionIndexPaths.map(\.item).sorted().compactMap { shown.indices.contains($0) ? shown[$0] : nil }
    }

    private func updateButtons() {
        let n = grid.selectionIndexPaths.count
        for b in buttons { b.isEnabled = n > 0 }
        countLabel.stringValue = "\(shown.count) shown" + (n > 0 ? ", \(n) selected" : "")
    }

    @objc private func filterChanged() { reload() }
    func controlTextDidChange(_ obj: Notification) { reload() }
    func collectionView(_ cv: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) { updateButtons() }
    func collectionView(_ cv: NSCollectionView, didDeselectItemsAt indexPaths: Set<IndexPath>) { updateButtons() }

    func collectionView(_ cv: NSCollectionView, numberOfItemsInSection section: Int) -> Int { shown.count }
    func collectionView(_ cv: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let cell = cv.makeItem(withIdentifier: HistoryCell.id, for: indexPath)
        (cell as? HistoryCell)?.configure(shown[indexPath.item])
        return cell
    }

    @objc private func doubleClicked(_ g: NSClickGestureRecognizer) {
        guard let ip = grid.indexPathForItem(at: g.location(in: grid)), shown.indices.contains(ip.item) else { return }
        open(shown[ip.item])
    }

    @objc private func openSelected() { selectedItems.forEach(open) }

    private func open(_ item: History.Item) {
        if item.video { VideoEditorController.open(item.url); return }
        guard let shot = AppDelegate.loadShot(item.url) else { Toast.show("Can't open \(item.url.lastPathComponent)"); return }
        Annotator.open(shot) { edited in
            Output.save(edited, to: item.url)
            Output.copy(edited)
            Toast.show("Copied to clipboard")
        }
    }

    @objc private func restore() { selectedItems.forEach(History.reopen) }

    @objc private func pinSelected() {
        for item in selectedItems where !item.video {
            if let shot = AppDelegate.loadShot(item.url) { PinWindow.pin(shot) }
        }
    }

    @objc private func showInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting(selectedItems.map(\.url))
    }

    @objc private func deleteSelected() {
        let items = selectedItems
        guard !items.isEmpty, let window else { return }
        let alert = NSAlert()
        alert.messageText = items.count == 1 ? "Move this capture to the Trash?" : "Move \(items.count) captures to the Trash?"
        alert.informativeText = "The files go to the Trash and leave the history."
        alert.addButton(withTitle: "Move to Trash")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            MainActor.assumeIsolated { History.shared.trash(items) }
        }
    }
}
