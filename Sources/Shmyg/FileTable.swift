import AppKit
import Quartz
import ShmygCore

class FileTable: NSTableView {
    weak var browser: Browser?

    private var hovered = -1 {
        didSet {
            guard hovered != oldValue else { return }
            for (r, on) in [(oldValue, false), (hovered, true)] where r >= 0 && r < numberOfRows { (rowView(atRow: r, makeIfNecessary: false) as? HoverRow)?.inside = on }
        }
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas where t.owner === self && t.options.contains(.mouseMoved) { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    override func mouseMoved(with e: NSEvent) { hovered = row(at: convert(e.locationInWindow, from: nil)) }
    override func mouseExited(with e: NSEvent) { hovered = -1 }
    override func scrollWheel(with e: NSEvent) { hovered = -1; super.scrollWheel(with: e) }
    override func reloadData() { hovered = -1; super.reloadData() }
    override func otherMouseUp(with e: NSEvent) {
        let r = row(at: convert(e.locationInWindow, from: nil))
        if e.buttonNumber == 2, r >= 0 { browser?.openAside(r) }
    }
    /// С имени файл тащится, с пустого места строки начинается рамка — как в проводнике.
    override func mouseDown(with e: NSEvent) {
        Hint.hide()
        let p = convert(e.locationInWindow, from: nil), r = row(at: p)
        if e.clickCount == 1, let b = browser, isBlank(p, r), !(r >= 0 && selectedRowIndexes.contains(r)) {
            if Marquee.track(in: self, from: e, browser: b, hits: { [unowned self] box in
                let n = self.rows(in: NSRect(x: 0, y: box.minY, width: self.bounds.width, height: max(1, box.height)))
                return n.length > 0 ? IndexSet(integersIn: n.location..<(n.location + n.length)) : []
            }) { return }
            if r < 0 { b.picked = []; window?.makeFirstResponder(self) }
        }
        super.mouseDown(with: e)
    }
    func isBlank(_ p: NSPoint, _ r: Int) -> Bool {
        guard r >= 0 else { return true }
        let c = column(withIdentifier: .init("name"))
        guard column(at: p) == c, let v = view(atColumn: c, row: r, makeIfNecessary: false) as? NameCell else { return true }
        return v.convert(p, from: self).x > v.nameEnd
    }
    override func keyDown(with e: NSEvent) { if browser?.handleKey(e) != true { super.keyDown(with: e) } }

    override func menu(for e: NSEvent) -> NSMenu? {
        let r = row(at: convert(e.locationInWindow, from: nil))
        if r < 0 { browser?.picked = [] } else if !selectedRowIndexes.contains(r) { selectRowIndexes([r], byExtendingSelection: false) }
        window?.makeFirstResponder(self)
        return browser?.contextMenu()
    }

    override func acceptsPreviewPanelControl(_ p: QLPreviewPanel!) -> Bool { true }
    override func beginPreviewPanelControl(_ p: QLPreviewPanel!) { p.dataSource = browser; p.delegate = browser }
    override func endPreviewPanelControl(_ p: QLPreviewPanel!) { p.dataSource = nil; p.delegate = nil }
}

/// Строка с плавным наведением и выделением вместо синей заливки.
class HoverRow: NSTableRowView {
    private lazy var hover = Fade(self)
    lazy var glow = Fade(self)
    var inside = false { didSet { hover.set(inside) } }
    override var isSelected: Bool { didSet { glow.set(isSelected, animated: superview != nil) } }
    override var isEmphasized: Bool { get { super.isEmphasized } set { super.isEmphasized = newValue; needsDisplay = true } }
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
    override func prepareForReuse() { super.prepareForReuse(); inside = false; hover.set(false, animated: false); glow.set(false, animated: false) }
    override func drawBackground(in r: NSRect) {
        let f = bounds.insetBy(dx: 8, dy: 1)
        if hover.value > 0 && glow.value < 1 { fillRound(f, 7, Theme.hover.faded(hover.value * (1 - glow.value))) }
        if glow.value > 0 { drawGlow(f) }
    }
    func drawGlow(_ f: NSRect) { fillRound(f, 7, (isEmphasized ? Theme.select : Theme.selectIdle).faded(glow.value)) }
    override func drawSelection(in r: NSRect) {}
    override func drawDraggingDestinationFeedback(in r: NSRect) {
        let f = bounds.insetBy(dx: 9, dy: 2), p = NSBezierPath(roundedRect: f, xRadius: 7, yRadius: 7)
        Theme.select.setFill(); p.fill()
        p.lineWidth = 2
        Theme.accent.setStroke(); p.stroke()
    }
}

/// Плоская шапка: подписи и стрелка сортировки, без рамок.
final class FlatHeader: NSTableHeaderView {
    override func draw(_ r: NSRect) {
        Theme.surface.setFill(); bounds.fill()
        Theme.line.setFill(); NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1).fill()
        guard let t = tableView else { return }
        let sort = t.sortDescriptors.first
        for (i, c) in t.tableColumns.enumerated() {
            let f = headerRect(ofColumn: i), on = sort?.key == c.identifier.rawValue
            let s = NSAttributedString(string: c.title, attributes: [.font: NSFont.systemFont(ofSize: 11.5, weight: on ? .semibold : .medium), .foregroundColor: on ? Theme.text : Theme.dim])
            let size = s.size(), right = c.identifier.rawValue == "size"
            let x = right ? f.maxX - 20 - size.width : f.minX + (i == 0 ? 18 : 4)
            s.draw(at: NSPoint(x: x, y: (bounds.height - size.height) / 2))
            if on { drawSymbol(sort!.ascending ? "chevron.up" : "chevron.down", in: NSRect(x: right ? x - 15 : x + size.width + 3, y: 0, width: 12, height: bounds.height), size: 7.5, weight: .bold, color: Theme.accent) }
            if i > 0 { Theme.line.setFill(); NSRect(x: f.minX - 5, y: 9, width: 1, height: bounds.height - 18).fill() }
        }
    }
}

final class NameCell: NSTableCellView {
    let art = ArtView()
    override init(frame: NSRect) {
        super.init(frame: frame)
        let t = NSTextField(labelWithString: "")
        t.lineBreakMode = .byTruncatingMiddle
        t.font = .systemFont(ofSize: 13)
        addSubview(art); addSubview(t)
        textField = t
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        art.frame = NSRect(x: 17, y: (bounds.height - 21) / 2, width: 21, height: 21)
        textField?.frame = NSRect(x: 46, y: (bounds.height - 17) / 2, width: max(0, bounds.width - 52), height: 17)
    }
    /// Где кончается имя: правее уже пустое место.
    var nameEnd: CGFloat { min(bounds.width, 46 + ceil(textField?.attributedStringValue.size().width ?? 0) + 8) }
    override var draggingImageComponents: [NSDraggingImageComponent] {
        let i = dragChip(art.image, thumb: art.isThumb, ((objectValue as? String ?? textField?.stringValue ?? "") as NSString).lastPathComponent)
        let c = NSDraggingImageComponent(key: .icon)
        c.contents = i
        c.frame = NSRect(x: 8, y: (bounds.height - i.size.height) / 2, width: i.size.width, height: i.size.height)
        return [c]
    }
    /// Имя ярко, расширение тише; у находки следом папка, где она лежит, а совпавшие буквы подсвечены.
    func show(_ e: Entry, at place: String? = nil, marking text: String = "") {
        let name = (e.name as NSString).lastPathComponent as NSString
        let base = e.isFolder || name.pathExtension.isEmpty ? name.length : (name.deletingPathExtension as NSString).length
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = place == nil ? .byTruncatingMiddle : .byTruncatingTail
        let s = NSMutableAttributedString(string: name as String, attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: Theme.faint])
        s.addAttribute(.foregroundColor, value: Theme.text, range: NSRange(location: 0, length: base))
        let q = Query(text)
        for words in [q.words, q.other] where !words.isEmpty {
            let spots = words.map { name.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) }
            guard spots.allSatisfy({ $0.location != NSNotFound }) else { continue }
            for r in spots { s.addAttributes([.foregroundColor: Theme.accent, .font: NSFont.systemFont(ofSize: 13, weight: .semibold)], range: r) }
            break
        }
        if let place { s.append(NSAttributedString(string: "    " + place, attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: Theme.faint])) }
        s.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: s.length))
        textField?.attributedStringValue = s
    }
}

/// Размер: число и единица стоят столбиками, крупное ярче мелкого. «…» — ещё считаю, «>» — на деле больше.
final class SizeCell: NSTableCellView {
    var bytes: Int64? { didSet { needsDisplay = true; setAccessibilityLabel(bytes.map(formatSize) ?? "") } }
    var waits = false { didSet { needsDisplay = true } }
    var isPartial = false { didSet { needsDisplay = true } }
    override func isAccessibilityElement() -> Bool { bytes != nil }
    override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
    override var draggingImageComponents: [NSDraggingImageComponent] { [] }
    override func draw(_ r: NSRect) {
        let edge = bounds.width - 18
        func put(_ s: String, right: CGFloat? = nil, left: CGFloat? = nil, _ size: CGFloat, _ w: NSFont.Weight, _ c: NSColor) {
            let t = NSAttributedString(string: s, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: w), .foregroundColor: c])
            let z = t.size()
            t.draw(at: NSPoint(x: left ?? (right! - z.width), y: (bounds.height - z.height) / 2))
        }
        guard let bytes else { put(waits ? "…" : "—", right: edge, 12, .regular, Theme.faint); return }
        if bytes == 0 { put(tr("пусто", "empty"), right: edge, 12, .regular, Theme.faint); return }
        let p = formatSize(bytes).split(separator: " ").map(String.init)
        let big = bytes >= 1 << 30, mid = bytes >= 1 << 20
        put((isPartial ? "> " : "") + p[0], right: edge - 25, 12.5, big ? .semibold : .regular, mid ? Theme.text : Theme.dim)
        put(p[1], left: edge - 21, 11, .medium, big ? Theme.accent : mid ? Theme.dim : Theme.faint)
    }
}

final class TextCell: NSTableCellView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        let t = NSTextField(labelWithString: "")
        t.lineBreakMode = .byTruncatingTail
        t.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        t.textColor = Theme.dim
        addSubview(t)
        textField = t
    }
    required init?(coder: NSCoder) { fatalError() }
    override var draggingImageComponents: [NSDraggingImageComponent] { [] }
    override func layout() {
        super.layout()
        textField?.frame = NSRect(x: 2, y: (bounds.height - 16) / 2, width: max(0, bounds.width - 6), height: 16)
    }
}

/// Надпись поверх списка не перехватывает мышь, кроме кнопки в ней.
final class PassStack: NSStackView {
    override func hitTest(_ p: NSPoint) -> NSView? {
        let v = super.hitTest(p)
        return v is NSButton ? v : nil
    }
}

final class BrowserWindow: NSWindow {
    weak var browser: Browser?
    /// В проверках окно живёт за краем экрана и никому не мешает.
    override func constrainFrameRect(_ f: NSRect, to s: NSScreen?) -> NSRect { quiet ? f : super.constrainFrameRect(f, to: s) }
    // Без этого ⌘Z забирает себе окно.
    @objc(undo:) func undoFiles(_ s: Any?) { History.undo() }
    override func validateMenuItem(_ i: NSMenuItem) -> Bool {
        if i.action == #selector(undoFiles(_:)) { return !History.isEmpty }
        return super.validateMenuItem(i)
    }
    override func sendEvent(_ e: NSEvent) {
        // Боковые кнопки мыши: назад и вперёд.
        if e.type == .otherMouseDown {
            if browser?.veil != nil { return }
            if e.buttonNumber == 3 { browser?.back(nil); return }
            if e.buttonNumber == 4 { browser?.forward(nil); return }
        }
        super.sendEvent(e)
    }
}
