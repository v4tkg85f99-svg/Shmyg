import AppKit
import ShmygCore

/// Shmyg --check-lang --lang en: открывает окна по-английски и ищет в них русские буквы. Имена файлов на макете нарочно латиницей.
enum LangCheck {
    static func run() {
        var failed = 0, seen = Set<String>()
        func russian(_ s: String) -> Bool { s.unicodeScalars.contains { (0x400...0x4FF).contains($0.value) } }
        func look(_ s: String?, _ at: String) {
            guard let s, !s.isEmpty, seen.insert(s).inserted, russian(s) else { return }
            failed += 1; print("FAIL   по-русски, \(at): \(s)")
        }
        func menu(_ m: NSMenu, _ at: String) {
            look(m.title, at)
            for i in m.items where !(i.title.contains("Language") || i.title == "Русский") { look(i.title, at); look(i.toolTip, at); if let s = i.submenu { menu(s, at) } }
        }
        func walk(_ v: NSView, _ at: String) {
            look(v.toolTip, at); look(v.accessibilityLabel(), at)
            if let h = Hint.of(v) { look(h.title, at); look(h.text, at); look(h.off, at); look(h.keys, at) }
            if let f = v as? NSTextField { look(f.stringValue, at); look(f.placeholderString, at) }
            if let b = v as? FlatButton { look(b.caption, at) } else if let b = v as? NSButton { look(b.title, at) }
            if let b = v as? BigButton { look(b.caption, at) }
            if let c = v as? NSSegmentedControl { for i in 0..<c.segmentCount { look(c.label(forSegment: i), at) } }
            if let t = v as? NSTableView { t.tableColumns.forEach { look($0.title, at) } }
            if let t = v as? NSTextView { look(t.string, at) }
            v.subviews.forEach { walk($0, at) }
        }
        func spin(_ s: Double) { let end = Date().addingTimeInterval(s); while Date() < end { if let e = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.02), inMode: .default, dequeue: true) { NSApp.sendEvent(e) } } }
        let h = (NSTemporaryDirectory() as NSString).resolvingSymlinksInPath + "/shmyg-lang-" + UUID().uuidString, fm = FileManager.default
        func put(_ s: String, _ n: Int, _ fill: UInt8 = 1) { try! fm.createDirectory(atPath: ((h + "/" + s) as NSString).deletingLastPathComponent, withIntermediateDirectories: true); fm.createFile(atPath: h + "/" + s, contents: Data(repeating: fill, count: n)) }
        for (i, x) in ["txt", "png", "mp4", "mp3", "zip", "swift", "pdf", "xlsx", "pptx", "ttf", "dmg", "sqlite", "exe", "bin"].enumerated() { put("files/f\(i).\(x)", 10 + i) }
        put("site/package.json", 5); put("site/package-lock.json", 5); put("site/node_modules/a.js", 90_000); put("Library/Caches/com.some.app/x", 90_000); put(".npm/_cacache/x", 90_000)
        put("Documents/a.pdf", 200_000, 3); put("Downloads/a.pdf", 200_000, 3); put("Downloads/old.dmg", 90_000); put("Downloads/b.crdownload", 90_000); put("old/x", 300_000, 5); put("Library/Application Support/Game/x", 900_000); put(".tool/logs/a.log", 90_000)

        look(tr("русский", "English"), "сам переключатель")
        menu(NSApp.mainMenu!, "главное меню")
        let b = Browser.open(h + "/files")
        spin(0.8)
        for v in ["list", "tiles"] {
            b.setView(v); spin(0.2)
            walk(b.window!.contentView!, "окно, \(v)")
            for i in b.rows.indices { b.picked = [i]; spin(0.02); look(Kind.name(b.rows[i]), "тип файла"); look(b.status.stringValue, "низ") }
            menu(b.contextMenu(), "меню файла"); b.picked = []; menu(b.contextMenu(), "меню пустого места")
        }
        b.setView("list")
        for g in [formatSize(5), formatSize(5_000), formatSize(5_300_000), humanDate(Date().timeIntervalSince1970), humanDate(Date().timeIntervalSince1970 - 600), humanDate(Date().timeIntervalSince1970 - 90_000), humanDate(1_600_000_000), plural(1, tr("файл", "file"), tr("файла", "files"), tr("файлов", "files")), diskSpan(3), diskSpan(70), diskSpan(900)] { look(g, "числа и даты") }
        let spans = [diskSpan(0), diskSpan(1), diskSpan(5), diskSpan(40), diskSpan(90), diskSpan(400), diskSpan(800), plural(21, "", "", "files"), formatSize(5_300_000)]
        if spans != ["today", "1 day ago", "5 days ago", "1 month ago", "3 months ago", "1 year ago", "2 years ago", "21 files", "5.1 MB"] { failed += 1; print("FAIL   числа и сроки: \(spans)") }
        for p in [Place.mac, "/", NSHomeDirectory()] + ["Desktop", "Downloads", "Documents", "Pictures", "Movies", "Music", ".Trash"].map({ NSHomeDirectory() + "/" + $0 }) + ["/Applications"] { look(Place.title(p), "места"); if let w = Guarded.why(p) { look(w, "запреты") } }
        for e in [ENOENT, EACCES, EPERM, ENOTDIR, ENOSPC, EROFS, EEXIST, ETIMEDOUT, EIO] { look(FSError(e).text, "ошибки") }
        b.picked = [0]; b.rename(nil); spin(0.1)
        if let n = b.namer { n.field.currentEditor()?.string = "f1.png"; n.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification)); walk(n, "поле имени"); n.close() }
        b.filter.stringValue = "zzzz"; b.find(); spin(0.6); walk(b.window!.contentView!, "поиск"); b.clearSearch()
        b.go(Place.mac); spin(0.6); walk(b.window!.contentView!, "страница дисков")
        b.go(h); spin(0.4)
        b.jump(nil); spin(0.3); 
        // В самом списке прыжка настоящие папки человека, их имена не наши.
        for w in NSApp.windows { if let j = w as? Jump { j.enter("no such folder at all"); walk(j.contentView!, "прыжок"); j.close() } }

        let far = Date().timeIntervalSince1970 + 200 * 86_400
        let c = Cleanup([Desk(h, tr("Диск мака", "Mac Disk"), Audit(home: h, apps: [], now: far, scale: 1000, installed: { _ in true }, lastUsed: { _, _ in [:] })), Desk(h + "/old", "USB", Audit(home: h + "/old", apps: [], now: far, scale: 1000, foreign: true, lastUsed: { _, _ in [:] }))])
        c.put(over: b); c.scan()
        spin(1.5)
        for s in Shelf.allCases { look(s.title, "полка"); look(s.about, "полка") }
        for f in c.all { look(f.note, "находка"); look(f.holder, "находка") }
        for s in c.lines { if case .shelf(let x) = s { c.pickShelf(x); spin(0.05); walk(c, "уборка, \(x.rawValue)") } }
        c.open(.all); c.pickEverything(); walk(c, "уборка, всё выбрано")
        if c.noneB.title != "Clear" || !c.safeB.title.hasPrefix("Safe Only") || !c.allB.title.hasPrefix("Select All · ") { failed += 1; print("FAIL   кнопки выбора: \(c.allB.title) | \(c.safeB.title) | \(c.noneB.title)") }
        c.add([Finding(path: "docker:builder", shelf: .docker, bytes: 900_000, used: nil, note: "x"), Finding(path: h + "/.Trash", shelf: .trash, bytes: 800_000, used: nil, note: "x")])
        c.open(.all); c.pickEverything(); spin(0.1); walk(c, "уборка, корзина и Docker")
        KeysCheck.details = []; KeysCheck.complaints = []; KeysCheck.answers = []
        c.sweep(); spin(2)
        look(KeysCheck.complaints.first, "вопрос"); look(KeysCheck.details.first, "вопрос")
        if KeysCheck.details.isEmpty { failed += 1; print("FAIL   вопрос перед уборкой не появился") }
        c.dismiss()
        try? fm.removeItem(atPath: h)
        print("  ok   просмотрено надписей: \(seen.count)")
        if seen.count < 250 { failed += 1; print("FAIL   надписей слишком мало, проверка что-то пропустила") }
        print(failed == 0 ? "Английский в порядке" : "Не прошло: \(failed)")
        exit(failed == 0 ? 0 : 1)
    }
}
