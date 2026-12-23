import Darwin
import Foundation

/// Копирование целой папки на сетевой диск или с него мимо системы. Не подходит — отвечает false, и копируем обычным путём.
extension CopyJob {
    func copyDirect(_ from: String, _ to: String) throws -> Bool {
        let up = Smb.place(to), down = Smb.place(from)
        if let at = up, down == nil {
            guard let smb = Smb(host: at.host, share: at.share) else { return false }
            defer { smb.close() }
            try send(from, to, at.inside, smb)
            return true
        }
        if let at = down, up == nil {
            guard let smb = Smb(host: at.host, share: at.share) else { return false }
            defer { smb.close() }
            return try fetch(at.inside, to, smb)
        }
        // Копия внутри самого сетевого диска: через мак, но теми же пачками. Не влезает на мак — обычным путём.
        if up != nil, down != nil, let m = measureDirect(from), let room = capacity(NSTemporaryDirectory()), room.free > m.bytes + 2_000_000_000 {
            grow(files: m.files, bytes: m.bytes)
            let via = NSTemporaryDirectory() + "shmyg-via-" + UUID().uuidString
            defer { _ = Eraser().erase(via) }
            guard try copyDirect(from, via) else { return false }
            return try copyDirect(via, to)
        }
        return false
    }

    /// Раздаёт порции нескольким рукам; первая ошибка останавливает всех.
    private func share<T>(_ list: [T], by size: Int, hands: Int, _ work: @escaping (ArraySlice<T>) throws -> Void) throws {
        let l = NSLock()
        var at = 0, why: Error?
        DispatchQueue.concurrentPerform(iterations: max(1, min(hands, (list.count + size - 1) / size))) { _ in
            while true {
                l.lock()
                guard why == nil, at < list.count, !self.isCancelled else { l.unlock(); return }
                let part = list[at..<min(list.count, at + size)]
                at += size; l.unlock()
                do { try work(part) } catch { l.lock(); why = why ?? error; l.unlock() }
            }
        }
        if isCancelled { throw FSError(ECANCELED) }
        if let why { throw why }
    }

    // MARK: На диск

    /// Отметки, которые терять нельзя. Остальное мак пишет сам для себя, и второй файл рядом с каждым ради этого не нужен.
    private static let idle: Set<String> = ["com.apple.provenance", "com.apple.lastuseddate#PS", "com.apple.macl"]
    private func marked(_ p: String) -> Bool {
        let n = listxattr(p, nil, 0, XATTR_NOFOLLOW)
        guard n > 0 else { return false }
        var b = [CChar](repeating: 0, count: n)
        guard listxattr(p, &b, n, XATTR_NOFOLLOW) > 0 else { return false }
        return b.split(separator: 0).contains { !CopyJob.idle.contains(String(decoding: $0.map { UInt8(bitPattern: $0) }, as: UTF8.self)) }
    }

    private func send(_ from: String, _ to: String, _ wire: String, _ smb: Smb) throws {
        var levels = [[String]](), folders = [(String, Double, Double)](), files = [Smb.Local](), links = [(String, [UInt8], Double)](), late = [(String, String)]()
        var expected = [String: [String: Int64]]()
        let side = NSTemporaryDirectory() + "shmyg-side-" + UUID().uuidString, streams = smb.keepsStreams
        defer { try? FileManager.default.removeItem(atPath: side) }
        var sides = 0
        func born(_ s: stat) -> Double { Double(s.st_birthtimespec.tv_sec) }
        func changed(_ s: stat) -> Double { Double(s.st_mtimespec.tv_sec) + Double(s.st_mtimespec.tv_nsec) / 1e9 }
        func split(_ w: String) -> (String, String) { guard let i = w.lastIndex(of: "\\") else { return ("", w) }; return (String(w[..<i]), String(w[w.index(after: i)...])) }
        /// Отметки файла: на диске без них — спутником «._имя», как делает мак.
        func marks(_ p: String, _ w: String, _ mac: String) throws {
            guard marked(p) else { return }
            if streams { late.append((p, mac)); return }
            if sides == 0 { try FileManager.default.createDirectory(atPath: side, withIntermediateDirectories: true) }
            sides += 1
            let t = side + "/\(sides)"
            guard copyfile(p, t, nil, copyfile_flags_t(1 << 22 | 1 << 2 | 1 << 18)) == 0, let s = info(t) else { return }
            let (dir, name) = split(w)
            files.append(Smb.Local(path: t, wire: Smb.join(dir, "._" + name), size: s.st_size, changed: changed(s), born: born(s), side: true))
        }
        func walk(_ p: String, _ w: String, _ mac: String, _ depth: Int) throws {
            if isCancelled { throw FSError(ECANCELED) }
            guard let s = info(p) else { throw FSError(errno) }
            let (dir, name) = split(w)
            switch s.st_mode & S_IFMT {
            case S_IFDIR:
                while levels.count <= depth { levels.append([]) }
                levels[depth].append(w); folders.append((w, born(s), changed(s))); expected[w] = [:]
                try marks(p, w, mac)
                for e in try listDirectory(p, bare: true) { try walk(ShmygCore.join(p, e.name), w + "\\" + Smb.wireName(e.name), ShmygCore.join(mac, e.name), depth + 1) }
            case S_IFREG:
                files.append(Smb.Local(path: p, wire: w, size: s.st_size, changed: changed(s), born: born(s), side: false))
                expected[dir]?[name] = s.st_size
                try marks(p, w, mac)
            case S_IFLNK:
                guard let t = try? FileManager.default.destinationOfSymbolicLink(atPath: p), let b = Smb.linkFile(t) else { throw FSError(ENOTSUP) }
                links.append((w, b, changed(s))); expected[dir]?[name] = 1067
            default: throw FSError(ENOTSUP)
            }
        }
        try walk(from, wire, to, 0)
        try smb.makeDirs(levels)

        let small = files.filter { $0.size <= Int64(Smb.piece) }, big = files.filter { $0.size > Int64(Smb.piece) }
        try share(small, by: 64, hands: 6) { part in
            var batch = [(wire: String, data: [UInt8], born: Double, changed: Double)]()
            for f in part {
                let fd = open(f.path, O_RDONLY | O_NOFOLLOW)
                guard fd >= 0 else { throw FSError(errno) }
                defer { Darwin.close(fd) }
                // Читаем на байт больше: так видно, что файл за это время не вырос.
                var d = [UInt8](repeating: 0, count: Int(f.size) + 1)
                let n = d.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress!, $0.count) }
                guard n >= 0 else { throw FSError(errno) }
                guard n == Int(f.size) else { throw FSError(EBUSY) }
                d.removeLast()
                batch.append((f.wire, d, f.born, f.changed))
            }
            try smb.putSmall(batch)
            self.advance(files: part.filter { !$0.side }.count, bytes: part.reduce(0) { $0 + ($1.side ? 0 : $1.size) }, (part.last!.path as NSString).lastPathComponent)
        }
        try share(links, by: 64, hands: 2) { part in
            try smb.putSmall(part.map { ($0.0, $0.1, $0.2, $0.2) })
            self.advance(files: part.count, bytes: 0, "")
        }
        try share(big, by: 1, hands: 4) { part in
            let f = part.first!, name = (f.path as NSString).lastPathComponent
            try smb.putBig(f, stopped: { self.isCancelled }) { n in self.advance(files: 0, bytes: f.side ? 0 : Int64(n), name) }
            if !f.side { self.advance(files: 1, bytes: 0, name) }
        }
        // Сверяем с тем, что лежит на диске на самом деле: все ли на месте и того ли размера.
        try share(Array(expected.keys), by: 1, hands: 12) { part in
            let dir = part.first!, want = expected[dir]!
            for attempt in 0..<4 {
                if attempt > 0 { usleep(300_000) }
                guard let have = smb.list(dir) else { continue }
                let sizes = Dictionary(have.filter { !$0.isDir }.map { ($0.name, $0.size) }, uniquingKeysWith: { a, _ in a })
                if want.allSatisfy({ sizes[$0.key] == $0.value }) { return }
            }
            throw FSError(EIO)
        }
        try smb.setDates(folders.reversed())
        // Мак узнаёт о новой папке не сразу, а дальше её переименует он.
        for _ in 0..<60 where info(to) == nil { usleep(50_000) }
        for (p, mac) in late { _ = copyfile(p, mac, nil, copyfile_flags_t(1 << 2 | 1 << 18)) }
        verified = true
    }

    // MARK: С диска

    private func fetch(_ wire: String, _ to: String, _ smb: Smb) throws -> Bool {
        struct Far { let wire: String, path: String, size: Int64, born: Double, changed: Double, side: String?, sideSize: Int64 }
        let (dirName, own) = wire.lastIndex(of: "\\").map { (String(wire[..<$0]), String(wire[wire.index(after: $0)...])) } ?? ("", wire)
        guard let around = smb.list(dirName), let top = around.first(where: { $0.name == own }), !top.isLink else { return false }
        final class Found { var folders = [(String, Smb.Item, String?)](), files = [Far](), odd = false }
        let found = Found(), gate = NSCondition()
        func take(_ list: [Smb.Item], _ dir: String, _ path: String) -> [(String, String)] {
            let names = Set(list.map(\.name)), sides = Dictionary(list.filter { !$0.isDir && $0.name.hasPrefix("._") && names.contains(String($0.name.dropFirst(2))) }.map { (String($0.name.dropFirst(2)), $0.size) }, uniquingKeysWith: { a, _ in a })
            var next = [(String, String)](), got = [Far](), dirs = [(String, Smb.Item, String?)](), strange = false
            for i in list {
                let w = Smb.join(dir, i.name), p = ShmygCore.join(path, Smb.plainName(i.name))
                if i.isLink { strange = true; continue }
                if i.name.hasPrefix("._"), sides[String(i.name.dropFirst(2))] != nil { continue }
                let s = sides[i.name].map { _ in Smb.join(dir, "._" + i.name) }
                if i.isDir { next.append((w, p)); dirs.append((p, i, s)) } else { got.append(Far(wire: w, path: p, size: i.size, born: i.born, changed: i.changed, side: s, sideSize: sides[i.name] ?? 0)) }
            }
            gate.lock(); found.files += got; found.folders += dirs; if strange { found.odd = true }; gate.unlock()
            return next
        }
        let mate = around.first { $0.name == "._" + own }
        if top.isDir {
            found.folders.append((to, top, mate.map { Smb.join(dirName, $0.name) }))
            var stack = [(wire, to)], busy = 0, lost = false
            DispatchQueue.concurrentPerform(iterations: 12) { _ in
                while true {
                    gate.lock()
                    while stack.isEmpty && busy > 0 && !self.isCancelled { _ = gate.wait(until: Date().addingTimeInterval(0.05)) }
                    guard !self.isCancelled, let (w, p) = stack.popLast() else { gate.broadcast(); gate.unlock(); return }
                    busy += 1; gate.unlock()
                    let l = smb.list(w), next = l.map { take($0, w, p) } ?? []
                    gate.lock(); if l == nil { lost = true }; stack += next; busy -= 1; gate.broadcast(); gate.unlock()
                }
            }
            if isCancelled { throw FSError(ECANCELED) }
            if lost { throw FSError(EIO) }
        } else {
            found.files.append(Far(wire: wire, path: to, size: top.size, born: top.born, changed: top.changed, side: mate.map { Smb.join(dirName, $0.name) }, sideSize: mate?.size ?? 0))
        }
        // Есть ссылки, которые диск хранит по-своему: пусть их разберёт сам мак.
        if found.odd { return false }
        let folders = found.folders, files = found.files

        for (p, _, _) in folders.sorted(by: { $0.0.count < $1.0.count }) where mkdir(p, 0o755) != 0 { throw FSError(errno) }
        func finish(_ p: String, _ born: Double, _ changed: Double) {
            var list = attrlist(); list.bitmapcount = 5; list.commonattr = 0x200 | 0x400
            var t = [timespec(tv_sec: Int(born), tv_nsec: 0), timespec(tv_sec: Int(changed), tv_nsec: Int((changed - floor(changed)) * 1e9))]
            if born > 0 && changed > 0 { setattrlist(p, &list, &t, MemoryLayout<timespec>.stride * 2, UInt32(FSOPT_NOFOLLOW)) }
        }
        func unpack(_ d: [UInt8], _ p: String) {
            let t = NSTemporaryDirectory() + "shmyg-side-" + UUID().uuidString
            guard FileManager.default.createFile(atPath: t, contents: Data(d)) else { return }
            _ = copyfile(t, p, nil, copyfile_flags_t(1 << 23 | 1 << 2)); unlink(t)
        }
        let small = files.filter { $0.size <= Int64(Smb.piece) }, big = files.filter { $0.size > Int64(Smb.piece) }
        try share(small, by: 64, hands: 6) { part in
            let got = try smb.getSmall(part.map { ($0.wire, $0.size) })
            for (f, d) in zip(part, got) {
                guard let d else { throw FSError(EIO) }
                if let t = Smb.linkTarget(d) { if symlink(t, f.path) != 0 { throw FSError(errno) }; continue }
                let fd = open(f.path, O_CREAT | O_EXCL | O_WRONLY, 0o755)
                guard fd >= 0 else { throw FSError(errno) }
                let n = d.withUnsafeBytes { $0.count == 0 ? 0 : Darwin.write(fd, $0.baseAddress!, $0.count) }, why = errno
                Darwin.close(fd)
                guard n == d.count else { throw FSError(why == 0 ? EIO : why) }
            }
            self.advance(files: part.count, bytes: part.reduce(0) { $0 + $1.size }, (part.last!.path as NSString).lastPathComponent)
        }
        try share(big, by: 1, hands: 4) { part in
            let f = part.first!, name = (f.path as NSString).lastPathComponent, fd = open(f.path, O_CREAT | O_EXCL | O_WRONLY, 0o755)
            guard fd >= 0 else { throw FSError(errno) }
            defer { Darwin.close(fd) }
            try smb.getBig(f.wire, f.size, to: fd, stopped: { self.isCancelled }) { n in self.advance(files: 0, bytes: Int64(n), name) }
            self.advance(files: 1, bytes: 0, name)
        }
        // Служебные отметки из спутников возвращаем самим файлам, даты ставим последними.
        let mates = files.compactMap { f in f.side.map { ($0, f.sideSize, f.path) } } + folders.compactMap { p, _, s in s.map { ($0, Int64(-1), p) } }
        try share(mates.filter { $0.1 >= 0 && $0.1 <= Int64(Smb.piece) }, by: 64, hands: 4) { part in
            for (m, d) in zip(part, try smb.getSmall(part.map { ($0.0, $0.1) })) { if let d { unpack(d, m.2) } }
        }
        for f in files where info(f.path).map({ $0.st_mode & S_IFMT == S_IFREG && $0.st_size != f.size }) ?? true { throw FSError(EIO) }
        for f in files { finish(f.path, f.born, f.changed) }
        for (p, i, _) in folders.reversed() { finish(p, i.born, i.changed) }
        verified = true
        return true
    }

    /// Сколько всего на сетевом диске: обычным путём одно это заняло бы минуты.
    func measureDirect(_ path: String) -> (bytes: Int64, files: Int)? {
        guard let at = Smb.place(path), let smb = Smb(host: at.host, share: at.share) else { return nil }
        defer { smb.close() }
        guard let first = smb.list(at.inside) else { return nil }
        let gate = NSCondition()
        var stack = [String](), busy = 0, bytes: Int64 = 0, files = 0
        func add(_ l: [Smb.Item], _ d: String) { for i in l { if i.isDir { if !i.isLink { stack.append(d + "\\" + i.name) } } else if !i.name.hasPrefix("._") { files += 1; bytes += i.size } } }
        add(first, at.inside)
        DispatchQueue.concurrentPerform(iterations: 12) { _ in
            while true {
                gate.lock()
                while stack.isEmpty && busy > 0 && !self.isCancelled { _ = gate.wait(until: Date().addingTimeInterval(0.05)) }
                guard !self.isCancelled, let d = stack.popLast() else { gate.broadcast(); gate.unlock(); return }
                busy += 1; gate.unlock()
                let l = smb.list(d) ?? []
                gate.lock(); add(l, d); busy -= 1; gate.broadcast(); gate.unlock()
            }
        }
        return (bytes, files)
    }
}
