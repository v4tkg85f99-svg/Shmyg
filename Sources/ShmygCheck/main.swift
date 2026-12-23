// Проверки ядра. Работают только во временной папке.
import Foundation
import ShmygCore

// Сразу построчно: если проверка упадёт, видно, на чём.
setvbuf(stdout, nil, _IOLBF, 0)

var failed = 0
func check(_ what: String, _ ok: Bool) { print(ok ? "  ok  " : "FAIL  ", what); if !ok { failed += 1 } }
let fm = FileManager.default

// ShmygCheck --disk <папка>: короткая проверка записи на настоящий диск, в своей папке, которую сама и убирает.
// ShmygCheck --net <папка на сетевом диске>: копирует туда и обратно свои временные файлы, сверяет байт в байт и убирает за собой.
if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--net" {
    let top = CommandLine.arguments[2], fm = FileManager.default, id = UUID().uuidString, here = NSTemporaryDirectory() + "shmyg-net-" + id, there = top + "/.shmyg-net-" + id
    var wrong = 0
    func ok(_ w: String, _ good: Bool) { print(good ? "  ok  " : "FAIL  ", w); if !good { wrong += 1 } }
    func timed<T>(_ w: String, _ f: () -> T) -> T { let t = Date(), r = f(); print("      \(w): \(String(format: "%.1f", Date().timeIntervalSince(t))) с"); return r }
    print("диск напрямую:", LocalNetwork.reaches(top))
    let src = here + "/папка"
    for i in 0..<60 { try! fm.createDirectory(atPath: src + "/п \(i)/ё й", withIntermediateDirectories: true); for k in 0..<30 { fm.createFile(atPath: src + "/п \(i)/ё й/ф \(k).json", contents: Data((0..<(k * 97 + i)).map { UInt8(truncatingIfNeeded: $0 &* 7 &+ i &+ k) })) } }
    for (n, size) in [("ровно кусок", 65_536), ("чуть больше", 65_537), ("средний", 1_000_003), ("большой", 40_000_001)] { fm.createFile(atPath: src + "/" + n, contents: Data((0..<size).map { UInt8(truncatingIfNeeded: ($0 &* 2_654_435_761) >> 13) })) }
    for n in ["две:точки?.txt", "конец. ", "точка.", "z*<>|\"\\.txt", "пустой"] { fm.createFile(atPath: src + "/" + n, contents: n == "пустой" ? Data() : Data(n.utf8)) }
    try! fm.createDirectory(atPath: src + "/пустая папка", withIntermediateDirectories: true)
    symlink("п 1/ё й", src + "/ссылка"); setxattr(src + "/средний", "com.example.note", "важно", 10, 0, 0)
    for (n, t) in [("средний", 1_500_000_000), ("п 3", 1_400_000_000), ("пустой", 1_300_000_000)] { utimes(src + "/" + n, [timeval(tv_sec: t, tv_usec: 0), timeval(tv_sec: t, tv_usec: 0)]) }
    func tree(_ p: String) -> [String: String] {
        var out = [String: String]()
        for r in (try? fm.subpathsOfDirectory(atPath: p)) ?? [] where !(r as NSString).lastPathComponent.hasPrefix("._") {
            var s = stat(); lstat(p + "/" + r, &s)
            let key = r.precomposedStringWithCanonicalMapping
            if s.st_mode & S_IFMT == S_IFLNK { out[key] = "→ " + ((try? fm.destinationOfSymbolicLink(atPath: p + "/" + r)) ?? "?") } else if s.st_mode & S_IFMT == S_IFDIR { out[key] = "папка" } else { let d = fm.contents(atPath: p + "/" + r) ?? Data(); out[key] = "\(d.count) \(d.hashValue)" }
        }
        return out
    }
    func same(_ w: String, _ a: [String: String], _ b: [String: String]) { let bad = Set(a.keys).union(b.keys).filter { a[$0] != b[$0] }.sorted(); ok(w + " (\(a.count))", bad.isEmpty && !a.isEmpty); for x in bad.prefix(5) { print("        ", x, a[x] ?? "нет", "/", b[x] ?? "нет") } }
    func date(_ p: String) -> Int { var s = stat(); return lstat(p, &s) == 0 ? s.st_mtimespec.tv_sec : -1 }
    let want = tree(src)
    try! fm.createDirectory(atPath: there, withIntermediateDirectories: false)
    var o = timed("туда, 1800 файлов и 42 МБ") { CopyJob().run([src], into: there, move: false) }
    ok("скопировано на диск без ошибок \(o.errors)", o.errors.isEmpty && o.created.count == 1)
    ok("мак сразу видит папку", access(there + "/папка/п 1", F_OK) == 0)
    ok("даты сохранились", date(there + "/папка/средний") == 1_500_000_000 && date(there + "/папка/п 3") == 1_400_000_000)
    ok("отметка файла сохранилась", getxattr(there + "/папка/средний", "com.example.note", nil, 0, 0, 0) == 10)
    let back = here + "/обратно"; try! fm.createDirectory(atPath: back, withIntermediateDirectories: true)
    o = timed("обратно") { CopyJob().run([there + "/папка"], into: back, move: false) }
    ok("скопировано с диска без ошибок \(o.errors)", o.errors.isEmpty)
    same("туда и обратно — байт в байт, имена и ссылки те же", want, tree(back + "/папка"))
    ok("и даты, и отметка", date(back + "/папка/средний") == 1_500_000_000 && date(back + "/папка/п 3") == 1_400_000_000 && getxattr(back + "/папка/средний", "com.example.note", nil, 0, 0, 0) == 10)
    o = timed("копия внутри диска") { CopyJob().run([there + "/папка"], into: there, move: false) }
    same("копия внутри диска та же", want, tree(o.created.first ?? ""))
    // Остановка: на диске не остаётся ни готового, ни недоделанного.
    try! fm.createDirectory(atPath: there + "/стоп", withIntermediateDirectories: false)
    let j = CopyJob(); j.progress = { d, _, _ in if d > 3_000_000 { j.cancel() } }
    _ = j.run([src], into: there + "/стоп", move: false)
    usleep(500_000); ok("остановили — недокопированного не осталось \((try? fm.contentsOfDirectory(atPath: there + "/стоп")) ?? [])", (try? fm.contentsOfDirectory(atPath: there + "/стоп"))?.isEmpty == true)
    o = timed("перенос туда") { CopyJob().run([back + "/папка/п 1", back + "/папка/средний"], into: there + "/стоп", move: true) }
    ok("перенос: на диске есть, на маке нет \(o.errors)", o.errors.isEmpty && o.moved.count == 2 && access(there + "/стоп/п 1/ё й/ф 3.json", F_OK) == 0 && access(back + "/папка/п 1", F_OK) != 0 && access(back + "/папка/средний", F_OK) != 0)
    let e = Eraser(), why = timed("удаление") { e.erase(there) }
    for _ in 0..<40 where access(there, F_OK) == 0 { usleep(250_000) }
    ok("за собой убрано, файлов \(e.snapshot().files) \(why ?? "")", access(there, F_OK) != 0)
    try? fm.removeItem(atPath: here)
    print(wrong == 0 ? "Сеть в порядке" : "Не прошло: \(wrong)")
    exit(wrong == 0 ? 0 : 1)
}
if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--disk" {
    let far = CommandLine.arguments[2] + "/.shmyg-check-" + UUID().uuidString, near = NSTemporaryDirectory() + "shmyg-disk-" + UUID().uuidString
    func text(_ p: String) -> String? { fm.contents(atPath: p).map { String(decoding: $0, as: UTF8.self) } }
    try! fm.createDirectory(atPath: far, withIntermediateDirectories: false)
    try! fm.createDirectory(atPath: near + "/Папка/внутри", withIntermediateDirectories: true)
    fm.createFile(atPath: near + "/Папка/внутри/Ёлка й.txt", contents: Data("привет".utf8))
    fm.createFile(atPath: near + "/большой.bin", contents: Data(count: 30_000_000))
    setxattr(near + "/большой.bin", "local.note", "x", 1, 0, 0)
    let t = Date()
    var r = CopyJob().run([near + "/Папка", near + "/большой.bin"], into: far, move: false)
    print("      туда 30 МБ: \(Int(Date().timeIntervalSince(t) * 1000)) мс", r.errors)
    check("копия на диск", r.created.count == 2 && text(far + "/Папка/внутри/Ёлка й.txt") == "привет")
    r = CopyJob().run([near + "/Папка"], into: far, move: true)
    check("занятое имя не затёрто", r.moved.isEmpty && text(near + "/Папка/внутри/Ёлка й.txt") == "привет")
    let j = CopyJob(); j.ask = { _, can in (can ? .replace : .keepBoth, false) }
    r = j.run([near + "/Папка", near + "/большой.bin"], into: far, move: true)
    check("перенос на диск", r.moved.count == 2 && r.errors.isEmpty && text(far + "/Папка (2)/внутри/Ёлка й.txt") == "привет" && !fm.fileExists(atPath: near + "/большой.bin"))
    if !r.errors.isEmpty { print(r.errors) }
    check("переименование на диске", (try? renameItem(far + "/Папка", to: "Другая")) != nil)
    check("переименование не затирает", (try? renameItem(far + "/Другая", to: "Папка (2)")) == nil)
    r = CopyJob().run([far + "/Другая"], into: near, move: true)
    check("перенос обратно", r.moved.count == 1 && text(near + "/Другая/внутри/Ёлка й.txt") == "привет" && !fm.fileExists(atPath: far + "/Другая"))
    check("обрывков нет", !(try! listDirectory(far)).contains { $0.name.contains(".part") || $0.name.contains(".shmyg-old") })
    try? fm.removeItem(atPath: far); try? fm.removeItem(atPath: near)
    check("за собой убрано", !fm.fileExists(atPath: far))
    exit(failed == 0 ? 0 : 1)
}

let root = NSTemporaryDirectory() + "shmyg-check-" + UUID().uuidString
func p(_ s: String) -> String { root + "/" + s }
func write(_ s: String, _ text: String) { fm.createFile(atPath: p(s), contents: Data(text.utf8)) }
func read(_ s: String) -> String? { fm.contents(atPath: p(s)).map { String(decoding: $0, as: UTF8.self) } }
func dir(_ s: String) { try! fm.createDirectory(atPath: p(s), withIntermediateDirectories: true) }
func leftovers(_ s: String) -> Bool { try! listDirectory(p(s)).contains { $0.name.contains(".shmyg-") } }

dir("a/под"); dir("b")
write("a/файл10.txt", "десять"); write("a/файл2.txt", "два"); write("a/Ёж.md", "ё"); write("a/.скрытый", "")
try! fm.createSymbolicLink(atPath: p("a/ссылка"), withDestinationPath: p("b"))

let l = try! listDirectory(p("a"))
check("видит все шесть объектов", l.count == 6)
check("размер совпадает с настоящим", l.first { $0.name == "файл2.txt" }?.size == 6)
check("дата свежая", abs((l.first { $0.name == "файл2.txt" }?.mtime ?? 0) - Date().timeIntervalSince1970) < 60)
check("скрытый помечен", l.first { $0.name == ".скрытый" }?.isHidden == true)
check("ссылка на папку — папка", l.first { $0.name == "ссылка" }.map { $0.isDir && $0.isLink } == true)
let s = sortEntries(l.filter { !$0.isHidden }, by: .name, ascending: true).map(\.name)
check("папки первыми, 2 раньше 10", s == ["под", "ссылка", "Ёж.md", "файл2.txt", "файл10.txt"])
do { _ = try listDirectory(p("нет")); check("нет папки — ошибка", false) } catch { check("нет папки — ошибка", (error as? FSError)?.code == ENOENT) }

write("a/под/глубоко.txt", "x")
var hits = [String]()
search(root, Query("ГЛУБ"), hidden: false, cancelled: { false }) { hits += $0.map(\.name) }
check("поиск находит вглубь без учёта регистра", hits == ["a/под/глубоко.txt"])

dir("вес/большая/a/b"); dir("вес/малая"); dir("вес/закрытая/x"); write("вес/малая/1", "12345"); fm.createFile(atPath: p("вес/большая/a/b/f"), contents: Data(count: 70_000)); write("вес/большая/g", "123"); write("вес/закрытая/y", "12")
for i in 0..<200 { dir("вес/большая/a/\(i)"); write("вес/большая/a/\(i)/z", "1") }
try! fm.createSymbolicLink(atPath: p("вес/малая/ссылка"), withDestinationPath: p("вес/большая"))
var got = [String: FolderSize]()
weighFolders(p("вес"), ["большая", "малая", "закрытая"], skip: { $0.hasSuffix("/закрытая/x") }, cancelled: { false }) { got[$0] = $1 }
check("размеры папок точны, по ссылкам не ходит", got["большая"] == FolderSize(bytes: 70_203) && got["малая"] == FolderSize(bytes: 5))
check("неполный размер помечен", got["закрытая"] == FolderSize(bytes: 2, partial: true))
check("вложенные запомнены сразу", SizeBook.get(p("вес/большая/a"))?.size.bytes == 70_200 && SizeBook.get(p("вес/большая/a/b"))?.size.bytes == 70_000)
SizeBook.forget(p("вес/большая/a/b"))
check("перемена внутри сбрасывает и внешние", SizeBook.get(p("вес/большая")) == nil && SizeBook.get(p("вес/большая/a")) == nil && SizeBook.get(p("вес/малая")) != nil)
var uneven = 0
for _ in 0..<150 { var one = [String: Int64](); weighFolders(p("вес"), ["большая", "малая"], cancelled: { false }) { one[$0] = $1.bytes }; if one != ["большая": 70_203, "малая": 5] { uneven += 1 } }
check("150 подсчётов подряд сошлись (разошлось \(uneven))", uneven == 0)
// Карта размеров: точечные обновления должны всегда сходиться с честным пересчётом.
do {
    let r = p("карта"); dir("карта/a/b/c"); dir("карта/z")
    func put(_ s: String, _ n: Int) { fm.createFile(atPath: r + "/" + s, contents: Data(count: n)) }
    func truth(_ s: String) -> Int64 { measure(r + "/" + s).bytes }
    put("a/1", 100); put("a/b/2", 200); put("a/b/c/3", 300); put("z/4", 7)
    let t = SizeTree()
    var told = [String: Int64]()
    t.count(r, ["a", "z"], done: { told[$0] = $1.bytes })
    check("карта: первый подсчёт", told == ["a": 600, "z": 7])
    let before = t.reads
    t.count(r, ["a", "z"], done: { told[$0] = $1.bytes })
    check("карта: второй раз диск не читаем", t.reads == before)
    check("карта: вложенные уже известны", t.known(r + "/a/b")?.bytes == 500 && t.known(r + "/a/b/c")?.bytes == 300)
    put("a/b/c/5", 1000); t.changed([r + "/a/b/c"])
    check("карта: один файл — одна папка с диска", t.known(r + "/a")?.bytes == 1600 && t.reads == before + 1)
    dir("карта/a/new/deep"); put("a/new/deep/6", 50); t.changed([r + "/a"])
    check("карта: новая папка с содержимым", t.known(r + "/a")?.bytes == 1650 && t.known(r + "/a/new/deep")?.bytes == 50)
    try! fm.moveItem(atPath: r + "/a/new", toPath: r + "/z/new"); t.changed([r + "/a", r + "/z"])
    check("карта: перенос папки", t.known(r + "/a")?.bytes == 1600 && t.known(r + "/z")?.bytes == 57 && t.known(r + "/a/new") == nil)
    try! fm.removeItem(atPath: r + "/a/b"); t.changed([r + "/a", r + "/a/b", r + "/a/b/c"])
    check("карта: удаление", t.known(r + "/a")?.bytes == 100 && t.known(r + "/a/b") == nil)

    // Память: сохранить, прочитать, испортить.
    let file = p("карта.bin"); t.event = 42; t.save(file, stamp: "том")
    let u = SizeTree()
    check("карта: сохраняется и читается", u.load(file, stamp: "том") && u.event == 42 && u.known(r + "/a")?.bytes == 100 && u.known(r + "/z/new/deep")?.bytes == 50 && u.count == t.count)
    check("карта: чужой том не принимает", !SizeTree().load(file, stamp: "другой"))
    var bytes = [UInt8](fm.contents(atPath: file)!); bytes[bytes.count / 2] ^= 1; fm.createFile(atPath: p("битая.bin"), contents: Data(bytes))
    fm.createFile(atPath: p("обрезок.bin"), contents: Data(bytes.prefix(60)))
    check("карта: битый файл просто не читается", !SizeTree().load(p("битая.bin"), stamp: "том") && !SizeTree().load(p("обрезок.bin"), stamp: "том") && !SizeTree().load(p("нет"), stamp: "том"))
    // После загрузки точечные правки работают как раньше.
    put("z/new/deep/7", 5); u.changed([r + "/z/new/deep"])
    check("карта: после загрузки обновляется", u.known(r + "/z")?.bytes == 62)

    // Закрытая папка: число неполное, открылась — досчиталось.
    let w = SizeTree(); var hide = true
    w.count(r, ["z"], skip: { hide && $0.hasSuffix("/new") })
    check("карта: закрытое помечено", w.known(r + "/z") == FolderSize(bytes: 7, partial: true))
    hide = false; _ = w.reopen { _ in false }
    check("карта: открылось — досчитано", w.known(r + "/z") == FolderSize(bytes: 62, partial: false))

    // Прерванный подсчёт продолжается, а не начинается заново.
    for i in 0..<400 { dir("карта/long/\(i)/x"); put("long/\(i)/x/f", 3) }
    let q = SizeTree(); var steps = 0
    q.count(r, ["long"], workers: 1, cancelled: { steps += 1; return steps > 300 })
    let half = q.reads
    check("карта: прервано на середине", half > 50 && half < 700 && q.known(r + "/long") == nil)
    q.count(r, ["long"])
    check("карта: дочитано только оставшееся", q.known(r + "/long")?.bytes == 1200 && q.reads < half + 801 - half / 3)

    // Случайные правки: 300 раз подряд, каждый раз сверяем с честным пересчётом.
    var seed: UInt64 = 7; func rnd(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int(seed >> 33) % n }
    var dirs = ["a", "z", "z/new", "z/new/deep"], wrong = 0
    let g = SizeTree(); g.count(r, ["a", "z"])
    for step in 0..<300 {
        var hit = Set<String>()
        for _ in 0...rnd(3) {
            let d = dirs[rnd(dirs.count)]
            guard fm.fileExists(atPath: r + "/" + d) else { continue }
            switch rnd(5) {
            case 0, 1: put(d + "/f\(rnd(6))", rnd(5000)); hit.insert(r + "/" + d)
            case 2: let n = d + "/d\(rnd(4))"; dir("карта/" + n); put(n + "/x", rnd(900)); if !dirs.contains(n) { dirs.append(n) }; hit.formUnion([r + "/" + d, r + "/" + n])
            case 3: try? fm.removeItem(atPath: r + "/" + d + "/f\(rnd(6))"); hit.insert(r + "/" + d)
            default: if d.contains("/d") { try? fm.removeItem(atPath: r + "/" + d); hit.formUnion([r + "/" + d, r + "/" + (d as NSString).deletingLastPathComponent]) }
            }
        }
        if step % 40 == 39 { g.changed([], deep: [r + "/z"]) }
        g.changed(hit)
        if g.known(r + "/a")?.bytes != truth("a") || g.known(r + "/z")?.bytes != truth("z") { wrong += 1 }
    }
    check("карта: 300 случайных правок, расхождений \(wrong)", wrong == 0)
    g.save(file, stamp: "т"); let g2 = SizeTree(); _ = g2.load(file, stamp: "т")
    check("карта: и после сохранения сходится", g2.known(r + "/z")?.bytes == truth("z") && g2.count == g.count)
}

// Уборка: макет домашней папки. Размеры в тысячу раз меньше настоящих, «сейчас» сдвинуто на 200 дней вперёд.
do {
    let h = p("дом"), day = 86_400.0, now = Date().timeIntervalSince1970, tmp = p("времянка")
    func big(_ s: String, _ n: Int, _ fill: UInt8 = 1, at base: String? = nil) { let r = base ?? h; try! fm.createDirectory(atPath: ((r + "/" + s) as NSString).deletingLastPathComponent, withIntermediateDirectories: true); fm.createFile(atPath: r + "/" + s, contents: Data(repeating: fill, count: n)) }
    big("Desktop/живой/package.json", 10); big("Desktop/живой/package-lock.json", 10); big("Desktop/живой/node_modules/a/i.js", 60_000); big("Desktop/живой/src.js", 10)
    big("Desktop/ничей/node_modules/a/i.js", 60_000)
    big("Desktop/безлока/package.json", 10); big("Desktop/безлока/node_modules/a/i.js", 60_000)
    // Проект на Rust: настоящая сборка, а рядом с ней в той же target человек держит кадры и фильм.
    big("Desktop/фильм/Cargo.toml", 10); big("Desktop/фильм/target/debug/deps/x", 90_000); big("Desktop/фильм/target/debug/.fingerprint/y", 100); big("Desktop/фильм/target/debug/мой кадр.png", 70_000)
    big("Desktop/фильм/target/кадры/001.png", 150_000); big("Desktop/фильм/target/Hive.mp4", 120_000)
    big("Desktop/фильм/target/arm/release/deps/x", 40_000); big("Desktop/фильм/target/arm/release/.fingerprint/y", 100)
    big("Desktop/старый/записки.txt", 150_000); big("Desktop/старый/ещё/2.txt", 10)
    big("Downloads/Прога.dmg", 71_000, 2); big("Downloads/кино.mp4.crdownload", 30_000); big("Downloads/фото.zip", 40_000); big("Downloads/фото/1.jpg", 10)
    big("Documents/отчёт.pdf", 200_000, 7); big("Downloads/отчёт.pdf", 200_000, 7); big("Documents/другой.pdf", 200_000, 8); big("Documents/lib.a", 200_000, 7)
    big("Library/Caches/com.some.app/x", 50_000); big("Library/Caches/com.apple.thing/x", 50_000); big("Library/Keychains/k", 500_000); big("Library/Messages/chat.db", 500_000)
    big("Library/Application Support/Чат/Cache/x", 40_000); big("Library/Application Support/Чат/Code Cache/x", 30_000); big("Library/Application Support/Чат/Local Storage/входы", 600_000); big("Library/Application Support/Чат/IndexedDB/переписка", 100_000)
    big("Library/Application Support/Заметки/Cache/важное", 60_000)
    big("Library/Application Support/com.gone.tool/x", 20_000); big("Library/Caches/com.gone.tool/x", 20_000); big("Library/Application Support/com.here.tool/x", 20_000)
    big(".npm/_cacache/x", 50_000); big(".cache/uv/x", 50_000); big(".cache/загадка/x", 50_000); big(".ollama/m", 900_000); big("Movies/отпуск.mov", 300_000)
    big(".codex/sessions/переписка", 700_000); big(".tool/logs/a.log", 60_000)
    big(".nvm/alias/default", 0); fm.createFile(atPath: h + "/.nvm/alias/default", contents: Data("22\n".utf8)); big(".nvm/versions/node/v20.1.0/bin/node", 50_000); big(".nvm/versions/node/v22.9.0/bin/node", 50_000)
    // Кэш, который «весит» много, а освободит мало: файлы — клоны тех, что лежат в проекте.
    big("Desktop/клоны/a", 80_000, 5); try! fm.createDirectory(atPath: h + "/.cache/pip", withIntermediateDirectories: true); clonefile(h + "/Desktop/клоны/a", h + "/.cache/pip/a", 0)
    // Жёсткая ссылка: место держит и второе имя.
    try! fm.createDirectory(atPath: h + "/.bun/install/cache", withIntermediateDirectories: true); big("Desktop/клоны/b", 90_000, 6); link(h + "/Desktop/клоны/b", h + "/.bun/install/cache/b")
    big("сессия/старая/x", 60_000, at: tmp); big("сессия/свежая/x", 60_000, at: tmp)
    // Собранное, записанное в Git вместе с исходниками.
    big("Desktop/вгите/package.json", 10); big("Desktop/вгите/package-lock.json", 10); big("Desktop/вгите/node_modules/a/i.js", 60_000)
    _ = ask("/usr/bin/git", ["init", "-q"], in: h + "/Desktop/вгите"); _ = ask("/usr/bin/git", ["add", "-A", "-f"], in: h + "/Desktop/вгите")

    let later = now + 200 * day
    let clock = [h + "/Desktop/живой/src.js": later - 2 * day, h + "/Desktop/живой/node_modules/a/i.js": later - 1 * day, h + "/Movies/отпуск.mov": later - 5 * day, h + "/Desktop/фильм/target/кадры/001.png": later - 3 * day]
    func look(_ temps: [String] = []) -> Audit { let a = Audit(home: h, apps: [], temps: temps, now: later, scale: 1000, installed: { $0 == "com.here.tool" || $0 == "com.some.app" }, lastUsed: { _, _ in clock }); a.run(cancelled: { false }); return a }
    let a = look([tmp]), f = a.findings(months: 3)
    func on(_ s: Shelf) -> [String] { f.filter { $0.shelf == s }.map { $0.path.hasPrefix(h) ? String($0.path.dropFirst(h.count + 1)) : $0.path }.sorted() }
    func one(_ tail: String) -> Finding? { f.first { $0.path.hasSuffix(tail) } }
    let gone = Set(f.filter { ![.hidden, .bins].contains($0.shelf) }.flatMap(\.parts))
    func safe(_ s: String) -> Bool { !f.contains { x in ![.hidden, .bins, .bigFiles, .folders].contains(x.shelf) && x.parts.contains { (h + "/" + s) == $0 || (h + "/" + s).hasPrefix($0 + "/") } } }

    if CommandLine.arguments.contains("--show") { for x in f { print("     ", x.shelf.rawValue, x.bytes, x.path.replacingOccurrences(of: h, with: "~"), x.parts.count > 1 ? x.parts.map { ($0 as NSString).lastPathComponent } : [], x.careful ? "!" : "", x.holder ?? "") } }
    check("сборки: только рядом с файлом проекта", on(.builds) == ["Desktop/безлока/node_modules", "Desktop/живой/node_modules", "Desktop/фильм/target/arm/release", "Desktop/фильм/target/debug"])
    check("кадры и фильм в target сборкой не считаются", safe("Desktop/фильм/target/кадры/001.png") && safe("Desktop/фильм/target/Hive.mp4") && safe("Desktop/фильм/target/debug/мой кадр.png") && !gone.contains(h + "/Desktop/фильм/target") && !gone.contains(h + "/Desktop/фильм/target/debug"))
    check("из target берутся только узнанные части", Set(one("target/debug")?.parts ?? []) == [h + "/Desktop/фильм/target/debug/deps", h + "/Desktop/фильм/target/debug/.fingerprint"])
    check("записанное в Git сборкой не считается", safe("Desktop/вгите/node_modules/a/i.js"))
    check("без записанных версий — с оговоркой", one("безлока/node_modules")?.careful == true)
    check("старая сборка в живом проекте — без оговорки", one("target/debug")?.careful == false)
    check("кэш: свой да, системный нет", on(.appCache) == ["Library/Application Support/Чат", "Library/Caches/com.some.app"])
    check("у программы забираем только кэш", Set(f.first { $0.shelf == .appCache && $0.path.hasSuffix("Support/Чат") }?.parts ?? []) == [h + "/Library/Application Support/Чат/Cache", h + "/Library/Application Support/Чат/Code Cache"] && safe("Library/Application Support/Чат/IndexedDB/переписка") && safe("Library/Application Support/Чат/Local Storage/входы"))
    check("папка Cache без примет программы не трогается", safe("Library/Application Support/Заметки/Cache/важное"))
    check("остатки удалённой программы собраны вместе", on(.leftovers) == ["Library/Application Support/com.gone.tool"] || on(.leftovers) == ["Library/Caches/com.gone.tool"])
    check("остатков два места", f.first { $0.shelf == .leftovers }?.parts.count == 2)
    check("у живой программы остатков не ищем", safe("Library/Application Support/com.here.tool/x"))
    check("незнакомый кэш требует внимания", one(".cache/загадка")?.careful == true && one(".cache/uv")?.careful == false && one("_cacache")?.careful == false)
    check("клон места не освободит — и не обещаем", one(".cache/pip") == nil)
    check("жёсткая ссылка тоже", one("install/cache") == nil)
    check("переписка помощника — не хлам", safe(".codex/sessions/переписка"))
    check("журналы", on(.logs) == [".tool/logs"])
    check("старая Node, основная остаётся", on(.versions) == [".nvm/versions/node/v20.1.0"])
    check("недокачанное, установщик, распакованный архив", on(.partial) == ["Downloads/кино.mp4.crdownload"] && on(.installers) == ["Downloads/Прога.dmg"] && on(.unpacked) == ["Downloads/фото.zip"])
    check("копия найдена, на месте остаётся та, что не в «Загрузках»", on(.copies) == ["Downloads/отчёт.pdf"] && f.first { $0.shelf == .copies }?.keeper == h + "/Documents/отчёт.pdf")
    check("заброшенная папка", on(.folders).contains("Desktop/старый") && !on(.folders).contains { $0.hasPrefix("Desktop/фильм") && !$0.contains("target") })
    check("временное — самая верхняя старая папка", on(.temp) == [tmp + "/сессия"])
    check("недавно открытое не забытое", !on(.bigFiles).contains("Movies/отпуск.mov") && on(.bigFiles).contains("Documents/другой.pdf"))
    check("ключи, сообщения и системное не упомянуты", !f.contains { $0.path.contains("Keychains") || $0.path.contains("Messages") || $0.path.contains("com.apple") })
    check("ни один байт не посчитан дважды", { let all = f.filter { $0.shelf != .hidden }.flatMap(\.parts); return Set(all).count == all.count && !all.contains { x in all.contains { $0 != x && x.hasPrefix($0 + "/") } } }())
    check("«не предлагать» уважается", !a.findings(months: 3, ignoring: [h + "/Downloads"]).contains { $0.path.contains("/Downloads/") })
    check("за год ничего не забыто", a.findings(months: 12).filter { [.bigFiles, .folders].contains($0.shelf) }.isEmpty)

    // Отказы: между просмотром и корзиной всё могло измениться.
    func no(_ x: Finding?, _ busy: Busy = Busy()) -> String? { x.flatMap { Sweep.refusal($0, home: h, apps: [], temps: [tmp], busy: busy) } }
    let dup = f.first { $0.shelf == .copies }!
    check("копию перед удалением сверяем побайтно", no(dup) == nil)
    let spoiled = FileHandle(forWritingAtPath: dup.path)!; spoiled.seek(toFileOffset: 60_001); spoiled.write(Data([9])); try! spoiled.close()
    check("изменилась хоть одна буква — отказ", no(dup) == "файлы уже не одинаковые")
    let old = f.first { $0.path.hasSuffix("target/debug") }!
    for q in old.parts { for e in (try? listDirectory(q)) ?? [] { utimes(q + "/" + e.name, [timeval(tv_sec: 1_600_000_000, tv_usec: 0), timeval(tv_sec: 1_600_000_000, tv_usec: 0)]) }; utimes(q, [timeval(tv_sec: 1_600_000_000, tv_usec: 0), timeval(tv_sec: 1_600_000_000, tv_usec: 0)]) }
    check("старую сборку убрать можно", no(old) == nil)
    check("занятое программой — отказ с её именем", no(old, Busy([(old.parts[0] + "/x", "cargo")])) == "сейчас открыто программой «cargo»")
    check("отмеченное человеком убирается, даже если собрано недавно", no(one("живой/node_modules")) == nil)
    try! fm.moveItem(atPath: old.parts[0], toPath: h + "/прежняя"); try! fm.createDirectory(atPath: old.parts[0], withIntermediateDirectories: true)
    check("на том же месте другая папка — отказ", no(old) == "на этом месте уже другая папка")
    try! fm.removeItem(atPath: old.parts[0]); try! fm.createSymbolicLink(atPath: old.parts[0], withDestinationPath: h + "/Documents")
    check("папку подменили ссылкой — отказ", no(old)?.contains("ссылка") == true)
    let arm = f.first { $0.path.hasSuffix("arm/release") }!; try! fm.removeItem(atPath: h + "/Desktop/фильм/Cargo.toml")
    check("пропал файл проекта — отказ", no(arm)?.contains("нет файла проекта") == true)
    check("основные папки под защитой", ["/Documents", "/.ssh", "/Library/Keychains", "/.codex"].allSatisfy { Sweep.refusal(Finding(path: h + $0, shelf: .folders, bytes: 1, used: nil, note: ""), home: h, apps: []) != nil } && Sweep.refusal(Finding(path: "/etc/hosts", shelf: .bigFiles, bytes: 1, used: nil, note: ""), home: h, apps: []) != nil && Sweep.refusal(Finding(path: h + "/Desktop/../Documents", shelf: .folders, bytes: 1, used: nil, note: ""), home: h, apps: []) != nil)
    // Остановили и тут же начали снова, несколько раз подряд: итог тот же, ничего не задвоилось.
    let again = Audit(home: h, apps: [], temps: [tmp], now: later, scale: 1000, installed: { $0 == "com.here.tool" || $0 == "com.some.app" }, lastUsed: { _, _ in clock })
    let g = DispatchGroup()
    for i in 0..<6 { DispatchQueue.global().async(group: g) { var n = 0; again.run(cancelled: { n += 1; return i < 5 && n > i * 7 }) } ; usleep(3000) }
    g.wait(); again.run(cancelled: { false })
    let calm = again.findings(months: 3), once = look([tmp]).findings(months: 3)
    if calm.map(\.id).sorted() != once.map(\.id).sorted() { let x = Set(calm.map(\.id)), y = Set(once.map(\.id)); print("     разошлись:", x.symmetricDifference(y).map { $0.replacingOccurrences(of: h, with: "~") }) }
    check("остановка и повтор не портят итог", calm.map(\.id).sorted() == once.map(\.id).sorted() && calm.reduce(0) { $0 + $1.bytes } == once.reduce(0) { $0 + $1.bytes })
    check("чужие данные только показываем", no(f.first { $0.shelf == .hidden }) == "здесь решать тебе самому")
    let tail = Process(); tail.executableURL = URL(fileURLWithPath: "/usr/bin/tail"); tail.arguments = ["-f", h + "/Desktop/старый/записки.txt"]; tail.currentDirectoryURL = URL(fileURLWithPath: h + "/Documents"); tail.standardOutput = FileHandle.nullDevice; try! tail.run(); usleep(300_000)
    let held = Busy.now()
    check("видно, какая программа держит файл", held.holder(h + "/Desktop/старый") == "tail" && held.holders(h + "/Desktop/старый/записки.txt") == [tail.processIdentifier] && held.holder(h + "/Documents") == nil)
    check("рабочая папка файл не держит, системное помехой не считается", !held.holders(h + "/Documents").contains(tail.processIdentifier) && held.holders("/usr/libexec").isEmpty && held.holders("/sbin").isEmpty)
    tail.terminate(); tail.waitUntilExit()

    // Уборка наверняка: снять запреты и убедиться, что пусто.
    let hard = h + "/упрямая"; big("упрямая/внутри/файл", 100); big("упрямая/замок", 100); chflags(hard + "/замок", UInt32(UF_IMMUTABLE)); chmod(hard + "/внутри", 0o555); chmod(hard + "/внутри/файл", 0o444)
    let out = Sweep.evict([hard], forever: true)
    check("запертое и только для чтения всё равно удаляется", out.left.isEmpty && access(hard, F_OK) != 0 && errno == ENOENT)
    check("чего уже нет — не ошибка", Sweep.evict([hard], forever: true).left.isEmpty)
    big("цель/важное", 100); try! fm.createDirectory(atPath: h + "/со ссылкой", withIntermediateDirectories: true); try! fm.createSymbolicLink(atPath: h + "/со ссылкой/туда", withDestinationPath: h + "/цель"); chmod(h + "/цель/важное", 0o444)
    _ = Sweep.evict([h + "/со ссылкой"], forever: true)
    check("по ссылке наружу не ходим", access(h + "/цель/важное", F_OK) == 0 && (try! fm.attributesOfItem(atPath: h + "/цель/важное")[.posixPermissions] as! NSNumber).intValue == 0o444)

    // Удаление в несколько рук: всё ушло, посчитано верно, остановка слушается сразу.
    for i in 0..<60 { for k in 0..<20 { big("гора/\(i % 7)/\(i)/\(k)", 100) } }; try! fm.createDirectory(atPath: h + "/гора/пусто/ещё пусто", withIntermediateDirectories: true); try! fm.createSymbolicLink(atPath: h + "/гора/наружу", withDestinationPath: h + "/цель"); chmod(h + "/гора/3", 0o555)
    let er = Eraser(), whyNot = er.erase(h + "/гора", workers: 8), sum = er.snapshot()
    check("гора удалена целиком, счёт сошёлся", whyNot == nil && access(h + "/гора", F_OK) != 0 && sum.files == 1201 && sum.bytes == 120_000 + Int64((h + "/цель").utf8.count))
    check("ссылка удалена, а то, куда она вела, цело", access(h + "/цель/важное", F_OK) == 0)
    for i in 0..<400 { for k in 0..<10 { big("долго/\(i)/\(k)", 10) } }
    let half = Eraser(); DispatchQueue.global().asyncAfter(deadline: .now() + 0.01) { half.stop() }
    let said = half.erase(h + "/долго"), rest = (try? fm.subpathsOfDirectory(atPath: h + "/долго"))?.filter { !fm.fileExists(atPath: h + "/долго/" + $0 + "/.") }.count ?? 0
    check("остановка: сказано, что остановлено, и удалённое плюс оставшееся сходится (\(half.snapshot().files) + \(rest))", said == Eraser.stopped && rest > 0 && half.snapshot().files + rest == 4000)
    check("после остановки ничего больше не трогает", half.erase(h + "/цель") == Eraser.stopped && access(h + "/цель/важное", F_OK) == 0)
    check("стандартную папку не стирает", Eraser().erase(NSHomeDirectory() + "/Library/Нет такой") == nil && { Guarded.home = h; defer { Guarded.home = NSHomeDirectory() }; return Eraser().erase(h + "/Documents") != nil && access(h + "/Documents", F_OK) == 0 }())
    func record(_ kind: Int64, _ size: Int64, _ path: String) -> Data {
        var d = Data(); for v in [kind, size, 0] as [Int64] { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        let u = Array(path.utf16) + [0]
        if kind == 2 { withUnsafeBytes(of: Int32(u.count).littleEndian) { d.append(contentsOf: $0) } }
        for c in u { withUnsafeBytes(of: c.littleEndian) { d.append(contentsOf: $0) } }
        if kind == 1 { d.append(Data(count: 544 - d.count)) }
        return d
    }
    check("корзина Windows: имена читаются, старые и новые", WindowsBin.name(record(2, 77, "D:\\Фото\\Отпуск")).map { $0.name == "Отпуск" && $0.size == 77 } == true && WindowsBin.name(record(1, 5, "C:\\a.txt"))?.name == "a.txt" && WindowsBin.name(Data(count: 40)) == nil && WindowsBin.name(Data()) == nil)

    // Внешний диск: ни «Библиотеки», ни домашней папки.
    let v = h + "/Диск"
    func disk(_ s: String, _ n: Int, _ fill: UInt8 = 1) { big("Диск/" + s, n, fill) }
    disk("$RECYCLE.BIN/$R1/удалённое.mp4", 90_000); disk("$RECYCLE.BIN/desktop.ini", 100); try! record(2, 90_000, "D:\\Bitcoin").write(to: URL(fileURLWithPath: v + "/$RECYCLE.BIN/$I1")); disk("System Volume Information/система", 90_000); disk(".Spotlight-V100/x", 90_000)
    disk("Backup/Users/Я/AppData/Local/Temp/мусор", 80_000); disk("Backup/Users/Я/AppData/Local/pip/cache/x", 70_000); disk("Backup/Users/Я/AppData/Local/Игра/сохранение", 70_000)
    disk("код/Cargo.toml", 10); disk("код/target/debug/deps/a", 90_000); disk("код/target/debug/.fingerprint/a", 100); disk("код/src/main.rs", 100); disk("код/target/кадры/1.png", 50_000)
    disk("сайт/package.json", 10); disk("сайт/package-lock.json", 10); disk("сайт/node_modules/a/i.js", 90_000)
    disk("Library/Caches/моя папка/х", 90_000); disk("Backup/фото/отпуск.jpg", 120_000, 7); disk("фото/отпуск.jpg", 120_000, 7); disk("кино/фильм.mkv", 300_000, 8)
    disk("Backup/перевод/Переводчик.apk", 140_000, 9); disk("перевод/app/build/outputs/apk/release/app-release.apk", 140_000, 9)
    let e = Audit(home: v, apps: [], now: later, scale: 1000, foreign: true, lastUsed: { _, _ in [:] }); e.run(cancelled: { false })
    let q = e.findings(months: 3)
    func has(_ s: Shelf) -> Set<String> { Set(q.filter { $0.shelf == s }.map { String($0.path.dropFirst(v.count + 1)) }) }
    if CommandLine.arguments.contains("--show") { for x in q { print("  диск", x.shelf.rawValue, x.bytes, x.path.dropFirst(v.count), x.careful ? "!" : "", x.note) } }
    func intact(_ s: String) -> Bool {
        let p: String = v + "/" + s
        for x in q where ![.folders, .bigFiles, .copies, .hidden].contains(x.shelf) { for y in x.parts where p == y || p.hasPrefix(y + "/") { return false } }
        return true
    }
    check("другой диск: корзина Windows", has(.trash) == ["$RECYCLE.BIN"])
    check("и видно, что в ней лежит", q.first { $0.shelf == .trash }?.note.hasPrefix("Внутри: Bitcoin (") == true)
    check("число файлов: у сборки, корзины и папки", q.first { $0.path.hasSuffix("target/debug") }?.files == 2 && q.first { $0.shelf == .trash }?.files == 3 && q.first { $0.path == v + "/кино" }?.files == 1)
    check("другой диск: временное и кэши из копии Windows", has(.temp) == ["Backup/Users/Я/AppData/Local/Temp"] && has(.devCache) == ["Backup/Users/Я/AppData/Local/pip/cache"])
    check("другой диск: сборки проектов", has(.builds) == ["код/target/debug", "сайт/node_modules"])
    check("другой диск: своё хламом не названо", ["Library/Caches/моя папка/х", "код/target/кадры/1.png", "Backup/Users/Я/AppData/Local/Игра/сохранение", "фото/отпуск.jpg", "Backup/фото/отпуск.jpg", "кино/фильм.mkv"].allSatisfy(intact))
    check("другой диск: служебное системы не упомянуто", !q.contains { $0.path.contains("System Volume") || $0.path.contains(".Spotlight") })
    check("другой диск: одинаковые файлы найдены", has(.copies).contains("Backup/фото/отпуск.jpg"))
    check("из двух одинаковых остаётся названный человеком, а не из папки сборки", has(.copies).contains("перевод/app/build/outputs/apk/release/app-release.apk") && has(.copies).count == 2)
    check("другой диск: резервная копия — с оговоркой", q.filter { $0.shelf == .folders && $0.path.contains("/Backup") }.allSatisfy(\.careful))
    let copy = q.first { $0.shelf == .copies && $0.path.hasSuffix("отпуск.jpg") }!, photo = q.first { $0.path == v + "/фото" }!, back = q.first { $0.path == v + "/Backup" }
    check("другой диск: ничего не посчитано дважды", back == nil || back!.bytes + q.filter { back!.holds($0) }.reduce(0) { $0 + $1.bytes } <= 480_000)
    check("копии убираются последними, вложенное не повторяется", Sweep.order([copy, photo]).map(\.path) == [photo.path, copy.path] && Sweep.order(q).allSatisfy { x in !q.contains { $0.holds(x) } })
    check("вес — со всем содержимым", Sweep.weight(q, among: q) == q.reduce(0) { $0 + $1.bytes })
    // Отмечены и копия, и папка с оригиналом: один экземпляр обязан остаться.
    let kept = h + "/оригинал уехал"; try! fm.moveItem(atPath: photo.path, toPath: kept)
    check("оригинала больше нет — последнюю копию не трогаем", Sweep.refusal(copy, home: v, apps: []) != nil)
    try! fm.moveItem(atPath: kept, toPath: photo.path)
    func deny(_ s: String, _ shelf: Shelf = .folders) -> Bool { Sweep.refusal(Finding(path: v + s, shelf: shelf, bytes: 1, used: nil, note: ""), home: v, apps: []) != nil }
    check("другой диск: служебное и чужое под защитой", deny("/System Volume Information") && deny("/$RECYCLE.BIN") && deny("/../Documents") && Sweep.refusal(Finding(path: h + "/Documents", shelf: .folders, bytes: 1, used: nil, note: ""), home: v, apps: []) != nil)
    check("другой диск: найденное убрать можно", q.filter { $0.shelf == .builds || $0.shelf == .temp }.allSatisfy { Sweep.refusal($0, home: v, apps: []) == nil })
    let docker = Docker.parse(#"{"Active":"6","Reclaimable":"4.673GB (71%)","Size":"6.534GB","Type":"Images"}"# + "\n" + #"{"Reclaimable":"21.45GB","Size":"30.56GB","Type":"Build Cache"}"# + "\nмусор")
    check("ответ Docker разбирается", docker.map(\.kind) == ["Images", "Build Cache"] && docker.map(\.free) == [4_673_000_000, 21_450_000_000])
}

do {
    // Стандартные папки. Настоящие только спрашиваем; пробуем переименовать, унести и стереть лишь на макете.
    let me = NSHomeDirectory(), all = ["Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures", "Public", "Library", "Applications", ".Trash"]
    check("домашние папки мака заперты все до одной", all.allSatisfy { Guarded.why(me + "/" + $0) != nil && Guarded.whyName(me + "/" + $0) != nil })
    check("и другим путём тоже", ["/System/Volumes/Data" + me + "/Movies", me + "/movies", me + "/../" + (me as NSString).lastPathComponent + "/Movies", "/Volumes/Macintosh HD" + me + "/Movies"].allSatisfy { Guarded.why($0) != nil } || access("/Volumes/Macintosh HD", F_OK) != 0)
    check("система, пользователи и целые диски заперты", ["/", "/Applications", "/System", "/System/Library/Fonts", "/usr/bin", "/bin/ls", "/Library/Fonts", "/private/etc", "/etc", "/tmp", "/Users", me, "/Users/Shared", "/Applications/Utilities", "/Volumes/Любой"].allSatisfy { Guarded.why($0) != nil })
    check("папки программ в «Библиотеке» заперты, чужие в ней — нет", Guarded.why(me + "/Library/Caches") != nil && Guarded.why(me + "/Library/Application Support") != nil && Guarded.why(me + "/Library/Моя программа") == nil && Guarded.why(me + "/Library/Caches/что-то") == nil)
    check("служебное на внешнем диске заперто, остальное — нет", Guarded.why("/Volumes/Любой/$RECYCLE.BIN") != nil && Guarded.why("/Volumes/Любой/Desktop") == nil && Guarded.why("/Volumes/Любой/Backup/$RECYCLE.BIN") == nil)
    let h = p("дом")
    dir("дом/Movies"); dir("дом/Мои/Movies"); dir("дом/Проект"); dir("дом/запрет"); write("дом/Movies/кино.txt", "кино"); write("дом/запрет/файл.txt", "цел"); symlink(h + "/Movies", h + "/ссылка на кино")
    _ = ask("/bin/chmod", ["+a", "everyone deny delete", h + "/запрет"])
    Guarded.home = h
    check("своё с таким же именем в другом месте — не запрещено", Guarded.why(h + "/Мои/Movies") == nil && Guarded.why(h + "/Проект") == nil && Guarded.why(h + "/ссылка на кино") == nil && Guarded.why(h + "/Movies/кино.txt") == nil)
    check("запрет, который поставил сам мак, виден", Guarded.why(h + "/запрет") != nil)
    for n in ["Movies", "запрет"] {
        let q = h + "/" + n
        check("\(n): переименовать нельзя", (try? renameItem(q, to: "другое")) == nil && access(q, F_OK) == 0)
        check("\(n): в корзину не уходит", moveToTrash([q]).refused == [q] && access(q, F_OK) == 0)
        let o = CopyJob().run([q], into: h + "/Проект", move: true)
        check("\(n): не переносится, и сказано почему", o.moved.isEmpty && o.errors.count == 1 && access(q, F_OK) == 0)
    }
    let c = CopyJob().run([h + "/Movies"], into: h + "/Проект", move: false)
    check("копировать стандартную папку можно", c.errors.isEmpty && access(h + "/Проект/Movies/кино.txt", F_OK) == 0)
    check("обычная переименовывается как раньше", (try? renameItem(h + "/Проект", to: "Проект 2")) == h + "/Проект 2")
    _ = ask("/bin/chmod", ["-N", h + "/запрет"])
    Guarded.home = NSHomeDirectory()
}

check("адрес сетевого диска разбирается, чужой вход не трогаем", SmbCheck.address("//GUEST:@192.168.1.1/USB") == ["192.168.1.1", "USB", ""] && SmbCheck.address("//W;guest@nas/a%20b/c/d") == ["nas", "a b", "c\\d"] && SmbCheck.address("//ivan@nas/a") == nil && SmbCheck.address("/dev/disk1s1") == nil && SmbCheck.address("//nas") == nil)
check("отпечаток для входа считается верно", SmbCheck.md4("") == "31d6cfe0d16ae931b73c59d7e0c089c0" && SmbCheck.md4("abc") == "a448017aaf21d8525fc10ae87aa6729d")

do {
    // «Обновить» сразу после создания папки: внешняя папка должна потяжелеть, а после удаления вернуться к прежнему.
    dir("вес/дом"); write("вес/дом/было.txt", "12345")
    let t = SizeTree(), top = p("вес"), home = p("вес/дом")
    t.count(top, ["дом"])
    dir("вес/дом/новая/глубже"); write("вес/дом/новая/глубже/ф.txt", "1234567")
    t.count(home, ["новая"])
    check("новая папка прибавилась к внешней", t.known(home)?.bytes == 12 && t.known(home + "/новая")?.bytes == 7)
    t.changed([home]); check("и второй раз не прибавляется", t.known(home)?.bytes == 12)
    try! FileManager.default.removeItem(atPath: home + "/новая"); t.changed([home, home + "/новая"])
    check("удалили — размер вернулся, а не ушёл в минус", t.known(home)?.bytes == 5)
}

check("другая раскладка", swapLayout("ghjtrns") == "проекты" && swapLayout("вщцт") == "down")
check("прыжок: начало имени важнее середины", fuzzy(sortKey("Проекты"), sortKey("про"))! > fuzzy(sortKey("Мой проект"), sortKey("про"))!)
check("прыжок: буквы вразбивку", fuzzy(sortKey("MegaPhotoBook"), sortKey("mpbk")) != nil && fuzzy(sortKey("Игры"), sortKey("mpbk")) == nil)

dir("поиск/Проекты/Сайт"); dir("поиск/node_modules/отчёт"); write("поиск/Проекты/Сайт/отчёт за май.txt", ""); write("поиск/Проекты/отчёт.txt", ""); write("поиск/Проекты/мой отчёт.txt", ""); write("поиск/отчёт.md", "")
for i in 0..<300 { dir("поиск/много/\(i)"); write("поиск/много/\(i)/запись \(i).log", "") }
func look(_ text: String, deep: Bool = false) -> [String] {
    var all = [Entry]()
    let q = Query(text)
    search(p("поиск"), q, hidden: false, deepOnly: deep, cancelled: { false }) { all += $0 }
    return all.sorted { (q.rank($0), $0.name) < (q.rank($1), $1.name) }.map(\.name)
}
check("лучшее первым, служебное последним", look("отчёт") == ["отчёт.md", "Проекты/отчёт.txt", "Проекты/Сайт/отчёт за май.txt", "Проекты/мой отчёт.txt", "node_modules/отчёт"])
dir("поиск/Desktop/a"); write("поиск/Desktop/a/находка.txt", ""); dir("поиск/lib"); write("поиск/lib/находка.txt", "")
check("своё выше чужого", look("находка") == ["Desktop/a/находка.txt", "lib/находка.txt"])
for i in 0..<900 { write("поиск/много/0/кучка \(i).txt", "") }
check("ни одна находка не потеряна, пока предел не достигнут", look("кучка").count == 900)
check("слова в любом порядке", look("май отчёт") == ["Проекты/Сайт/отчёт за май.txt"])
check("другая раскладка: «jnx`n vfq»", look("jnx`n vfq") == ["Проекты/Сайт/отчёт за май.txt"])
check("только во вложенных", !look("отчёт", deep: true).contains("отчёт.md"))
check("в шесть потоков ничего не теряется и не двоится", { let r = look("запись"); return r.count == 300 && Set(r).count == 300 }())
func again(_ text: String) -> (shown: [String], end: SearchEnd) {
    var all = [String]()
    let end = search(p("поиск"), Query(text), hidden: false, remember: true, cancelled: { false }) { all += $0.map(\.name) }
    return (all, end)
}
check("по памяти то же, что с диска", Set(again("запись").shown) == Set(look("запись")) && Set(again("отчёт").shown) == Set(look("отчёт")))
usleep(1_100_000)
try! fm.removeItem(atPath: p("поиск/Проекты/мой отчёт.txt"))
check("удалённое из памяти не всплывает", !again("мой").shown.contains("Проекты/мой отчёт.txt"))
write("поиск/Проекты/новый отчёт.txt", "")
Catalogs.expire()
let renewed = again("отчёт")
check("новое находится после перемен", renewed.shown.contains("Проекты/новый отчёт.txt") && Set(renewed.end.fresh?.map(\.name) ?? []) == Set(look("отчёт")))
check("ничего не показано дважды", renewed.shown.count == Set(renewed.shown).count)
Catalogs.sweep(all: true)
check("память отдаётся", Catalogs.isEmpty)
let tight = search(p("поиск"), Query("запись"), hidden: false, limit: 50, cancelled: { false }) { _ in }
check("предел соблюдён и о нём сказано", tight.cut)
var stopNow = false, late = 0
search(p("поиск"), Query("запись"), hidden: false, cancelled: { stopNow }) { _ in if stopNow { late += 1 }; stopNow = true }
check("отмена останавливает поиск", late == 0)
var lost = 0
for _ in 0..<400 { if look("находка").count != 2 { lost += 1 } }
check("400 поисков подряд, ни одной потери (потерь \(lost))", lost == 0)

for force in [false, true] {
    let t = force ? "другой диск: " : "тот же диск: "
    dir("s"); dir("d"); dir("s/п"); write("s/1.txt", "новый"); write("s/п/в.txt", "внутри"); write("d/1.txt", "старый")
    var r = CopyJob.forChecks(forceCopy: force).run([p("s/1.txt")], into: p("d"), move: true)
    check(t + "без ответа ничего не затирает", read("d/1.txt") == "старый" && read("s/1.txt") == "новый" && r.moved.isEmpty)
    var j = CopyJob.forChecks(forceCopy: force); j.ask = { _, _ in (.keepBoth, false) }
    r = j.run([p("s/1.txt"), p("s/п")], into: p("d"), move: true)
    check(t + "оба файла целы", read("d/1.txt") == "старый" && read("d/1 (2).txt") == "новый")
    check(t + "папка переехала", read("d/п/в.txt") == "внутри" && !fm.fileExists(atPath: p("s/п")) && r.errors.isEmpty && r.moved.count == 2)
    write("s/1.txt", "третий")
    j = CopyJob.forChecks(forceCopy: force); j.ask = { _, can in (can ? .replace : .skip, false) }
    r = j.run([p("s/1.txt")], into: p("d"), move: true)
    check(t + "замена по согласию", read("d/1.txt") == "третий" && !fm.fileExists(atPath: p("s/1.txt")))
    check(t + "временных файлов не осталось", !leftovers("d"))
    try! fm.removeItem(atPath: p("s")); try! fm.removeItem(atPath: p("d"))
}

dir("c"); write("c/док.txt", "1")
var r = CopyJob().run([p("c/док.txt")], into: p("c"), move: false)
check("копия рядом получает своё имя", read("c/док — копия.txt") == "1" && r.created.count == 1)
r = CopyJob().run([p("c")], into: p("c"), move: false)
check("папка не копируется в себя", r.errors.count == 1)
dir("c/x"); dir("e/x"); write("e/x/ценное", "!")
var allowed = true
let j = CopyJob(); j.ask = { _, can in allowed = can; return (.replace, true) }
_ = j.run([p("c/x")], into: p("e"), move: true)
check("папку целиком не заменяет", !allowed && read("e/x/ценное") == "!" && fm.fileExists(atPath: p("c/x")))

do { _ = try renameItem(p("c/док.txt"), to: "док — копия.txt"); check("переименование не затирает", false) }
catch { check("переименование не затирает", read("c/док.txt") == "1") }
check("меняется регистр", (try? renameItem(p("c/док.txt"), to: "ДОК.txt")) != nil && (try! listDirectory(p("c"))).contains { $0.name == "ДОК.txt" })
check("слеш в имени отвергнут", (try? renameItem(p("c/ДОК.txt"), to: "../x")) == nil)
_ = try! createItem(in: p("c"), folder: true, name: "Новая папка")
check("вторая новая папка", try! createItem(in: p("c"), folder: true, name: "Новая папка").hasSuffix("Новая папка (2)"))

fm.createFile(atPath: p("big"), contents: Data(count: 80_000_000)); dir("f")
let cj = CopyJob.forChecks(forceCopy: true); cj.progress = { _, _, _ in cj.cancel() }
let cr = cj.run([p("big")], into: p("f"), move: true)
check("отмена: исходник цел, обрывков нет", cr.cancelled && fm.fileExists(atPath: p("big")) && (try! listDirectory(p("f"))).isEmpty)

dir("many"); for i in 0..<20_000 { close(open(p("many/file \(i).dat"), O_CREAT | O_WRONLY, 0o644)) }
let t0 = Date()
let many = sortEntries(try! listDirectory(p("many")), by: .name, ascending: true)
let ms = Date().timeIntervalSince(t0) * 1000
print("      20 000 файлов: \(Int(ms)) мс")
check("20 000 по порядку и быстрее полсекунды", many.count == 20_000 && many[19_999].name == "file 19999.dat" && ms < 500)

try? fm.removeItem(atPath: root)
print(failed == 0 ? "Всё в порядке" : "Не прошло: \(failed)")
exit(failed == 0 ? 0 : 1)
