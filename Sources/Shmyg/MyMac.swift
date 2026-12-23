import AppKit
import ShmygCore

/// «Мой мак»: все диски на одной странице и насколько каждый заполнен.
final class MyMac: NSView {
    var go: (Node) -> Void = { _ in }
    var tidy: (Node) -> Void = { _ in }
    var menuFor: (Node) -> NSMenu? = { _ in nil }
    private(set) var cards = [DiskCard]()
    private var heads = [(String, CGFloat)]()
    private(set) var at = -1 { didSet { for (i, c) in cards.enumerated() { c.chosen = i == at } } }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    func show(_ nodes: [Node]) {
        let old = at >= 0 && at < cards.count ? cards[at].node.path : nil
        cards.forEach { $0.removeFromSuperview() }
        cards = nodes.map { n in
            let c = DiskCard(n)
            c.open = { [weak self] in self?.go(n) }
            c.tidy = { [weak self] in self?.tidy(n) }
            c.menuMaker = { [weak self] in self?.menuFor(n) }
            addSubview(c)
            return c
        }
        at = old.flatMap { o in cards.firstIndex { $0.node.path == o } } ?? -1
        needsLayout = true
    }

    private func isFile(_ n: Node) -> Bool { n.offline == nil && Disks.of(n.path) == .image }
    /// Карточек в ряду: стрелки вверх и вниз ходят по рядам.
    private(set) var columns = 1
    override func layout() {
        super.layout()
        heads = []
        let side: CGFloat = 26, gap: CGFloat = 16, room = bounds.width - side * 2
        // Все диски вместе, одной сеткой во всю ширину: что это за диск, написано на нём самом.
        let disks = cards.filter { !isFile($0.node) }, files = cards.filter { isFile($0.node) }
        let fit = max(1, Int((room + gap) / (300 + gap)))
        columns = max(1, min(fit, max(disks.count, files.isEmpty ? 1 : 2)))
        let w = floor((room - gap * CGFloat(columns - 1)) / CGFloat(columns))
        var y: CGFloat = 20
        for (title, list, h) in [(tr("Диски", "Disks"), disks, CGFloat(188)), (tr("Открытые установщики .dmg", "Open .dmg Installers"), files, 68)] where !list.isEmpty {
            heads.append((title, y))
            y += 30
            for (i, c) in list.enumerated() { c.frame = NSRect(x: side + CGFloat(i % columns) * (w + gap), y: y + CGFloat(i / columns) * (h + gap), width: w, height: h) }
            y += CGFloat((list.count + columns - 1) / columns) * (h + gap) + 14
        }
        let need = max(y, enclosingScrollView?.contentView.bounds.height ?? 0)
        if abs(frame.height - need) > 0.5 { setFrameSize(NSSize(width: frame.width, height: need)) }
        needsDisplay = true
    }
    override func draw(_ r: NSRect) {
        for (t, y) in heads { (t as NSString).draw(at: NSPoint(x: 27, y: y), withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: Theme.dim]) }
    }

    override func keyDown(with e: NSEvent) {
        switch e.keyCode {
        case 123: move(-1)
        case 124: move(1)
        case 126: move(-columns)
        case 125: move(columns)
        case 36, 76: if cards.indices.contains(at) { go(cards[at].node) }
        default: if (window?.windowController as? Browser)?.handleKey(e) != true { super.keyDown(with: e) }
        }
    }
    private func move(_ d: Int) {
        guard !cards.isEmpty else { return }
        at = at < 0 ? 0 : min(max(at + d, 0), cards.count - 1)
        cards[at].scrollToVisible(cards[at].bounds)
    }
    override func mouseDown(with e: NSEvent) { at = -1; window?.makeFirstResponder(self) }
}

final class DiskCard: NSView {
    let node: Node
    var open: () -> Void = {}, tidy: () -> Void = {}, menuMaker: () -> NSMenu? = { nil }
    var chosen = false { didSet { needsDisplay = true } }
    private lazy var hover = Fade(self)
    private let art = ArtView()
    private var broom: FlatButton?
    private var kind: DiskKind { Disks.of(node.path) }

    init(_ n: Node) {
        node = n
        super.init(frame: .zero)
        art.image = Art.disk(kind)
        art.alphaValue = n.offline == nil ? 1 : 0.45
        addSubview(art)
        if n.offline == nil {
            let b = kind == .image
                ? FlatButton("eject.fill", tr("Закрыть", "Close"), tr("Закрыть открытый файл .dmg. Сам файл останется там, где лежит", "Close the open .dmg file. The file itself stays where it is"), caption: tr("Закрыть", "Close"), target: self, action: #selector(clean))
                : FlatButton("sparkles", tr("Уборка", "Cleanup"), tr("Покажет, что на этом диске хлам, что забыто и где одинаковые файлы", "Shows what is junk on this disk, what is forgotten and where identical files are"), caption: tr("Уборка", "Cleanup"), target: self, action: #selector(clean))
            b.tint = Theme.accent; b.isPill = true
            addSubview(b)
            broom = b
        }
        toolTip = [kind.title, kind.about].joined(separator: "\n")
        setAccessibilityLabel(n.title + ", " + kind.title + ". " + words)
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func clean() { tidy() }
    /// Уборка этого диска идёт прямо сейчас — проценты на его же кнопке.
    func progress(_ percent: Int?) { if kind != .image { broom?.caption = tr("Уборка", "Cleanup") + (percent.map { " · \($0)%" } ?? ""); needsLayout = true } }

    override var isFlipped: Bool { true }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityPerformPress() -> Bool { open(); return true }
    override func layout() {
        super.layout()
        let big = bounds.height > 90, s: CGFloat = big ? 54 : 40
        art.frame = NSRect(x: 18, y: big ? 18 : (bounds.height - s) / 2, width: s, height: s)
        if let b = broom { let z = b.intrinsicContentSize; b.frame = NSRect(x: bounds.width - z.width - 14, y: big ? bounds.height - 44 : (bounds.height - 30) / 2, width: z.width, height: 30) }
    }
    override func updateTrackingAreas() { super.updateTrackingAreas(); trackHover() }
    override func mouseEntered(with e: NSEvent) { hover.set(true) }
    override func mouseExited(with e: NSEvent) { hover.set(false) }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    private var held = false
    override func mouseDown(with e: NSEvent) { Hint.hide(); held = true }
    override func mouseUp(with e: NSEvent) { if held && bounds.contains(convert(e.locationInWindow, from: nil)) { open() }; held = false }
    override func menu(for e: NSEvent) -> NSMenu? { menuMaker() }

    var used: CGFloat? { node.space.map { CGFloat(1 - Double($0.free) / Double($0.total)) } }
    /// То же, что на карточке, одной строкой.
    var words: String {
        if node.offline != nil { return tr("Не подключён. Нажми, и подключу", "Not connected. Click to connect") }
        if kind == .image { return tr("Не диск, а открытый файл", "Not a disk but an open file") }
        guard let s = node.space else { return tr("Узнаю, сколько места…", "Finding out how much space there is…") }
        return tr("Свободно \(formatSize(s.free)) из \(formatSize(s.total))", "\(formatSize(s.free)) free of \(formatSize(s.total))")
    }

    override func draw(_ r: NSRect) {
        let p = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.75, dy: 0.75), xRadius: 12, yRadius: 12)
        Theme.field.setFill(); p.fill()
        if hover.value > 0 { Theme.hover.faded(hover.value).setFill(); p.fill() }
        (chosen ? Theme.accent : Theme.line).setStroke(); p.lineWidth = chosen ? 2 : 1; p.stroke()
        let x = art.frame.maxX + 14
        let cut = NSMutableParagraphStyle()
        cut.lineBreakMode = .byTruncatingTail
        func text(_ s: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ weight: NSFont.Weight, _ c: NSColor, _ width: CGFloat) {
            NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: c, .paragraphStyle: cut]).draw(with: NSRect(x: x, y: y, width: width, height: size * 1.6), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
        guard bounds.height > 90 else {
            let w = bounds.width - x - 14 - (broom.map { $0.frame.width + 10 } ?? 0)
            text(node.title, x, 15, 14, .semibold, Theme.text, w); text(words, x, 35, 12, .regular, Theme.dim, w)
            return
        }
        let side: CGFloat = 18, w = bounds.width - side * 2
        text(node.title, x, 24, 16, .semibold, Theme.text, bounds.width - x - side)
        text(kind.title, x, 46, 12, .regular, Theme.dim, bounds.width - x - side)
        guard node.offline == nil, let space = node.space, let used else { text(words, side, 96, 13, .regular, Theme.dim, w); return }
        // Главное число — сколько ещё влезет.
        let free = NSMutableAttributedString(string: formatSize(space.free), attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 24, weight: .bold), .foregroundColor: Theme.text])
        free.append(NSAttributedString(string: tr("  свободно из ", "  free of ") + formatSize(space.total), attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: Theme.dim]))
        free.draw(with: NSRect(x: side, y: 84, width: w, height: 32), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        let bar = NSRect(x: side, y: 122, width: w, height: 8)
        fillRound(bar, 4, Theme.press)
        let c = used > 0.95 ? Kind.pdf.color : used > 0.85 ? Kind.audio.color : Theme.accent
        fillRound(NSRect(x: bar.minX, y: bar.minY, width: max(8, bar.width * used), height: 8), 4, c)
        let full = Int((used * 100).rounded())
        text(full == 0 ? tr("почти пустой", "almost empty") : tr("занято \(full) %", "\(full)% used"), side, 150, 12.5, .medium, used > 0.85 ? c : Theme.dim, w - (broom?.frame.width ?? 0) - 12)
    }
}

/// Что за мак: для сведений справа.
enum Machine {
    private static func ask(_ key: String) -> String? {
        var n = 0
        guard sysctlbyname(key, nil, &n, nil, 0) == 0, n > 0 else { return nil }
        var b = [CChar](repeating: 0, count: n)
        return sysctlbyname(key, &b, &n, nil, 0) == 0 ? String(cString: b) : nil
    }
    static var facts: [(String, String)] {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return [(tr("Процессор", "Processor"), ask("machdep.cpu.brand_string") ?? "Apple"), (tr("Память", "Memory"), tr("\(ProcessInfo.processInfo.physicalMemory / 1_073_741_824) ГБ", "\(ProcessInfo.processInfo.physicalMemory / 1_073_741_824) GB")),
                (tr("Система", "System"), "macOS \(v.majorVersion).\(v.minorVersion)" + (v.patchVersion > 0 ? ".\(v.patchVersion)" : ""))]
    }
}
