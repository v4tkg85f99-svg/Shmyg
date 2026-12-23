import AppKit
import Quartz
import QuickLookThumbnailing
import ShmygCore

/// Плитки ровно заполняют ширину, без рваных промежутков.
final class TileLayout: NSCollectionViewFlowLayout {
    var side: CGFloat = 124
    private var width: CGFloat = 0
    override func prepare() {
        width = collectionView?.bounds.width ?? 0
        minimumInteritemSpacing = 4
        minimumLineSpacing = 6
        sectionInset = NSEdgeInsets(top: 12, left: 14, bottom: 14, right: 14)
        let w = (collectionView?.bounds.width ?? 600) - 28
        let n = max(1, floor((w + 4) / (side + 4)))
        itemSize = NSSize(width: max(60, floor((w - (n - 1) * 4) / n)), height: side + 14)
        super.prepare()
    }
    override func shouldInvalidateLayout(forBoundsChange b: NSRect) -> Bool { abs(b.width - width) > 0.5 }
}

final class TileGrid: NSCollectionView {
    weak var browser: Browser?
    private var typed = "", typedAt = Date.distantPast

    override func keyDown(with e: NSEvent) {
        guard let b = browser, !b.handleKey(e) else { return }
        // Набор букв ведёт к файлу, как в списке.
        if let c = e.characters, let u = c.unicodeScalars.first, u.value > 32, !(0xF700...0xF8FF).contains(u.value), u.value != 127, e.modifierFlags.intersection([.command, .control, .option]).isEmpty {
            if Date().timeIntervalSince(typedAt) > 0.9 { typed = "" }
            typed += c
            typedAt = Date()
            let key = sortKey(typed)
            if let i = b.rows.firstIndex(where: { $0.key.starts(with: key) }) { b.picked = [i]; b.reveal(row: i) }
            return
        }
        super.keyDown(with: e)
    }
    override func mouseDown(with e: NSEvent) {
        Hint.hide()
        window?.makeFirstResponder(self)
        if indexPathForItem(at: convert(e.locationInWindow, from: nil)) == nil, let b = browser {
            let tracked = Marquee.track(in: self, from: e, browser: b) { [unowned self] box in
                IndexSet((self.collectionViewLayout?.layoutAttributesForElements(in: box) ?? []).filter { $0.representedElementCategory == .item && $0.frame.insetBy(dx: 10, dy: 8).intersects(box) }.compactMap { $0.indexPath?.item })
            }
            if !tracked { if e.modifierFlags.intersection([.command, .shift]).isEmpty { b.picked = [] }; _ = window?.nextEvent(matching: .leftMouseUp, until: Date(), inMode: .eventTracking, dequeue: true) }
            return
        }
        super.mouseDown(with: e)
        if e.clickCount == 2, indexPathForItem(at: convert(e.locationInWindow, from: nil)) != nil { browser?.openSelected() }
    }
    override func otherMouseUp(with e: NSEvent) {
        if e.buttonNumber == 2, let i = indexPathForItem(at: convert(e.locationInWindow, from: nil)) { browser?.openAside(i.item) }
    }
    override func menu(for e: NSEvent) -> NSMenu? {
        let i = indexPathForItem(at: convert(e.locationInWindow, from: nil))?.item
        if let i { if !selectionIndexes.contains(i) { browser?.picked = [i] } } else { browser?.picked = [] }
        window?.makeFirstResponder(self)
        return browser?.contextMenu()
    }
    override func acceptsPreviewPanelControl(_ p: QLPreviewPanel!) -> Bool { true }
    override func beginPreviewPanelControl(_ p: QLPreviewPanel!) { p.dataSource = browser; p.delegate = browser }
    override func endPreviewPanelControl(_ p: QLPreviewPanel!) { p.dataSource = nil; p.delegate = nil }
}

final class Tile: NSCollectionViewItem {
    static let id = NSUserInterfaceItemIdentifier("tile")
    private var request: QLThumbnailGenerator.Request?
    var path = ""
    var tile: TileView { view as! TileView }
    override func loadView() { view = TileView(); textField = tile.name }
    override var isSelected: Bool { didSet { tile.selected = isSelected } }
    override var highlightState: NSCollectionViewItem.HighlightState { didSet { tile.target = highlightState == .asDropTarget } }
    override var draggingImageComponents: [NSDraggingImageComponent] {
        let i = dragChip(tile.art.image, thumb: tile.art.isThumb, tile.name.stringValue)
        let c = NSDraggingImageComponent(key: .icon)
        c.contents = i
        c.frame = NSRect(x: (view.bounds.width - i.size.width) / 2, y: view.bounds.midY - 17, width: i.size.width, height: 34)
        return [c]
    }
    override func prepareForReuse() {
        super.prepareForReuse()
        if let r = request { QLThumbnailGenerator.shared.cancel(r); request = nil }
    }
    func show(_ e: Entry, path: String, cut: Bool) {
        self.path = path
        tile.name.stringValue = (e.name as NSString).lastPathComponent
        tile.name.isEditable = false
        tile.name.drawsBackground = false
        tile.toolTip = path
        tile.art.isThumb = false
        tile.art.isFaded = cut || e.isHidden
        tile.art.image = Art.icon(e, path: path, large: true) { [weak self] i in if self?.path == path { self?.tile.art.image = i } }
        guard Thumbs.suits(e, path: path, small: false) else { return }
        let (ready, r) = Thumbs.get(e, path: path, side: 180) { [weak self] i in if self?.path == path { self?.put(i) } }
        request = r
        if let ready { put(ready) }
    }
    private func put(_ i: NSImage) { tile.art.isThumb = true; tile.art.image = i }
}

final class TileView: NSView {
    let art = ArtView()
    let name = NSTextField(wrappingLabelWithString: "")
    private lazy var hover = Fade(self)
    private lazy var glow = Fade(self)
    var selected = false { didSet { glow.set(selected) } }
    var target = false { didSet { needsDisplay = true } }
    private var inside = false { didSet { hover.set(inside) } }
    init() {
        super.init(frame: .zero)
        name.alignment = .center
        name.font = .systemFont(ofSize: 12)
        name.textColor = Theme.text
        name.maximumNumberOfLines = 2
        name.lineBreakMode = .byTruncatingMiddle
        name.cell?.truncatesLastVisibleLine = true
        name.isSelectable = false
        addSubview(art); addSubview(name)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        let h = bounds.height
        art.frame = NSRect(x: 12, y: 46, width: bounds.width - 24, height: h - 56)
        name.frame = NSRect(x: 6, y: 8, width: bounds.width - 12, height: 33)
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackHover()
    }
    override func mouseEntered(with e: NSEvent) { inside = true }
    override func mouseExited(with e: NSEvent) { inside = false }
    override func draw(_ r: NSRect) {
        if hover.value > 0 { fillRound(bounds, 9, Theme.hover.faded(hover.value * (1 - glow.value))) }
        if glow.value > 0 { fillRound(bounds, 9, Theme.select.faded(glow.value)) }
        if target || glow.value > 0 {
            Theme.accent.withAlphaComponent(target ? 1 : 0.55 * glow.value).setStroke()
            let p = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.75, dy: 0.75), xRadius: 9, yRadius: 9)
            p.lineWidth = target ? 2 : 1
            p.stroke()
        }
    }
}

extension Browser: NSCollectionViewDataSource, NSCollectionViewDelegate {
    func collectionView(_ c: NSCollectionView, numberOfItemsInSection s: Int) -> Int { rows.count }
    func collectionView(_ c: NSCollectionView, itemForRepresentedObjectAt i: IndexPath) -> NSCollectionViewItem {
        let t = c.makeItem(withIdentifier: Tile.id, for: i) as! Tile
        if i.item < rows.count { let p = full(rows[i.item]); t.show(rows[i.item], path: p, cut: isPale(p)) }
        return t
    }
    func collectionView(_ c: NSCollectionView, didSelectItemsAt i: Set<IndexPath>) { selectionChanged() }
    func collectionView(_ c: NSCollectionView, didDeselectItemsAt i: Set<IndexPath>) { selectionChanged() }
    func collectionView(_ c: NSCollectionView, pasteboardWriterForItemAt i: IndexPath) -> NSPasteboardWriting? { URL(fileURLWithPath: full(rows[i.item])) as NSURL }
    func collectionView(_ c: NSCollectionView, draggingSession s: NSDraggingSession, willBeginAt p: NSPoint, forItemsAt i: Set<IndexPath>) { if i.count > 1 { s.draggingFormation = .pile } }
    func collectionView(_ c: NSCollectionView, validateDrop i: NSDraggingInfo, proposedIndexPath p: AutoreleasingUnsafeMutablePointer<NSIndexPath>, dropOperation op: UnsafeMutablePointer<NSCollectionView.DropOperation>) -> NSDragOperation {
        let r = p.pointee.item
        if op.pointee == .on, r < rows.count, rows[r].isFolder {
            let d = full(rows[r])
            return Clip.paths(i.draggingPasteboard).contains(d) ? [] : dropOperation(i, into: d)
        }
        if searching { return [] }
        op.pointee = .before
        p.pointee = NSIndexPath(forItem: rows.count, inSection: 0)
        return dropOperation(i, into: path)
    }
    func collectionView(_ c: NSCollectionView, acceptDrop i: NSDraggingInfo, indexPath p: IndexPath, dropOperation op: NSCollectionView.DropOperation) -> Bool {
        accept(i, into: op == .on && p.item < rows.count && rows[p.item].isFolder ? full(rows[p.item]) : path)
    }
}
