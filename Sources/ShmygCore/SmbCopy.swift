import CryptoKit
import Darwin
import Foundation

/// Копирование на сетевой диск и с него напрямую. Мелкие файлы идут пачками: «создай, запиши, поставь дату, закрой» одной посылкой,
/// и таких посылок в пути сразу много. Большие — кусками подряд, не дожидаясь ответа на каждый.
extension Smb {
    static let piece = 65_536
    static let taken: UInt32 = 0xC000_0035, full: UInt32 = 0xC000_007F

    struct Local { let path: String, wire: String, size: Int64, changed: Double, born: Double, side: Bool }

    // MARK: Имена

    /// Знаки, которых нет у Windows, мак хранит на таких дисках под своими обозначениями. Делаем так же, иначе он сам не узнает имя.
    private static let swap: [UInt32: UInt32] = [0x22: 0xF020, 0x2A: 0xF021, 0x3A: 0xF022, 0x3C: 0xF023, 0x3E: 0xF024, 0x3F: 0xF025, 0x5C: 0xF026, 0x7C: 0xF027]
    private static let back = Dictionary(uniqueKeysWithValues: swap.map { ($1, $0) })
    static func wireName(_ name: String) -> String {
        var u = name.precomposedStringWithCanonicalMapping.unicodeScalars.map { s -> UInt32 in s.value < 32 ? 0xF000 + s.value : swap[s.value] ?? s.value }
        if u.last == 0x20 { u[u.count - 1] = 0xF028 } else if u.last == 0x2E { u[u.count - 1] = 0xF029 }
        var out = String.UnicodeScalarView(); u.forEach { if let s = Unicode.Scalar($0) { out.append(s) } }
        return String(out)
    }
    static func plainName(_ name: String) -> String {
        var out = String.UnicodeScalarView()
        for s in name.unicodeScalars { let v = s.value; out.append(Unicode.Scalar((0xF001...0xF01F).contains(v) ? v - 0xF000 : v == 0xF028 ? 0x20 : v == 0xF029 ? 0x2E : back[v] ?? v) ?? s) }
        return String(out)
    }
    static func join(_ a: String, _ b: String) -> String { a.isEmpty ? b : a + "\\" + b }

    // MARK: Посылки

    private static func stamp(_ t: Double) -> UInt64 { t <= 0 ? 0 : UInt64((t + 11_644_473_600) * 1e7) }
    private func dates(_ born: Double, _ changed: Double, dir: Bool) -> [UInt8] {
        var b = [UInt8](); b.put(UInt16(33)); b.append(1); b.append(4); b.put(UInt32(40)); b.put(UInt16(96)); b.put(UInt16(0)); b.put(UInt32(0)); b += [UInt8](repeating: 0xFF, count: 16)
        b.put(Smb.stamp(born)); b.put(Smb.stamp(changed)); b.put(Smb.stamp(changed)); b.put(UInt64(0)); b.put(UInt32(dir ? 0x10 : 0x20)); b.put(UInt32(0))
        return b
    }
    private func write(_ id: [UInt8], _ at: Int64, _ data: [UInt8]) -> [UInt8] {
        var b = [UInt8](); b.reserveCapacity(48 + data.count)
        b.put(UInt16(49)); b.put(UInt16(112)); b.put(UInt32(data.count)); b.put(UInt64(at)); b += id; b.put(UInt32(0)); b.put(UInt32(0)); b.put(UInt32(0)); b.put(UInt32(0))
        return b + data
    }
    private func read(_ id: [UInt8], _ at: Int64, _ n: Int) -> [UInt8] {
        var b = [UInt8](); b.put(UInt16(49)); b.append(0); b.append(0); b.put(UInt32(n)); b.put(UInt64(at)); b += id; b.put(UInt32(0)); b.put(UInt32(0)); b.put(UInt32(0)); b.put(UInt32(0))
        return b + [0]
    }
    private static let same = [UInt8](repeating: 0xFF, count: 16)
    private func close(_ id: [UInt8]) -> [UInt8] { var b = [UInt8](); b.put(UInt16(24)); b.put(UInt16(0)); b.put(UInt32(0)); return b + id }
    private func wait(_ g: DispatchGroup) throws { if g.wait(timeout: .now() + 90) == .timedOut { self.close(); throw FSError(ETIMEDOUT) } }
    static func error(_ s: UInt32) -> FSError {
        switch s {
        case full: return FSError(ENOSPC)
        case taken: return FSError(EEXIST)
        case 0xC000_0022: return FSError(EACCES)
        case 0xC000_00A2: return FSError(EROFS)
        case 0xC000_0033: return FSError(EINVAL)
        case 0xFFFF_FFFF: return FSError(ETIMEDOUT)
        default: return FSError(EIO)
        }
    }
    /// Хранит ли сервер служебные отметки мака внутри файла. Если нет, они лежат рядом, в «._имя».
    var keepsStreams: Bool {
        var b = [UInt8](); b.put(UInt16(41)); b.append(2); b.append(5); b.put(UInt32(512)); b.put(UInt16(0)); b.put(UInt16(0)); b.put(UInt32(0)); b.put(UInt32(0)); b.put(UInt32(0)); b += Smb.same + [0]
        let r = ask([(5, open("", access: 0x80, options: 1)), (16, b), (6, shut)])[1], at = Int(r.body.u16(2)) - 64
        return r.status == Smb.ok && at >= 8 && at + 4 <= r.body.count ? r.body.u32(at) & 0x40000 != 0 : true
    }

    /// Создаёт папки, уровень за уровнем.
    func makeDirs(_ levels: [[String]]) throws {
        for level in levels {
            for from in stride(from: 0, to: level.count, by: 200) {
                let g = DispatchGroup(), l = NSLock()
                var bad: UInt32 = 0
                for p in level[from..<min(level.count, from + 200)] {
                    g.enter(); g.enter()
                    send([(5, open(p, access: 0x12_0196, options: 1, make: true)), (6, shut)]) { k, r in if k == 0 && r.status != Smb.ok { l.lock(); bad = r.status; l.unlock() }; g.leave() }
                }
                try wait(g)
                if bad != 0 { throw Smb.error(bad) }
            }
        }
    }
    func setDates(_ dirs: [(String, Double, Double)]) throws {
        for from in stride(from: 0, to: dirs.count, by: 200) {
            let g = DispatchGroup()
            for (p, born, changed) in dirs[from..<min(dirs.count, from + 200)] {
                for _ in 0..<3 { g.enter() }
                send([(5, open(p, access: 0x180, options: 1)), (17, dates(born, changed, dir: true)), (6, shut)]) { _, _ in g.leave() }
            }
            try wait(g)
        }
    }
    /// Мелкие файлы целиком, каждый одной посылкой.
    func putSmall(_ files: [(wire: String, data: [UInt8], born: Double, changed: Double)]) throws {
        let g = DispatchGroup(), l = NSLock()
        var bad: UInt32 = 0
        for f in files {
            var parts: [(UInt16, [UInt8])] = [(5, open(f.wire, access: 0x12_0196, options: 0x40, make: true))]
            if !f.data.isEmpty { parts.append((9, write(Smb.same, 0, f.data))) }
            parts += [(17, dates(f.born, f.changed, dir: false)), (6, shut)]
            for _ in parts { g.enter() }
            let writes = !f.data.isEmpty, n = f.data.count
            send(parts) { k, r in
                // Даты принимают не все диски, это не ошибка; остальное — ошибка.
                let isDates = k == (writes ? 2 : 1)
                if !isDates && r.status != Smb.ok || (writes && k == 1 && r.status == Smb.ok && Int(r.body.u32(4)) != n) { l.lock(); if bad == 0 { bad = r.status == Smb.ok ? 1 : r.status }; l.unlock() }
                g.leave()
            }
        }
        try wait(g)
        if bad != 0 { throw Smb.error(bad) }
    }
    private func start(_ path: String, access: UInt32, make: Bool) throws -> [UInt8] {
        let r = ask([(5, open(path, access: access, options: 0x40, make: make))])[0]
        guard r.status == Smb.ok, r.body.count >= 80 else { throw Smb.error(r.status) }
        return Array(r.body[64..<80])
    }
    /// Большой файл: в пути держим до 64 кусков сразу.
    func putBig(_ f: Local, stopped: () -> Bool, moved: @escaping (Int) -> Void) throws {
        let fd = Darwin.open(f.path, O_RDONLY | O_NOFOLLOW)
        guard fd >= 0 else { throw FSError(errno) }
        defer { Darwin.close(fd) }
        let id = try start(f.wire, access: 0x12_0196, make: true), window = DispatchSemaphore(value: 64), g = DispatchGroup(), l = NSLock()
        var at: Int64 = 0, bad: UInt32 = 0, why: FSError?
        while true {
            if stopped() { why = FSError(ECANCELED); break }
            l.lock(); let failed = bad; l.unlock()
            if failed != 0 { break }
            var data = [UInt8](repeating: 0, count: Smb.piece)
            let n = data.withUnsafeMutableBytes { pread(fd, $0.baseAddress!, Smb.piece, off_t(at)) }
            if n < 0 { why = FSError(errno); break }
            if n == 0 { break }
            if n < data.count { data.removeLast(data.count - n) }
            if window.wait(timeout: .now() + 90) == .timedOut { self.close(); why = FSError(ETIMEDOUT); break }
            g.enter()
            send([(9, write(id, at, data))]) { _, r in
                if r.status != Smb.ok || Int(r.body.u32(4)) != n { l.lock(); if bad == 0 { bad = r.status == Smb.ok ? 1 : r.status }; l.unlock() } else { moved(n) }
                window.signal(); g.leave()
            }
            at += Int64(n)
        }
        try wait(g)
        let end = ask([(17, dates(f.born, f.changed, dir: false).withID(id)), (6, close(id))])
        if let why { throw why }
        if bad != 0 { throw Smb.error(bad) }
        if end[1].status != Smb.ok { throw Smb.error(end[1].status) }
        // Пока мы читали, файл мог вырасти или укоротиться: такая копия — ни то ни сё.
        if at != f.size { throw FSError(EBUSY) }
    }

    /// Мелкие файлы с диска, каждый одной посылкой. Ответ в том же порядке; nil — не прочитался.
    func getSmall(_ paths: [(String, Int64)]) throws -> [[UInt8]?] {
        let g = DispatchGroup(), l = NSLock()
        var out = [[UInt8]?](repeating: nil, count: paths.count)
        for (i, (p, size)) in paths.enumerated() {
            if size == 0 { out[i] = []; continue }
            for _ in 0..<3 { g.enter() }
            send([(5, open(p, access: 0x12_0089, options: 0x40)), (8, read(Smb.same, 0, Int(size))), (6, shut)]) { k, r in
                if k == 1, r.status == Smb.ok, let d = Smb.payload(r), d.count == Int(size) { l.lock(); out[i] = d; l.unlock() }
                g.leave()
            }
        }
        try wait(g)
        return out
    }
    private static func payload(_ r: Reply) -> [UInt8]? {
        guard r.body.count >= 16 else { return nil }
        let at = Int(r.body[2]) - 64, n = Int(r.body.u32(4))
        return at >= 16 && at + n <= r.body.count ? Array(r.body[at..<(at + n)]) : nil
    }
    func getBig(_ path: String, _ size: Int64, to fd: Int32, stopped: () -> Bool, moved: @escaping (Int) -> Void) throws {
        let id = try start(path, access: 0x12_0089, make: false), window = DispatchSemaphore(value: 64), g = DispatchGroup(), l = NSLock()
        var at: Int64 = 0, why: FSError?
        while at < size {
            if stopped() { l.lock(); why = FSError(ECANCELED); l.unlock(); break }
            l.lock(); let failed = why != nil; l.unlock()
            if failed { break }
            let n = Int(min(Int64(Smb.piece), size - at)), here = at
            if window.wait(timeout: .now() + 90) == .timedOut { self.close(); l.lock(); why = FSError(ETIMEDOUT); l.unlock(); break }
            g.enter()
            send([(8, read(id, here, n))]) { _, r in
                if r.status == Smb.ok, let d = Smb.payload(r), d.count == n {
                    let k = d.withUnsafeBytes { pwrite(fd, $0.baseAddress!, n, off_t(here)) }
                    if k == n { moved(n) } else { l.lock(); why = why ?? FSError(errno == 0 ? EIO : errno); l.unlock() }
                } else { l.lock(); why = why ?? (r.status == Smb.ok ? FSError(EIO) : Smb.error(r.status)); l.unlock() }
                window.signal(); g.leave()
            }
            at += Int64(n)
        }
        try wait(g)
        send([(6, close(id))]) { _, _ in }
        l.lock(); defer { l.unlock() }
        if let why { throw why }
    }

    // MARK: Ссылки

    /// На дисках без своих ссылок мак пишет их маленьким файлом особого вида. Пишем такой же.
    static func linkFile(_ target: String) -> [UInt8]? {
        let t = Array(target.utf8)
        guard t.count <= 1024 else { return nil }
        let sum = Insecure.MD5.hash(data: t).map { String(format: "%02x", $0) }.joined()
        var b = Array("XSym\n\(String(format: "%04d", t.count))\n\(sum)\n".utf8) + t
        if t.count < 1024 { b.append(10) }
        while b.count < 1067 { b.append(0x20) }
        return b
    }
    static func linkTarget(_ b: [UInt8]) -> String? {
        guard b.count == 1067, b.prefix(5).elementsEqual("XSym\n".utf8), let n = Int(String(decoding: b[5..<9], as: UTF8.self)), n <= 1024 else { return nil }
        let t = Array(b[43..<(43 + n)])
        return String(decoding: b[10..<42], as: UTF8.self) == Insecure.MD5.hash(data: t).map { String(format: "%02x", $0) }.joined() ? String(decoding: t, as: UTF8.self) : nil
    }
}
private extension Array where Element == UInt8 {
    /// Та же команда, но не «к только что открытому», а к названному файлу.
    func withID(_ id: [UInt8]) -> [UInt8] { var b = self; b.replaceSubrange(16..<32, with: id); return b }
}
