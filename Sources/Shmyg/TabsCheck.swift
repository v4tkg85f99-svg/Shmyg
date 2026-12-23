import AppKit
import ShmygCore

/// Shmyg --check-tabs: от одной до шестидесяти вкладок в широком и узком окне. Ничего не вылезает и не налезает.
enum TabsCheck {
    static func run() {
        let root = (NSTemporaryDirectory() as NSString).resolvingSymlinksInPath + "/shmyg-tabs-" + UUID().uuidString
        let fm = FileManager.default
        for i in 0..<60 { try! fm.createDirectory(atPath: root + "/Папка с очень длинным именем \(i)", withIntermediateDirectories: true) }
        for p in ["Раз/Сайт", "Два/Сайт"] { try! fm.createDirectory(atPath: root + "/" + p, withIntermediateDirectories: true) }
        var failed = 0
        func check(_ what: String, _ ok: Bool, _ now: @autoclosure () -> String = "") { print(ok ? "  ok  " : "FAIL  ", what); if !ok { failed += 1; print("        сейчас:", now()) } }
        func spin(_ t: Double = 0.05) { let end = Date().addingTimeInterval(t); while Date() < end { if let e = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.01), inMode: .default, dequeue: true) { NSApp.sendEvent(e) } } }
        let b = Browser.open(root), w = b.window!, s = b.strip
        func lay() { w.contentView!.layoutSubtreeIfNeeded(); s.layoutSubtreeIfNeeded() }

        for width in [1240.0, 760.0] {
            w.setContentSize(NSSize(width: width, height: 600))
            for n in [1, 3, 9, 20, 60] {
                b.tabs = (0..<n).map { Tab(root + "/Папка с очень длинным именем \($0)") }
                var bad = [String]()
                for at in Set([0, n / 2, n - 1]) {
                    b.at = at
                    s.show(b.tabs.map(\.path), active: at)
                    lay()
                    let f = s.tabs.map(\.frame), me = f[at], view = s.rail.bounds.insetBy(dx: TabStrip.flare - 0.5, dy: 0)
                    if me.minX < view.minX || me.maxX > view.maxX { bad.append("выбранная \(at) не видна целиком") }
                    if n > 1 && me.width < 100 { bad.append("выбранная узка: \(me.width)") }
                    for i in f.indices.dropLast() where f[i].maxX > f[i + 1].minX + 0.5 { bad.append("\(i) налезла на \(i + 1)") }
                    if f.contains(where: { $0.width < TabStrip.tiny - 0.5 }) { bad.append("уже значка") }
                    if s.rail.frame.minX < s.leftInset - 10 { bad.append("лента на кнопках окна") }
                    let end = s.all.isHidden ? s.plus : s.all
                    if end.frame.maxX > s.bounds.width - 20 { bad.append("«+» вылез: \(end.frame.maxX) из \(s.bounds.width)") }
                    if s.plus.frame.minX < s.rail.frame.maxX - 3 { bad.append("«+» под вкладками") }
                    if n >= 20 && s.all.isHidden { bad.append("нет списка всех") }
                    // Под мышью ровно та вкладка, что нарисована.
                    for t in s.tabs { let p = t.convert(NSPoint(x: t.bounds.midX, y: 16), to: s); if s.rail.frame.insetBy(dx: 12, dy: 0).contains(p), s.hitTest(s.superview!.convert(p, from: s)) !== t { bad.append("под мышью не та"); break } }
                    let q = s.plus.convert(NSPoint(x: 16, y: 15), to: s.superview)
                    if s.hitTest(q) !== s.plus { bad.append("«+» не нажать") }
                }
                check("\(n) вкладок в окне \(Int(width))", bad.isEmpty, bad.prefix(4).joined(separator: "; "))
            }
        }
        // Окно сейчас самое узкое: кнопки не должны налезать друг на друга и вылезать.
        let row = b.flatButtons.filter { !$0.isHiddenOrHasHiddenAncestor }.map { ($0.accessibilityLabel() ?? "", $0.convert($0.bounds, to: nil)) }
        var clash = row.filter { $0.1.maxX > w.contentView!.bounds.width || $0.1.minX < 0 || $0.1.width < 28 }.map(\.0)
        for (i, x) in row.enumerated() { for y in row[(i + 1)...] where x.1.insetBy(dx: 1, dy: 1).intersects(y.1.insetBy(dx: 1, dy: 1)) { clash.append(x.0 + " и " + y.0) } }
        check("в самом узком окне кнопки целы", clash.isEmpty, clash.joined(separator: "; "))

        check("диск роутера узнаётся по адресу", DiskKind.remote("smb://GUEST@192.168.1.1/USBDISK", routers: ["10.2.0.2", "192.168.1.1"]) == .router)
        check("чужой сервер — просто сеть", DiskKind.remote("smb://me@nas.local/Фильмы".addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed)!, routers: ["192.168.1.1"]) == .network("nas.local"))
        check("диск мака — не сеть, и папка на нём не диск", !Disks.of(root).isRemote && Disks.isRoot("/") && !Disks.isRoot(root) && !Disks.isRoot("/Volumes/X/папка") && Disks.isRoot("/Volumes/X"))

        // Прокрутка длинной ленты
        b.at = 0; s.show(b.tabs.map(\.path), active: 0); lay()
        s.rail.offset = 99_999; s.needsLayout = true; lay()
        check("лента докручивается до последней и не дальше", abs(s.tabs[59].frame.maxX - (s.rail.bounds.width - TabStrip.flare)) < 1, "\(s.tabs[59].frame) в \(s.rail.bounds)")

        check("одинаковые имена различимы", TabStrip.tails([root + "/Раз/Сайт", root + "/Два/Сайт", root]) == ["Раз", "Два", ""])
        let t = TabView(frame: NSRect(x: 0, y: 0, width: 110, height: 36))
        t.set("/a/Архив/Telegram Desktop", "Архив")
        check("в тесноте отличие стоит первым", t.label(fitting: 70).string == "Архив / Telegram Desktop" && t.label(fitting: 400).string == "Telegram Desktop  Архив")
        check("одна и та же папка дважды — без приписки", TabStrip.tails([root, root]) == ["", ""])

        w.setContentSize(NSSize(width: 1240, height: 600))
        let a = root + "/Раз", c = root + "/Два"
        b.tabs = [a, c, a, c, c, root].map(Tab.init); b.at = 3
        b.go(c, record: false); spin(0.2)
        check("меню предлагает закрыть одинаковые", b.tabMenu(0).items.contains { $0.title == "Закрыть одинаковые (3)" }, b.tabMenu(0).items.map(\.title).joined(separator: ", "))
        b.dropTwins(); spin(0.2)
        check("остались разные, выбранная на месте", b.tabs.map(\.path) == [a, c, root] && b.path == c && b.tab.path == c && b.at == 1, "\(b.tabs.map { ($0.path as NSString).lastPathComponent }) \(b.at)")
        b.addTab(a); spin(0.2)
        check("уже открытая папка не открывается второй раз", b.tabs.count == 3 && b.at == 0 && b.path == a)
        b.newTab(nil); spin(0.2)
        check("⌘T открывает «Домой»", b.tabs.count == 4 && b.path == NSHomeDirectory())
        lay()
        let before = s.tabs[1].frame.width
        s.tabs[1].isActive = true
        let hit = s.tabs[1].convert(NSPoint(x: s.tabs[1].closeRect.midX, y: s.tabs[1].closeRect.midY), to: nil)
        s.tabs[1].mouseDown(with: NSEvent.mouseEvent(with: .leftMouseDown, location: hit, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        lay()
        check("закрыл крестиком — соседние не прыгают", b.tabs.count == 3 && abs(s.tabs[1].frame.width - before) < 0.5, "\(before) → \(s.tabs[1].frame.width)")
        let mid = b.at
        b.keepTabs { $0 == mid }; spin(0.2)
        check("закрыть остальные", b.tabs.count == 1 && b.at == 0)
        b.reopenTab(nil); spin(0.2)
        check("закрытое возвращается", b.tabs.count == 2)

        try? fm.removeItem(atPath: root)
        print(failed == 0 ? "Вкладки в порядке" : "Не прошло: \(failed)")
        exit(failed == 0 ? 0 : 1)
    }
}
