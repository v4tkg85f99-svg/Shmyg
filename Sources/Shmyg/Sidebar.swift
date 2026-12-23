import AppKit
import ShmygCore

final class Node {
    let title: String, path: String
    var space: (free: Int64, total: Int64)?
    var children: [Node]?
    var volume: Volume?
    var offline: String?
    let isGroup: Bool
    init(_ title: String, _ path: String, group: Bool = false, children: [Node]? = nil) {
        self.title = title; self.path = path; isGroup = group; self.children = children
    }
}

final class Sidebar: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuDelegate {
    let outline = SideOutline()
    let scroll = NSScrollView()
    var go: (String) -> Void = { _ in }
    var drop: ([String], String, NSDragOperation) -> Void = { _, _, _ in }
    private var roots = [Node]()
    /// Диски появились, пропали или изменилось свободное место.
    var changed: () -> Void = {}
    var drives: [Node] { roots.dropFirst().flatMap { $0.children ?? [] } }
    private var quiet = false
    private static let networkKey = "networkDisks"

    override init() {
        super.init()
        let col = NSTableColumn(identifier: .init("main"))
        outline.addTableColumn(col)
        outline.outlineTableColumn = col
        outline.headerView = nil
        outline.style = .plain
        outline.backgroundColor = .clear
        outline.rowHeight = 30
        outline.intercellSpacing = NSSize(width: 0, height: 1)
        outline.indentationPerLevel = 13
        outline.focusRingType = .none
        outline.dataSource = self
        outline.delegate = self
        outline.target = self
        outline.action = #selector(clicked)
        outline.registerForDraggedTypes([.fileURL])
        outline.setAccessibilityLabel(tr("Места и диски", "Places and disks"))
        let menu = NSMenu()
        menu.delegate = self
        outline.menu = menu
        scroll.documentView = outline
        slim(scroll)
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsets(top: 6, left: 0, bottom: 10, right: 0)
        reload()
        let c = NSWorkspace.shared.notificationCenter
        for n in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
            c.addObserver(self, selector: #selector(reload), name: n, object: nil)
        }
    }
    deinit { NSWorkspace.shared.notificationCenter.removeObserver(self) }

    @objc func reload() {
        let home = NSHomeDirectory()
        let places = Node(tr("Быстрый доступ", "Quick Access"), "", group: true, children: [
            Node(tr("Мой мак", "My Mac"), Place.mac, children: []),
            Node(tr("Домой", "Home"), home),
            Node(tr("Рабочий стол", "Desktop"), home + "/Desktop"),
            Node(tr("Загрузки", "Downloads"), home + "/Downloads"),
            Node(tr("Документы", "Documents"), home + "/Documents"),
            Node(tr("Программы", "Applications"), "/Applications"),
            Node(tr("Корзина", "Trash"), home + "/.Trash"),
        ])
        var known = (args.contains("--demo") ? nil : UserDefaults.standard.dictionary(forKey: Self.networkKey) as? [String: String]) ?? [:]
        var disks = [Node]()
        for v in volumes() {
            let n = Node(v.name, v.path)
            n.volume = v
            disks.append(n)
            if let a = v.address { known[v.name] = a }
        }
        UserDefaults.standard.set(known, forKey: Self.networkKey)
        // Сетевой диск отвалился — остаётся в списке, щелчок подключает его снова.
        for (name, address) in known.sorted(by: { $0.key < $1.key }) where !disks.contains(where: { $0.title == name }) {
            let n = Node(name, "/Volumes/" + name, children: [])
            n.offline = address
            disks.append(n)
        }
        Disks.learn(volumes(), offline: known) { [weak self] in self?.outline.reloadData(); self?.roots.forEach { self?.outline.expandItem($0) }; self?.changed() }
        // Сетевые отдельно: их видно не всегда и ведут они себя медленнее.
        let far = disks.filter { $0.offline != nil || $0.volume?.isNetwork == true }, near = disks.filter { n in !far.contains { $0 === n } }
        roots = [places, Node(tr("Диски", "Disks"), "", group: true, children: near)] + (far.isEmpty ? [] : [Node(tr("По сети", "Network"), "", group: true, children: far)])
        outline.reloadData()
        roots.forEach { outline.expandItem($0) }
        measureDisks()
        changed()
    }

    /// Полоски заполнения; диск спрашиваем в стороне, чтобы сетевой не задержал.
    func measureDisks() {
        for n in roots.flatMap({ $0.children ?? [] }) where n.volume != nil {
            diskQueue.async { [weak self] in
                let c = capacity(n.path)
                onMain {
                    guard let self, c != nil, n.space?.free != c?.free else { return }
                    n.space = c
                    self.outline.reloadItem(n)
                    self.changed()
                }
            }
        }
    }

    func highlight(_ path: String) {
        quiet = true
        defer { quiet = false }
        // Ближайшее видимое место: внутри папки подсвечен её диск или родитель.
        var best = -1, length = -1
        for r in 0..<outline.numberOfRows {
            guard let p = (outline.item(atRow: r) as? Node)?.path, !p.isEmpty, p.count > length else { continue }
            if path == p || path.hasPrefix(p == "/" ? "/" : p + "/") { best = r; length = p.count }
        }
        if best >= 0 { outline.selectRowIndexes([best], byExtendingSelection: false) } else { outline.deselectAll(nil) }
    }

    private func load(_ n: Node) {
        let hidden = UserDefaults.standard.bool(forKey: "hidden")
        diskQueue.async { [weak self] in
            let dirs = sortEntries(((try? listDirectory(n.path)) ?? []).filter { $0.isFolder && (hidden || !$0.isHidden) }, by: .name, ascending: true)
            onMain {
                n.children = dirs.map { Node($0.name, join(n.path, $0.name)) }
                self?.outline.reloadItem(n, reloadChildren: true)
                self?.outline.expandItem(n)
            }
        }
    }

    func outlineView(_ o: NSOutlineView, numberOfChildrenOfItem i: Any?) -> Int { (i as? Node).map { $0.children?.count ?? 0 } ?? roots.count }
    func outlineView(_ o: NSOutlineView, child c: Int, ofItem i: Any?) -> Any { (i as? Node)?.children?[c] ?? roots[c] }
    func outlineView(_ o: NSOutlineView, isItemExpandable i: Any) -> Bool { (i as! Node).children.map { !$0.isEmpty } ?? true }
    func outlineView(_ o: NSOutlineView, heightOfRowByItem i: Any) -> CGFloat {
        let n = i as! Node
        return n.isGroup ? 32 : n.volume != nil || n.offline != nil ? 48 : 30
    }
    func outlineView(_ o: NSOutlineView, rowViewForItem i: Any) -> NSTableRowView? { SideRow() }
    func outlineView(_ o: NSOutlineView, shouldSelectItem i: Any) -> Bool { !(i as! Node).isGroup }
    func outlineView(_ o: NSOutlineView, shouldExpandItem i: Any) -> Bool {
        let n = i as! Node
        if n.children == nil { load(n); return false }
        return true
    }
    func outlineViewItemDidCollapse(_ n: Notification) {
        // При следующем раскрытии папка перечитается.
        if let node = n.userInfo?["NSObject"] as? Node, !node.isGroup { node.children = nil }
    }

    func outlineView(_ o: NSOutlineView, viewFor c: NSTableColumn?, item: Any) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("side")
        let v = o.makeView(withIdentifier: id, owner: nil) as? SideCell ?? { let v = SideCell(); v.identifier = id; return v }()
        v.node = item as? Node
        return v
    }

    @objc private func clicked() {
        guard outline.clickedRow >= 0, let n = outline.item(atRow: outline.clickedRow) as? Node, !n.isGroup else { return }
        enter(n)
    }
    func enter(_ n: Node) { if let a = n.offline, let u = URL(string: a) { NSWorkspace.shared.open(u) } else { go(n.path) } }

    func outlineView(_ o: NSOutlineView, validateDrop i: NSDraggingInfo, proposedItem item: Any?, proposedChildIndex c: Int) -> NSDragOperation {
        guard let n = item as? Node, !n.isGroup, n.offline == nil, n.path != Place.mac, c == NSOutlineViewDropOnItemIndex else { return [] }
        return dropOperation(i, into: n.path)
    }
    func outlineView(_ o: NSOutlineView, acceptDrop i: NSDraggingInfo, item: Any?, childIndex c: Int) -> Bool {
        guard let n = item as? Node else { return false }
        drop(Clip.paths(i.draggingPasteboard), n.path, dropOperation(i, into: n.path))
        return true
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard outline.clickedRow >= 0, let n = outline.item(atRow: outline.clickedRow) as? Node, !n.isGroup else { return }
        fill(menu, for: n)
    }
    /// То же меню у строки слева и у карточки в «Моём маке».
    func fill(_ menu: NSMenu, for n: Node) {
        func add(_ t: String, _ f: @escaping () -> Void) { menu.addItem(BlockItem(t, f)) }
        if n.offline != nil {
            add(tr("Убрать из списка", "Remove from List")) { [weak self] in
                var k = UserDefaults.standard.dictionary(forKey: Self.networkKey) ?? [:]
                k[n.title] = nil
                UserDefaults.standard.set(k, forKey: Self.networkKey)
                self?.reload()
            }
            return
        }
        add(tr("Открыть в новой вкладке", "Open in New Tab")) { Browser.open(n.path, tabOf: NSApp.keyWindow) }
        if Disks.isRoot(n.path), Disks.of(n.path) != .image { add(tr("Уборка", "Cleanup")) { Cleanup.show(disk: n.path) } }
        if let v = n.volume, v.path != "/" {
            add(Disks.of(v.path) == .image ? tr("Закрыть образ", "Close Image") : Disks.of(v.path).isRemote ? tr("Отключиться от диска", "Disconnect") : tr("Отключить диск", "Eject Disk")) {
                Sidebar.eject(v.path, v.name)
            }
        }
    }
    static func eject(_ path: String, _ name: String) {
        diskQueue.async {
            do { try NSWorkspace.shared.unmountAndEjectDevice(at: URL(fileURLWithPath: path)) }
            catch { onMain { report(["«\(name)»: \(error.localizedDescription)"]) } }
        }
    }
}

final class SideOutline: NSOutlineView {
    override func frameOfOutlineCell(atRow r: Int) -> NSRect {
        (item(atRow: r) as? Node)?.isGroup == true ? .zero : super.frameOfOutlineCell(atRow: r).offsetBy(dx: 5, dy: 0)
    }
    override func frameOfCell(atColumn c: Int, row r: Int) -> NSRect {
        var f = super.frameOfCell(atColumn: c, row: r)
        if (item(atRow: r) as? Node)?.isGroup == true { f.origin.x = 0 } else { f.origin.x += 3 }
        f.size.width = bounds.width - f.origin.x
        return f
    }
}

final class SideRow: HoverRow {
    override func updateTrackingAreas() { super.updateTrackingAreas(); trackHover() }
    override func mouseEntered(with e: NSEvent) { inside = subviews.compactMap { $0 as? SideCell }.first?.node?.isGroup != true }
    override func mouseExited(with e: NSEvent) { inside = false }
    override func drawGlow(_ f: NSRect) {
        fillRound(f, 7, Theme.selectIdle.faded(glow.value))
        let h = 16 * glow.value
        fillRound(NSRect(x: 8, y: bounds.midY - h / 2, width: 3, height: h), 1.5, Theme.accent)
    }
}

/// Строка боковой панели рисует себя сама: значок, имя, у дисков — полоса заполнения.
final class SideCell: NSTableCellView {
    var node: Node? {
        didSet {
            needsDisplay = true
            toolTip = node.map { n in
                guard n.volume != nil || n.offline != nil else { return n.path }
                let k = Disks.of(n.path)
                return [k.title + (n.offline != nil ? tr(", сейчас не подключён", ", not connected now") : ""), k.about, n.space.map { tr("Свободно \(formatSize($0.free)) из \(formatSize($0.total))", "\(formatSize($0.free)) free of \(formatSize($0.total))") }, n.volume?.address ?? n.offline ?? n.path].compactMap { $0 }.joined(separator: "\n")
            }
            setAccessibilityLabel(node?.title)
        }
    }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
    override var isFlipped: Bool { true }
    override func draw(_ r: NSRect) {
        guard let n = node else { return }
        let cut = NSMutableParagraphStyle()
        cut.lineBreakMode = .byTruncatingTail
        func text(_ s: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ w: NSFont.Weight, _ c: NSColor) {
            let a = NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size, weight: w), .foregroundColor: c, .paragraphStyle: cut])
            a.draw(with: NSRect(x: x, y: y, width: max(0, bounds.width - x - 12), height: 20), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
        if n.isGroup { text(n.title, 17, 11, 11, .semibold, Theme.faint); return }
        let off = n.offline != nil, disk = n.volume != nil || off, kind = Disks.of(n.path)
        let top: CGFloat = disk ? 5 : (bounds.height - 16) / 2
        let icon = NSRect(x: 2, y: top - 2, width: 20, height: 20)
        if Place.symbol(n.path) == "folder.fill" { Art.folder().draw(in: icon.insetBy(dx: 1.5, dy: 1.5), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil) }
        else { drawSymbol(Place.symbol(n.path), in: icon, size: 13, weight: .medium, color: off ? Theme.faint : Place.color(n.path)) }
        text(n.title, 28, top, 13, .regular, off ? Theme.dim : Theme.text)
        guard disk else { return }
        if off { text(kind.short + tr(" · нажми, подключу", " · click to connect"), 28, 25, 10.5, .regular, Theme.faint); return }
        // У образа место не кончается и не освобождается: полоса только путала бы.
        if kind == .image { text(kind.short + tr(", не диск", ", not a disk"), 28, 25, 10.5, .regular, Theme.faint); return }
        let bar = NSRect(x: 28, y: 26, width: max(0, bounds.width - 28 - 18), height: 4)
        fillRound(bar, 2, Theme.press)
        if let s = n.space {
            let used = CGFloat(1 - Double(s.free) / Double(s.total))
            let c = used > 0.95 ? Kind.pdf.color : used > 0.85 ? Kind.audio.color : Theme.accent
            fillRound(NSRect(x: bar.minX, y: bar.minY, width: max(4, bar.width * used), height: 4), 2, c)
            text((kind.short.isEmpty ? "" : kind.short + " · ") + tr("свободно \(formatSize(s.free))", "\(formatSize(s.free)) free"), 28, 32, 10.5, .regular, Theme.faint)
        }
    }
}

final class BlockItem: NSMenuItem {
    private let run: () -> Void
    init(_ title: String, _ run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func fire() { run() }
}

/// В пределах диска переносим, на другой диск копируем; ⌥ всегда копирует, ⌘ всегда переносит.
func dropOperation(_ i: NSDraggingInfo, into dir: String) -> NSDragOperation {
    let paths = Clip.paths(i.draggingPasteboard)
    guard !paths.isEmpty else { return [] }
    let flags = NSEvent.modifierFlags
    if flags.contains(.option) { return .copy }
    // Стандартную папку перетащить нельзя: курсор сразу покажет запрет. Скопировать с ⌥ можно.
    if (flags.contains(.command) || paths.allSatisfy { volumeKey($0) == volumeKey(dir) }) && paths.allSatisfy({ Guarded.why($0) != nil }) { return [] }
    if paths.allSatisfy({ ($0 as NSString).deletingLastPathComponent == dir || $0 == dir }) { return [] }
    if flags.contains(.command) { return .move }
    return paths.allSatisfy { volumeKey($0) == volumeKey(dir) } ? .move : .copy
}
