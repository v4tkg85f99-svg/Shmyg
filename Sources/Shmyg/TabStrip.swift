import AppKit
import ShmygCore

final class Tab {
    var path: String
    var past = [String](), future = [String]()
    var selected = Set<String>()
    var scroll: CGFloat = 0
    init(_ p: String) { path = p }
}

/// Вкладки прямо в шапке окна. Пока места хватает — равные; мало места — соседние сжимаются до значка,
/// а выбранная остаётся читаемой; не помещаются и так — лента прокручивается. «+» и список всех не уезжают никогда.
final class TabStrip: NSView {
    var pick: (Int) -> Void = { _ in }
    var close: (Int) -> Void = { _ in }
    var move: (Int, Int) -> Void = { _, _ in }
    var tear: (Int, NSPoint) -> Void = { _, _ in }
    var menuFor: (Int) -> NSMenu? = { _ in nil }
    /// Файлы над вкладкой: что можно сделать, и само действие. nil — место рядом с вкладками.
    var dropMode: (NSDraggingInfo, Int?) -> NSDragOperation = { _, _ in [] }
    var dropped: (NSDraggingInfo, Int?) -> Bool = { _, _ in false }
    var leftInset: CGFloat = 84 { didSet { if leftInset != oldValue { needsLayout = true } } }

    private(set) var tabs = [TabView]()
    private(set) var active = 0
    let plus: FlatButton, all: FlatButton
    let rail = Rail()
    private var lifted: TabView?
    private var grip: CGFloat = 0
    private var over: Int? { didSet { if over != oldValue { rail.needsDisplay = true; armSwitch() } } }
    private var overEmpty = false { didSet { if overEmpty != oldValue { needsDisplay = true } } }
    private var switchTurn = 0
    /// После закрытия мышью ширина не прыгает, пока мышь в шапке: крестик следующей остаётся под курсором.
    private var held: CGFloat?

    static let full: CGFloat = 210, roomy: CGFloat = 132, tiny: CGFloat = 40, chosen: CGFloat = 176, flare: CGFloat = 9

    init(target: AnyObject, add: Selector, list: Selector) {
        plus = FlatButton("plus", tr("Новая вкладка", "New Tab"), tr("Откроет «Домой» рядом с этой", "Opens Home next to this one"), keys: "⌘T", target: target, action: add)
        all = FlatButton("chevron.down", tr("Все вкладки", "All tabs"), tr("Список целиком: перейти, закрыть лишние или одинаковые", "The whole list: switch, close extra or duplicate ones"), target: target, action: list)
        super.init(frame: .zero)
        plus.symbolSize = 12
        all.symbolSize = 10
        rail.strip = self
        rail.clipsToBounds = true
        for v in [rail, plus, all] as [NSView] { addSubview(v) }
        registerForDraggedTypes([.fileURL])
    }
    required init?(coder: NSCoder) { fatalError() }
    override var mouseDownCanMoveWindow: Bool { true }

    // MARK: Раскладка

    private struct Plan { var each: CGFloat, chosen: CGFloat, total: CGFloat, room: CGFloat, crowded: Bool }
    private var plan: Plan {
        let n = CGFloat(max(1, tabs.count))
        // Справа всегда остаётся место на «+», на список и чтобы взяться за окно.
        let open = bounds.width - leftInset - 32 - 12 - 36
        if let held, held * n <= open { return Plan(each: held, chosen: held, total: held * n, room: open, crowded: false) }
        let equal = min(TabStrip.full, open / n)
        if equal >= TabStrip.roomy { return Plan(each: equal, chosen: equal, total: equal * n, room: open, crowded: false) }
        let room = open - 34
        let each = max(TabStrip.tiny, min(TabStrip.roomy, (room - TabStrip.chosen) / max(1, n - 1)))
        return Plan(each: each, chosen: TabStrip.chosen, total: each * (n - 1) + TabStrip.chosen, room: room, crowded: true)
    }
    private func start(_ i: Int, _ p: Plan) -> CGFloat { TabStrip.flare + CGFloat(i) * p.each + (i > active ? p.chosen - p.each : 0) - rail.offset }

    override func layout() {
        super.layout()
        let p = plan
        rail.offset = min(max(0, rail.offset), max(0, p.total - p.room))
        let shown = min(p.total, p.room)
        rail.frame = NSRect(x: leftInset - TabStrip.flare, y: 0, width: shown + TabStrip.flare * 2, height: bounds.height)
        for (i, t) in tabs.enumerated() where t !== lifted { t.frame = NSRect(x: start(i, p), y: 0, width: i == active ? p.chosen : p.each, height: 36) }
        plus.frame = NSRect(x: rail.frame.maxX - 2, y: 3, width: 32, height: 30)
        all.isHidden = !p.crowded
        all.frame = NSRect(x: plus.frame.maxX + 2, y: 3, width: 32, height: 30)
        rail.more = (rail.offset > 0.5, rail.offset < p.total - p.room - 0.5)
        rail.needsDisplay = true
        needsDisplay = true
    }

    func show(_ paths: [String], active now: Int) {
        while tabs.count < paths.count { let t = TabView(); t.strip = self; tabs.append(t); rail.addSubview(t) }
        while tabs.count > paths.count { tabs.removeLast().removeFromSuperview() }
        let tails = TabStrip.tails(paths)
        for (i, p) in paths.enumerated() { tabs[i].index = i; tabs[i].set(p, tails[i]); tabs[i].isActive = i == now; tabs[i].alone = paths.count == 1 }
        active = now
        reveal()
        needsLayout = true
    }

    /// Выбранная вкладка всегда видна целиком.
    private func reveal() {
        let p = plan, x = CGFloat(active) * p.each, side: CGFloat = p.total > p.room ? 26 : 0
        rail.offset = min(max(rail.offset, x + p.chosen + side - p.room), x - side)
        rail.offset = min(max(0, rail.offset), max(0, p.total - p.room))
    }

    /// Одинаковые имена различаем папкой, в которой они лежат: «Сайт · Проекты» и «Сайт · Архив».
    static func tails(_ paths: [String]) -> [String] {
        var out = [String](repeating: "", count: paths.count)
        for (_, same) in Dictionary(grouping: paths.indices, by: { Place.title(paths[$0]) }) {
            let distinct = Set(same.map { paths[$0] })
            guard distinct.count > 1 else { continue }
            func up(_ p: String, _ n: Int) -> String { var q = p; for _ in 0..<n { q = (q as NSString).deletingLastPathComponent }; return q }
            let level = (1...6).first { n in Set(distinct.map { Place.title(up($0, n)) }).count == distinct.count } ?? 1
            for i in same { out[i] = Place.title(up(paths[i], level)) }
        }
        return out
    }

    override func scrollWheel(with e: NSEvent) {
        let d = abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) ? e.scrollingDeltaX : e.scrollingDeltaY
        guard d != 0, plan.total > plan.room else { return }
        Hint.hide()
        rail.offset -= e.hasPreciseScrollingDeltas ? d : d * 14
        needsLayout = true
    }
    override func updateTrackingAreas() { super.updateTrackingAreas(); trackHover() }
    override func mouseEntered(with e: NSEvent) {}
    override func mouseExited(with e: NSEvent) { if held != nil { held = nil; needsLayout = true } }
    override func mouseUp(with e: NSEvent) { if e.clickCount == 2 { window?.performZoom(nil) } }

    fileprivate func closeByMouse(_ i: Int) {
        let p = plan
        if !p.crowded && i < tabs.count - 1 { held = p.each }
        close(i)
    }

    override func draw(_ r: NSRect) {
        Theme.strip.setFill(); bounds.fill()
        if overEmpty { TabStrip.mark(plus.frame) }
    }
    static func mark(_ r: NSRect) {
        let p = NSBezierPath(roundedRect: r, xRadius: 7, yRadius: 7)
        Theme.select.setFill(); p.fill()
        Theme.accent.setStroke(); p.lineWidth = 2; p.stroke()
    }

    /// Рисует лента: выбранная вкладка перетекает в панель под ней.
    fileprivate func drawRail() {
        guard active < tabs.count else { return }
        let f = tabs[active].frame, q = TabStrip.flare
        let p = NSBezierPath()
        p.move(to: NSPoint(x: f.minX - q, y: 0))
        p.curve(to: NSPoint(x: f.minX, y: q), controlPoint1: NSPoint(x: f.minX - q / 2, y: 0), controlPoint2: NSPoint(x: f.minX, y: q / 2))
        p.appendArc(from: NSPoint(x: f.minX, y: f.maxY), to: NSPoint(x: f.maxX, y: f.maxY), radius: q)
        p.appendArc(from: NSPoint(x: f.maxX, y: f.maxY), to: NSPoint(x: f.maxX, y: 0), radius: q)
        p.line(to: NSPoint(x: f.maxX, y: q))
        p.curve(to: NSPoint(x: f.maxX + q, y: 0), controlPoint1: NSPoint(x: f.maxX, y: q / 2), controlPoint2: NSPoint(x: f.maxX + q / 2, y: 0))
        p.close()
        Theme.surface.setFill(); p.fill()
        if let over, over < tabs.count { TabStrip.mark(tabs[over].frame.insetBy(dx: 3, dy: 4)) }
        if lifted != nil { return }
        Theme.line.setFill()
        for (i, t) in tabs.enumerated() where i != active && i + 1 != active && i + 1 < tabs.count { NSRect(x: t.frame.maxX, y: 11, width: 1, height: 14).fill() }
    }

    // MARK: Таскать вкладку

    /// Вкладка едет за мышью, соседние расступаются.
    fileprivate func drag(_ t: TabView, _ e: NSEvent, from begin: NSPoint) {
        let x = rail.convert(e.locationInWindow, from: nil).x
        if lifted == nil {
            guard tabs.count > 1, abs(e.locationInWindow.x - begin.x) > 4 || abs(e.locationInWindow.y - begin.y) > 12 else { return }
            lifted = t
            grip = rail.convert(begin, from: nil).x - t.frame.minX
            Hint.hide()
        }
        let p = plan
        // У края длинной ленты она едет сама.
        if p.total > p.room {
            if x < 34 { rail.offset -= 14 } else if x > rail.bounds.width - 34 { rail.offset += 14 }
            rail.offset = min(max(0, rail.offset), p.total - p.room)
        }
        let first = TabStrip.flare - rail.offset
        t.frame.origin.x = min(max(first, x - grip), first + CGFloat(tabs.count - 1) * p.each)
        let i = min(max(Int(((t.frame.minX - first) / p.each).rounded()), 0), tabs.count - 1), from = t.index
        if i != from {
            tabs.insert(tabs.remove(at: from), at: i)
            for (n, v) in tabs.enumerated() { v.index = n }
            active = i
            move(from, i)
        }
        NSAnimationContext.runAnimationGroup { c in
            c.duration = 0.16
            for (n, v) in tabs.enumerated() where v !== t && abs(v.frame.origin.x - start(n, p)) > 0.5 { v.animator().frame.origin.x = start(n, p) }
        }
        t.alphaValue = isOut(e) ? 0.45 : 1
        rail.needsDisplay = true
    }
    private func isOut(_ e: NSEvent) -> Bool { let y = convert(e.locationInWindow, from: nil).y; return y < -50 || y > bounds.height + 60 }

    fileprivate func release(_ t: TabView, _ e: NSEvent) {
        guard lifted === t else { return }
        lifted = nil
        t.alphaValue = 1
        // Утащили вниз из шапки — вкладка становится отдельным окном.
        if isOut(e), let w = window { tear(t.index, w.convertPoint(toScreen: e.locationInWindow)); needsLayout = true; return }
        let to = start(t.index, plan)
        NSAnimationContext.runAnimationGroup({ c in c.duration = 0.14; t.animator().frame.origin.x = to }, completionHandler: { [weak self] in self?.needsLayout = true })
    }

    // MARK: Бросить файлы

    private func tab(at i: NSDraggingInfo) -> Int? {
        let p = rail.convert(i.draggingLocation, from: nil)
        return rail.bounds.contains(p) ? tabs.firstIndex { $0.frame.contains(p) } : nil
    }
    private func aim(_ i: NSDraggingInfo) -> NSDragOperation {
        let t = tab(at: i), op = dropMode(i, t)
        // Вкладка откроется под мышью и тогда, когда бросить прямо на неё нельзя: дальше файл несут внутрь.
        over = t
        overEmpty = t == nil && op != []
        return op
    }
    /// Задержался над вкладкой — она открывается, и файл можно нести дальше, внутрь папки.
    private func armSwitch() {
        switchTurn += 1
        let t = switchTurn
        guard let i = over, i != active else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { [weak self] in if let self, self.switchTurn == t, self.over == i { self.pick(i) } }
    }
    override func draggingEntered(_ i: NSDraggingInfo) -> NSDragOperation { aim(i) }
    override func draggingUpdated(_ i: NSDraggingInfo) -> NSDragOperation { aim(i) }
    override func draggingExited(_ i: NSDraggingInfo?) { over = nil; overEmpty = false }
    override func draggingEnded(_ i: NSDraggingInfo) { over = nil; overEmpty = false }
    override func performDragOperation(_ i: NSDraggingInfo) -> Bool {
        let t = tab(at: i)
        over = nil; overEmpty = false
        return dropped(i, t)
    }
}

/// Окошко, в котором едет лента вкладок. Края тают там, где есть продолжение.
final class Rail: NSView {
    weak var strip: TabStrip?
    var offset: CGFloat = 0
    var more = (left: false, right: false) { didSet { edge.more = more; edge.needsDisplay = true } }
    private let edge = Edge()
    override init(frame: NSRect) { super.init(frame: frame); addSubview(edge) }
    required init?(coder: NSCoder) { fatalError() }
    override var mouseDownCanMoveWindow: Bool { true }
    override func didAddSubview(_ v: NSView) { if v !== edge, subviews.last !== edge { addSubview(edge, positioned: .above, relativeTo: nil) } }
    override func layout() { super.layout(); edge.frame = bounds }
    override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); edge.frame = bounds }
    override func draw(_ r: NSRect) { strip?.drawRail() }

    private final class Edge: NSView {
        var more = (left: false, right: false)
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
        override func draw(_ r: NSRect) {
            let c = Theme.strip.faded(1), g = NSGradient(starting: c, ending: c.withAlphaComponent(0))!
            if more.left { g.draw(in: NSRect(x: 0, y: 0, width: 30, height: bounds.height), angle: 0) }
            if more.right { g.draw(in: NSRect(x: bounds.width - 30, y: 0, width: 30, height: bounds.height), angle: 180) }
        }
    }
}

final class TabView: NSView {
    weak var strip: TabStrip?
    var index = 0
    private(set) var path = ""
    private(set) var tail = ""
    var isActive = false { didSet { needsDisplay = true; setAccessibilitySelected(isActive) } }
    var alone = false { didSet { needsDisplay = true } }
    private lazy var hover = Fade(self)
    private var inside = false { didSet { hover.set(inside); needsDisplay = true } }
    private var overClose = false { didSet { if overClose != oldValue { needsDisplay = true } } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        Hint.attach(self, "", "")
    }
    required init?(coder: NSCoder) { fatalError() }
    func set(_ p: String, _ t: String) {
        path = p; tail = t
        let h = Hint.of(self)
        h?.title = Place.title(p)
        h?.text = (p as NSString).abbreviatingWithTildeInPath
        setAccessibilityLabel(t.isEmpty ? Place.title(p) : Place.title(p) + ", " + t)
        needsDisplay = true
    }

    override var mouseDownCanMoveWindow: Bool { false }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .radioButton }
    override func accessibilityPerformPress() -> Bool { strip?.pick(index); return true }
    var isTiny: Bool { bounds.width < 64 }
    var closeRect: NSRect { NSRect(x: bounds.width - 27, y: (bounds.height - 20) / 2, width: 20, height: 20) }
    /// На сжатой до значка крестика нет: промахнуться и закрыть вместо перехода было бы слишком легко.
    var showsClose: Bool { !alone && !isTiny && (inside || isActive) }

    override func updateTrackingAreas() { super.updateTrackingAreas(); trackHover(.mouseMoved) }
    override func mouseEntered(with e: NSEvent) { inside = true }
    override func mouseExited(with e: NSEvent) { inside = false; overClose = false }
    override func mouseMoved(with e: NSEvent) { overClose = showsClose && closeRect.contains(convert(e.locationInWindow, from: nil)) }
    private var pressed: NSPoint?
    override func mouseDown(with e: NSEvent) {
        Hint.hide()
        pressed = nil
        if showsClose && closeRect.contains(convert(e.locationInWindow, from: nil)) { strip?.closeByMouse(index); return }
        pressed = e.locationInWindow
        if !isActive { strip?.pick(index) }
    }
    override func mouseDragged(with e: NSEvent) { if let p = pressed { strip?.drag(self, e, from: p) } }
    override func mouseUp(with e: NSEvent) { pressed = nil; strip?.release(self, e) }
    override func otherMouseUp(with e: NSEvent) { if e.buttonNumber == 2 { strip?.closeByMouse(index) } }
    override func menu(for e: NSEvent) -> NSMenu? { Hint.hide(); return strip?.menuFor(index) }

    /// Имя, за ним тише — чем отличается от тёзки. Не помещается — отличие идёт первым: иначе обрежется именно оно.
    func label(fitting w: CGFloat) -> NSAttributedString {
        let name = NSAttributedString(string: Place.title(path), attributes: [.font: NSFont.systemFont(ofSize: 12.5, weight: isActive ? .semibold : .regular), .foregroundColor: isActive ? Theme.text : Theme.dim])
        guard !tail.isEmpty else { return name }
        func mix(_ x: NSAttributedString, _ gap: String, _ y: NSAttributedString) -> NSAttributedString {
            let m = NSMutableAttributedString(attributedString: x)
            m.append(NSAttributedString(string: gap, attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: Theme.faint]))
            m.append(y)
            return m
        }
        let quiet = mix(name, "  ", NSAttributedString(string: tail, attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: Theme.faint]))
        if quiet.size().width <= w { return quiet }
        return mix(NSAttributedString(string: tail, attributes: [.font: NSFont.systemFont(ofSize: 12.5, weight: isActive ? .semibold : .medium), .foregroundColor: isActive ? Theme.text : Theme.dim]), " / ", NSAttributedString(string: Place.title(path), attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: Theme.faint]))
    }

    override func draw(_ r: NSRect) {
        if hover.value > 0 && !isActive { fillRound(bounds.insetBy(dx: 3, dy: 4), 7, Theme.hover.faded(hover.value)) }
        let sign = Place.symbol(path)
        let icon = isTiny ? NSRect(x: (bounds.width - 20) / 2, y: 0, width: 20, height: bounds.height) : NSRect(x: 10, y: 0, width: 20, height: bounds.height)
        drawSymbol(sign, in: icon, size: 12, weight: .medium, color: Place.color(path))
        if isTiny { return }
        let room = NSRect(x: 35, y: 0, width: max(0, bounds.width - 35 - (showsClose ? 30 : 8)), height: bounds.height)
        let s = label(fitting: room.width), size = s.size()
        // Длинное имя тает у края вместо многоточия: видно на пару букв больше.
        if let c = NSGraphicsContext.current?.cgContext {
            c.saveGState()
            c.clip(to: room)
            c.beginTransparencyLayer(auxiliaryInfo: nil)
            s.draw(at: NSPoint(x: room.minX, y: (bounds.height - size.height) / 2))
            if size.width > room.width, let g = CGGradient(colorsSpace: nil, colors: [CGColor(gray: 0, alpha: 1), CGColor(gray: 0, alpha: 0)] as CFArray, locations: [0, 1]) {
                c.setBlendMode(.destinationIn)
                c.drawLinearGradient(g, start: CGPoint(x: room.maxX - 20, y: 0), end: CGPoint(x: room.maxX, y: 0), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            }
            c.endTransparencyLayer()
            c.restoreGState()
        }
        if showsClose {
            if overClose { fillRound(closeRect, 5, Theme.press) }
            drawSymbol("xmark", in: closeRect, size: 9, weight: .bold, color: overClose ? Theme.text : Theme.dim)
        }
    }
}

/// Границы панелей рисуют сами панели, поэтому разделитель невидим.
final class ThinSplit: NSSplitView, NSSplitViewDelegate {
    override init(frame: NSRect) { super.init(frame: frame); delegate = self }
    required init?(coder: NSCoder) { fatalError() }
    func splitView(_ s: NSSplitView, effectiveRect r: NSRect, forDrawnRect d: NSRect, ofDividerAt i: Int) -> NSRect { r.insetBy(dx: -4, dy: 0) }
    func splitView(_ s: NSSplitView, shouldAdjustSizeOfSubview v: NSView) -> Bool { v === arrangedSubviews[1] }
    override var dividerColor: NSColor { .clear }
    override var dividerThickness: CGFloat { 0 }
    override func resetCursorRects() {
        super.resetCursorRects()
        for v in arrangedSubviews.dropLast() where !v.isHidden { addCursorRect(NSRect(x: v.frame.maxX - 4, y: 0, width: 8, height: bounds.height), cursor: .resizeLeftRight) }
    }
}
