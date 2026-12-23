import AppKit
import ShmygCore

/// Shmyg --check-cleanup: окно «Уборки» на макете домашней папки. Настоящих файлов не касается.
enum CleanupCheck {
    /// Снимок окна на настоящем диске: только чтение.
    static func picture(_ out: String) {
        if let i = args.firstIndex(of: "--theme"), i + 1 < args.count { NSApp.appearance = NSAppearance(named: args[i + 1] == "dark" ? .darkAqua : .aqua) }
        // Что за диски подключены, мак отвечает не сразу; в живом окне это узнаёт боковая панель при запуске.
        var known = false
        Disks.learn(volumes(), offline: [:]) { known = true }
        let end = Date().addingTimeInterval(3)
        while !known && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        // --demo: картинка для описания, на выдуманных находках.
        if args.contains("--demo") {
            let h = NSHomeDirectory(), gb = 1_073_741_824.0, b = Browser.open(h), d = Desk(h, tr("Диск мака", "Mac Disk"), Audit(home: h, apps: [], scale: 1000)), c = Cleanup([d])
            func one(_ p: String, _ s: Shelf, _ size: Double, _ days: Double, _ note: String, _ careful: Bool = false) -> Finding { Finding(path: h + "/" + p, shelf: s, bytes: Int64(size * gb), used: Date().timeIntervalSince1970 - days * 86_400, note: note, careful: careful) }
            c.put(over: b)
            d.seen = true; d.space = (Int64(212 * gb), Int64(926 * gb))
            d.all = [one("Projects/engine/target/debug", .builds, 14.2, 40, tr("Сборка Rust. Соберётся заново: cargo build", "Rust build. Builds again: cargo build")),
                     one(".npm/_cacache", .devCache, 9.3, 2, tr("Скачанные пакеты npm. Скачаются снова, когда понадобятся", "Downloaded npm packages. They download again when needed")),
                     one("Movies/Trip 2023.mov", .bigFiles, 6.8, 400, tr("Большой файл, последний раз трогали год назад", "A large file, last touched a year ago")),
                     one("Projects/website/node_modules", .builds, 1.9, 75, tr("Библиотеки проекта. Вернутся командой npm install", "Project libraries. npm install brings them back")),
                     one("Downloads/Backup copy.zip", .copies, 1.4, 120, tr("Такой же файл остаётся на месте", "An identical file stays in place")),
                     one("Library/Caches/com.example.editor", .appCache, 1.1, 1, tr("Кэш программы. Создастся заново", "App cache. It will be made again")),
                     one("Downloads/Installer.dmg", .installers, 0.4, 90, tr("Установщик. Если программа уже стоит, он не нужен", "An installer. If the app is already installed, it isn't needed"))]
            d.all[4].keeper = h + "/Documents/Backup.zip"
            d.lines = [.all, .head(tr("Хлам, вернётся сам", "Junk, comes back by itself"), .safe), .shelf(.builds), .shelf(.devCache), .shelf(.appCache), .head(tr("Забытое, реши сам", "Forgotten, you decide"), .look), .shelf(.bigFiles), .shelf(.copies), .shelf(.installers)]
            c.pickSafe(); c.open(.all); c.pickSafe()
            c.sub.stringValue = tr("8,6 ГБ стоит посмотреть самому   ·   просмотрено 1 204 518 файлов", "8.6 GB worth a look yourself   ·   1,204,518 files checked")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                let v = b.window!.contentView!.superview!, r = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
                v.cacheDisplay(in: v.bounds, to: r)
                try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out))
                exit(0)
            }
            return
        }
        // --erasing: как выглядит идущая уборка. На макете во временной папке, настоящих файлов не касается.
        if args.contains("--erasing") {
            let h = (NSTemporaryDirectory() as NSString).resolvingSymlinksInPath + "/shmyg-look-" + UUID().uuidString, fm = FileManager.default, far = Date().timeIntervalSince1970 + 200 * 86_400
            for (dir, n) in [("Архив 2024", 900), ("Фото с телефона", 500), ("сайт/node_modules", 300)] { for i in 0..<n { let p = h + "/\(dir)/\(i / 40)"; try? fm.createDirectory(atPath: p, withIntermediateDirectories: true); fm.createFile(atPath: p + "/\(i).jpg", contents: Data(count: 60_000 + i * 7 + n)) } }
            for n in ["package.json", "package-lock.json"] { fm.createFile(atPath: h + "/сайт/" + n, contents: Data("{}".utf8)) }
            let d = Desk(h, "Флешка", Audit(home: h, apps: [], now: far, scale: 1000, foreign: true, lastUsed: { _, _ in [:] })), b = Browser.open(h), c = Cleanup([Desk(h, "Диск мака", Audit(home: h, apps: [], scale: 1000)), d])
            c.point(1); c.put(over: b)
            c.scan {
                d.hasTrash = false; Eraser.brake = 40_000; KeysCheck.answers = [1]
                c.pickEverything(); c.sweep()
                DispatchQueue.main.asyncAfter(deadline: .now() + 11) {
                    if args.contains("--closed") { c.dismiss(); RunLoop.main.run(until: Date().addingTimeInterval(1)) }
                    let v = b.window!.contentView!.superview!, r = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
                    v.cacheDisplay(in: v.bounds, to: r)
                    try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out))
                    d.work?.eraser.stop(); usleep(300_000); try? fm.removeItem(atPath: h)
                    exit(0)
                }
            }
            return
        }
        // --here <папка>: встать в неё и открыть уборку той же командой, что и кнопка. Снимок через четыре секунды.
        if let i = args.firstIndex(of: "--here"), i + 1 < args.count {
            let b = Browser.open(args[i + 1])
            RunLoop.main.run(until: Date().addingTimeInterval(1.5))
            b.cleanup(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                let v = b.window!.contentView!.superview!, r = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
                v.cacheDisplay(in: v.bounds, to: r)
                try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out))
                exit(0)
            }
            return
        }
        // --disk ИМЯ: снимок уборки на другом диске.
        let every = Cleanup.disks(), c = Cleanup(every)
        if let i = args.firstIndex(of: "--disk"), i + 1 < args.count, let k = every.firstIndex(where: { $0.name == args[i + 1] }) { c.point(k) }
        let b = Browser.open(NSHomeDirectory() + "/Desktop")
        if args.contains("--small") { b.window!.setContentSize(b.window!.contentMinSize.width > 100 ? b.window!.contentMinSize : NSSize(width: 900, height: 560)) }
        if args.contains("--big") { b.window!.setContentSize(NSSize(width: 1800, height: 1100)) }
        RunLoop.main.run(until: Date().addingTimeInterval(1))
        c.put(over: b)
        // --mid 6: снимок посреди проверки, на шестой секунде.
        if let i = args.firstIndex(of: "--mid"), i + 1 < args.count, let s = Double(args[i + 1]) {
            c.scan()
            DispatchQueue.main.asyncAfter(deadline: .now() + s) {
                let v = b.window!.contentView!.superview!, r = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
                v.cacheDisplay(in: v.bounds, to: r)
                try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out))
                exit(0)
            }
            return
        }
        c.scan {
            if let i = args.firstIndex(of: "--shelf"), i + 1 < args.count, let s = Shelf(rawValue: args[i + 1]) { c.pickShelf(s) }
            if args.contains("--look") { c.open(.group(.look)) }
            if args.contains("--all") { c.pickEverything() }
            if args.contains("--safe") { c.pickSafe() }
            // --plan: кого пришлось бы закрыть. Только список, никого не трогаем.
            if args.contains("--plan") { for p in Stopper.plan(Busy.now(), c.all.filter { c.picked.contains($0.id) }) { print("закрыть:", p.name, p.pids.count) } }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                let v = b.window!.contentView!.superview!, r = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
                v.cacheDisplay(in: v.bounds, to: r)
                try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out))
                exit(0)
            }
        }
    }

    static func run() {
        let h = (NSTemporaryDirectory() as NSString).resolvingSymlinksInPath + "/shmyg-clean-" + UUID().uuidString, fm = FileManager.default
        func put(_ s: String, _ n: Int, _ fill: UInt8 = 1) { try! fm.createDirectory(atPath: ((h + "/" + s) as NSString).deletingLastPathComponent, withIntermediateDirectories: true); fm.createFile(atPath: h + "/" + s, contents: Data(repeating: fill, count: n)) }
        func exists(_ s: String) -> Bool { fm.fileExists(atPath: h + "/" + s) }
        put("Desktop/проект/package.json", 5); put("Desktop/проект/package-lock.json", 5); put("Desktop/проект/node_modules/a/b.js", 80_000); put("Desktop/проект/index.js", 9)
        put(".npm/_cacache/x", 60_000); put("Documents/а.pdf", 200_000, 3); put("Downloads/а.pdf", 200_000, 3); put("Library/Application Support/Игра/x", 900_000)
        put("Downloads/Старьё.dmg", 90_000)
        // Собрано «давно», иначе сработает защита от идущей сборки.
        for p in ["Desktop/проект/node_modules/a/b.js", "Desktop/проект/node_modules/a", "Desktop/проект/node_modules"] { utimes(h + "/" + p, [timeval(tv_sec: 1_600_000_000, tv_usec: 0), timeval(tv_sec: 1_600_000_000, tv_usec: 0)]) }
        UserDefaults.standard.removeObject(forKey: "cleanupIgnore"); UserDefaults.standard.set(3, forKey: "cleanupMonths")
        var failed = 0
        let c = Cleanup(Audit(home: h, apps: [], now: Date().timeIntervalSince1970 + 200 * 86_400, scale: 1000, lastUsed: { _, _ in [:] }), home: h)
        func state() -> String { "открыто \(c.scope), строки \(c.rows.map { ($0.path as NSString).lastPathComponent }), выбрано \(c.picked.count), \(c.headline.stringValue), жалобы \(KeysCheck.complaints)" }
        func wait(_ what: String, _ ok: () -> Bool) {
            let end = Date().addingTimeInterval(4)
            while !ok() && Date() < end { if let e = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.02), inMode: .default, dequeue: true) { NSApp.sendEvent(e) } }
            let good = ok(); print(good ? "  ok  " : "FAIL  ", what); if !good { failed += 1; print("        сейчас:", state()) }
        }
        let b = Browser.open(h)
        b.setView("list")
        wait("окно под уборкой готово") { b.path == h && b.loadedGeneration == b.generation && !b.rows.isEmpty }
        c.put(over: b)
        let w = b.window!, under = w.contentView!.subviews.filter { !($0 is Veil) }
        wait("уборка — часть того же окна, а не отдельное") { c.window === w && NSApp.windows.filter { $0.isVisible && !($0 is NSPanel) }.count == 1 }
        wait("всё под ней спрятано от мыши и клавиш") { !under.isEmpty && under.allSatisfy(\.isHidden) && w.firstResponder === c.list }
        var leak = 0
        for x in stride(from: 5.0, to: w.contentView!.bounds.width, by: 37) { for y in stride(from: 5.0, to: w.contentView!.bounds.height, by: 31) { if let v = w.contentView!.hitTest(NSPoint(x: x, y: y)), !v.isDescendant(of: b.veil!) { leak += 1 } } }
        wait("щелчок в любую точку не проваливается под неё (мимо \(leak))") { leak == 0 }
        let tabs = b.tabs.count, was = b.path
        for i in NSApp.mainMenu!.items.flatMap({ $0.submenu?.items ?? [] }) where i.target == nil && i.action != nil && b.responds(to: i.action!) { if b.validateMenuItem(i) { leak += 1 } }
        _ = b.handleKey(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .control, timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: "t", charactersIgnoringModifiers: "t", isARepeat: false, keyCode: 17)!)
        wait("команды меню и клавиши основного окна молчат") { leak == 0 && b.tabs.count == tabs && b.path == was }
        w.setContentSize(NSSize(width: 900, height: 620)); w.contentView!.layoutSubtreeIfNeeded()
        wait("в маленьком окне карточка помещается целиком") { let f = c.convert(c.bounds, to: nil); return f.minX >= 10 && f.maxX <= 890 && f.minY >= 10 && f.maxY <= 610 && under.allSatisfy(\.isHidden) }
        w.setContentSize(NSSize(width: 1240, height: 780)); w.contentView!.layoutSubtreeIfNeeded()
        c.scan()
        wait("во время проверки вместо «Проверить заново» — «Остановить»") { !c.halt.isHidden && c.again.isHidden && c.scanning }
        c.stop()
        wait("остановка: ничего не найдено, снова можно проверить") { !c.running && c.halt.isHidden && !c.again.isHidden && c.again.isEnabled && c.all.isEmpty && c.headline.stringValue == "Проверка остановлена" && !c.map.scanning }
        // Полоса: идёт только вперёд, хлам растёт, за занятое не вылезает.
        var last: CGFloat = -1, good = true
        for k in 0...10 { c.map.scan(total: 1000, free: 300, done: Double(k) / 10, seen: Int64(k * 50), trash: Int64(k * 10)); if c.map.filled < last || c.map.filled > 0.7001 || !c.map.scanning { good = false }; last = c.map.filled }
        wait("полоса заполняется по ходу и доходит ровно до занятого") { good && abs(last - 0.7) < 0.001 }
        c.scan()
        wait("просмотр закончился") { !c.running && !c.all.isEmpty }
        wait("кнопка вернулась") { c.halt.isHidden && !c.again.isHidden && c.again.isEnabled && !c.map.scanning }
        wait("ничего не выбрано заранее") { c.picked.isEmpty && !c.go.isEnabled }
        wait("полки разложены: хлам, забытое, для сведения") { c.lines.filter { if case .head = $0 { return true } else { return false } }.count == 3 }
        wait("сразу открыт общий список, тяжёлое сверху") { c.scope == .all && c.rows.count == c.all.filter { $0.shelf.trust != .show }.count && Set(c.rows.map(\.shelf)).count >= 3 && zip(c.rows, c.rows.dropFirst()).allSatisfy { $0.bytes >= $1.bytes } }
        c.pickEverything()
        wait("«Выбрать всё» отмечает действительно всё") { c.rows.allSatisfy { c.picked.contains($0.id) } && c.picked.count == c.rows.count && Set(c.rows.map(\.shelf.trust)).count == 2 && !c.allB.isEnabled }
        c.pickSafe()
        wait("«Только безопасное» оставляет то, что вернётся само") { !c.picked.isEmpty && c.picked.count < c.rows.count && c.all.filter { c.picked.contains($0.id) }.allSatisfy { $0.shelf.trust == .safe && !$0.careful } }
        wait("на кнопках написано, сколько это") { c.allB.title.contains("Б") && c.safeB.title.contains("Б") && c.allB.title != c.safeB.title && !c.safeB.isHidden }
        if let i = c.rows.firstIndex(where: { $0.shelf == .copies }) { c.toggle(i) }
        wait("тут же можно добавить своё из забытого") { c.all.contains { $0.shelf == .copies && c.picked.contains($0.id) } }
        c.pickNone()
        wait("«Снять» снимает всё") { c.picked.isEmpty && !c.noneB.isEnabled && c.allB.isEnabled }
        if let i = c.lines.firstIndex(where: { if case .head(_, .look) = $0 { return true } else { return false } }) { c.shelves.selectRowIndexes([i], byExtendingSelection: false) }
        wait("заголовок открывает всю свою группу") { c.scope == .group(.look) && !c.rows.isEmpty && c.rows.allSatisfy { $0.shelf.trust == .look } }
        c.pickShelf(.hidden)
        c.toggle(0)
        wait("чужие данные выбрать нельзя") { c.picked.isEmpty && c.rows.count == 1 }
        c.pickShelf(.builds); c.toggle(0)
        c.pickShelf(.copies); c.pickEverything()
        wait("выбор копится по полкам") { c.picked.count == 2 && c.go.isEnabled && c.total.stringValue.hasPrefix("Выбрано: 2") }
        c.window!.contentView!.layoutSubtreeIfNeeded()
        c.sweep()
        wait("выбранное ушло, остальное цело") { !c.running && !exists("Desktop/проект/node_modules") && !exists("Downloads/а.pdf") && exists("Documents/а.pdf") && exists("Desktop/проект/index.js") && exists("Desktop/проект/package.json") && exists(".npm/_cacache/x") }
        wait("из списка исчезло, есть «Вернуть»") { !c.all.contains { $0.shelf == .builds || $0.shelf == .copies } && !c.toast.isHidden }
        History.undo()
        wait("⌘Z вернул файлы и находки") { exists("Desktop/проект/node_modules/a/b.js") && exists("Downloads/а.pdf") && c.all.contains { $0.shelf == .copies } && c.all.contains { $0.shelf == .builds } }
        // Копию подменили после просмотра: удалять нельзя.
        put("Downloads/а.pdf", 200_000, 4)
        c.pickShelf(.copies); c.pickEverything(); c.sweep()
        wait("подменённую копию не тронул и объяснил почему") { !c.running && exists("Downloads/а.pdf") && KeysCheck.complaints == ["«а.pdf»: на этом месте уже другой файл"] }
        // Docker и корзина: обычные строки с галочкой. Настоящих не касаемся, подставлены поддельные.
        var asked = [String]()
        let plain = Cleanup.owner
        Cleanup.owner = { f, _, _ in asked.append(f.path); return nil }
        KeysCheck.complaints = []
        c.add([Finding(path: "docker:builder", shelf: .docker, bytes: 900_000, used: nil, note: "Слои"), Finding(path: h + "/.Trash", shelf: .trash, bytes: 800_000, used: nil, note: "Корзина")])
        c.open(.all)
        c.pickSafe()
        wait("безопасное — это и слои Docker, но не корзина") { c.picked.contains("docker:docker:builder") && !c.picked.contains { $0.hasPrefix("trash:") } }
        wait("кнопка внизу одна на всё, и видно, что часть уйдёт насовсем") { c.go.caption.hasPrefix("Убрать") && c.note.stringValue.contains("насовсем") }
        let npm = exists(".npm/_cacache/x")
        c.sweep()
        wait("«Отмена» стоит первой: Enter ничего не удаляет") { KeysCheck.complaints.count == 1 && asked.isEmpty && !c.running && npm && exists(".npm/_cacache/x") }
        if let i = c.rows.firstIndex(where: { $0.shelf == .trash }) { c.toggle(i) }
        KeysCheck.answers = [1]
        c.sweep()
        wait("одно согласие — и убрано всё сразу: насовсем и в корзину") { !c.running && Set(asked) == ["docker:builder", h + "/.Trash"] && !exists(".npm/_cacache/x") && !c.all.contains { $0.shelf.hasOwner } && KeysCheck.complaints.count == 2 }
        wait("после этого кнопка снова обычная") { c.go.caption == "В корзину" && c.picked.isEmpty }
        KeysCheck.complaints = []; KeysCheck.answers = []
        c.pickShelf(.installers)
        if let f = c.rows.first { c.ignore(f) }
        wait("«больше не предлагать»") { !c.all.contains { $0.shelf == .installers } && exists("Downloads/Старьё.dmg") }
        c.ignored = []
        c.cancelOperation(nil)
        wait("Esc закрывает, окно снова живое") { c.window == nil && b.veil == nil && Cleanup.shared == nil && b.window?.firstResponder === b.fileView && !b.tableScroll.isHidden && !b.strip.isHidden && b.accessBar.isHidden }
        // Второй диск, на котором корзины нет, и программа, которая держит файл.
        put("Диск/$RECYCLE.BIN/$R1/x", 70_000); put("Диск/$RECYCLE.BIN/desktop.ini", 20); put("Диск/сайт/package.json", 5); put("Диск/сайт/package-lock.json", 5); put("Диск/сайт/node_modules/a.js", 90_000); put("Диск/сайт/свой.js", 9)
        put("Мак/проект/package.json", 5); put("Мак/проект/package-lock.json", 5); put("Мак/проект/node_modules/b.js", 90_000); try? fm.createDirectory(atPath: h + "/Мак/.Trash", withIntermediateDirectories: true)
        let far = Date().timeIntervalSince1970 + 200 * 86_400
        let m = Desk(h + "/Мак", "Диск мака", Audit(home: h + "/Мак", apps: [], now: far, scale: 1000, lastUsed: { _, _ in [:] })), x = Desk(h + "/Диск", "Флешка", Audit(home: h + "/Диск", apps: [], now: far, scale: 1000, foreign: true, lastUsed: { _, _ in [:] }))
        let two = Cleanup([m, x])
        two.put(over: b)
        two.scan()
        wait("дисков два, и оба можно выбрать") { !two.disksB.isHidden && two.disksB.segmentCount == 2 && two.disksB.label(forSegment: 1) == "Флешка" }
        two.choose(1)
        wait("второй диск проверен, показано только его") { !x.running && !m.running && two.cur === x && !two.rows.isEmpty && two.rows.allSatisfy { $0.path.hasPrefix(h + "/Диск/") } }
        two.pickEverything()
        let chosen = two.picked.count
        two.choose(0); wait("у первого свои находки и свой выбор") { two.rows.contains { $0.path.hasSuffix("проект/node_modules") } && two.picked.isEmpty }
        two.choose(1); wait("вернулись — отмеченное на месте") { two.picked.count == chosen && chosen > 1 }
        x.hasTrash = false; two.pickNone(); two.pickEverything()
        wait("корзины нет — об этом сказано до уборки") { two.go.caption.hasPrefix("Убрать") && two.note.stringValue.contains("насовсем") }
        Cleanup.owner = plain
        let hold = Process(); hold.executableURL = URL(fileURLWithPath: "/usr/bin/tail"); hold.arguments = ["-f", h + "/Диск/сайт/node_modules/a.js"]; hold.standardOutput = FileHandle.nullDevice; try! hold.run()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        KeysCheck.complaints = []; KeysCheck.answers = []; KeysCheck.details = []
        two.sweep()
        wait("отказ: программа жива, файлы целы") { !x.running && KeysCheck.complaints.count == 1 && hold.isRunning && exists("Диск/сайт/node_modules/a.js") }
        wait("в вопросе названы программа и то, что вернуть нельзя") { KeysCheck.details.first?.contains("tail") == true && KeysCheck.details.first?.contains("вернуть будет нельзя") == true }
        KeysCheck.answers = [1]
        two.sweep()
        wait("согласие: программа остановлена, папки действительно нет") { !x.running && !hold.isRunning && !exists("Диск/сайт/node_modules") && !x.all.contains { $0.shelf == .builds } }
        wait("корзина Windows пуста, её служебный файл цел") { !exists("Диск/$RECYCLE.BIN/$R1") && exists("Диск/$RECYCLE.BIN/desktop.ini") }
        wait("своё не тронуто, на другом диске тоже") { exists("Диск/сайт/свой.js") && exists("Мак/проект/node_modules/b.js") && KeysCheck.complaints.count == 2 }
        KeysCheck.complaints = []; KeysCheck.answers = []
        two.dismiss()
        wait("закрыли — проверенный внешний диск помнится, мак нет") { Desk.kept[x.root] === x && Desk.kept[m.root] == nil && x.picked.isEmpty }
        // Закрыли посреди проверки: внешний диск дочитывается сам.
        put("Диск/сайт/node_modules/a.js", 90_000)
        let y = Desk(h + "/Диск", "Флешка", Audit(home: h + "/Диск", apps: [], now: far, scale: 1000, foreign: true, lastUsed: { _, _ in [:] }))
        let three = Cleanup([m, y]); three.put(over: b); three.point(1); three.scan(); three.dismiss()
        wait("проверку закрыли сразу, а она дошла до конца") { !y.scanning && y.at != nil && Desk.kept[y.root] === y }
        let four = Cleanup([m, y]); four.put(over: b); four.choose(1)
        wait("открыли снова — результат уже готов") { !y.running && four.rows.contains { $0.shelf == .builds } && four.sub.stringValue.contains("проверено") }
        four.dismiss()
        Desk.kept = [:]
        // Уборка открывается там, где стоит человек, и лишнего не проверяет.
        var set = [Desk]()
        Cleanup.found = { set = [Desk(h + "/Мак", "Диск мака", Audit(home: h + "/Мак", apps: [], now: far, scale: 1000, lastUsed: { _, _ in [:] })), Desk(h + "/Диск", "Флешка", Audit(home: h + "/Диск", apps: [], now: far, scale: 1000, foreign: true, lastUsed: { _, _ in [:] }))]; return set }
        for (at, want, name) in [("/Диск/сайт", 1, "в папке на внешнем диске"), ("/Диск", 1, "в корне внешнего диска"), ("/Мак/проект", 0, "на маке"), ("", 0, "там, где диск не узнать")] {
            b.go(h + at)
            wait("перешли: \(name)") { b.path == h + at && b.loadedGeneration == b.generation }
            Cleanup.show(in: b)
            wait("\(name): открыт этот диск, другой не тронут") { Cleanup.shared?.cur === set[want] && Cleanup.shared?.disksB.selectedSegment == want && set[want].seen && !set[1 - want].seen }
            wait("\(name): находки с этого диска") { Cleanup.shared?.running == false && Cleanup.shared?.rows.isEmpty == false && Cleanup.shared!.rows.allSatisfy { $0.path.hasPrefix(set[want].root + "/") } }
            Cleanup.shared?.dismiss()
            Desk.kept = [:]
        }
        // Долгая уборка: видно ход, можно остановить, закрыть окно и работать дальше.
        for i in 0..<30 { for k in 0..<40 { put("Диск/архив/\(i)/\(k)", 300) } }
        utimes(h + "/Диск/архив", [timeval(tv_sec: 1_600_000_000, tv_usec: 0), timeval(tv_sec: 1_600_000_000, tv_usec: 0)])
        func count() -> Int { ((try? fm.subpathsOfDirectory(atPath: h + "/Диск/архив")) ?? []).filter { $0.contains("/") }.count }
        b.go(h + "/Диск"); wait("на диске с архивом") { b.path == h + "/Диск" && b.loadedGeneration == b.generation }
        Cleanup.show(in: b)
        wait("архив найден как забытая папка, файлы сосчитаны") { Cleanup.shared?.running == false && Cleanup.shared?.rows.contains { $0.path.hasSuffix("/архив") && $0.files == 1200 } == true }
        let k = Cleanup.shared!, disk = k.cur
        disk.hasTrash = false
        k.pickEverything()
        Eraser.brake = 45000
        KeysCheck.details = []; KeysCheck.complaints = []; KeysCheck.answers = [1]
        k.sweep()
        wait("в вопросе первым делом названо своё, по имени и с числом файлов") { KeysCheck.details.first?.hasPrefix("НАСОВСЕМ УЙДУТ ТВОИ ФАЙЛЫ") == true && KeysCheck.details.first?.contains("«архив»") == true && KeysCheck.details.first?.contains("1\u{a0}200 файлов") == true }
        wait("видно, сколько процентов и файлов уже ушло") { k.headline.stringValue.hasPrefix("Удаляю · ") && !k.headline.stringValue.contains(" 0%") && k.sub.stringValue.contains(" из ") && k.map.filled > 0.02 && k.map.filled < 0.98 }
        wait("есть «Остановить», а «Проверить заново» убрана") { !k.halt.isHidden && k.halt.isEnabled && k.again.isHidden && !k.go.isEnabled }
        k.open(.group(.look)); wait("полки слева листаются и во время уборки") { k.scope == .group(.look) && disk.work != nil }
        let mark = k.picked; k.toggle(0); k.pickNone(); wait("галочки в это время не меняются") { k.picked == mark || disk.work == nil }
        k.choose(0); wait("можно уйти на другой диск, там всё нажимается") { k.cur !== disk && !k.running && k.halt.isHidden && disk.work != nil }
        k.dismiss()
        wait("окно закрылось, а уборка идёт, проценты на кнопке") { Cleanup.shared == nil && b.veil == nil && disk.work != nil && b.cleanB.caption.contains("%") }
        b.go(h + "/Мак"); wait("в это время можно ходить по папкам") { b.path == h + "/Мак" && b.loadedGeneration == b.generation && disk.work != nil }
        let same = Desk.kept[disk.root]
        Cleanup.found = { [Desk(h + "/Мак", "Диск мака", Audit(home: h + "/Мак", apps: [], now: far, scale: 1000, lastUsed: { _, _ in [:] })), same!] }
        Cleanup.show(in: b)
        let z = Cleanup.shared!
        wait("открыли снова — сразу виден её ход, хотя стоим на маке") { z.cur === disk && z.headline.stringValue.hasPrefix("Удаляю · ") && !z.halt.isHidden }
        z.stop()
        wait("«Остановить» слушается сразу") { disk.work == nil && !disk.running && b.cleanB.caption == "Уборка" }
        let after = count()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        wait("остальное на месте и больше не убывает: \(after)") { after > 0 && after < 1200 && count() == after }
        wait("папка осталась в списке, кнопки снова живые") { z.all.contains { $0.path.hasSuffix("/архив") } && !z.again.isHidden && z.halt.isHidden && z.allB.isEnabled }
        Eraser.brake = 0; KeysCheck.answers = [1]
        z.pickEverything(); z.sweep()
        wait("продолжили — удалено до конца") { disk.work == nil && !disk.running && !exists("Диск/архив") && !z.all.contains { $0.path.hasSuffix("/архив") } }
        z.dismiss()
        Desk.kept = [:]; KeysCheck.answers = []; KeysCheck.complaints = []
        b.go(h)
        wait("вернулись") { b.path == h && b.loadedGeneration == b.generation }
        b.newTab(nil)
        wait("и вкладки снова открываются") { b.tabs.count == tabs + 1 }
        // Размер окна принадлежит человеку: большое не трогаем, тесному на время уборки добавляем места.
        for (size, name) in [(NSSize(width: 1900, height: 1150), "большое окно остаётся большим"), (NSSize(width: 1300, height: 820), "обычное тоже не меняется")] {
            w.setContentSize(size); w.contentView!.layoutSubtreeIfNeeded()
            let before = w.frame
            let d = Cleanup(Audit(home: h, apps: [], scale: 1000, lastUsed: { _, _ in [:] }), home: h)
            d.put(over: b); w.contentView!.layoutSubtreeIfNeeded(); w.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            let during = w.frame, card = d.convert(d.bounds, to: nil)
            wait("\(name): \(Int(before.width))×\(Int(before.height)) → \(Int(during.width))×\(Int(during.height)), карточка по центру") { during == before && abs(card.midX - w.contentView!.bounds.midX) < 1.5 }
            d.dismiss()
            wait("и после закрытия тоже") { w.frame == before }
        }
        w.setContentSize(NSSize(width: 760, height: 440)); w.contentView!.layoutSubtreeIfNeeded()
        let tight = w.frame
        let d = Cleanup(Audit(home: h, apps: [], scale: 1000, lastUsed: { _, _ in [:] }), home: h)
        d.put(over: b); w.contentView!.layoutSubtreeIfNeeded(); w.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        wait("тесное окно подросло до удобного: \(Int(tight.width))×\(Int(tight.height)) → \(Int(w.frame.width))×\(Int(w.frame.height)), карточка \(Int(d.bounds.width))×\(Int(d.bounds.height))") { d.bounds.width >= 979 && d.bounds.height >= 679 && abs(w.frame.maxY - tight.maxY) < 1 }
        wait("пока уборка открыта, сжать окно сильнее нельзя") { w.minSize.width >= 1036 && w.minSize.height >= 764 }
        d.dismiss()
        let grown = w.frame
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        wait("закрыли — окно не уменьшилось обратно, минимум снова обычный") { w.frame == grown && grown.width >= 1036 && grown.height >= 764 && w.minSize == NSSize(width: 900, height: 560) }
        try? fm.removeItem(atPath: h)
        print(failed == 0 ? "Уборка в порядке" : "Не прошло: \(failed)")
        exit(failed == 0 ? 0 : 1)
    }
}
