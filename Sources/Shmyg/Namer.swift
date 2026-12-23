import AppKit
import ShmygCore

/// Поле для нового имени. Лежит поверх списка, а не внутри строки: досчитался размер, обновилась папка,
/// переставились строки — список перерисовывается, а поле остаётся и едет за своим файлом.
/// Закрывает его только человек: Enter, Esc, Tab или щелчок в другом месте.
final class Namer: NSView, NSTextFieldDelegate {
    let path: String
    let field = NSTextField()
    private weak var browser: Browser?
    private let note = NSTextField(labelWithString: "")
    private let old: String, center: Bool
    private var monitor: Any?, watch = [NSObjectProtocol](), closed = false, busy = false
    private(set) var trouble: String? { didSet { if trouble != oldValue { note.stringValue = trouble ?? ""; note.isHidden = trouble == nil; needsLayout = true; needsDisplay = true; place() } } }
    static let height: CGFloat = 36
    private static let ring: CGFloat = 4, bad = NSColor(srgbRed: 0.93, green: 0.36, blue: 0.33, alpha: 1)

    init(_ b: Browser, row: Int) {
        browser = b
        path = b.full(b.rows[row])
        old = (path as NSString).lastPathComponent
        center = b.tilesOn
        super.init(frame: .zero)
        field.stringValue = old
        field.font = .systemFont(ofSize: 14)
        field.textColor = Theme.text
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.alignment = center ? .center : .natural
        field.delegate = self
        field.setAccessibilityLabel(tr("Новое имя", "New name"))
        note.font = .systemFont(ofSize: 12, weight: .medium)
        note.textColor = .white
        note.isHidden = true
        addSubview(field); addSubview(note)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    func open() {
        guard let b = browser, let scroll = b.fileView.enclosingScrollView, let home = scroll.superview else { return }
        home.addSubview(self, positioned: .above, relativeTo: scroll)
        place()
        for (name, object) in [(NSView.boundsDidChangeNotification, scroll.contentView), (NSView.frameDidChangeNotification, scroll.contentView), (NSView.frameDidChangeNotification, b.fileView)] as [(Notification.Name, NSView)] {
            object.postsBoundsChangedNotifications = true; object.postsFrameChangedNotifications = true
            watch.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: nil) { [weak self] _ in self?.place() })
        }
        // Щелчок мимо сохраняет имя, как в проводнике, и сам щелчок при этом не пропадает.
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] e in
            if let self, e.window === self.window, !self.bounds.contains(self.convert(e.locationInWindow, from: nil)) { self.finish(aside: true) }
            return e
        }
        window?.makeFirstResponder(field)
        let base = b.rows.first { b.full($0) == path }?.isFolder == true ? old : (old as NSString).deletingPathExtension
        field.currentEditor()?.selectedRange = NSRange(location: 0, length: (base as NSString).length)
    }

    /// Встать на свой файл, где бы он теперь ни был. Уехал за край — прячемся, но не закрываемся.
    func place() {
        guard !closed, let b = browser, let home = superview, let scroll = b.fileView.enclosingScrollView else { return }
        guard let r = b.rows.firstIndex(where: { b.full($0) == path }) else { return }
        let text = ceil((field.stringValue as NSString).size(withAttributes: [.font: field.font!]).width), k = Namer.ring
        var box: NSRect
        if b.tilesOn {
            guard let f = b.grid.collectionViewLayout?.layoutAttributesForItem(at: IndexPath(item: r, section: 0))?.frame else { return }
            let t = home.convert(f, from: b.grid), w = max(f.width, text + 44)
            box = NSRect(x: t.midX - w / 2, y: home.isFlipped ? t.maxY - 44 : t.minY + 8, width: w, height: Namer.height)
        } else {
            let c = b.table.column(withIdentifier: .init("name"))
            let t = home.convert(b.table.frameOfCell(atColumn: c, row: r), from: b.table)
            box = NSRect(x: t.minX + 41, y: t.midY - Namer.height / 2, width: max(260, text + 44), height: Namer.height)
        }
        let view = home.convert(scroll.bounds, from: scroll).insetBy(dx: 8, dy: 0)
        box.size.width = min(box.width, view.width)
        box.origin.x = min(max(view.minX, box.minX), view.maxX - box.width)
        alphaValue = view.insetBy(dx: 0, dy: -4).contains(NSPoint(x: box.midX, y: box.midY)) ? 1 : 0
        box = box.insetBy(dx: -k, dy: -k)
        // Объяснение, почему имя не годится, — сразу под полем.
        if trouble != nil { let more: CGFloat = 28; box.size.height += more; if !home.isFlipped { box.origin.y -= more }; box.size.width = max(box.width, note.fittingSize.width + 28 + k * 2) }
        if frame != box { frame = box; needsLayout = true; needsDisplay = true }
    }
    private var frameBox: NSRect { NSRect(x: Namer.ring, y: Namer.ring, width: bounds.width - Namer.ring * 2, height: Namer.height) }
    override func layout() {
        super.layout()
        let f = frameBox, h = ceil(field.fittingSize.height)
        field.frame = NSRect(x: f.minX + 10, y: f.minY + (f.height - h) / 2, width: f.width - 20, height: h)
        let s = note.fittingSize
        note.frame = NSRect(x: f.minX + 10, y: f.maxY + 4 + (22 - s.height) / 2, width: s.width, height: s.height)
    }
    override func draw(_ r: NSRect) {
        let f = frameBox, c = trouble == nil ? Theme.accent : Namer.bad
        fillRound(f.insetBy(dx: -3, dy: -3), 11, c.withAlphaComponent(0.25))
        fillRound(f, 8, Theme.surface)
        fillRound(f, 8, Theme.field)
        let p = NSBezierPath(roundedRect: f.insetBy(dx: 0.75, dy: 0.75), xRadius: 7.5, yRadius: 7.5)
        p.lineWidth = 1.5
        c.setStroke()
        p.stroke()
        if trouble != nil { fillRound(NSRect(x: f.minX, y: f.maxY + 4, width: note.frame.width + 20, height: 22), 6, Namer.bad) }
    }
    override func resetCursorRects() { addCursorRect(frameBox, cursor: .iBeam) }
    /// Попал в рамку рядом с текстом — это тоже поле.
    override func mouseDown(with e: NSEvent) {
        guard let t = field.currentEditor() as? NSTextView else { window?.makeFirstResponder(field); return }
        t.setSelectedRange(NSRange(location: convert(e.locationInWindow, from: nil).x < field.frame.midX ? 0 : (field.stringValue as NSString).length, length: 0))
    }

    // MARK: Ввод

    private func problem(_ name: String) -> String? {
        if name.isEmpty { return tr("Имя не может быть пустым", "The name can't be empty") }
        if name.contains("/") { return tr("В имени не может быть «/»", "A name can't contain “/”") }
        if name == "." || name == ".." { return tr("Такое имя занято системой", "The system uses this name") }
        guard let b = browser, name.lowercased() != old.lowercased() else { return nil }
        let dir = (path as NSString).deletingLastPathComponent
        return b.entries.contains { $0.name.lowercased() == name.lowercased() && join(b.path, $0.name) == join(dir, $0.name) } ? tr("Такое имя здесь уже есть", "This name is already taken here") : nil
    }
    func controlTextDidChange(_ n: Notification) {
        let name = field.stringValue
        // Пустое — ещё не ошибка: человек стёр старое и сейчас напечатает новое.
        trouble = name.isEmpty ? nil : problem(name)
        place()
    }
    func control(_ c: NSControl, textView: NSTextView, doCommandBy s: Selector) -> Bool {
        switch s {
        case #selector(NSResponder.cancelOperation(_:)): close(); browser?.focusTable(); return true
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)): finish(aside: false); return true
        default: return false
        }
    }
    /// Фокус увели без спроса — забираем обратно вместе с набранным и выделением.
    func controlTextDidEndEditing(_ n: Notification) {
        guard !closed, !busy else { return }
        let at = (n.userInfo?["NSFieldEditor"] as? NSText)?.selectedRange
        onMain { [weak self] in
            guard let self, !self.closed, self.field.currentEditor() == nil, let w = self.window else { return }
            w.makeFirstResponder(self.field)
            if let at { self.field.currentEditor()?.selectedRange = at }
        }
    }

    /// aside — человек занялся другим: имя сохраняем, но выделение и фокус ему не портим.
    func finish(aside: Bool) {
        guard !closed, !busy, let b = browser else { return }
        let name = field.stringValue, old = path
        if name == self.old || (aside && name.isEmpty) { close(); if !aside { b.focusTable() }; return }
        if let why = problem(name) {
            guard aside else { trouble = why; NSSound.beep(); return }
            close()
            b.toast.say(tr("Имя осталось прежним. ", "The name stays the same. ") + why, undo: false)
            return
        }
        busy = true
        if aside { close() }
        History.begin()
        diskQueue.async { [self] in
            let r = Result { try renameItem(old, to: name) }
            onMain {
                self.busy = false
                switch r {
                case .success(let new):
                    History.end([Moved(from: old, to: new)])
                    self.close()
                    if !aside { b.focusTable() }
                    if b.searching { Catalogs.expire(); b.refresh(b) } else if (old as NSString).deletingLastPathComponent == b.path {
                        let was = b.selectedNames(), fresh = (new as NSString).lastPathComponent
                        b.load(select: !aside || was == [self.old] ? [fresh] : was, fresh: false)
                    }
                case .failure(let e):
                    History.end()
                    let why = (e as? FSError)?.code == EINVAL ? tr("Такое имя не подходит", "This name won't work") : (e as? FSError)?.text ?? e.localizedDescription
                    if aside { b.toast.say(tr("Имя осталось прежним. ", "The name stays the same. ") + why, undo: false) } else { self.trouble = why }
                }
            }
        }
    }
    func close() {
        guard !closed else { return }
        closed = true
        if let monitor { NSEvent.removeMonitor(monitor) }
        watch.forEach(NotificationCenter.default.removeObserver)
        let had = field.currentEditor() != nil
        if browser?.namer === self { browser?.namer = nil }
        if had { window?.makeFirstResponder(nil) }
        removeFromSuperview()
        // Пока поле было открыто, список не обновлялся.
        browser?.queueReload()
    }
}
