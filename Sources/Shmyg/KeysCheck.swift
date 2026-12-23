import AppKit
import ShmygCore

/// Shmyg --check-keys: сам жмёт клавиши в настоящем окне. Работает во временной папке и со своим буфером обмена.
enum KeysCheck {
    /// Что приложение хотело сказать окном. В исправном прогоне пусто.
    static var complaints = [String]()
    /// Что было написано под заголовком вопроса.
    static var details = [String]()
    /// Какие кнопки «нажимать» в ответ на вопросы; пусто — всегда первую.
    static var answers = [Int]()
    static func run() {
        let root = (NSTemporaryDirectory() as NSString).resolvingSymlinksInPath + "/shmyg-keys-" + UUID().uuidString
        let fm = FileManager.default
        try! fm.createDirectory(atPath: root + "/Альфа", withIntermediateDirectories: true)
        for n in ["отчёт.txt", "фото2.jpg", "фото10.jpg"] { fm.createFile(atPath: root + "/" + n, contents: Data(n.utf8)) }
        Clip.board = NSPasteboard(name: .init("shmyg.check"))
        var failed = 0
        var state: () -> String = { "" }
        func wait(_ what: String, _ ok: () -> Bool) {
            let end = Date().addingTimeInterval(4)
            while !ok() && Date() < end {
                if let e = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.02), inMode: .default, dequeue: true) { NSApp.sendEvent(e) }
            }
            let good = ok()
            print(good ? "  ok  " : "FAIL  ", what)
            if !good { failed += 1; print("        сейчас:", state()) }
        }
        let b = Browser.open(root)
        let w = b.window!
        b.setView("list")
        func names() -> [String] { b.rows.map(\.name) }
        state = { "\(names()) выбрано \(b.selectedNames()) поиск «\(b.filter.stringValue)» фокус \(w.firstResponder.map { String(describing: Swift.type(of: $0)) } ?? "-")" }
        func event(_ code: UInt16, _ chars: String, _ f: NSEvent.ModifierFlags) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: f, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil,
                             characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!
        }
        func key(_ code: UInt16, _ chars: String = "", _ f: NSEvent.ModifierFlags = []) { w.sendEvent(event(code, chars, f)) }
        func menu(_ code: UInt16, _ chars: String, _ f: NSEvent.ModifierFlags = .command) {
            // Окно проверки не активно, поэтому команду меню отдаём ему сами, той же цепочкой.
            let all = NSApp.mainMenu!.items.flatMap { $0.submenu?.items ?? [] }
            guard let i = all.first(where: { $0.keyEquivalent == chars && $0.keyEquivalentModifierMask == f }), let a = i.action,
                  w.firstResponder?.tryToPerform(a, with: i) == true else { print("FAIL   меню не приняло", chars); failed += 1; return }
        }
        func pick(_ n: String) { if let i = names().firstIndex(of: n) { b.picked = [i] } }
        func exists(_ p: String) -> Bool { fm.fileExists(atPath: root + "/" + p) }
        func type(_ s: String) { (w.firstResponder as? NSTextView)?.insertText(s, replacementRange: NSRange(location: NSNotFound, length: 0)) }

        let bare = b.flatButtons.filter { v in
            v.updateTrackingAreas()
            guard let h = Hint.of(v), !h.text.isEmpty else { return true }
            return !v.trackingAreas.contains { $0.owner === h }
        }
        wait("у каждой кнопки есть живая подсказка (\(b.flatButtons.count))") { bare.isEmpty && b.flatButtons.count >= 17 }
        // Так же, как это делает система: находим, кто следит за мышью, и шлём ему её сообщение.
        func hover(_ v: NSView, _ inside: Bool) -> Int {
            v.updateTrackingAreas()
            let e = NSEvent.enterExitEvent(with: inside ? .mouseEntered : .mouseExited, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil)!
            let s = inside ? #selector(NSResponder.mouseEntered(with:)) : #selector(NSResponder.mouseExited(with:))
            let who = v.trackingAreas.compactMap { $0.owner as? NSObject }.filter { $0.responds(to: s) }
            who.forEach { $0.perform(s, with: e) }
            return who.filter { $0 is Hint }.count
        }
        var deaf = [String]()
        for v in b.flatButtons where !v.isHiddenOrHasHiddenAncestor {
            let heard = hover(v, true)
            let end = Date().addingTimeInterval(1)
            while Date() < end && !(Hint.panel.isVisible && Hint.panel.body.title == Hint.of(v)?.title) { if let e = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.01), inMode: .default, dequeue: true) { NSApp.sendEvent(e) } }
            if heard != 1 || !Hint.panel.isVisible || Hint.panel.body.title != Hint.of(v)?.title { deaf.append(Hint.of(v)?.title ?? "?") }
            _ = hover(v, false)
            if Hint.panel.isVisible { deaf.append("не ушла: " + (Hint.of(v)?.title ?? "?")) }
            if deaf.count > 2 { break }
        }
        wait("навёл мышь — подсказка есть, увёл — нет; глухие: \(deaf)") { deaf.isEmpty }
        _ = hover(b.cutB, true)
        wait("серая кнопка объясняет, почему серая") { Hint.panel.isVisible && Hint.panel.body.title == "Вырезать" && Hint.panel.body.text == "Сначала выбери файл" }
        for v in b.flatButtons {
            let h = Hint.of(v)!
            for text in [h.text, h.off] where !text.isEmpty {
                Hint.panel.body.set(h.title, text, h.keys)
                let f = Hint.panel.body.fit, need = Hint.panel.body.height(for: f.width)
                if need > f.height { print("FAIL   не помещается:", h.title, need, f.height); failed += 1 }
            }
        }
        Hint.hide()
        wait("подсказка уходит") { !Hint.panel.isVisible }

        wait("при открытии поиск диск не трогает") { b.warmed == 0 && b.filter.currentEditor() == nil }
        wait("папка открылась по порядку") { names() == ["Альфа", "отчёт.txt", "фото2.jpg", "фото10.jpg"] }
        // Стандартные папки мака. Дом подставной: настоящих ни клавиши, ни кнопки здесь не касаются.
        try! fm.createDirectory(atPath: root + "/Альфа/Movies/внутри", withIntermediateDirectories: true); fm.createFile(atPath: root + "/Альфа/обычный.txt", contents: Data("x".utf8)); try! fm.createDirectory(atPath: root + "/Альфа/куда", withIntermediateDirectories: true)
        Guarded.home = root + "/Альфа"
        b.go(root + "/Альфа")
        wait("подставной дом открыт") { names().contains("Movies") && b.loadedGeneration == b.generation }
        pick("Movies")
        wait("стандартная папка: переименовать, вырезать и удалить нельзя, копировать можно") { !b.renameB.isEnabled && !b.cutB.isEnabled && !b.trashB.isEnabled && b.copyB.isEnabled }
        wait("подсказка на кнопке объясняет почему") { Hint.of(b.renameB)?.off.contains("стандартная") == true && Hint.of(b.trashB)?.off.contains("стандартная") == true }
        key(120); key(117, "\u{F728}"); key(117, "\u{F728}", .shift); key(7, "x", .control)
        wait("клавиши её тоже не берут, а окно говорит почему") { b.namer == nil && exists("Альфа/Movies/внутри") && !Clip.isCut && KeysCheck.complaints.isEmpty && !b.toast.isHidden }
        let shut = b.contextMenu().items
        wait("в меню пункты погашены и есть строка с замком") { shut.contains { $0.title.contains("стандартная папка") } && ["Переименовать", "Вырезать", "В корзину"].allSatisfy { t in shut.first { $0.title == t }.map { !b.validateMenuItem($0) } == true } }
        b.transfer([root + "/Альфа/Movies"], into: root + "/Альфа/куда", move: true)
        b.eraseAsking([root + "/Альфа/Movies"], "")
        wait("ни перенос, ни «удалить навсегда» до неё не добираются") { exists("Альфа/Movies/внутри") && !exists("Альфа/куда/Movies") && KeysCheck.complaints.isEmpty }
        b.picked = IndexSet(b.rows.indices.filter { ["Movies", "обычный.txt"].contains(b.rows[$0].name) })
        wait("вместе с обычным файлом кнопка работает") { b.trashB.isEnabled }
        b.trash(nil)
        wait("обычный ушёл, стандартная осталась") { !exists("Альфа/обычный.txt") && exists("Альфа/Movies/внутри") }
        History.undo()
        wait("и он возвращается") { exists("Альфа/обычный.txt") }
        // Долгое удаление: карточка с процентами, «Остановить», бледные строки, список живой.
        for i in 0..<12 { try! fm.createDirectory(atPath: root + "/Альфа/много/\(i)", withIntermediateDirectories: true); for k in 0..<30 { fm.createFile(atPath: root + "/Альфа/много/\(i)/\(k)", contents: Data("x".utf8)) } }
        fm.createFile(atPath: root + "/Альфа/первый.txt", contents: Data("x".utf8))
        b.renew(nil)
        wait("большая папка видна") { names().contains("много") && names().contains("первый.txt") }
        Eraser.brake = 40_000; KeysCheck.complaints = []; KeysCheck.answers = [1]
        b.eraseAsking([root + "/Альфа/первый.txt", root + "/Альфа/много"], "")
        wait("удалённое сразу пропадает из списка, остальное бледнеет") { !names().contains("первый.txt") && names().contains("много") && b.isPale(root + "/Альфа/много") }
        wait("карточка: что удаляется, проценты, файлы") { !b.card.isHidden && b.card.words.contains("2 объекта · ") && b.card.words.contains("%") && b.card.words.contains("из 361 файлов") && (b.card.bar.done ?? 0) > 0.05 }
        b.picked = [0]; wait("в это время список работает") { b.picked == [0] && b.eraser != nil }
        b.card.halt.performClick(nil)
        wait("«Остановить» останавливает, карточка уходит") { b.eraser == nil && b.card.isHidden && !b.toast.isHidden && exists("Альфа/много") && !b.isPale(root + "/Альфа/много") }
        Eraser.brake = 0; KeysCheck.answers = [1]
        b.eraseAsking([root + "/Альфа/много"], "")
        wait("быстрое удаление карточкой не мелькает") { !exists("Альфа/много") && b.eraser == nil && b.card.isHidden && !names().contains("много") }
        KeysCheck.complaints = []; KeysCheck.answers = []
        // «Обновить»: видно, что нажалось, и новое появляется.
        b.watcher?.cancel(); b.watcher = nil
        fm.createFile(atPath: root + "/Альфа/новый.txt", contents: Data("x".utf8))
        b.refreshB.performClick(nil)
        wait("«Обновить» крутится и показывает новое") { b.refreshB.isSpinning && names().contains("новый.txt") }
        wait("и останавливается") { !b.refreshB.isSpinning && b.refreshB.angle == 0 }
        b.picked = []
        wait("«Обновить» есть и в меню по пустому месту") { b.contextMenu().items.contains { $0.title == "Обновить" } }
        for n in ["Movies", "куда", "обычный.txt", "новый.txt"] { try? fm.removeItem(atPath: root + "/Альфа/" + n) }
        Guarded.home = NSHomeDirectory()
        b.go(root)
        wait("вернулись") { b.path == root && names().contains("отчёт.txt") && b.loadedGeneration == b.generation }
        b.toast.hide()
        pick("отчёт.txt"); key(120)
        wait("F2 выделяет имя без расширения") { (w.firstResponder as? NSTextView)?.selectedRange() == NSRange(location: 0, length: ((b.rows.first { $0.name == "отчёт.txt" }!.name as NSString).deletingPathExtension as NSString).length) }
        // Папка живёт своей жизнью: досчитываются размеры, переставляются строки, обновляется список. Поле имени от этого не слетает.
        type("ит")
        func intact(_ t: String = "ит.txt") -> Bool { b.renaming != nil && (w.firstResponder as? NSTextView)?.string == t && b.namer?.superview != nil && b.namer?.alphaValue == 1 }
        func shake(_ view: String, _ t: String) {
            let d = b.rows.first { $0.isFolder }!.name
            b.inflight = [d]; b.arrive(d, FolderSize(bytes: 77_000)); spin(0.25)
            // Само число могло тут же смениться настоящим: папка-то пустая. Важно, что оно пришло, а поле осталось.
            if !intact(t) || !b.arrived.isEmpty { print("        размер \(b.weights[d] ?? -1), ждёт \(b.arrived.count), поле \(b.namer != nil), текст \((w.firstResponder as? NSTextView)?.string ?? "-"), видно \(b.namer?.alphaValue ?? -1)") }
            wait("\(view): досчитался размер папки — поле на месте") { b.arrived.isEmpty && !b.inflight.contains(d) && intact(t) }
            b.repaintSizes(); b.resort(); spin(0.15)
            wait("\(view): строки переставились — поле на месте") { intact(t) }
            b.load(select: [], fresh: false); b.show(keep: b.selectedNames(), scroll: false); spin(0.15)
            wait("\(view): список перечитан — поле на месте") { intact(t) }
            b.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification)); w.makeFirstResponder(b.fileView); spin(0.1)
            wait("\(view): фокус увели без спроса — поле вернуло его вместе с набранным") { intact(t) }
        }
        func spin(_ s: Double) { let end = Date().addingTimeInterval(s); while Date() < end { if let e = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.02), inMode: .default, dequeue: true) { NSApp.sendEvent(e) } } }
        shake("список", "ит.txt")
        wait("поле крупное и стоит на своей строке") {
            guard let n = b.namer, let r = b.rows.firstIndex(where: { $0.name == "отчёт.txt" }) else { return false }
            let line = b.table.convert(b.table.rect(ofRow: r), to: nil), me = n.convert(n.bounds, to: nil)
            return n.field.frame.width >= 230 && me.height >= 40 && abs(line.midY - me.midY) < 1
        }
        (w.firstResponder as? NSTextView)?.selectAll(nil); type("фото2.jpg")
        wait("занятое имя видно сразу, под полем") { b.namer?.trouble != nil }
        key(36, "\r"); spin(0.1)
        wait("Enter с занятым именем поле не закрывает и ничего не портит") { intact("фото2.jpg") && exists("отчёт.txt") && KeysCheck.complaints.isEmpty }
        (w.firstResponder as? NSTextView)?.selectAll(nil); type("ит"); type(".txt"); (w.firstResponder as? NSTextView)?.setSelectedRange(NSRange(location: 2, length: 0))
        wait("исправил — замечание ушло") { b.namer?.trouble == nil }
        key(53, "\u{1B}"); spin(0.05)
        wait("Esc отменяет") { b.renaming == nil && exists("отчёт.txt") && w.firstResponder === b.table }
        pick("отчёт.txt"); b.renameB.performClick(nil); spin(0.1); type("мимо")
        func tap(_ v: NSView, _ p: NSPoint) {
            let t = ProcessInfo.processInfo.systemUptime, q = v.convert(p, to: nil)
            func e(_ k: NSEvent.EventType, _ d: Double) -> NSEvent { NSEvent.mouseEvent(with: k, location: q, modifierFlags: [], timestamp: t + d, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)! }
            NSApp.postEvent(e(.leftMouseUp, 0.05), atStart: false); NSApp.sendEvent(e(.leftMouseDown, 0)); spin(0.1)
        }
        if let n = b.namer { tap(n, NSPoint(x: n.bounds.maxX - 8, y: 22)) }
        wait("щелчок по самому полю его не закрывает") { intact("мимо.txt") }
        tap(b.preview, NSPoint(x: 20, y: 20))
        wait("щелчок в другом месте сохраняет имя") { b.renaming == nil && exists("мимо.txt") && b.rows.contains { $0.name == "мимо.txt" } }
        b.focusTable(); key(6, "z", .control)
        wait("и это отменяется") { exists("отчёт.txt") && b.rows.contains { $0.name == "отчёт.txt" } }
        pick("отчёт.txt"); key(120); type("ит")
        type("ог"); key(36, "\r")
        wait("переименовано и выделено") { exists("итог.txt") && b.selectedNames() == ["итог.txt"] }
        key(6, "z", .control)
        wait("Ctrl+Z вернул имя") { exists("отчёт.txt") && names().contains("отчёт.txt") }
        pick("отчёт.txt"); key(120)
        wait("снова правка") { w.firstResponder is NSTextView }
        type("мусор"); key(53, "\u{1b}")
        wait("Esc отменяет правку") { exists("отчёт.txt") && !exists("мусор.txt") && w.firstResponder === b.table }

        pick("фото2.jpg"); key(7, "x", .control)
        wait("Ctrl+X помечает") { Clip.isCut }
        pick("Альфа"); key(36, "\r")
        wait("Enter заходит") { b.path == root + "/Альфа" && b.rows.isEmpty }
        key(9, "v", .control)
        wait("Ctrl+V переносит") { exists("Альфа/фото2.jpg") && !exists("фото2.jpg") && names() == ["фото2.jpg"] && !Clip.isCut }
        key(51, "\u{7f}")
        wait("Backspace — выше, папка выделена") { b.path == root && b.selectedNames() == ["Альфа"] }
        key(123, "\u{F702}", .option)
        wait("Alt+← — назад") { b.path == root + "/Альфа" && !b.rows.isEmpty }
        key(124, "\u{F703}", .option)
        wait("Alt+→ — вперёд") { b.path == root && !b.rows.isEmpty }

        pick("отчёт.txt"); menu(8, "c"); menu(9, "v")
        wait("⌘C ⌘V рядом — копия") { exists("отчёт — копия.txt") && b.selectedNames() == ["отчёт — копия.txt"] }
        key(117, "\u{F728}")
        wait("Delete — в корзину") { !exists("отчёт — копия.txt") && !names().contains("отчёт — копия.txt") }
        menu(6, "z")
        wait("⌘Z достаёт из корзины") { exists("отчёт — копия.txt") && names().contains("отчёт — копия.txt") }

        pick("отчёт — копия.txt"); key(117, "\u{F728}"); key(6, "z", .control)
        wait("⌘Z вплотную за Delete отменяет именно удаление") { History.idle && exists("отчёт — копия.txt") && exists("Альфа/фото2.jpg") && names().contains("отчёт — копия.txt") }

        menu(45, "n", [.command, .shift])
        wait("новая папка сразу ждёт имя") { exists("Новая папка") && w.firstResponder is NSTextView }
        type("Бета"); key(36, "\r")
        wait("новая папка названа") { exists("Бета") && b.selectedNames() == ["Бета"] }

        pick("Альфа"); b.compress(nil)
        wait("ZIP собран") { exists("Альфа.zip") && names().contains("Альфа.zip") }

        fm.createFile(atPath: root + "/снаружи.txt", contents: nil)
        wait("чужой файл появился сам") { names().contains("снаружи.txt") }

        func weight(_ n: String) -> Int64? { b.weights[n] }
        let plain = state
        state = { "вес Альфа: \(b.weights["Альфа"].map(String.init) ?? "нет"), в карте: \(Sizes.tree.known(root + "/Альфа")?.bytes ?? -1), внутри: \((try? fm.subpathsOfDirectory(atPath: root + "/Альфа")) ?? []), считается: \(b.inflight)" }
        wait("размер папки посчитался сам, без кнопки") { weight("Альфа") == Int64("фото2.jpg".utf8.count) && b.rows.first { $0.name == "Альфа" }?.size == weight("Альфа") && b.inflight.isEmpty }
        try! fm.createDirectory(atPath: root + "/Альфа/глубоко/ещё", withIntermediateDirectories: true)
        fm.createFile(atPath: root + "/Альфа/глубоко/ещё/тяжёлый.bin", contents: Data(count: 5000))
        wait("внутри на глубине появился файл — размер обновился сам") { weight("Альфа") == Int64("фото2.jpg".utf8.count) + 5000 }
        try! fm.removeItem(atPath: root + "/Альфа/глубоко")
        wait("файл пропал — размер вернулся") { weight("Альфа") == Int64("фото2.jpg".utf8.count) }
        state = plain
        wait("кнопки размеров нет нигде") { !b.flatButtons.contains { Hint.of($0)?.title.contains("азмер") == true } && !NSApp.mainMenu!.items.flatMap { $0.submenu?.items ?? [] }.contains { $0.title.contains("размер") } && !b.contextMenu().items.contains { $0.title.contains("размер") } }

        w.makeFirstResponder(b.filter); type("jnx")
        wait("поиск понял другую раскладку") { Set(names()) == ["отчёт.txt", "отчёт — копия.txt"] }
        key(53, "\u{1b}")
        wait("Esc очищает поиск") { names().count >= 7 && w.firstResponder === b.table }
        w.makeFirstResponder(b.filter); type("фото2")
        wait("поиск сам идёт во вложенные папки, без Enter") { names() == ["Альфа/фото2.jpg"] && b.searching && !b.seeking }
        wait("видно, где лежит находка") { b.whereIs(b.rows[0]) == "Альфа" }
        key(36, "\r")
        wait("Enter переводит на первую находку") { b.selectedNames() == ["Альфа/фото2.jpg"] && w.firstResponder === b.table }
        key(53, "\u{1b}")
        wait("выход из поиска") { names().contains("Бета") && !b.searching }
        b.go(root + "/Бета")
        wait("папка без находок") { b.path == root + "/Бета" && b.loadedGeneration == b.generation }
        w.makeFirstResponder(b.filter); type("фото2")
        wait("здесь нет — предлагает искать шире") { b.problem == "Ничего не нашлось" && !b.wide.isHidden }
        key(53, "\u{1b}")
        b.go(root)
        wait("назад в корень") { b.path == root && names().contains("Бета") && !b.searching }

        b.jump(nil)
        let panel = NSApp.windows.first { $0 is Jump && $0.isVisible }
        (panel?.firstResponder as? NSTextView)?.insertText(",tnf", replacementRange: NSRange(location: NSNotFound, length: 0))
        state = { "первым нашёл \((panel as? Jump)?.first ?? "-"), окно \(panel != nil)" }
        wait("прыжок нашёл «Бета» по «,tnf»") { (panel as? Jump)?.first == root + "/Бета" }
        panel?.sendEvent(event(36, "\r", []))
        wait("прыжок сработал") { b.path == root + "/Бета" }

        menu(17, "t")
        wait("⌘T — вкладка рядом") { b.tabs.count == 2 && b.at == 1 }
        // Щелчок отдаём тому, кого под мышью найдёт само окно: так видно, что шапка не перехватывает вкладки.
        func click(_ v: NSView, _ p: NSPoint) {
            let at = v.convert(p, to: nil), top = w.contentView!.superview!
            let hit = top.hitTest(top.convert(at, from: nil))
            if hit !== v { print("FAIL   под мышью не то:", hit as Any); failed += 1; return }
            hit!.mouseDown(with: NSEvent.mouseEvent(with: .leftMouseDown, location: at, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        }
        b.go(root + "/Альфа")
        wait("вторая вкладка ушла в «Альфа»") { b.path == root + "/Альфа" && !b.rows.isEmpty }
        b.strip.layoutSubtreeIfNeeded()
        click(b.strip.tabs[0], NSPoint(x: 60, y: 16))
        wait("щелчок по вкладке в шапке") { b.at == 0 && b.path == root + "/Бета" }
        menu(17, "t", [.command, .shift])
        click(b.strip.tabs[0], NSPoint(x: b.strip.tabs[0].bounds.width - 17, y: 18))
        wait("крестик закрывает вкладку") { b.tabs.count == 1 && b.path == root + "/Альфа" }
        menu(17, "t", [.command, .shift])
        wait("⇧⌘T возвращает вкладку") { b.tabs.count == 2 && b.path == root + "/Бета" }

        b.setView("tiles"); b.go(root)
        wait("плитка показала файлы") { b.grid.numberOfItems(inSection: 0) == b.rows.count && b.rows.count >= 6 && w.firstResponder === b.grid }
        b.picked = [b.rows.firstIndex { $0.name == "отчёт.txt" }!]; key(120)
        wait("F2 в плитке") { w.firstResponder is NSTextView }
        type("плитка"); shake("плитки", "плитка.txt"); key(36, "\r")
        wait("плитка переименована") { exists("плитка.txt") && b.selectedNames() == ["плитка.txt"] }
        key(117, "\u{F728}")
        wait("Delete в плитке, есть «Вернуть»") { !exists("плитка.txt") && !b.toast.isHidden }
        key(6, "z", .control)
        wait("вернулось") { exists("плитка.txt") && names().contains("плитка.txt") }
        key(3, "ф")
        wait("буква ведёт к файлу") { b.selectedNames().first?.hasPrefix("фото") == true }
        b.picked = [b.rows.firstIndex { $0.name == "Бета" }!]; key(36, "\r")
        wait("Enter в плитке заходит") { b.path == root + "/Бета" }
        b.setView("list")

        // MARK: Мышь — рамка и перетаскивание
        func mouse(_ t: NSEvent.EventType, _ v: NSView, _ p: NSPoint) -> NSEvent {
            NSEvent.mouseEvent(with: t, location: v.convert(p, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        func pull(_ v: NSView, _ from: NSPoint, _ to: NSPoint) {
            for t in [0.3, 0.7, 1.0] { w.postEvent(mouse(.leftMouseDragged, v, NSPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t)), atStart: false) }
            w.postEvent(mouse(.leftMouseUp, v, to), atStart: false)
            v.mouseDown(with: mouse(.leftMouseDown, v, from))
        }
        while b.tabs.count > 1 { b.dropTab(b.tabs.count - 1) }
        b.go(root)
        wait("снова корень") { b.path == root && b.rows.count >= 6 && b.loadedGeneration == b.generation }
        let last = b.rows.count - 1
        let bottom = b.table.rect(ofRow: last)
        pull(b.table, NSPoint(x: bottom.maxX - 40, y: bottom.maxY + 30), NSPoint(x: 300, y: b.table.rect(ofRow: 2).midY))
        wait("рамка в списке выделила строки под собой") { b.picked == IndexSet(2...last) }
        wait("рамка исчезла") { !b.table.subviews.contains { $0 is Marquee } }
        let f = b.table.rect(ofRow: 1)
        wait("имя тащит файл, пустое место тянет рамку") { !b.table.isBlank(NSPoint(x: 60, y: f.midY), 1) && b.table.isBlank(NSPoint(x: 380, y: f.midY), 1) }
        b.setView("tiles")
        wait("плитка готова") { b.grid.item(at: 0) != nil }
        b.grid.layoutSubtreeIfNeeded()
        pull(b.grid, NSPoint(x: 5, y: 5), NSPoint(x: b.grid.frameForItem(at: 1).midX, y: b.grid.frameForItem(at: 1).midY))
        wait("рамка в плитке") { b.picked == IndexSet(0...1) }
        b.setView("list")

        func drag(_ v: NSView, _ p: NSPoint, _ files: [String]) -> FakeDrag { FakeDrag(files.map { root + "/" + $0 }, at: v.convert(p, to: nil), w) }
        func middle(_ v: NSView) -> NSPoint { v.convert(NSPoint(x: v.bounds.midX, y: v.bounds.midY), to: v is TabView ? b.strip : v.superview) }
        b.addTab(root + "/Бета"); b.pickTab(0)
        wait("две вкладки") { b.path == root && b.tabs.count == 2 && b.rows.count >= 6 }
        b.strip.layoutSubtreeIfNeeded()
        var d = drag(b.strip, middle(b.strip.tabs[1]), ["снаружи.txt"])
        let mode = b.strip.draggingEntered(d)
        let taken = b.strip.performDragOperation(d)
        wait("файл бросили на вкладку") { mode == .move && taken }
        wait("и он переехал в её папку") { exists("Бета/снаружи.txt") && !exists("снаружи.txt") }
        d = drag(b.strip, middle(b.strip.tabs[1]), ["фото10.jpg"])
        _ = b.strip.draggingEntered(d)
        wait("задержался над вкладкой — она открылась") { b.at == 1 && b.path == root + "/Бета" && names() == ["снаружи.txt"] }
        b.strip.draggingExited(d)
        b.bar.layoutSubtreeIfNeeded()
        let crumbs = b.bar.subviews.compactMap { $0 as? Crumb }.filter { $0.isName && $0.path == root }
        d = drag(b.bar, middle(crumbs[0]), ["Бета/снаружи.txt"])
        let onBar = b.bar.draggingEntered(d)
        _ = b.bar.performDragOperation(d)
        wait("файл бросили на адрес") { onBar == .move && exists("снаружи.txt") && !exists("Бета/снаружи.txt") }
        d = drag(b.strip, NSPoint(x: b.strip.plus.frame.midX, y: 18), ["Альфа"])
        _ = b.strip.draggingEntered(d); _ = b.strip.performDragOperation(d)
        wait("папку бросили на «+» — новая вкладка") { b.tabs.count == 3 && b.path == root + "/Альфа" && exists("Альфа/фото2.jpg") }
        b.pickTab(0)
        wait("первая вкладка") { b.path == root && names().contains("Бета") }
        d = drag(b.table, NSPoint(x: 80, y: b.table.rect(ofRow: names().firstIndex(of: "Бета")!).midY), ["фото10.jpg"])
        let row = names().firstIndex(of: "Бета")!
        let inList = b.tableView(b.table, validateDrop: d, proposedRow: row, proposedDropOperation: .on)
        _ = b.tableView(b.table, acceptDrop: d, row: row, dropOperation: .on)
        wait("файл бросили на папку в списке") { inList == .move && exists("Бета/фото10.jpg") && !exists("фото10.jpg") }
        History.undo()
        wait("⌘Z возвращает перетащенное") { exists("фото10.jpg") && names().contains("фото10.jpg") }
        b.strip.layoutSubtreeIfNeeded()
        let t0 = b.strip.tabs[0], y = t0.bounds.midY, step = t0.frame.width
        let grab = t0.convert(NSPoint(x: 60, y: y), to: b.strip)
        t0.mouseDown(with: mouse(.leftMouseDown, b.strip, grab))
        for k in [0.4, 0.9, 1.3] { t0.mouseDragged(with: mouse(.leftMouseDragged, b.strip, NSPoint(x: grab.x + step * k, y: grab.y))) }
        t0.mouseUp(with: mouse(.leftMouseUp, b.strip, NSPoint(x: grab.x + step * 1.3, y: grab.y)))
        wait("вкладку перетащили на второе место") { b.tabs.map(\.path) == [root + "/Бета", root, root + "/Альфа"] && b.at == 1 && b.strip.tabs[1] === t0 }

        // MARK: Мой мак
        while b.tabs.count > 1 { b.dropTab(b.tabs.count - 1) }
        b.setView("list")
        b.go("/")
        wait("корень диска") { b.path == "/" && !b.rows.isEmpty && b.loadedGeneration == b.generation }
        key(51, "\u{7f}")
        wait("выше диска — «Мой мак» со всеми дисками") { b.isMac && b.mac.cards.count == b.side.drives.count && b.mac.cards.contains { $0.node.path == "/" } && !b.macScroll.isHidden && b.tableScroll.isHidden && w.firstResponder === b.mac }
        wait("у диска мака видно заполнение") { (b.mac.cards.first { $0.node.path == "/" }?.used).map { $0 > 0 && $0 < 1 } == true }
        w.contentView!.layoutSubtreeIfNeeded(); b.mac.layoutSubtreeIfNeeded()
        wait("карточки не налезают и не вылезают") { let f = b.mac.cards.map(\.frame); return f.allSatisfy { $0.minX >= 0 && $0.maxX <= b.mac.bounds.width && $0.width > 200 } && !f.indices.contains { i in f.indices.contains { $0 > i && f[$0].intersects(f[i]) } } }
        let real = b.mac.cards.filter { $0.node.offline == nil && Disks.of($0.node.path) != .image }, tidy = { (c: DiskCard) in c.subviews.compactMap { $0 as? FlatButton }.first { $0.caption.hasPrefix("Уборка") } }
        wait("«Уборка» есть у каждого диска, у открытых .dmg — «Закрыть»") { real.allSatisfy { tidy($0) != nil } && b.mac.cards.filter { Disks.of($0.node.path) == .image && $0.node.offline == nil }.allSatisfy { tidy($0) == nil && $0.subviews.contains { ($0 as? FlatButton)?.caption == "Закрыть" } } }
        wait("диски стоят ровной сеткой во всю ширину") { let f = b.mac.cards.filter { Disks.of($0.node.path) != .image || $0.node.offline != nil }.map(\.frame), top = f.filter { $0.minY == f[0].minY }; return Set(f.map(\.width)).count == 1 && Set(f.map(\.height)).count == 1 && (f.count < b.mac.columns || abs(top.map(\.maxX).max()! - (b.mac.bounds.width - 26)) < 3) }
        // Уборку настоящих дисков не запускаем: под теми же именами подставлена пустая папка.
        let old = Cleanup.found
        Cleanup.found = { real.map { c in Desk(c.node.path == "/" ? NSHomeDirectory() : c.node.path, c.node.title, Audit(home: root + "/Альфа", apps: [], scale: 1000, foreign: c.node.path != "/", lastUsed: { _, _ in [:] })) } }
        for c in real {
            tidy(b.mac.cards.first { $0.node.path == c.node.path }!)!.performClick(nil)
            wait("кнопка на «\(c.node.title)» открывает уборку именно его") { Cleanup.shared?.cur.name == c.node.title && Cleanup.shared?.cur.isMac == (c.node.path == "/") }
            Cleanup.shared?.dismiss()
        }
        Cleanup.found = old; Desk.kept = [:]
        wait("вернулись к дискам") { Cleanup.shared == nil && b.isMac && w.firstResponder === b.mac }
        b.paste(nil); b.newFolder(nil); key(51, "\u{7f}")
        wait("создать и вставить тут нельзя, выше некуда") { b.isMac && !b.createB.isEnabled && !b.upB.isEnabled }
        key(125, "\u{F701}"); key(36, "\r")
        wait("стрелка и Enter открывают диск") { b.path == b.side.drives[0].path && !b.isMac && b.macScroll.isHidden && !b.tableScroll.isHidden }
        key(123, "\u{F702}", .option)
        wait("назад — снова «Мой мак»") { b.isMac && b.strip.tabs[0].path == Place.mac }

        b.go(root + "/нет такой")
        wait("ошибка видна") { b.problem == "Такой папки нет" }

        wait("ни одного окна с ошибкой за весь прогон \(complaints)") { complaints.isEmpty }
        b.accept(FakeDrag([root + "/призрак.txt"], at: .zero, w), into: root + "/Бета")
        wait("пропавший файл назван понятно") { complaints == ["«призрак.txt»: на прежнем месте уже нет, обнови папку"] }

        try? fm.removeItem(atPath: root)
        print(failed == 0 ? "Клавиши в порядке" : "Не прошло: \(failed)")
        exit(failed == 0 ? 0 : 1)
    }
}

/// Перетаскивание без настоящей мыши: те же вызовы, что делает система.
final class FakeDrag: NSObject, NSDraggingInfo {
    let draggingPasteboard = NSPasteboard(name: .init("shmyg.check.drag"))
    let draggingLocation: NSPoint
    weak var draggingDestinationWindow: NSWindow?
    init(_ files: [String], at p: NSPoint, _ w: NSWindow) {
        draggingLocation = p
        draggingDestinationWindow = w
        super.init()
        draggingPasteboard.clearContents()
        draggingPasteboard.writeObjects(files.map { URL(fileURLWithPath: $0) as NSURL })
    }
    var draggingSourceOperationMask: NSDragOperation { [.copy, .move] }
    var draggedImageLocation: NSPoint { draggingLocation }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 1 }
    var draggingFormation: NSDraggingFormation = .none
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func slideDraggedImage(to p: NSPoint) {}
    func resetSpringLoading() {}
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for v: NSView?, classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any], using b: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
}
