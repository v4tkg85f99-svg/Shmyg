import Foundation

/// Что ищем: все слова сразу и в любом порядке, а если раскладку не переключили — то же в другой.
public struct Query {
    public let words: [String], other: [String]
    let direct: [[UInt8]], swapped: [[UInt8]]
    private let whole: [UInt8], wholeSwapped: [UInt8]

    public init(_ text: String) {
        words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        other = words.map(swapLayout)
        direct = words.map(sortKey)
        swapped = other.map(sortKey)
        whole = sortKey(words.joined(separator: " "))
        wholeSwapped = sortKey(other.joined(separator: " "))
    }
    public var isEmpty: Bool { words.isEmpty }
    public func exactly(_ key: [UInt8]) -> Bool { direct.allSatisfy { contains(key, $0) } }
    public func inOtherLayout(_ key: [UInt8]) -> Bool { swapped.allSatisfy { contains(key, $0) } }
    public func matches(_ key: [UInt8]) -> Bool { exactly(key) || inOtherLayout(key) }

    /// Меньше — выше в списке: точное имя, начало имени, начало слова, середина. Ближнее раньше дальнего, служебное в конце.
    public func rank(_ e: Entry) -> Int {
        func place(_ w: [UInt8]) -> Int {
            if e.key == w { return 0 }
            guard e.key.starts(with: w) else {
                guard let first = w.first else { return 3 }
                for i in e.key.indices.dropFirst() where e.key[i] == first && [32, 45, 46, 95, 40].contains(e.key[i - 1]) && e.key[i...].starts(with: w) { return 2 }
                return 3
            }
            return e.key.count > w.count && e.key[w.count] == 46 ? 0 : 1
        }
        let base = exactly(e.key) ? place(whole) : place(wholeSwapped) + 8
        let path = e.name.split(separator: "/").dropLast()
        let foreign = path.first.map { !own.contains(String($0)) } ?? false
        return (base + (path.contains { junk.contains(String($0)) } ? 5 : 0)) * 20 + (foreign ? 10 : 0) + min(path.count, 9)
    }
}

/// Сюда заглядываем в последнюю очередь: файлов тьма, а ищут там редко.
private let junk: Set<String> = ["node_modules", "Library", ".git", "Caches", "venv", ".venv", "site-packages", "__pycache__", "target", ".build", "build", "dist", "DerivedData", "Pods", ".cargo", ".rustup", ".npm", "pkg", "vendor", "miniconda3", "anaconda3"]
/// Здесь лежит своё, а не то, что наставили программы.
private let own: Set<String> = ["Desktop", "Documents", "Downloads", "Pictures", "Movies", "Music"]

public struct SearchEnd {
    /// Папки, куда система не пустила программу.
    public var denied = [String]()
    /// Нашлось больше, чем показываем.
    public var cut = false
    /// Свежий полный список, если сначала показывали по памяти: им заменяют показанное.
    public var fresh: [Entry]?
}

/// Пачка имён одним куском памяти. Ищем сразу по всему куску, а не по миллиону отдельных строк.
final class Chunk {
    fileprivate(set) var dirs = [String]()
    /// Пока пачка собирается — обычные массивы.
    private struct Draft {
        var names = [UInt8](), nameEnds = [UInt32](), keys = [UInt8](), keyEnds = [UInt32]()
        var owner = [UInt32](), flags = [UInt8](), sizes = [Int64](), times = [Double]()
    }
    private var draft = Draft()
    /// Готовая лежит в своих страницах памяти: убрали пачку — система тут же получила их обратно.
    private var base: UnsafeMutableRawPointer?, length = 0
    private var names = UnsafeBufferPointer<UInt8>(start: nil, count: 0), keys = UnsafeBufferPointer<UInt8>(start: nil, count: 0)
    private var nameEnds = UnsafeBufferPointer<UInt32>(start: nil, count: 0), keyEnds = UnsafeBufferPointer<UInt32>(start: nil, count: 0)
    private var owner = UnsafeBufferPointer<UInt32>(start: nil, count: 0), flags = UnsafeBufferPointer<UInt8>(start: nil, count: 0)
    private var sizes = UnsafeBufferPointer<Int64>(start: nil, count: 0), times = UnsafeBufferPointer<Double>(start: nil, count: 0)
    var count: Int { base == nil ? draft.flags.count : flags.count }
    deinit { if let base { munmap(base, length) } }

    func add(_ rel: String, _ list: [Entry]) {
        let d = UInt32(dirs.count)
        dirs.append(rel)
        for e in list {
            draft.names += e.name.utf8; draft.nameEnds.append(UInt32(draft.names.count))
            // Нулевой байт между именами: совпадение не склеится из хвоста одного и начала другого.
            draft.keys += e.key; draft.keys.append(0); draft.keyEnds.append(UInt32(draft.keys.count))
            draft.owner.append(d)
            draft.flags.append((e.isDir ? 1 : 0) | (e.isLink ? 2 : 0) | (e.isHidden ? 4 : 0))
            draft.sizes.append(e.size); draft.times.append(e.mtime)
        }
    }

    /// После этого пачка только читается.
    func seal() {
        guard base == nil, !draft.flags.isEmpty else { return }
        func room<T>(_ a: [T]) -> Int { (a.count * MemoryLayout<T>.stride + 15) & ~15 }
        length = room(draft.names) + room(draft.nameEnds) + room(draft.keys) + room(draft.keyEnds) + room(draft.owner) + room(draft.flags) + room(draft.sizes) + room(draft.times)
        guard let m = mmap(nil, length, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0), m != MAP_FAILED else { return }
        base = m
        var at = 0
        func put<T>(_ a: [T]) -> UnsafeBufferPointer<T> {
            let p = (m + at).bindMemory(to: T.self, capacity: a.count)
            a.withUnsafeBufferPointer { p.initialize(from: $0.baseAddress!, count: a.count) }
            at += room(a)
            return UnsafeBufferPointer(start: p, count: a.count)
        }
        names = put(draft.names); nameEnds = put(draft.nameEnds); keys = put(draft.keys); keyEnds = put(draft.keyEnds)
        owner = put(draft.owner); flags = put(draft.flags); sizes = put(draft.sizes); times = put(draft.times)
        draft = Draft()
    }
    private func key(_ i: Int) -> [UInt8] { Array(keys[Int(i == 0 ? 0 : keyEnds[i - 1])..<(Int(keyEnds[i]) - 1)]) }
    private func entry(_ i: Int) -> Entry {
        let own = String(decoding: names[Int(i == 0 ? 0 : nameEnds[i - 1])..<Int(nameEnds[i])], as: UTF8.self), dir = dirs[Int(owner[i])]
        return Entry(name: dir.isEmpty ? own : dir + "/" + own, isDir: flags[i] & 1 != 0, isLink: flags[i] & 2 != 0, isHidden: flags[i] & 4 != 0, size: sizes[i], mtime: times[i], key: key(i))
    }

    /// Общий запрос вроде «en» подходит сотням тысяч имён. Полностью достаём не больше cap,
    /// и прежде всего те, что с этого начинаются.
    func scan(_ q: Query, deepOnly: Bool, cap: Int) -> (list: [Entry], cut: Bool) {
        guard base != nil else { return ([], false) }
        var mark = [UInt8](repeating: 0, count: count)
        for words in [q.direct, q.swapped] {
            // Ведёт самое длинное слово: оно реже встречается.
            guard let lead = words.max(by: { $0.count < $1.count }), !lead.isEmpty else { continue }
            do {
                let k = UnsafeRawBufferPointer(keys)
                lead.withUnsafeBytes { l in
                    var at = 0, i = 0
                    while at < k.count, let f = memmem(k.baseAddress! + at, k.count - at, l.baseAddress!, l.count) {
                        let o = f - UnsafeMutableRawPointer(mutating: k.baseAddress!)
                        if Int(keyEnds[i]) <= o {
                            var lo = i + 1, hi = keyEnds.count - 1
                            while lo < hi { let m = (lo + hi) / 2; if Int(keyEnds[m]) <= o { lo = m + 1 } else { hi = m } }
                            i = lo
                        }
                        if mark[i] < 2, words.count == 1 || words.allSatisfy({ contains(key(i), $0) }) { mark[i] = o == Int(i == 0 ? 0 : keyEnds[i - 1]) ? 2 : max(mark[i], 1) }
                        at = Int(keyEnds[i])
                    }
                }
            }
        }
        var first = [Int](), rest = [Int]()
        for i in mark.indices where mark[i] > 0 && !(deepOnly && dirs[Int(owner[i])].isEmpty) { if mark[i] == 2 { first.append(i) } else { rest.append(i) } }
        let cut = first.count + rest.count > cap
        return (Array((first + rest).prefix(cap)).sorted().map(entry), cut)
    }
}

/// Один обход папки на все запросы. Пока он идёт, новая буква не начинает его заново:
/// запрос сначала смотрит уже прочитанное, потом получает остальное по мере чтения.
final class Catalog {
    let root: String, hidden: Bool, isLocal: Bool
    private let gate = NSCondition()
    private var near = [""], nearAt = 0, far = [String](), farAt = 0, busy = 0
    /// Сколько потоков держат ещё не отданную пачку: пока такие есть, обход не закончен.
    private var holding = 0
    private var store = [Chunk](), total = 0
    private var boxes = [Int: [Chunk]](), nextBox = 0
    private var left = Date()
    private(set) var denied = [String]()
    private(set) var finished: Date?
    private var dropped = false, tooBig = false
    var used = Date()
    private var expired = false

    init(_ root: String, hidden: Bool, workers: Int) {
        self.root = root; self.hidden = hidden
        isLocal = !root.hasPrefix("/Volumes/")
        for _ in 0..<max(1, workers) { Thread.detachNewThread { [self] in Thread.current.qualityOfService = .userInitiated; walk() } }
    }

    private func locked<T>(_ f: () -> T) -> T { gate.lock(); defer { gate.unlock() }; return f() }
    var isAlive: Bool { locked { !dropped && !tooBig } }
    var isFresh: Bool { locked { !expired && (finished.map { Date().timeIntervalSince($0) < 20 } ?? true) } }
    func expire() { locked { expired = true } }

    private func walk() {
        let skip: Set<String> = root == "/" ? ["Volumes", "System/Volumes", "dev"] : []
        var mine = Chunk(), sent = Date()
        while true {
            gate.lock()
            while nearAt == near.count && farAt == far.count && busy > 0 && !dropped {
                if mine.count > 0 { publish(mine); holding -= 1; mine = Chunk(); sent = Date() }
                _ = gate.wait(until: Date().addingTimeInterval(0.1))
            }
            // Никто не ждёт ответа уже пять секунд — незачем гонять диск.
            if boxes.isEmpty && finished == nil && Date().timeIntervalSince(left) > 5 { dropped = true }
            if dropped || (nearAt == near.count && farAt == far.count) {
                if mine.count > 0 { publish(mine); holding -= 1 }
                if busy == 0 && holding == 0 && finished == nil { finished = Date(); near = []; nearAt = 0; far = []; farAt = 0 }
                gate.broadcast(); gate.unlock()
                return
            }
            let rel: String, isFar: Bool
            if nearAt < near.count { rel = near[nearAt]; nearAt += 1; isFar = false } else { rel = far[farAt]; farAt += 1; isFar = true }
            if nearAt > 8192 { near.removeFirst(nearAt); nearAt = 0 }
            if farAt > 8192 { far.removeFirst(farAt); farAt = 0 }
            busy += 1
            let size = max(256, min(16_384, total / 64))
            gate.unlock()

            var dirs = [String](), later = [String](), closed = false
            let empty = mine.count == 0
            do {
                let list = try listDirectory(rel.isEmpty ? root : join(root, rel)).filter { hidden || !$0.isHidden }
                for e in list where e.isFolder && !e.isLink {
                    let p = rel.isEmpty ? e.name : rel + "/" + e.name
                    if skip.contains(p) { continue }
                    if isFar || junk.contains(e.name) { later.append(p) } else { dirs.append(p) }
                }
                if !list.isEmpty { mine.add(rel, list) }
            } catch { closed = (error as? FSError)?.code == EPERM && !rel.contains("/") }

            gate.lock()
            near += dirs; far += later
            if closed { denied.append(rel) }
            if empty && mine.count > 0 { holding += 1 }
            if mine.count >= size || (mine.count > 0 && Date().timeIntervalSince(sent) > 0.03) { publish(mine); holding -= 1; mine = Chunk(); sent = Date() }
            busy -= 1
            gate.broadcast()
            gate.unlock()
        }
    }
    /// Под замком.
    private func publish(_ c: Chunk) {
        c.seal()
        total += c.count
        // На огромном сетевом диске всё в памяти не держим: отдаём ждущим и забываем.
        if total > 3_000_000 { tooBig = true; store = [] }
        if !tooBig { store.append(c) }
        for k in boxes.keys { boxes[k]!.append(c) }
        gate.broadcast()
    }

    func query(_ q: Query, deepOnly: Bool, limit: Int, cancelled: () -> Bool, found: ([Entry]) -> Void) -> SearchEnd {
        let id: Int = locked { nextBox += 1; boxes[nextBox] = store; used = Date(); return nextBox }
        // Обход мог закончиться давно: проверяем, что найденное ещё на месте.
        let old = locked { finished.map { Date().timeIntervalSince($0) > 1 } ?? false }
        defer { locked { boxes[id] = nil; left = Date() } }
        var end = SearchEnd(), count = 0, pending = [Entry](), flushed = Date.distantPast
        while !cancelled() {
            gate.lock()
            if boxes[id]!.isEmpty && finished == nil && !dropped { _ = gate.wait(until: Date().addingTimeInterval(0.05)) }
            let work = boxes[id]!
            boxes[id] = []
            let over = work.isEmpty && (finished != nil || dropped)
            end.denied = denied
            gate.unlock()
            if !work.isEmpty {
                var parts = [(list: [Entry], cut: Bool)](repeating: ([], false), count: work.count)
                func sweepAll(_ cap: Int) {
                if work.count == 1 { parts[0] = work[0].scan(q, deepOnly: deepOnly, cap: cap) } else {
                    parts.withUnsafeMutableBufferPointer { b in
                        let b = UncheckedBox(b)
                        DispatchQueue.concurrentPerform(iterations: work.count) { i in if !cancelled() { b.value[i] = work[i].scan(q, deepOnly: deepOnly, cap: cap) } }
                    }
                }
                }
                sweepAll(max(100, limit * 3 / work.count))
                // Одни пачки упёрлись в свой потолок, а в общий предел не набралось: достаём остальное.
                if parts.contains(where: { $0.cut }) && parts.reduce(0, { $0 + $1.list.count }) < limit - count { sweepAll(limit) }
                var hits = parts.flatMap(\.list)
                let more = parts.contains { $0.cut }
                if count + hits.count > limit {
                    // Из лишнего оставляем лучшее, а не первое попавшееся.
                    hits = Array(hits.map { (q.rank($0), $0) }.sorted { $0.0 < $1.0 }.prefix(limit - count).map(\.1))
                    end.cut = true
                }
                if more { end.cut = true }
                if old && isLocal { hits = refreshed(hits) }
                count += hits.count
                pending += hits
            }
            let full = count >= limit
            if !pending.isEmpty && (over || full || Date().timeIntervalSince(flushed) > 0.09) { if cancelled() { break }; found(pending); pending = []; flushed = Date() }
            if over || full { break }
        }
        return end
    }

    private func refreshed(_ list: [Entry]) -> [Entry] {
        var out = [Entry?](repeating: nil, count: list.count)
        out.withUnsafeMutableBufferPointer { b in
            let b = UncheckedBox(b), step = 128
            DispatchQueue.concurrentPerform(iterations: (list.count + step - 1) / step) { k in
                for i in (k * step)..<min(list.count, (k + 1) * step) {
                    guard let st = info(join(root, list[i].name)) else { continue }
                    var e = list[i]
                    if !e.isDir { e.size = st.st_size }
                    e.mtime = Double(st.st_mtimespec.tv_sec)
                    b.value[i] = e
                }
            }
        }
        return out.compactMap { $0 }
    }
}
private struct UncheckedBox<T>: @unchecked Sendable { let value: T; init(_ v: T) { value = v } }

/// Последний обход: живёт три минуты после последнего поиска, потом память освобождается.
public enum Catalogs {
    private static let lock = NSLock()
    private static var now: Catalog?, before: Catalog?

    static func take(_ root: String, hidden: Bool, workers: Int) -> (Catalog, stale: Catalog?) {
        lock.lock(); defer { lock.unlock() }
        if let b = before, b.root != root || b.hidden != hidden || now?.finished != nil { before = nil }
        if let n = now, n.root == root, n.hidden == hidden, n.isAlive {
            n.used = Date()
            if n.isFresh { return (n, before) }
            // Устарел: отвечаем по памяти сразу, а рядом читаем заново.
            before = n.finished != nil ? n : nil
        } else { before = nil }
        let c = Catalog(root, hidden: hidden, workers: workers)
        now = c
        return (c, before)
    }
    /// Начать обход заранее, как только человек собрался искать.
    public static func warm(_ root: String, hidden: Bool, workers: Int = 6) { _ = take(root, hidden: hidden, workers: workers) }
    /// Файлы поменялись: следующий поиск перечитает папки.
    public static func expire() { lock.lock(); now?.expire(); lock.unlock() }
    public static func sweep(all: Bool = false) {
        lock.lock(); defer { lock.unlock() }
        if let n = now, all || Date().timeIntervalSince(n.used) > 180 {
            now = nil; before = nil
            // Просим систему забрать освобождённое сразу, а не придерживать про запас.
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.1) { malloc_zone_pressure_relief(nil, 0) }
        }
    }
    public static var isEmpty: Bool { lock.lock(); defer { lock.unlock() }; return now == nil }
}

/// Поиск по имени во всех вложенных папках. По ссылкам не ходит. Находки приходят порциями, первые — сразу.
@discardableResult
public func search(_ root: String, _ q: Query, hidden: Bool, deepOnly: Bool = false, limit: Int = 5000, workers: Int = 6, remember: Bool = false,
                   cancelled: () -> Bool, found: ([Entry]) -> Void) -> SearchEnd {
    if q.isEmpty { return SearchEnd() }
    guard remember else { return Catalog(root, hidden: hidden, workers: workers).query(q, deepOnly: deepOnly, limit: limit, cancelled: cancelled, found: found) }
    let (c, stale) = Catalogs.take(root, hidden: hidden, workers: workers)
    guard let stale else { return c.query(q, deepOnly: deepOnly, limit: limit, cancelled: cancelled, found: found) }
    var seen = Set<String>(), all = [Entry]()
    _ = stale.query(q, deepOnly: deepOnly, limit: limit, cancelled: cancelled) { hits in seen.formUnion(hits.map(\.name)); found(hits) }
    var end = c.query(q, deepOnly: deepOnly, limit: limit, cancelled: cancelled) { hits in
        all += hits
        let new = hits.filter { !seen.contains($0.name) }
        if !new.isEmpty { found(new) }
    }
    end.fresh = all
    return end
}
