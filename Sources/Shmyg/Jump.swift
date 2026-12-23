import AppKit
import ShmygCore

/// Куда ходят чаще и недавно, то и предлагаем первым.
enum Visits {
    private static let key = "visits"
    static var all: [String: [Double]] { UserDefaults.standard.dictionary(forKey: key) as? [String: [Double]] ?? [:] }
    static func add(_ p: String) {
        var v = all
        let old = v[p] ?? [0, 0]
        v[p] = [old[0] + 1, Date().timeIntervalSince1970]
        if v.count > 300 { for k in v.keys.sorted(by: { weight(v[$0]!) < weight(v[$1]!) }).prefix(50) { v[k] = nil } }
        UserDefaults.standard.set(v, forKey: key)
    }
    static func forget(_ p: String) {
        var v = all
        v[p] = nil
        UserDefaults.standard.set(v, forKey: key)
    }
    static func weight(_ v: [Double]) -> Double {
        let days = (Date().timeIntervalSince1970 - v[1]) / 86_400
        return v[0] / (1 + max(0, days))
    }
}

/// «Прыжок»: несколько букв имени — и ты в папке, где бы она ни лежала.
final class Jump: NSPanel, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {
    private static var current: Jump?
    private weak var browser: Browser?
    private let input = NSTextField()
    private let list = NSTableView()
    private var pool = [(path: String, key: [UInt8], weight: Double)]()
    private var found = [String]()

    static func show(over b: Browser) {
        current?.close()
        let j = Jump(b)
        current = j
        guard let w = b.window else { return }
        j.setFrameOrigin(NSPoint(x: w.frame.midX - j.frame.width / 2, y: w.frame.maxY - j.frame.height - 110))
        j.makeKeyAndOrderFront(nil)
        j.makeFirstResponder(j.input)
    }

    private init(_ b: Browser) {
        browser = b
        super.init(contentRect: NSRect(x: 0, y: 0, width: 560, height: 400), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isReleasedWhenClosed = false
        isMovableByWindowBackground = true
        delegate = self
        title = tr("Прыжок", "Jump")
        let back = Panel(Theme.surface)
        contentView = back
        input.placeholderString = tr("Куда шмыгнуть?", "Where to dash?")
        input.font = .systemFont(ofSize: 20)
        input.textColor = Theme.text
        input.isBordered = false
        input.drawsBackground = false
        input.focusRingType = .none
        input.delegate = self
        let col = NSTableColumn(identifier: .init("p"))
        list.addTableColumn(col)
        list.headerView = nil
        list.rowHeight = 44
        list.style = .plain
        list.focusRingType = .none
        list.backgroundColor = .clear
        list.dataSource = self
        list.delegate = self
        list.refusesFirstResponder = true
        list.target = self
        list.action = #selector(take)
        list.setAccessibilityLabel(tr("Подходящие папки", "Matching folders"))
        let scroll = NSScrollView()
        scroll.documentView = list
        slim(scroll)
        let line = NSBox()
        line.boxType = .separator
        for v in [input, line, scroll] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            back.addSubview(v)
        }
        NSLayoutConstraint.activate([
            input.topAnchor.constraint(equalTo: back.topAnchor, constant: 16), input.leadingAnchor.constraint(equalTo: back.leadingAnchor, constant: 18),
            input.trailingAnchor.constraint(equalTo: back.trailingAnchor, constant: -18),
            line.topAnchor.constraint(equalTo: input.bottomAnchor, constant: 12), line.leadingAnchor.constraint(equalTo: back.leadingAnchor), line.trailingAnchor.constraint(equalTo: back.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: line.bottomAnchor, constant: 4), scroll.leadingAnchor.constraint(equalTo: back.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: back.trailingAnchor), scroll.bottomAnchor.constraint(equalTo: back.bottomAnchor, constant: -6),
        ])
        gather()
    }

    override var canBecomeKey: Bool { true }
    var first: String? { found.first }
    func enter(_ s: String) { input.stringValue = s; match() }

    private func gather() {
        let visits = Visits.all
        let home = NSHomeDirectory()
        var weights = visits.mapValues(Visits.weight)
        for p in [home, home + "/Desktop", home + "/Downloads", home + "/Documents", "/Applications"] + volumes().map(\.path) { weights[p] = weights[p] ?? 0 }
        set(weights)
        // Плюс папки внутри любимых. Сетевые не обходим: прыжок должен открываться мгновенно.
        diskQueue.async { [weak self] in
            var more = weights
            // Удалённые папки забываем, иначе они вытесняют живые. Сетевые не трогаем: диск мог просто отключиться.
            let guarded = Browser.shy()
            let dead = visits.keys.filter { !isNetworkPath($0) && !personal($0, guarded) && !FileManager.default.fileExists(atPath: $0) }
            dead.forEach { more[$0] = nil }
            // В личные папки, которые в этот раз ещё не открывали, прыжок сам не заглядывает: иначе мак спросит о доступе.
            let top = visits.filter { v in !dead.contains(v.key) && !personal(v.key, guarded) && !isNetworkPath(v.key) && v.key != "/" }
                .sorted { Visits.weight($0.value) > Visits.weight($1.value) }.prefix(12).map(\.key)
            for p in top {
                for e in (try? listDirectory(p)) ?? [] where e.isFolder && !e.isHidden { let c = join(p, e.name); more[c] = more[c] ?? 0 }
            }
            onMain { dead.forEach(Visits.forget); self?.set(more) }
        }
    }

    private func set(_ w: [String: Double]) {
        pool = w.map { ($0.key, sortKey(Place.title($0.key)), $0.value) }
        match()
    }

    private func match() {
        let text = input.stringValue.trimmingCharacters(in: .whitespaces)
        func pick(_ n: [UInt8]) -> [String] {
            pool.compactMap { p in fuzzy(p.key, n).map { (p.path, Double($0) + min(p.weight, 50) * 3) } }
                .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }.prefix(40).map(\.0)
        }
        found = pick(sortKey(text))
        if found.isEmpty { found = pick(sortKey(swapLayout(text))) }
        list.reloadData()
        if !found.isEmpty { list.selectRowIndexes([0], byExtendingSelection: false); list.scrollRowToVisible(0) }
    }

    func controlTextDidChange(_ n: Notification) { match() }

    func control(_ c: NSControl, textView: NSTextView, doCommandBy s: Selector) -> Bool {
        switch s {
        case #selector(NSResponder.moveDown(_:)): move(1)
        case #selector(NSResponder.moveUp(_:)): move(-1)
        case #selector(NSResponder.insertNewline(_:)): take()
        case #selector(NSResponder.cancelOperation(_:)): close()
        default: return false
        }
        return true
    }
    private func move(_ d: Int) {
        guard !found.isEmpty else { return }
        let r = (list.selectedRow + d + found.count) % found.count
        list.selectRowIndexes([r], byExtendingSelection: false)
        list.scrollRowToVisible(r)
    }

    @objc private func take() {
        let text = input.stringValue
        let b = browser
        if text.hasPrefix("/") || text.hasPrefix("~") { close(); b?.typed(text); return }
        guard list.selectedRow >= 0, list.selectedRow < found.count else { NSSound.beep(); return }
        let p = found[list.selectedRow]
        close()
        b?.go(p)
        b?.window?.makeKeyAndOrderFront(nil)
    }

    func windowDidResignKey(_ n: Notification) { close() }
    func windowWillClose(_ n: Notification) { if Jump.current === self { onMain { Jump.current = nil } } }

    func numberOfRows(in t: NSTableView) -> Int { found.count }
    func tableView(_ t: NSTableView, rowViewForRow r: Int) -> NSTableRowView? { let v = HoverRow(); return v }
    func tableView(_ t: NSTableView, viewFor c: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("jump")
        let v = t.makeView(withIdentifier: id, owner: nil) as? JumpCell ?? { let v = JumpCell(); v.identifier = id; return v }()
        let p = found[row]
        v.textField?.stringValue = Place.title(p)
        v.sub.stringValue = (p as NSString).abbreviatingWithTildeInPath
        v.art.image = Art.folder(Place.emblem(p))
        return v
    }
}

final class JumpCell: NSTableCellView {
    let art = ArtView()
    let sub = NSTextField(labelWithString: "")
    override init(frame: NSRect) {
        super.init(frame: frame)
        let t = NSTextField(labelWithString: "")
        t.font = .systemFont(ofSize: 14, weight: .medium)
        sub.font = .systemFont(ofSize: 11)
        sub.textColor = Theme.dim
        t.textColor = Theme.text
        sub.lineBreakMode = .byTruncatingMiddle
        for v in [art, t, sub] as [NSView] { addSubview(v) }
        textField = t
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        art.frame = NSRect(x: 20, y: (bounds.height - 26) / 2, width: 26, height: 26)
        textField?.frame = NSRect(x: 58, y: bounds.height / 2 - 1, width: bounds.width - 74, height: 18)
        sub.frame = NSRect(x: 58, y: bounds.height / 2 - 17, width: bounds.width - 74, height: 15)
    }
}

/// Лежит ли путь в папке, куда сейчас нельзя соваться без спроса.
func personal(_ path: String, _ shy: (String) -> Bool) -> Bool {
    var p = path
    while p.count > 1 { if shy(p) { return true }; p = (p as NSString).deletingLastPathComponent }
    return false
}
