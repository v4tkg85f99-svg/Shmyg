import AppKit
import ShmygCore

/// Shmyg --check-sizes: «закрыли» программу, на диске всё поменялось, «открыли» снова — карта догоняет по журналу мака.
enum SizesCheck {
    static func run() {
        let r = (NSTemporaryDirectory() as NSString).resolvingSymlinksInPath + "/shmyg-sizes-" + UUID().uuidString, fm = FileManager.default
        func put(_ s: String, _ n: Int) { try! fm.createDirectory(atPath: ((r + "/" + s) as NSString).deletingLastPathComponent, withIntermediateDirectories: true); fm.createFile(atPath: r + "/" + s, contents: Data(count: n)) }
        var failed = 0
        func wait(_ what: String, _ t: Double = 12, _ now: () -> String = { "" }, _ ok: () -> Bool) {
            let end = Date().addingTimeInterval(t)
            while !ok() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
            let good = ok(); print(good ? "  ok  " : "FAIL  ", what); if !good { failed += 1; print("        сейчас:", now()) }
        }
        for i in 0..<300 { put("дом/тихо/\(i)/f", 10) }
        put("дом/живо/a/b/1", 1000); put("дом/уйдёт/2", 500)
        RunLoop.main.run(until: Date().addingTimeInterval(1.5))
        let t = SizeTree(), file = r + "/карта", stamp = TreeWatch.stamp(r)
        wait("у журнала есть примета") { !stamp.isEmpty }
        t.event = TreeWatch.now
        t.count(r, ["дом"])
        wait("посчитано") { t.known(r + "/дом")?.bytes == 4500 }
        t.save(file, stamp: stamp)

        // Программы «нет», а на диске жизнь идёт.
        put("дом/живо/a/b/1", 3000); put("дом/живо/новая/глубже/3", 70); try! fm.removeItem(atPath: r + "/дом/уйдёт")
        RunLoop.main.run(until: Date().addingTimeInterval(1))

        let u = SizeTree()
        wait("карта прочитана, пока со старым числом") { u.load(file, stamp: stamp) && u.known(r + "/дом")?.bytes == 4500 }
        var seen = 0, lost = Set<String>()
        let w = TreeWatch("/", since: u.event) { plain, deep, id in seen += plain.count; lost.formUnion(deep); u.changed(plain, deep: deep); u.event = max(u.event, id) }
        wait("журнал рассказал, что было без нас", 12, { "\(u.known(r + "/дом")?.bytes ?? -1), прочитано папок \(u.reads), мак сам не уследил за \(lost)" }) { u.known(r + "/дом")?.bytes == 3000 + 3000 + 70 }
        wait("прочитаны только изменившиеся папки, а не все 300", 1, { "\(u.reads)" }) { u.reads < 20 }
        put("дом/тихо/5/g", 1)
        wait("дальше следит вживую") { u.known(r + "/дом")?.bytes == 6071 }
        w?.stop()
        try? fm.removeItem(atPath: r)
        print(failed == 0 ? "Размеры в порядке" : "Не прошло: \(failed)")
        exit(failed == 0 ? 0 : 1)
    }
}
