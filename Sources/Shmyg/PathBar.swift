import AppKit
import ShmygCore

/// Адресная строка. Два состояния, и третьего нет: крошки или ввод.
/// Крошка ведёт в свою папку, стрелка показывает папки внутри, всё остальное место открывает ввод.
final class PathBar: FieldBox, NSTextFieldDelegate {
    var go: (String) -> Void = { _ in }
    /// Проверить набранное и перейти; в ответ — что не так, или nil.
    var open: (String, @escaping (String?) -> Void) -> Void = { _, r in r(nil) }
    var done: () -> Void = {}
    var dropMode: (NSDraggingInfo, String) -> NSDragOperation = { _, _ in [] }
    var dropped: (NSDraggingInfo, String) -> Bool = { _, _ in false }
    private weak var aimed: Crumb? { didSet { if aimed !== oldValue { oldValue?.target = false; aimed?.target = true } } }
    private(set) var path = "/"
    private(set) var editing = false
    /// Почему нельзя перейти: строка краснеет, набранное остаётся на месте.
    private(set) var trouble: String? { didSet { isBad = trouble != nil } }
    let suggest = Suggest()
    private let field = PlainField(tr("Путь или имя папки", "Path or folder name"))
    private var crumbs = [Crumb]()
    private var turn = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        field.delegate = self
        field.isHidden = true
        field.setAccessibilityLabel(tr("Адрес", "Address"))
        addSubview(field)
        suggest.pick = { [weak self] in self?.leave(to: $0) }
        registerForDraggedTypes([.fileURL])
        toolTip = tr("Щёлкни по пустому месту, чтобы ввести путь (⌘L)", "Click the empty space to type a path (⌘L)")
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(_ p: String) {
        if p != path { stop() }
        path = p
        crumbs.forEach { $0.removeFromSuperview() }
        crumbs = []
        let home = NSHomeDirectory()
        var start = "/", rest = p
        if p == Place.mac { start = p; rest = "" } else if p == home || p.hasPrefix(home + "/") { start = home; rest = String(p.dropFirst(home.count)) } else if p.hasPrefix("/Volumes/") {
            start = "/Volumes/" + p.split(separator: "/")[1]
            rest = String(p.dropFirst(start.count))
        }
        var parts = [start]
        for c in rest.split(separator: "/") { parts.append(join(parts.last!, String(c))) }
        for (i, part) in parts.enumerated() {
            crumbs.append(Crumb(part, .name(last: i == parts.count - 1)) { [weak self] c in self?.go(c.path) })
            crumbs.append(Crumb(part, .arrow) { [weak self] c in self?.siblings(c) })
        }
        crumbs.forEach { $0.isHidden = editing; addSubview($0) }
        needsLayout = true
        needsDisplay = true
    }

    /// Папки внутри этой крошки — в меню, как в проводнике.
    private func siblings(_ c: Crumb) {
        let p = c.path, now = path
        if p == Place.mac {
            let m = NSMenu()
            for v in volumes() { let i = BlockItem(v.name) { [weak self] in self?.go(v.path) }; i.image = Icons.symbol(Disks.of(v.path).symbol, v.name); m.addItem(i) }
            m.popUp(positioning: nil, at: NSPoint(x: 0, y: -2), in: c)
            return
        }
        diskQueue.async { [weak self, weak c] in
            let dirs = sortEntries(((try? listDirectory(p)) ?? []).filter { $0.isFolder && !$0.isHidden }, by: .name, ascending: true).prefix(200)
            onMain {
                guard let self, let c, c.superview != nil else { return }
                let m = NSMenu()
                for d in dirs {
                    let to = join(p, d.name)
                    let i = BlockItem(Place.title(to)) { [weak self] in self?.go(to) }
                    i.image = Icons.small(Art.folder())
                    i.state = now == to || now.hasPrefix(to + "/") ? .on : .off
                    m.addItem(i)
                }
                if dirs.isEmpty { m.addItem(NSMenuItem(title: tr("Папок внутри нет", "No folders inside"), action: nil, keyEquivalent: "")) }
                m.popUp(positioning: nil, at: NSPoint(x: 0, y: -2), in: c)
            }
        }
    }

    override func layout() {
        super.layout()
        let h = field.fittingSize.height
        field.frame = NSRect(x: 32, y: (bounds.height - h) / 2, width: bounds.width - 42, height: h)
        // Не помещается — прячем крошки слева: текущая папка видна всегда.
        var from = 0
        func width(_ i: Int) -> CGFloat { crumbs[i...].reduce(0) { $0 + $1.fitWidth } }
        while from + 2 < crumbs.count && width(from) > bounds.width - 90 - badgeWidth { from += 2 }
        var x: CGFloat = 28
        for (i, c) in crumbs.enumerated() {
            c.isHidden = i < from || editing
            if i < from { continue }
            // Во всю высоту и встык: попасть мимо крошки по вертикали или между ними нельзя.
            let w = min(c.fitWidth, max(20, bounds.width - x - 6 - badgeWidth))
            c.frame = NSRect(x: x, y: 0, width: w, height: bounds.height)
            x += w
        }
        window?.invalidateCursorRects(for: self)
    }

    override func resetCursorRects() {
        let free = editing ? 0 : (crumbs.last?.frame.maxX ?? 0)
        addCursorRect(NSRect(x: free, y: 0, width: max(0, bounds.width - free), height: bounds.height), cursor: .iBeam)
    }

    /// На сетевом диске, на любой глубине, видно, что файлы не на этом маке.
    private var badge: NSAttributedString? {
        let k = Disks.of(path)
        return k.isRemote ? NSAttributedString(string: k.short, attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: Theme.accent]) : nil
    }
    private var badgeWidth: CGFloat { badge.map { ceil($0.size().width) + 42 } ?? 0 }

    override func draw(_ r: NSRect) {
        super.draw(r)
        if let badge, !editing {
            let f = NSRect(x: bounds.width - badgeWidth, y: 6, width: badgeWidth - 7, height: bounds.height - 12), h = badge.size().height
            fillRound(f, f.height / 2, Theme.select)
            drawSymbol(Disks.of(path).symbol, in: NSRect(x: f.minX + 5, y: 0, width: 18, height: bounds.height), size: 9.5, weight: .medium, color: Theme.accent)
            badge.draw(at: NSPoint(x: f.minX + 27, y: (bounds.height - h) / 2))
        }
        drawSymbol(Place.symbol(path), in: NSRect(x: 7, y: 0, width: 22, height: bounds.height), size: 12, weight: .medium, color: Place.color(path))
    }

    // MARK: Ввод

    override func mouseDown(with e: NSEvent) {
        Hint.hide()
        guard editing, let editor = field.currentEditor() as? NSTextView else { edit(); return }
        // Щёлкнули в поля вокруг текста — это всё ещё щелчок по тексту: ставим курсор, ничего не сбрасывая.
        let p = convert(e.locationInWindow, from: nil)
        let near = NSPoint(x: min(max(p.x, field.frame.minX + 1), field.frame.maxX - 1), y: field.frame.midY)
        if let inner = NSEvent.mouseEvent(with: e.type, location: convert(near, to: nil), modifierFlags: e.modifierFlags, timestamp: e.timestamp, windowNumber: e.windowNumber, context: nil, eventNumber: e.eventNumber, clickCount: e.clickCount, pressure: e.pressure) { editor.mouseDown(with: inner) }
    }

    func edit() {
        if editing { field.currentEditor()?.selectAll(nil); return }
        editing = true
        focused = true
        trouble = nil
        field.stringValue = path == Place.mac ? "" : path
        field.isHidden = false
        crumbs.forEach { $0.isHidden = true }
        window?.makeFirstResponder(field)
        field.currentEditor()?.selectAll(nil)
        window?.invalidateCursorRects(for: self)
    }

    /// Единственный выход из ввода: поле, рамка, список и краснота уходят вместе.
    private func stop() {
        suggest.hide()
        turn += 1
        guard editing else { return }
        editing = false
        focused = false
        trouble = nil
        field.isHidden = true
        needsLayout = true
        needsDisplay = true
    }
    private func leave(to p: String) { stop(); done(); go(p) }

    private func submit() {
        if let p = suggest.chosen { leave(to: p); return }
        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty || text == path { stop(); done(); return }
        suggest.hide()
        turn += 1
        let t = turn
        open(text) { [weak self] problem in
            guard let self, self.turn == t, self.editing else { return }
            guard let problem else { self.stop(); self.done(); return }
            self.trouble = problem
            self.suggest.say(problem, under: self)
            self.shake()
        }
    }

    private func shake() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let a = CAKeyframeAnimation(keyPath: "position.x")
        a.values = [0, -6, 5, -3, 2, 0]
        a.duration = 0.28
        a.isAdditive = true
        layer?.add(a, forKey: "shake")
    }

    func controlTextDidChange(_ n: Notification) { trouble = nil; hunt() }
    func controlTextDidEndEditing(_ n: Notification) { stop() }

    /// Папки, подходящие под набранное: из той папки, до которой путь уже дописан.
    private func hunt() {
        turn += 1
        let t = turn, text = field.stringValue
        guard !text.isEmpty else { suggest.hide(); return }
        let full = Place.expand(text, from: path)
        let slash = full.lastIndex(of: "/") ?? full.startIndex
        let dir = slash == full.startIndex ? "/" : String(full[..<slash]), tail = String(full[full.index(after: slash)...])
        let places = text.contains("/") ? [] : Place.matching(text)
        diskQueue.async { [weak self] in
            let all = ((try? listDirectory(dir)) ?? []).filter { $0.isFolder && (!$0.isHidden || tail.hasPrefix(".")) }
            func fit(_ s: String) -> [Entry] {
                let k = sortKey(s)
                return sortEntries(all.filter { $0.key.starts(with: k) }, by: .name, ascending: true) + (k.isEmpty ? [] : sortEntries(all.filter { !$0.key.starts(with: k) && contains($0.key, k) }, by: .name, ascending: true))
            }
            var hits = fit(tail)
            if hits.isEmpty { hits = fit(swapLayout(tail)) }
            let paths = places + hits.map { join(dir, $0.name) }.filter { !places.contains($0) }
            onMain {
                guard let self, self.turn == t, self.editing else { return }
                self.suggest.show(Array(paths.prefix(8)), under: self)
            }
        }
    }

    func control(_ c: NSControl, textView: NSTextView, doCommandBy s: Selector) -> Bool {
        switch s {
        case #selector(NSResponder.insertNewline(_:)): submit()
        case #selector(NSResponder.cancelOperation(_:)): stop(); done()
        case #selector(NSResponder.moveDown(_:)): suggest.isVisible ? suggest.move(1) : hunt()
        case #selector(NSResponder.moveUp(_:)): suggest.move(-1)
        case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)):
            // Tab дописывает имя и сразу показывает, что внутри.
            guard let p = suggest.chosen ?? suggest.first else { return true }
            field.stringValue = p == "/" ? "/" : p + "/"
            textView.setSelectedRange(NSRange(location: (field.stringValue as NSString).length, length: 0))
            trouble = nil
            hunt()
        default: return false
        }
        return true
    }

    // MARK: Правая кнопка

    override func menu(for e: NSEvent) -> NSMenu? {
        if editing { return nil }
        let m = NSMenu()
        func add(_ title: String, _ sign: String, _ run: @escaping () -> Void) { let i = BlockItem(title, run); i.image = Icons.symbol(sign, title); m.addItem(i) }
        add(tr("Копировать путь", "Copy Path"), "link") { [weak self] in
            guard let self else { return }
            Clip.board.clearContents()
            Clip.board.setString(self.path, forType: .string)
            NotificationCenter.default.post(name: .clipChanged, object: nil)
        }
        if let text = Clip.paths().first ?? Clip.board.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), text.count < 1000, text.contains("/"), !text.contains("\n") {
            add(tr("Вставить и перейти", "Paste and Go"), "arrow.right.doc.on.clipboard") { [weak self] in
                self?.edit()
                self?.field.stringValue = text
                self?.submit()
            }
        }
        add(tr("Изменить", "Edit"), "pencil") { [weak self] in self?.edit() }
        return m
    }

    // MARK: Бросить файлы

    private func crumb(_ i: NSDraggingInfo) -> Crumb? {
        let p = convert(i.draggingLocation, from: nil)
        return crumbs.first { !$0.isHidden && $0.isName && $0.frame.contains(p) }
    }
    private func aim(_ i: NSDraggingInfo) -> NSDragOperation {
        guard let c = crumb(i) else { aimed = nil; return [] }
        let op = dropMode(i, c.path)
        aimed = op == [] ? nil : c
        return op
    }
    override func draggingEntered(_ i: NSDraggingInfo) -> NSDragOperation { aim(i) }
    override func draggingUpdated(_ i: NSDraggingInfo) -> NSDragOperation { aim(i) }
    override func draggingExited(_ i: NSDraggingInfo?) { aimed = nil }
    override func draggingEnded(_ i: NSDraggingInfo) { aimed = nil }
    override func performDragOperation(_ i: NSDraggingInfo) -> Bool { let c = crumb(i); aimed = nil; return c.map { dropped(i, $0.path) } ?? false }
}

/// Список под адресной строкой. Клавиатуру не забирает: печатать можно не останавливаясь.
final class Suggest: NSPanel {
    var pick: (String) -> Void = { _ in }
    private let list = SuggestList()
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        becomesKeyOnlyIfNeeded = true
        contentView = list
        list.pick = { [weak self] in self?.pick($0) }
    }
    override var canBecomeKey: Bool { false }
    var chosen: String? { isVisible && list.at >= 0 && list.at < list.paths.count ? list.paths[list.at] : nil }
    var first: String? { isVisible ? list.paths.first : nil }
    var paths: [String] { isVisible ? list.paths : [] }

    func show(_ p: [String], under v: NSView) {
        list.note = nil
        list.paths = p
        list.at = -1
        p.isEmpty ? hide() : place(under: v, height: CGFloat(p.count) * 30 + 10)
    }
    func say(_ text: String, under v: NSView) {
        list.paths = []
        list.at = -1
        list.note = text
        place(under: v, height: 36)
    }
    func move(_ d: Int) {
        guard isVisible, !list.paths.isEmpty else { return }
        // −1 — сама строка: стрелкой вверх можно вернуться к набранному.
        let n = list.paths.count + 1
        list.at = (list.at + 1 + d + n) % n - 1
    }
    private func place(under v: NSView, height: CGFloat) {
        guard let w = v.window else { return }
        let r = w.convertToScreen(v.convert(v.bounds, to: nil))
        appearance = w.effectiveAppearance
        setFrame(NSRect(x: r.minX, y: r.minY - height - 5, width: min(560, r.width), height: height), display: true)
        if parent !== w { parent?.removeChildWindow(self); w.addChildWindow(self, ordered: .above) }
        orderFront(nil)
        list.needsDisplay = true
        invalidateShadow()
    }
    func hide() {
        guard isVisible else { return }
        parent?.removeChildWindow(self)
        orderOut(nil)
    }
}

final class SuggestList: NSView {
    var pick: (String) -> Void = { _ in }
    var paths = [String]() { didSet { needsDisplay = true } }
    var note: String? { didSet { needsDisplay = true } }
    var at = -1 { didSet { if at != oldValue { needsDisplay = true } } }
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas where t.owner === self { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }
    private func row(_ e: NSEvent) -> Int? {
        let i = Int((convert(e.locationInWindow, from: nil).y - 5) / 30)
        return paths.indices.contains(i) ? i : nil
    }
    override func mouseMoved(with e: NSEvent) { if let i = row(e) { at = i } }
    override func mouseDown(with e: NSEvent) { if let i = row(e) { pick(paths[i]) } }
    override func draw(_ r: NSRect) {
        let p = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 9, yRadius: 9)
        Theme.surface.setFill(); p.fill()
        Theme.line.setStroke(); p.stroke()
        let cut = NSMutableParagraphStyle()
        cut.lineBreakMode = .byTruncatingMiddle
        func text(_ s: String, _ f: NSRect, _ size: CGFloat, _ w: NSFont.Weight, _ c: NSColor) {
            NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size, weight: w), .foregroundColor: c, .paragraphStyle: cut]).draw(with: f, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
        if let note {
            drawSymbol("exclamationmark.triangle.fill", in: NSRect(x: 8, y: 0, width: 22, height: bounds.height), size: 12, weight: .medium, color: Kind.pdf.color)
            text(note, NSRect(x: 36, y: 10, width: bounds.width - 48, height: 18), 12.5, .medium, Theme.text)
            return
        }
        for (i, path) in paths.enumerated() {
            let f = NSRect(x: 5, y: 5 + CGFloat(i) * 30, width: bounds.width - 10, height: 30)
            if i == at { fillRound(f.insetBy(dx: 0, dy: 1), 6, Theme.select) }
            Art.folder(Place.emblem(path)).draw(in: NSRect(x: f.minX + 8, y: f.midY - 9, width: 18, height: 18), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            let half = (f.width - 40) * 0.5
            text(Place.title(path), NSRect(x: f.minX + 34, y: f.minY + 7, width: half, height: 18), 13, .medium, Theme.text)
            text((path as NSString).abbreviatingWithTildeInPath, NSRect(x: f.minX + 40 + half, y: f.minY + 8, width: half - 10, height: 17), 11.5, .regular, Theme.faint)
        }
    }
}

final class Crumb: NSView {
    enum Look { case name(last: Bool), arrow }
    let path: String
    private let look: Look, run: (Crumb) -> Void
    private let label: NSAttributedString?
    private var inside = false { didSet { needsDisplay = true } }
    var target = false { didSet { needsDisplay = true } }
    var isName: Bool { label != nil }

    init(_ path: String, _ look: Look, _ run: @escaping (Crumb) -> Void) {
        self.path = path; self.look = look; self.run = run
        if case .name(let last) = look {
            let s = NSMutableParagraphStyle()
            s.lineBreakMode = .byTruncatingMiddle
            label = NSAttributedString(string: Place.title(path), attributes: [.font: NSFont.systemFont(ofSize: 13, weight: last ? .semibold : .regular), .foregroundColor: last ? Theme.text : Theme.dim, .paragraphStyle: s])
        } else { label = nil }
        super.init(frame: .zero)
        toolTip = label == nil ? tr("Папки внутри", "Folders inside") : path
    }
    required init?(coder: NSCoder) { fatalError() }
    var fitWidth: CGFloat { label.map { min(240, ceil($0.size().width) + 14) } ?? 20 }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { label?.string ?? tr("Папки внутри «\(Place.title(path))»", "Folders inside “\(Place.title(path))”") }
    override func accessibilityPerformPress() -> Bool { run(self); return true }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackHover()
    }
    override func mouseEntered(with e: NSEvent) { inside = true }
    override func mouseExited(with e: NSEvent) { inside = false }
    override func mouseDown(with e: NSEvent) { Hint.hide(); if !isName { run(self) } else { held = true } }
    // Переходим, когда отпустили на той же крошке: промахнулся — увёл мышь, и ничего не случилось.
    override func mouseUp(with e: NSEvent) { if held && bounds.contains(convert(e.locationInWindow, from: nil)) { run(self) }; held = false }
    private var held = false
    /// Подсветка меньше, чем место для щелчка.
    private var face: NSRect { bounds.insetBy(dx: 0, dy: 5) }
    override func draw(_ r: NSRect) {
        if target {
            fillRound(face, 5, Theme.select)
            let p = NSBezierPath(roundedRect: face.insetBy(dx: 1, dy: 1), xRadius: 5, yRadius: 5)
            p.lineWidth = 2; Theme.accent.setStroke(); p.stroke()
        } else if inside { fillRound(face, 5, Theme.press) }
        guard let label else { drawSymbol("chevron.right", in: bounds, size: 8, weight: .bold, color: inside ? Theme.text : Theme.faint); return }
        let h = label.size().height
        label.draw(with: NSRect(x: 7, y: (bounds.height - h) / 2, width: bounds.width - 11, height: h), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}
