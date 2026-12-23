import AppKit
import ShmygCore

/// Закрывает программы, которые держат убираемые файлы: сначала по-хорошему, потом принудительно.
enum Stopper {
    struct Program: Equatable {
        let name: String
        var pids: [pid_t]
        static func == (a: Program, b: Program) -> Bool { a.name == b.name && a.pids == b.pids }
    }

    /// Кого придётся закрыть. Себя и саму систему в список не берём никогда.
    static func plan(_ busy: Busy, _ list: [Finding]) -> [Program] {
        var pids = Set(list.flatMap { $0.parts.flatMap { busy.holders($0) } })
        // Кэш программы, которая просто открыта: файлов может и не держать, но пишет туда.
        for f in list where f.shelf == .appCache || f.shelf == .leftovers { pids.formUnion(NSRunningApplication.runningApplications(withBundleIdentifier: (f.path as NSString).lastPathComponent).map(\.processIdentifier)) }
        pids.remove(getpid())
        var out = [Program]()
        for p in pids.sorted() {
            let name = busy.name(p) ?? NSRunningApplication(processIdentifier: p)?.localizedName ?? "№ \(p)"
            if let i = out.firstIndex(where: { $0.name == name }) { out[i].pids.append(p) } else { out.append(Program(name: name, pids: [p])) }
        }
        return out.sorted { $0.name < $1.name }
    }

    private static func alive(_ p: pid_t) -> Bool { kill(p, 0) == 0 }
    /// Помощник внутри программы закрывается вместе с ней самой, иначе она тут же запустит его снова.
    private static func owner(_ p: pid_t) -> NSRunningApplication? {
        if let a = NSRunningApplication(processIdentifier: p), a.activationPolicy == .regular { return a }
        guard let exe = Busy.executable(p), let cut = exe.range(of: ".app/") else { return NSRunningApplication(processIdentifier: p) }
        let bundle = String(exe[..<cut.lowerBound]) + ".app"
        return NSWorkspace.shared.runningApplications.first { $0.bundleURL?.path == bundle } ?? NSRunningApplication(processIdentifier: p)
    }

    /// Не из главного потока: ждёт. Возвращает имена тех, кто так и не закрылся.
    static func stop(_ list: [Program]) -> [String] {
        func wait(_ s: Double, _ done: () -> Bool) -> Bool { let end = Date().addingTimeInterval(s); while Date() < end { if done() { return true }; usleep(100_000) }; return done() }
        var failed = [String]()
        for p in list {
            let apps = Set(p.pids.compactMap(owner)).filter { $0.processIdentifier != getpid() }
            // Даём время сохранить работу: программа может спросить об этом человека.
            apps.forEach { _ = $0.terminate() }
            let bare = p.pids.filter { pid in !apps.contains { $0.processIdentifier == pid } }
            if !apps.isEmpty, !wait(15, { apps.allSatisfy(\.isTerminated) }) { apps.forEach { _ = $0.forceTerminate() }; _ = wait(3) { apps.allSatisfy(\.isTerminated) } }
            bare.filter(alive).forEach { kill($0, SIGTERM) }
            if !wait(3, { !bare.contains(where: alive) }) { bare.filter(alive).forEach { kill($0, SIGKILL) }; _ = wait(2) { !bare.contains(where: alive) } }
            if p.pids.contains(where: alive) { failed.append(p.name) }
        }
        return failed
    }
}
