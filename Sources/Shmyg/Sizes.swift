import AppKit
import ShmygCore

/// Размеры папок на диске мака: одна карта на все окна, живёт между запусками.
/// Что поменялось, пока программа была закрыта, рассказывает журнал, который мак ведёт сам.
enum Sizes {
    static let tree = SizeTree.shared
    /// Карту меняет только эта очередь.
    static let queue = DispatchQueue(label: "shmyg.sizes", qos: .utility)
    private static var watch: TreeWatch?, started = false
    private static var pending = Set<String>(), deep = Set<String>(), last: UInt64 = 0, armed = false, timer: Timer?
    private static let folder = NSHomeDirectory() + "/Library/Caches/local.shmyg.app"
    private static var file: String { folder + "/sizes.map" }
    private static var farFile: String { folder + "/sizes-network.json" }
    private static let stamp = TreeWatch.stamp(NSHomeDirectory())

    static func start() {
        guard !started else { return }
        started = true
        queue.async {
            // Проверки идут на своей пустой карте и чужую не портят.
            let ok = !quiet && !stamp.isEmpty && tree.load(file, stamp: stamp)
            if !quiet { SizeBook.load(farFile) }
            if !ok { tree.event = TreeWatch.now }
            let since = tree.event
            onMain {
                watch = TreeWatch("/", since: since) { paths, inside, id in
                    pending.formUnion(paths); deep.formUnion(inside); last = max(last, id)
                    // Поменялось слишком многое: честнее посчитать заново, чем догонять.
                    if pending.count > 200_000 { pending = []; deep = ["/"] }
                    arm()
                }
                Browser.all.forEach { $0.sizesMoved() }
            }
        }
        let n = NotificationCenter.default
        n.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in arm(); reopen() }
        n.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in save() }
        timer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { _ in queue.async { save() } }
    }

    /// Перемены копятся и разбираются пачкой. Пока на программу не смотрят, диск не трогаем вовсе.
    private static func arm() {
        guard !armed, !pending.isEmpty || !deep.isEmpty, quiet || NSApp.isActive else { return }
        armed = true
        DispatchQueue.main.asyncAfter(deadline: .now() + (quiet ? 0.05 : 1.2)) {
            let p = pending, d = deep, id = last
            pending = []; deep = []
            apply(p, d) { if id > 0 { tree.event = id }; armed = false; arm() }
        }
    }
    private static func apply(_ paths: Set<String>, _ inside: Set<String>, then: @escaping () -> Void = {}) {
        // Внешние и сетевые диски живут в отдельной книжке: журнала для них нет.
        for p in paths.union(inside) where p.hasPrefix("/Volumes/") { SizeBook.forget(p) }
        let skip = Browser.shy()
        queue.async {
            if inside.contains("/") { tree.clear() }
            let moved = tree.changed(paths, deep: inside.subtracting(["/"]), skip: skip) || inside.contains("/")
            onMain { then(); if moved { Browser.all.forEach { $0.sizesMoved() } } }
        }
    }
    /// Папки, которые только что поменяли мы сами: ждать журнала незачем.
    static func mine(_ dirs: [String]) { if !dirs.isEmpty { apply(Set(dirs), []) } }

    /// Появился доступ туда, куда раньше не заходили: досчитываем.
    static func reopen() {
        let skip = Browser.shy()
        queue.async { if tree.reopen(skip) { onMain { Browser.all.forEach { $0.sizesMoved() } } } }
    }
    static func known(_ path: String) -> FolderSize? { isNetworkPath(path) ? SizeBook.get(path)?.size : tree.known(path) }
    private static func save() {
        guard !quiet else { return }
        if tree.unsaved, !stamp.isEmpty { tree.save(file, stamp: stamp) }
        SizeBook.save(farFile)
    }
}
