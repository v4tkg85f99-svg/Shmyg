import AppKit
import ShmygCore

let args = CommandLine.arguments
/// Проверка или снимок: окно за краем экрана, без значка в Dock.
let quiet = args.contains("--check-keys") || args.contains("--check-lang") || args.contains("--check-address") || args.contains("--check-tabs") || args.contains("--check-cleanup") || args.contains("--check-sizes") || args.contains("--cleanup") || args.contains("--snapshot")
if quiet { DispatchQueue.global().asyncAfter(deadline: .now() + (args.contains("--disk") ? 1500 : args.contains("--cleanup") ? 85 : 55)) { print("FAIL  зависло"); exit(2) } } // не надпись

// shmyg --bench <папка>: сколько занимает чтение и сортировка.
if let i = args.firstIndex(of: "--bench"), i + 1 < args.count {
    for path in args[(i + 1)...] {
        var times = [Double](), n = 0
        for _ in 0..<5 {
            let t = DispatchTime.now().uptimeNanoseconds
            do { n = sortEntries(try listDirectory(path), by: .name, ascending: true).count }
            catch { print(tr("\(path): \((error as? FSError)?.text ?? "ошибка")", "\(path): \((error as? FSError)?.text ?? "error")")); break }
            times.append(Double(DispatchTime.now().uptimeNanoseconds - t) / 1e6)
        }
        if let first = times.first { print(String(format: "%@: %d шт., первый раз %.1f мс, лучший %.1f мс", path, n, first, times.min()!)) } // не надпись
    }
    exit(0)
}

// open -n Шмыг.app --args --access-report <файл>: что видит сама программа, а не Терминал с его правами.
if let i = args.firstIndex(of: "--access-report"), i + 1 < args.count {
    let net = i + 2 < args.count ? "диск напрямую: \(LocalNetwork.reaches(args[i + 2]))\n" : "" // не надпись
    let text = net + "полный доступ: \(Access.full)\n" + Access.probes.map { "\($0.1.map { $0 ? "открыто" : "закрыто" } ?? "нет такого")  \($0.0)" }.joined(separator: "\n") // не надпись
    try? text.write(toFile: args[i + 1], atomically: true, encoding: .utf8)
    exit(0)
}
if let i = args.firstIndex(of: "--icon"), i + 1 < args.count { Art.writeIcon(to: args[i + 1]); exit(0) }

final class App: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    // Пока открыта «Уборка», второе окно рядом тоже не открываем.
    func validateMenuItem(_ i: NSMenuItem) -> Bool { Cleanup.shared == nil }
    private var opened = false

    func applicationDidFinishLaunching(_ n: Notification) {
        LocalNetwork.waiting = { onMain {
            let ask = tr("Мак спросит про локальную сеть. Разреши, и удаление пойдёт в сотни раз быстрее", "macOS will ask about the local network. Allow it, and deleting gets hundreds of times faster")
            if let c = Cleanup.shared { c.toast.say(ask, undo: false) } else { Browser.all.first?.toast.say(ask, undo: false) }
        } }
        buildMenu()
        // Следы прежних версий, которые запоминали вкладки.
        for k in ["tabs", "tab", "last"] { UserDefaults.standard.removeObject(forKey: k) }
        if args.contains("--check-keys") { KeysCheck.run(); return }
        if args.contains("--check-sizes") { SizesCheck.run(); return }
        if args.contains("--check-lang") { LangCheck.run(); return }
        if args.contains("--check-cleanup") { CleanupCheck.run(); return }
        if let i = args.firstIndex(of: "--cleanup"), i + 1 < args.count { CleanupCheck.picture(args[i + 1]); return }
        if args.contains("--check-tabs") { TabsCheck.run(); return }
        if args.contains("--check-address") { AddressCheck.run(); return }
        if let i = args.firstIndex(of: "--snapshot"), i + 2 < args.count { snapshot(args[i + 2], to: args[i + 1]); return }
        if !opened {
            // Каждый запуск с чистого листа: одна вкладка, «Домой». Прежние не возвращаются.
            Browser.open(NSHomeDirectory())
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Снимок собственного окна в файл, для проверки вида.
    private func snapshot(_ path: String, to file: String) {
        if let i = args.firstIndex(of: "--theme"), i + 1 < args.count { NSApp.appearance = NSAppearance(named: args[i + 1] == "dark" ? .darkAqua : .aqua) }
        let b = Browser.open(path)
        if let i = args.firstIndex(of: "--tabs"), i + 1 < args.count {
            for t in args[i + 1].split(separator: ",") { b.tabs.append(Tab(String(t))) }
            if let k = args.firstIndex(of: "--at"), k + 1 < args.count, let n = Int(args[k + 1]), n < b.tabs.count { b.tabs.swapAt(0, n); b.at = n }
            b.strip.show(b.tabs.map(\.path), active: b.at)
        }
        b.onLoaded = {
            if let i = args.firstIndex(of: "--pick"), i + 1 < args.count {
                let names = args[i + 1].split(separator: ",").map(String.init)
                b.picked = IndexSet(b.rows.indices.filter { let n = b.rows[$0].name; return names.contains { n.hasPrefix($0) } })
            }
            if let k = args.firstIndex(of: "--address"), k + 1 < args.count { b.bar.edit(); (b.window!.firstResponder as? NSTextView)?.insertText(args[k + 1], replacementRange: NSRange(location: NSNotFound, length: 0)) }
            if let k = args.firstIndex(of: "--find"), k + 1 < args.count, !b.searching { b.filter.stringValue = args[k + 1]; b.find() }
            if let k = args.firstIndex(of: "--rename"), k + 1 < args.count { onMain { b.rename(nil); if !args[k + 1].isEmpty { (b.window!.firstResponder as? NSTextView)?.insertText(args[k + 1], replacementRange: NSRange(location: NSNotFound, length: 0)) } } }
            if args.contains("--card") { b.leaving = Set(b.selectedPaths); b.fade(); b.card.begin("") {}; b.card.show(tr("Удаляю 3 объекта", "Deleting 3 items"), tr("осталось около 20 с   ·   28 012 из 65 854 файлов", "about 20 s left   ·   28,012 of 65,854 files"), done: 0.425) }
            if args.contains("--marquee") { let m = Marquee(); m.frame = NSRect(x: 260, y: 40, width: 330, height: 172); b.table.addSubview(m); b.picked = IndexSet(1...6) }
            if args.contains("--hint") { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { b.flatButtons.first { Hint.of($0)?.title == tr("Прыжок", "Jump") }.map { Hint.of($0)!.arm() } } }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                var v = b.window!.contentView!.superview!
if let i = args.firstIndex(of: "--jump"), i + 1 < args.count {
                    b.jump(nil)
                    if let j = NSApp.windows.first(where: { $0 is Jump }) as? Jump {
                        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
                        j.enter(args[i + 1]); j.contentView!.layoutSubtreeIfNeeded(); v = j.contentView!
                        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
                    }
                }
                let r = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
                v.cacheDisplay(in: v.bounds, to: r)
                for panel in [Hint.panel, b.bar.suggest] as [NSPanel] where panel.isVisible { if let h = panel.contentView, let hr = h.bitmapImageRepForCachingDisplay(in: h.bounds) {
                    if let d = hr.bitmapData { memset(d, 0, hr.bytesPerRow * hr.pixelsHigh) }
                    h.cacheDisplay(in: h.bounds, to: hr)
                    let f = b.window!.convertFromScreen(panel.frame)
                    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r)
                    hr.draw(in: f)
                } }
                try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: file))
                exit(0)
            }
        }
    }

    func application(_ a: NSApplication, open urls: [URL]) {
        for u in urls where u.isFileURL { opened = true; Browser.open(u.path, tabOf: NSApp.keyWindow) }
    }
    func applicationShouldHandleReopen(_ a: NSApplication, hasVisibleWindows v: Bool) -> Bool {
        if !v { Browser.open(NSHomeDirectory()) }
        return true
    }
    func applicationShouldTerminate(_ a: NSApplication) -> NSApplication.TerminateReply {
        if let d = Desk.active.first {
            guard confirm(tr("Уборка ещё идёт", "Cleanup is still running"), tr("На диске «\(d.name)» удалено \(d.work?.percent ?? 0)%. Если выйти, удаление остановится: что ушло, не вернётся, остальное останется.", "\(d.work?.percent ?? 0)% has been deleted on “\(d.name)”. If you quit now, deleting stops: what is gone won't come back, the rest stays."), [tr("Не выходить", "Don't Quit"), tr("Остановить и выйти", "Stop and Quit")]) == 1 else { App.again = false; return .terminateCancel }
            Desk.active.forEach { $0.work?.eraser.stop() }
            let end = Date().addingTimeInterval(3)
            while !Desk.active.isEmpty && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        }
        if Browser.jobs > 0, confirm(tr("Ещё работаю с файлами", "Still working on files"), tr("Если выйти сейчас, копирование или удаление оборвётся. При копировании исходные файлы останутся целы, а удалённое уже не вернётся.", "If you quit now, copying or deleting breaks off. When copying, the original files stay intact; what is already deleted won't come back."), [tr("Подождать", "Wait"), tr("Выйти", "Quit")]) == 0 { App.again = false; return .terminateCancel }
        return .terminateNow
    }
    @objc func openCleanup() { Cleanup.show() }

    /// Какой язык выбран руками; пусто — как в системе. Храним там же, где это делают «Настройки» мака.
    static var chosen: String {
        let l = (UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "Shmyg")?["AppleLanguages"] as? [String])?.first ?? ""
        return l.hasPrefix("ru") ? "ru" : l.hasPrefix("en") ? "en" : ""
    }
    static var again = false
    static func speak(_ code: String) {
        guard code != chosen else { return }
        if code.isEmpty { UserDefaults.standard.removeObject(forKey: "AppleLanguages") } else { UserDefaults.standard.set([code], forKey: "AppleLanguages") }
        (NSApp.delegate as? App)?.rebuildMenu()
        guard confirm("Язык сменится после перезапуска · The language changes after a restart", "Открытые вкладки закроются. · Open tabs will be closed.", ["Перезапустить · Restart", "Позже · Later"]) == 0, !quiet else { return } // не надпись
        again = true
        NSApp.terminate(nil)
    }
    func rebuildMenu() { NSApp.mainMenu = nil; buildMenu() }
    func applicationWillTerminate(_ n: Notification) {
        guard App.again else { return }
        // Ждём, пока эта закроется, и открываем заново: уже на другом языке.
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "while kill -0 \(getpid()) 2>/dev/null; do sleep 0.1; done; open \"$0\"", Bundle.main.bundlePath]
        try? p.run()
    }
    @objc func newWindow(_ s: Any?) {
        let b = Browser.open((NSApp.keyWindow?.windowController as? Browser)?.path ?? NSHomeDirectory())
        b.window?.setFrameOrigin(NSPoint(x: b.window!.frame.minX + 30, y: b.window!.frame.minY - 30))
    }

    private func buildMenu() {
        let main = NSMenu()
        func menu(_ title: String, _ items: [NSMenuItem]) {
            let i = NSMenuItem(), m = NSMenu(title: title)
            items.forEach { m.addItem($0) }
            i.submenu = m
            main.addItem(i)
        }
        func item(_ t: String, _ a: Selector, _ k: String = "", _ f: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let i = NSMenuItem(title: t, action: a, keyEquivalent: k)
            i.keyEquivalentModifierMask = f
            return i
        }
        let backspace = "\u{8}", upArrow = "\u{F700}"
        // Название на двух языках сразу: кто не читает на нынешнем, всё равно найдёт.
        let tongue = NSMenuItem(title: "Язык · Language", action: nil, keyEquivalent: ""), tongues = NSMenu() // не надпись
        for (name, code) in [(tr("Как в системе", "Same as System"), ""), ("Русский", "ru"), ("English", "en")] { // не надпись
            let i = BlockItem(name) { App.speak(code) }
            i.state = App.chosen == code ? .on : .off
            tongues.addItem(i)
        }
        tongue.submenu = tongues
        menu(tr("Шмыг", "Shmyg"), [item(tr("О программе «Шмыг»", "About Shmyg"), #selector(NSApplication.orderFrontStandardAboutPanel(_:))), .separator(), tongue, .separator(),
                      item(tr("Скрыть «Шмыг»", "Hide Shmyg"), #selector(NSApplication.hide(_:)), "h"), item(tr("Завершить «Шмыг»", "Quit Shmyg"), #selector(NSApplication.terminate(_:)), "q")])
        let w = item(tr("Новое окно", "New Window"), #selector(newWindow(_:)), "n")
        w.target = self
        menu(tr("Файл", "File"), [w, item(tr("Новая вкладка", "New Tab"), #selector(Browser.newTab(_:)), "t"), .separator(),
                      item(tr("Новая папка", "New Folder"), #selector(Browser.newFolder(_:)), "n", [.command, .shift]), item(tr("Новый текстовый файл", "New Text File"), #selector(Browser.newFile(_:)), "n", [.command, .option]), .separator(),
                      item(tr("Переименовать", "Rename"), #selector(Browser.rename(_:))), item(tr("Быстрый просмотр", "Quick Look"), #selector(Browser.quickLook(_:)), "y"),
                      item(tr("Свойства", "Properties"), #selector(Browser.properties(_:)), "i"), item(tr("Сжать в ZIP", "Compress to ZIP"), #selector(Browser.compress(_:))), .separator(),
                      item(tr("В корзину", "Move to Trash"), #selector(Browser.trash(_:)), backspace), item(tr("Удалить навсегда…", "Delete Forever…"), #selector(Browser.deleteForever(_:)), backspace, [.command, .option]), .separator(),
                      item(tr("Вернуть закрытую вкладку", "Reopen Closed Tab"), #selector(Browser.reopenTab(_:)), "t", [.command, .shift]), item(tr("Закрыть вкладку", "Close Tab"), #selector(Browser.closeTab(_:)), "w"),
                      item(tr("Закрыть окно", "Close Window"), #selector(NSWindow.performClose(_:)), "w", [.command, .shift])])
        menu(tr("Правка", "Edit"), [item(tr("Отменить", "Cancel"), Selector(("undo:")), "z"), .separator(), item(tr("Вырезать", "Cut"), #selector(NSText.cut(_:)), "x"), item(tr("Копировать", "Copy"), #selector(NSText.copy(_:)), "c"),
                        item(tr("Вставить", "Paste"), #selector(NSText.paste(_:)), "v"), item(tr("Выбрать всё", "Select All"), #selector(NSText.selectAll(_:)), "a"), .separator(),
                        item(tr("Копировать путь", "Copy Path"), #selector(Browser.copyPath(_:)), "c", [.command, .shift]), item(tr("Поиск", "Search"), #selector(Browser.focusFilter(_:)), "f"), .separator(), { let i = item(tr("Уборка диска…", "Disk Cleanup…"), #selector(openCleanup), "u", [.command, .shift]); i.target = self; return i }()])
        menu(tr("Вид", "View"), [item(tr("Списком", "List"), #selector(Browser.showList(_:)), "1", [.command, .option]), item(tr("Плиткой", "Tiles"), #selector(Browser.showTiles(_:)), "2", [.command, .option]),
                     item(tr("Крупнее", "Larger"), #selector(Browser.bigger(_:)), "="), item(tr("Мельче", "Smaller"), #selector(Browser.smaller(_:)), "-"),
                     item(tr("Панель сведений", "Details Panel"), #selector(Browser.togglePreview(_:)), "p", [.command, .option]), .separator(), item(tr("Скрытые файлы", "Hidden Files"), #selector(Browser.toggleHidden(_:)), ".", [.command, .shift]), item(tr("Обновить", "Refresh"), #selector(Browser.renew(_:)), "r")])
        menu(tr("Переход", "Go"), [item(tr("Прыжок…", "Jump…"), #selector(Browser.jump(_:)), "p"), .separator(), item(tr("Назад", "Back"), #selector(Browser.back(_:)), "["), item(tr("Вперёд", "Forward"), #selector(Browser.forward(_:)), "]"), item(tr("На уровень выше", "Up One Level"), #selector(Browser.up(_:)), upArrow),
                         item(tr("Ввести адрес", "Type an Address"), #selector(Browser.editPath(_:)), "l")])
        let windows = NSMenuItem(), wm = NSMenu(title: tr("Окно", "Window"))
        wm.addItem(item(tr("Следующая вкладка", "Next Tab"), #selector(Browser.nextTab(_:)), "]", [.command, .shift]))
        wm.addItem(item(tr("Предыдущая вкладка", "Previous Tab"), #selector(Browser.previousTab(_:)), "[", [.command, .shift]))
        wm.addItem(item(tr("Свернуть", "Minimize"), #selector(NSWindow.performMiniaturize(_:)), "m"))
        windows.submenu = wm
        main.addItem(windows)
        NSApp.windowsMenu = wm
        NSApp.mainMenu = main
    }
}

UserDefaults.standard.register(defaults: ["NSTreatUnknownArgumentsAsOpen": "NO"])
NSWindow.allowsAutomaticWindowTabbing = false
let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(quiet ? .accessory : .regular)
if !quiet && Bundle.main.bundleIdentifier == nil { app.applicationIconImage = Art.appIcon(512) }
app.run()
