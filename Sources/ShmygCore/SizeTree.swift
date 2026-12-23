import Darwin
import Foundation

/// Карта папок с их размерами. Считается один раз; дальше перечитываются только те папки, где что-то поменялось,
/// а разница поднимается по цепочке наверх. Файлы не хранит, только папки: на миллион файлов выходит десяток мегабайт.
///
/// Менять карту можно только из одной очереди (count, changed, load); спрашивать — откуда угодно.
public final class SizeTree {
    public static let shared = SizeTree()
    public init() { reset() }

    private let lock = NSLock()
    private var parent = [Int32](), first = [Int32](), next = [Int32]()
    private var own = [Int64](), total = [Int64](), holes = [Int32](), flags = [UInt8]()
    private var nameAt = [UInt32](), nameLen = [UInt16](), names = [UInt8]()
    private var spare = [Int32]()
    /// whole — всё внутри посчитано; closed — внутрь не пустили или не заходили.
    private static let whole: UInt8 = 1, closed: UInt8 = 2, dead: UInt8 = 4
    /// Сколько папок прочитано с диска за всё время: по нему видно, что лишнего не читаем.
    public private(set) var reads = 0
    /// До какого места журнала мака карта верна.
    public var event: UInt64 = 0
    public private(set) var unsaved = false

    private func locked<T>(_ f: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return f() }
    public var count: Int { locked { parent.count - spare.count } }

    private func reset() {
        parent = [-1]; first = [-1]; next = [-1]; own = [0]; total = [0]; holes = [0]; flags = [0]; nameAt = [0]; nameLen = [0]; names = []; spare = []; event = 0
    }
    public func clear() { locked { reset(); unsaved = true } }

    // MARK: Узлы (всё под замком)

    private func child(_ p: Int32, _ name: [UInt8]) -> Int32 {
        var c = first[Int(p)]
        while c >= 0 {
            let i = Int(c)
            if Int(nameLen[i]) == name.count {
                let a = Int(nameAt[i])
                if names.withUnsafeBufferPointer({ n in name.withUnsafeBufferPointer { m in name.isEmpty || memcmp(n.baseAddress! + a, m.baseAddress!, name.count) == 0 } }) { return c }
            }
            c = next[i]
        }
        return -1
    }
    private func make(_ p: Int32, _ name: [UInt8]) -> Int32 {
        let at = UInt32(names.count)
        names += name
        let i: Int32
        if let s = spare.popLast() {
            i = s
            let k = Int(i)
            parent[k] = p; first[k] = -1; own[k] = 0; total[k] = 0; holes[k] = 0; flags[k] = 0; nameAt[k] = at; nameLen[k] = UInt16(name.count); next[k] = first[Int(p)]
        } else {
            i = Int32(parent.count)
            parent.append(p); first.append(-1); own.append(0); total.append(0); holes.append(0); flags.append(0); nameAt.append(at); nameLen.append(UInt16(name.count)); next.append(first[Int(p)])
        }
        first[Int(p)] = i
        return i
    }
    /// Путь без последнего слеша, от корня. make — создать недостающие звенья.
    private func node(_ path: String, make create: Bool) -> Int32 {
        var n: Int32 = 0
        for part in path.utf8.split(separator: 47) {
            let name = Array(part)
            var c = child(n, name)
            if c < 0 { if !create { return -1 }; c = make(n, name) }
            n = c
        }
        return n
    }
    private func path(_ n: Int32) -> String {
        var parts = [String](), i = Int(n)
        while i > 0 { parts.append(String(decoding: names[Int(nameAt[i])..<(Int(nameAt[i]) + Int(nameLen[i]))], as: UTF8.self)); i = Int(parent[i]) }
        return "/" + parts.reversed().joined(separator: "/")
    }
    private func drop(_ n: Int32) {
        let p = Int(parent[Int(n)])
        if first[p] == n { first[p] = next[Int(n)] } else {
            var c = first[p]
            while c >= 0 { if next[Int(c)] == n { next[Int(c)] = next[Int(n)]; break }; c = next[Int(c)] }
        }
        var stack = [n]
        while let i = stack.popLast() {
            var c = first[Int(i)]
            while c >= 0 { stack.append(c); c = next[Int(c)] }
            flags[Int(i)] = SizeTree.dead; first[Int(i)] = -1
            spare.append(i)
        }
    }
    /// Разницу несём наверх, пока там посчитано целиком. Выше — сложится само, когда досчитается.
    private func lift(_ from: Int32, _ bytes: Int64, _ gaps: Int32) {
        guard bytes != 0 || gaps != 0 else { return }
        var i = from
        while i >= 0, flags[Int(i)] & SizeTree.whole != 0 { total[Int(i)] += bytes; holes[Int(i)] += gaps; i = parent[Int(i)] }
        unsaved = true
    }

    // MARK: Спросить

    public func known(_ path: String) -> FolderSize? {
        locked {
            let n = node(path, make: false)
            guard n > 0, flags[Int(n)] & SizeTree.whole != 0 else { return nil }
            return FolderSize(bytes: total[Int(n)], partial: holes[Int(n)] > 0)
        }
    }
    /// Сразу для многих папок в одном месте: путь до него ищем один раз.
    public func known(in dir: String, _ list: [String]) -> [String: FolderSize] {
        locked {
            let d = node(dir, make: false)
            var out = [String: FolderSize]()
            guard d >= 0 else { return out }
            for name in list {
                let n = child(d, Array(name.utf8))
                if n > 0, flags[Int(n)] & SizeTree.whole != 0 { out[name] = FolderSize(bytes: total[Int(n)], partial: holes[Int(n)] > 0) }
            }
            return out
        }
    }

    // MARK: Посчитать

    private struct Reading { var bytes: Int64 = 0, dirs = [[UInt8]](), shut = false, gone = false }
    private func read(_ path: String, _ skip: (String) -> Bool) -> Reading {
        var r = Reading()
        if skip(path) { r.shut = true; return r }
        do {
            for e in try listDirectory(path, bare: true) {
                if e.isLink { continue }
                if e.isDir { r.dirs.append(Array(e.name.utf8)) } else { r.bytes += e.size }
            }
        } catch {
            let code = (error as? FSError)?.code ?? EIO
            r.gone = code == ENOENT || code == ENOTDIR
            r.shut = !r.gone
        }
        return r
    }

    /// Досчитывает названные папки. Уже посчитанное внутри них не перечитывает, поэтому прерванный подсчёт продолжается с того же места.
    public func count(_ root: String, _ list: [String], workers: Int = 6, skip: @escaping (String) -> Bool = { _ in false }, cancelled: @escaping () -> Bool = { false }, done: @escaping (String, FolderSize) -> Void = { _, _ in }) {
        var tops = [(String, Int32)]()
        var ready = [(String, FolderSize)]()
        locked {
            let r = node(root, make: true)
            for name in list {
                let b = Array(name.utf8), n = child(r, b) >= 0 ? child(r, b) : make(r, b)
                if flags[Int(n)] & SizeTree.whole != 0 { ready.append((name, FolderSize(bytes: total[Int(n)], partial: holes[Int(n)] > 0))) } else { tops.append((name, n)) }
            }
        }
        ready.forEach { done($0.0, $0.1) }
        fill(tops.map { ($0.1, join(root, $0.0)) }, workers: workers, skip: skip, cancelled: cancelled) { i in
            // Внешняя папка уже могла быть посчитана, пока этой в ней не было: прибавляем. Не посчитана — сложит сама.
            let s = self.locked { () -> FolderSize in
                let k = Int(tops[i].1)
                self.lift(self.parent[k], self.total[k], self.holes[k])
                return FolderSize(bytes: self.total[k], partial: self.holes[k] > 0)
            }
            done(tops[i].0, s)
        }
    }

    /// Обход с нескольких вершин сразу, по кругу: маленькие готовы первыми и не ждут огромную соседку.
    private func fill(_ tops: [(Int32, String)], workers: Int, skip: @escaping (String) -> Bool, cancelled: @escaping () -> Bool, ready: @escaping (Int) -> Void) {
        guard !tops.isEmpty else { return }
        let gate = NSCondition(), exit = NSLock()
        var stacks = tops.map { [($0.0, $0.1)] }, turn = 0, open = tops.count
        var waiting = [Int32: Int32]()
        let heads = Dictionary(tops.enumerated().map { ($0.element.0, $0.offset) }, uniquingKeysWith: { a, _ in a })
        DispatchQueue.concurrentPerform(iterations: max(1, min(workers, tops.count * workers))) { _ in
            while true {
                gate.lock()
                var top = -1
                while true {
                    if open == 0 || cancelled() { gate.broadcast(); gate.unlock(); return }
                    for k in 0..<stacks.count { let i = (turn + k) % stacks.count; if !stacks[i].isEmpty { top = i; break } }
                    if top >= 0 { break }
                    _ = gate.wait(until: Date().addingTimeInterval(0.05))
                }
                turn = top + 1
                let (n, path) = stacks[top].removeLast()
                gate.unlock()

                let r = self.read(path, skip)

                gate.lock(); self.lock.lock()
                self.reads += 1
                var more = [(Int32, String)]()
                self.own[Int(n)] = r.bytes
                self.flags[Int(n)] = r.shut ? SizeTree.closed : 0
                self.settle(n, r.dirs)
                for d in r.dirs {
                    let c = self.child(n, d)
                    if self.flags[Int(c)] & SizeTree.whole == 0 { more.append((c, join(path, String(decoding: d, as: UTF8.self)))) }
                }
                var finished = -1
                if more.isEmpty {
                    // Папка досчитана; может быть, вместе с ней досчитались и те, в которых она лежит.
                    var i = n
                    while true {
                        self.close(i)
                        if let h = heads[i] { finished = h; open -= 1; break }
                        let p = self.parent[Int(i)]
                        waiting[p]! -= 1
                        if waiting[p]! > 0 { break }
                        waiting[p] = nil
                        i = p
                    }
                } else { waiting[n] = Int32(more.count); stacks[top] += more }
                self.unsaved = true
                gate.broadcast()
                self.lock.unlock(); gate.unlock()
                if finished >= 0 { exit.lock(); ready(finished); exit.unlock() }
            }
        }
    }
    /// Приводит список вложенных к тому, что на диске: лишних убирает, новых заводит.
    private func settle(_ n: Int32, _ dirs: [[UInt8]]) {
        var now = [ArraySlice<UInt8>: Int32]()
        var c = first[Int(n)]
        while c >= 0 { let a = Int(nameAt[Int(c)]); now[names[a..<(a + Int(nameLen[Int(c)]))]] = c; c = next[Int(c)] }
        for d in dirs { if now.removeValue(forKey: d[...]) == nil { _ = make(n, d) } }
        for (_, gone) in now { drop(gone) }
    }
    private func close(_ n: Int32) {
        var t = own[Int(n)], h: Int32 = flags[Int(n)] & SizeTree.closed != 0 ? 1 : 0, c = first[Int(n)]
        while c >= 0 { t += total[Int(c)]; h += holes[Int(c)]; c = next[Int(c)] }
        total[Int(n)] = t; holes[Int(n)] = h
        flags[Int(n)] |= SizeTree.whole
    }

    // MARK: Что-то поменялось

    /// Перечитывает только названные папки, без вложенных. deep — те, про которые система просит посмотреть и внутрь.
    /// Возвращает, поменялся ли хоть один размер.
    @discardableResult
    public func changed(_ paths: Set<String>, deep: Set<String> = [], skip: @escaping (String) -> Bool = { _ in false }, cancelled: @escaping () -> Bool = { false }) -> Bool {
        var any = false
        for p in deep {
            let n = locked { node(p, make: false) }
            guard n >= 0 else { continue }
            // Всё внутри под сомнением: пересчитываем поддерево и подменяем число целиком.
            if locked({ flags[Int(n)] & SizeTree.whole == 0 && first[Int(n)] < 0 }) { continue }
            any = redo(n, p, skip, cancelled) || any
        }
        for p in paths.sorted() {
            if cancelled() { break }
            let n = locked { () -> Int32 in let n = node(p, make: false); return n >= 0 && flags[Int(n)] & SizeTree.whole != 0 ? n : -1 }
            guard n > 0 else { continue }
            let r = read(p, skip)
            var fresh = [(Int32, String)]()
            locked {
                reads += 1
                if r.gone {
                    let up = parent[Int(n)], b = total[Int(n)], h = holes[Int(n)]
                    drop(n)
                    lift(up, -b, -h)
                    any = true
                    return
                }
                var b = r.bytes - own[Int(n)], h: Int32 = 0
                own[Int(n)] = r.bytes
                let was = flags[Int(n)] & SizeTree.closed != 0
                if was != r.shut { h += r.shut ? 1 : -1; flags[Int(n)] ^= SizeTree.closed }
                var before: Int64 = 0, gaps: Int32 = 0, c = first[Int(n)]
                while c >= 0 { if flags[Int(c)] & SizeTree.whole != 0 { before += total[Int(c)]; gaps += holes[Int(c)] }; c = next[Int(c)] }
                settle(n, r.dirs)
                c = first[Int(n)]
                while c >= 0 {
                    if flags[Int(c)] & SizeTree.whole == 0 { fresh.append((c, path(c))) } else { before -= total[Int(c)]; gaps -= holes[Int(c)] }
                    c = next[Int(c)]
                }
                b -= before; h -= gaps
                if b != 0 || h != 0 || !fresh.isEmpty { any = true }
                lift(n, b, h)
            }
            // Новые папки считаем отдельно и прибавляем, когда готовы.
            fill(fresh, workers: 4, skip: skip, cancelled: cancelled) { i in
                self.locked { let k = Int(fresh[i].0); self.lift(self.parent[k], self.total[k], self.holes[k]) }
            }
            // Прервали на середине: число папки пока неполное, пусть досчитается заново.
            if cancelled() { locked { for (c, _) in fresh where flags[Int(c)] & SizeTree.whole == 0 && flags[Int(c)] & SizeTree.dead == 0 { doubt(parent[Int(c)]) } } }
        }
        return any
    }
    private func doubt(_ n: Int32) { var i = n; while i >= 0 { flags[Int(i)] &= ~SizeTree.whole; i = parent[Int(i)] } }

    private func redo(_ n: Int32, _ p: String, _ skip: @escaping (String) -> Bool, _ cancelled: @escaping () -> Bool) -> Bool {
        let (was, bytes, gaps) = locked { () -> (Bool, Int64, Int32) in
            let w = flags[Int(n)] & SizeTree.whole != 0, b = total[Int(n)], h = holes[Int(n)]
            var stack = [n]
            while let i = stack.popLast() { flags[Int(i)] &= ~SizeTree.whole; var c = first[Int(i)]; while c >= 0 { stack.append(c); c = next[Int(c)] } }
            return (w, b, h)
        }
        guard was else { return true }
        fill([(n, p)], workers: 6, skip: skip, cancelled: cancelled) { _ in
            self.locked { self.lift(self.parent[Int(n)], self.total[Int(n)] - bytes, self.holes[Int(n)] - gaps) }
        }
        if cancelled() { locked { if flags[Int(n)] & SizeTree.whole == 0 { doubt(n) } } }
        return true
    }
    /// Папки, куда раньше не заходили, а теперь можно.
    public func reopen(_ skip: @escaping (String) -> Bool, cancelled: @escaping () -> Bool = { false }) -> Bool {
        let list = locked { flags.indices.filter { flags[$0] & SizeTree.closed != 0 && flags[$0] & SizeTree.dead == 0 }.map { path(Int32($0)) } }.filter { !skip($0) }
        return list.isEmpty ? false : changed(Set(list), skip: skip, cancelled: cancelled)
    }

    // MARK: Память между запусками

    private static let mark: [UInt8] = Array("SHMYGSZ2".utf8)

    /// stamp — примета тома: восстановили диск из копии, журнал начался заново — старой карте верить нельзя.
    public func save(_ file: String, stamp: String) {
        let data: Data = locked {
            var order = [Int32](), stack: [Int32] = [0], renum = [Int32](repeating: -1, count: parent.count)
            while let i = stack.popLast() { renum[Int(i)] = Int32(order.count); order.append(i); var c = first[Int(i)]; while c >= 0 { stack.append(c); c = next[Int(c)] } }
            var d = Data(capacity: order.count * 40)
            func put<T>(_ v: T) { withUnsafeBytes(of: v) { d.append(contentsOf: $0) } }
            func all<T>(_ a: [T]) { a.withUnsafeBytes { d.append(contentsOf: $0) } }
            d.append(contentsOf: SizeTree.mark)
            let s = Array(stamp.utf8)
            put(UInt32(s.count)); d.append(contentsOf: s)
            put(event); put(UInt32(order.count))
            all(order.map { parent[Int($0)] < 0 ? Int32(-1) : renum[Int(parent[Int($0)])] })
            all(order.map { own[Int($0)] })
            all(order.map { flags[Int($0)] })
            all(order.map { nameLen[Int($0)] })
            var text = [UInt8]()
            for i in order { let a = Int(nameAt[Int(i)]); text += names[a..<(a + Int(nameLen[Int(i)]))] }
            put(UInt32(text.count)); d.append(contentsOf: text)
            var sum: UInt64 = 1469598103934665603
            d.withUnsafeBytes { b in for x in b { sum = (sum ^ UInt64(x)) &* 1099511628211 } }
            put(sum)
            unsaved = false
            return d
        }
        try? FileManager.default.createDirectory(atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try? data.write(to: URL(fileURLWithPath: file), options: .atomic)
    }

    /// Любая странность в файле — карта просто пустая, посчитаем заново.
    public func load(_ file: String, stamp: String) -> Bool {
        guard let d = try? Data(contentsOf: URL(fileURLWithPath: file)), d.count > 40 else { return false }
        return d.withUnsafeBytes { b -> Bool in
            var at = 0
            func room(_ n: Int) -> Bool { n >= 0 && at + n <= b.count - 8 }
            func one<T>(_ t: T.Type) -> T? { let n = MemoryLayout<T>.size; guard room(n) else { return nil }; defer { at += n }; return b.loadUnaligned(fromByteOffset: at, as: T.self) }
            func many<T>(_ t: T.Type, _ n: Int) -> [T]? {
                let size = n * MemoryLayout<T>.stride
                guard room(size) else { return nil }
                defer { at += size }
                return Array(unsafeUninitializedCapacity: n) { p, k in if size > 0 { memcpy(p.baseAddress!, b.baseAddress! + at, size) }; k = n }
            }
            var sum: UInt64 = 1469598103934665603
            for i in 0..<(b.count - 8) { sum = (sum ^ UInt64(b[i])) &* 1099511628211 }
            guard sum == b.loadUnaligned(fromByteOffset: b.count - 8, as: UInt64.self) else { return false }
            guard many(UInt8.self, 8) == SizeTree.mark, let sn = one(UInt32.self), let s = many(UInt8.self, Int(sn)), String(decoding: s, as: UTF8.self) == stamp,
                  let e = one(UInt64.self), let n32 = one(UInt32.self), n32 > 0 else { return false }
            let n = Int(n32)
            guard let par = many(Int32.self, n), let o = many(Int64.self, n), let f = many(UInt8.self, n), let l = many(UInt16.self, n), let tn = one(UInt32.self), let text = many(UInt8.self, Int(tn)) else { return false }
            guard par[0] == -1, !(1..<n).contains(where: { par[$0] < 0 || Int(par[$0]) >= $0 }), l.reduce(0, { $0 + Int($1) }) == text.count else { return false }
            lock.lock(); defer { lock.unlock() }
            parent = par; own = o; flags = f; nameLen = l; names = text; spare = []; event = e
            first = [Int32](repeating: -1, count: n); next = first; holes = [Int32](repeating: 0, count: n); nameAt = [UInt32](repeating: 0, count: n)
            total = o
            var a: UInt32 = 0
            for i in 0..<n { nameAt[i] = a; a += UInt32(l[i]) }
            // Дети в файле всегда после родителя, поэтому одного прохода с конца хватает на все суммы.
            for i in stride(from: n - 1, to: 0, by: -1) {
                let p = Int(par[i])
                next[i] = first[p]; first[p] = Int32(i)
                if f[i] & SizeTree.closed != 0 { holes[i] += 1 }
                total[p] += total[i]; holes[p] += holes[i]
                // Закрыли программу посреди подсчёта: папка с недосчитанным внутри тоже недосчитана.
                if flags[i] & SizeTree.whole == 0 { flags[p] &= ~SizeTree.whole }
            }
            unsaved = false
            return true
        }
    }
}
