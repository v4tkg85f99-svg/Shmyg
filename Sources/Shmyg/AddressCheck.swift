import AppKit
import ShmygCore

/// Shmyg --check-address: щёлкает по всей адресной строке, точка за точкой, и смотрит, что ввод не сбивается.
enum AddressCheck {
    static func run() {
        let root = (NSTemporaryDirectory() as NSString).resolvingSymlinksInPath + "/shmyg-address-" + UUID().uuidString
        let fm = FileManager.default
        for d in ["Проекты/Сайт", "Проекты/Сервер", "Прочее", "С пробелом"] { try! fm.createDirectory(atPath: root + "/" + d, withIntermediateDirectories: true) }
        Clip.board = NSPasteboard(name: .init("shmyg.check.address"))
        Clip.board.clearContents()
        var failed = 0
        let b = Browser.open(root), w = b.window!, bar = b.bar
        let field = bar.subviews.compactMap { $0 as? PlainField }.first!
        func state() -> String { "поле \(field.isHidden ? "скрыто" : "открыто"), рамка \(bar.focused), текст «\(field.stringValue)», путь \(b.path.replacingOccurrences(of: root, with: "…")), фокус \(w.firstResponder.map { String(describing: Swift.type(of: $0)) } ?? "-")" }
        func wait(_ what: String, _ ok: () -> Bool) {
            let end = Date().addingTimeInterval(3)
            while !ok() && Date() < end { if let e = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.02), inMode: .default, dequeue: true) { NSApp.sendEvent(e) } }
            let good = ok()
            print(good ? "  ok  " : "FAIL  ", what)
            if !good { failed += 1; print("        сейчас:", state()) }
        }
        func mouse(_ t: NSEvent.EventType, _ p: NSPoint) -> NSEvent {
            NSEvent.mouseEvent(with: t, location: bar.convert(p, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        func under(_ p: NSPoint) -> NSView? { bar.hitTest(bar.superview!.convert(p, from: bar)) }
        func click(_ p: NSPoint) {
            guard let v = under(p) else { return }
            w.postEvent(mouse(.leftMouseUp, p), atStart: true)
            v.mouseDown(with: mouse(.leftMouseDown, p))
        }
        func type(_ s: String) { (w.firstResponder as? NSTextView)?.insertText(s, replacementRange: NSRange(location: NSNotFound, length: 0)) }
        func key(_ c: UInt16, _ s: String) {
            w.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: c)!)
        }
        /// Рамка и поле всегда заодно: либо ввод, либо крошки.
        func sane() -> Bool { bar.focused == !field.isHidden && (field.isHidden || field.currentEditor() != nil) }

        wait("открылась") { b.path == root && !b.rows.isEmpty }
        bar.layoutSubtreeIfNeeded()
        let W = bar.bounds.width, H = bar.bounds.height
        click(NSPoint(x: W - 60, y: H / 2))
        wait("щелчок по пустому месту открывает ввод") { !field.isHidden && sane() && field.stringValue == root }
        type("/набранное")
        var broken = 0, points = 0
        for y in [1, 4, H / 2, H - 4, H - 1] { for x in stride(from: 1, to: W, by: 23) {
            click(NSPoint(x: x, y: y)); points += 1
            if !sane() || field.isHidden || field.stringValue != "/набранное" { broken += 1; if broken == 1 { print("        сбой в точке \(x), \(y):", state()) } }
        } }
        wait("\(points) щелчков внутри поля ничего не сбили (сбоев \(broken))") { broken == 0 }
        key(53, "\u{1b}")
        wait("Esc возвращает крошки") { field.isHidden && sane() }
        extra(b, bar, field, root, wait, click, type, key, sane, under)
        try? fm.removeItem(atPath: root)
        print(failed == 0 ? "Адрес в порядке" : "Не прошло: \(failed)")
        exit(failed == 0 ? 0 : 1)
    }
    static func extra(_ b: Browser, _ bar: PathBar, _ field: PlainField, _ root: String, _ wait: @escaping (String, () -> Bool) -> Void, _ click: @escaping (NSPoint) -> Void, _ type: @escaping (String) -> Void, _ key: @escaping (UInt16, String) -> Void, _ sane: @escaping () -> Bool, _ under: @escaping (NSPoint) -> NSView?) {
        let W = bar.bounds.width, H = bar.bounds.height
        bar.layoutSubtreeIfNeeded()
        let crumbs = bar.subviews.compactMap { $0 as? Crumb }.filter { !$0.isHidden }.sorted { $0.frame.minX < $1.frame.minX }
        let from = crumbs.first!.frame.minX, to = crumbs.last!.frame.maxX
        var holes = 0
        for x in stride(from: from + 0.5, to: to, by: 2) { for y in [0.5, 3, H / 2, H - 3, H - 0.5] where !(under(NSPoint(x: x, y: y)) is Crumb) { holes += 1 } }
        wait("между крошками, над и под ними нет дыр (\(holes))") { holes == 0 && under(NSPoint(x: to + 3, y: H / 2)) === bar }

        func open() { click(NSPoint(x: W - 60, y: 3)) }
        open()
        wait("щелчок у самого края тоже открывает ввод") { bar.editing && sane() }
        type(root + "/про")
        wait("подсказывает подходящие папки") { bar.suggest.paths == [root + "/Проекты", root + "/Прочее", root + "/С пробелом"] }
        key(48, "\t")
        wait("Tab дописывает и показывает, что внутри") { field.stringValue == root + "/Проекты/" && bar.suggest.paths == [root + "/Проекты/Сайт", root + "/Проекты/Сервер"] }
        key(125, "\u{F701}"); key(125, "\u{F701}"); key(36, "\r")
        wait("стрелки и Enter ведут в выбранную") { b.path == root + "/Проекты/Сервер" && !bar.editing && sane() && !bar.suggest.isVisible && b.window?.firstResponder === b.fileView }

        open(); type(root + "/Опечатка"); key(36, "\r")
        wait("опечатка: остаёмся на месте, набранное цело, причина видна") { bar.trouble == "Такой папки нет" && bar.editing && sane() && field.stringValue == root + "/Опечатка" && b.path == root + "/Проекты/Сервер" && bar.suggest.isVisible }
        type("!")
        wait("начал править — краснота ушла") { bar.trouble == nil && bar.editing }
        b.window?.makeFirstResponder(b.fileView)
        wait("щелчок в другое место возвращает крошки") { !bar.editing && sane() && !bar.suggest.isVisible }

        open(); type(root.replacingOccurrences(of: " ", with: "\\ ") + "/С\\ пробелом"); key(36, "\r")
        wait("путь из Терминала с «\\ »") { b.path == root + "/С пробелом" }
        open(); type("\"" + root + "\""); key(36, "\r")
        wait("путь в кавычках") { b.path == root }
        open(); type("ghjxtt"); key(36, "\r")
        wait("Enter не прыгает наугад") { bar.trouble != nil && b.path == root }
        key(0, "a"); field.currentEditor()?.selectAll(nil); type("ghjx")
        wait("забытая раскладка: «ghjx» → Прочее") { bar.suggest.paths == [root + "/Прочее"] }
        key(53, "\u{1b}")
        open(); type("Проекты/Сайт"); key(36, "\r")
        wait("путь от текущей папки") { b.path == root + "/Проекты/Сайт" }
        open(); type("загр")
        wait("известное место по-русски") { bar.suggest.paths.first == NSHomeDirectory() + "/Downloads" }
        b.go(root)
        wait("переход со стороны закрывает ввод") { !bar.editing && sane() && b.path == root && !bar.suggest.isVisible }
        wait("меню правой кнопки") { NSApp.currentEvent == nil || bar.menu(for: NSApp.currentEvent!)?.items.first?.title == "Копировать путь" }
    }
}
