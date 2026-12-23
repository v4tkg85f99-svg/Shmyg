import Darwin
import Foundation

public struct FolderSize: Equatable {
    public var bytes: Int64 = 0
    /// Внутрь чего-то не пустили или не заходили: на деле папка весит больше.
    public var partial = false
    public init(bytes: Int64 = 0, partial: Bool = false) { self.bytes = bytes; self.partial = partial }
}

/// Посчитанное помнится, поэтому второй раз размеры видны мгновенно, в том числе у вложенных папок.
public enum SizeBook {
    private static let lock = NSLock()
    private static var book = [String: (size: FolderSize, at: Date)]()

    public static func get(_ path: String) -> (size: FolderSize, age: TimeInterval)? {
        lock.lock(); defer { lock.unlock() }
        return book[path].map { ($0.size, Date().timeIntervalSince($0.at)) }
    }
    static func put(_ list: [(String, FolderSize)]) {
        lock.lock(); defer { lock.unlock() }
        if book.count > 60_000 { book = [:] }
        let now = Date()
        for (p, s) in list { book[p] = (s, now) }
    }
    /// Внутри что-то поменялось: неверны и сама папка, и все, в которых она лежит.
    public static func forget(_ path: String) {
        lock.lock(); defer { lock.unlock() }
        var p = path
        while p.count > 1 { book[p] = nil; p = (p as NSString).deletingLastPathComponent }
    }
    public static func clear() { lock.lock(); book = [:]; lock.unlock() }
    static func export() -> [String: [Double]] {
        lock.lock(); defer { lock.unlock() }
        return book.mapValues { [Double($0.size.bytes), $0.size.partial ? 1 : 0, $0.at.timeIntervalSince1970] }
    }
    static func restore(_ list: [String: [Double]]) {
        lock.lock(); defer { lock.unlock() }
        for (p, v) in list where v.count == 3 && book[p] == nil { book[p] = (FolderSize(bytes: Int64(v[0]), partial: v[1] > 0), Date(timeIntervalSince1970: v[2])) }
    }
}

/// Размеры сразу многих папок, несколькими потоками. Папки обходятся по кругу:
/// маленькие готовы сразу и не ждут огромную соседку.
public func weighFolders(_ root: String, _ names: [String], workers: Int = 6, skip: (String) -> Bool = { _ in false },
                         cancelled: () -> Bool, done: (String, FolderSize) -> Void) {
    guard !names.isEmpty else { return }
    struct Job { let path: String, marks: [Int] }
    let gate = NSCondition(), exit = NSLock()
    var stacks = [[Job]](), left = [Int](repeating: 1, count: names.count), turn = 0, open = names.count
    var paths = [String](), sums = [FolderSize](), owned = [[Int]]()
    for (i, n) in names.enumerated() {
        paths.append(join(root, n)); sums.append(FolderSize()); owned.append([i])
        stacks.append([Job(path: paths[i], marks: [i])])
    }
    DispatchQueue.concurrentPerform(iterations: max(1, workers)) { _ in
        while true {
            gate.lock()
            var top = -1
            while true {
                if open == 0 || cancelled() { gate.broadcast(); gate.unlock(); return }
                for k in 0..<stacks.count { let i = (turn + k) % stacks.count; if !stacks[i].isEmpty { top = i; break } }
                if top >= 0 { break }
                _ = gate.wait(until: Date().addingTimeInterval(0.1))
            }
            turn = top + 1
            let job = stacks[top].removeLast()
            gate.unlock()

            var bytes: Int64 = 0, dirs = [String](), partial = false
            if skip(job.path) { partial = true } else {
                do { for e in try listDirectory(job.path) { if e.isDir && !e.isLink { dirs.append(join(job.path, e.name)) } else if !e.isLink { bytes += e.size } } } catch { partial = (error as? FSError)?.denied == true }
            }

            gate.lock()
            for m in job.marks { sums[m].bytes += bytes; if partial { sums[m].partial = true } }
            for d in dirs {
                var marks = job.marks
                // Запоминаем и вложенные, но не глубже трёх уровней: зайдёт человек внутрь — числа уже готовы.
                if marks.count < 4 { marks.append(paths.count); owned[top].append(paths.count); paths.append(d); sums.append(FolderSize()) }
                stacks[top].append(Job(path: d, marks: marks))
            }
            left[top] += dirs.count - 1
            let ready = left[top] == 0
            var result = FolderSize()
            if ready {
                open -= 1
                result = sums[top]
                SizeBook.put(owned[top].map { (paths[$0], sums[$0]) })
            }
            gate.broadcast()
            gate.unlock()
            if ready { exit.lock(); if !cancelled() { done(names[top], result) }; exit.unlock() }
        }
    }
}

/// Сообщает, в каких папках что-то поменялось, на любой глубине. Диск не читает: журнал ведёт сама система,
/// и по нему можно узнать и то, что было, пока программа не работала.
public final class TreeWatch {
    private var stream: FSEventStreamRef?
    private let changed: (Set<String>, Set<String>, UInt64) -> Void
    /// Последняя запись журнала на эту секунду.
    public static var now: UInt64 { FSEventsGetCurrentEventId() }
    /// Примета журнала: заведён новый — номера записей больше ничего не значат.
    public static func stamp(_ path: String) -> String {
        var st = stat()
        guard stat(path, &st) == 0, let id = FSEventsCopyUUIDForDevice(st.st_dev) else { return "" }
        return CFUUIDCreateString(nil, id) as String
    }

    /// В ответе: папки, где поменялось что-то прямо внутри; папки, где под сомнением всё; номер последней записи.
    public init?(_ path: String, since: UInt64, _ changed: @escaping (Set<String>, Set<String>, UInt64) -> Void) {
        self.changed = changed
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, ids in
            let me = Unmanaged<TreeWatch>.fromOpaque(info!).takeUnretainedValue()
            var plain = Set<String>(), deep = Set<String>(), last: UInt64 = 0
            let list = unsafeBitCast(paths, to: NSArray.self) as? [String] ?? []
            for (i, raw) in list.enumerated() where i < count {
                let f = Int(flags[i])
                last = max(last, ids[i])
                if f & kFSEventStreamEventFlagHistoryDone != 0 { continue }
                var p = raw
                while p.count > 1 && p.hasSuffix("/") { p.removeLast() }
                if f & kFSEventStreamEventFlagEventIdsWrapped != 0 { deep.insert("/"); continue }
                let all = f & kFSEventStreamEventFlagMustScanSubDirs != 0
                // /var на маке — ссылка на /private/var: человек мог прийти любым путём.
                for q in p.hasPrefix("/private/") ? [p, String(p.dropFirst(8))] : [p] { if all { deep.insert(q) } else { plain.insert(q) } }
            }
            me.changed(plain, deep, last)
        }
        guard let s = FSEventStreamCreate(nil, callback, &context, [path] as CFArray, since, 0.7, UInt32(kFSEventStreamCreateFlagUseCFTypes)) else { return nil }
        stream = s
        FSEventStreamSetDispatchQueue(s, .main)
        FSEventStreamStart(s)
    }
    public func stop() {
        guard let s = stream else { return }
        FSEventStreamStop(s); FSEventStreamInvalidate(s); FSEventStreamRelease(s)
        stream = nil
    }
    deinit { stop() }
}

extension SizeBook {
    /// Размеры на сетевых дисках считаются долго, поэтому помним их и между запусками.
    public static func save(_ file: String) {
        let list = export().filter { $0.key.hasPrefix("/Volumes/") }
        guard !list.isEmpty, let d = try? JSONSerialization.data(withJSONObject: list) else { return }
        try? FileManager.default.createDirectory(atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try? d.write(to: URL(fileURLWithPath: file), options: .atomic)
    }
    public static func load(_ file: String) {
        guard let d = try? Data(contentsOf: URL(fileURLWithPath: file)), let list = try? JSONSerialization.jsonObject(with: d) as? [String: [Double]] else { return }
        restore(list)
    }
}
