import Darwin
import Foundation

/// Удаляет насовсем и при этом рассказывает, сколько уже ушло, и останавливается по первому слову.
/// Папки разбирает в несколько рук: по сети на каждый файл уходит отдельный запрос, и по одному вышло бы долго.
public final class Eraser {
    private let lock = NSLock()
    private var files = 0, bytes: Int64 = 0, halted = false, path = ""
    public init() {}

    public func stop() { lock.lock(); halted = true; lock.unlock() }
    public var isStopped: Bool { lock.lock(); defer { lock.unlock() }; return halted }
    public func snapshot() -> (files: Int, bytes: Int64, path: String) { lock.lock(); defer { lock.unlock() }; return (files, bytes, path) }
    /// Сколько файлов всего. Папку может первой открыть и тот, кто считает, и тот, кто удаляет, поэтому помним большее по каждой.
    private var known = [String: Int](), sum = 0, counted = false, began = Date()
    private func see(_ dir: String, _ n: Int) { lock.lock(); let old = known[dir] ?? 0; if n > old { sum += n - old; known[dir] = n }; lock.unlock() }
    /// Всего файлов; nil — ещё не досчитали.
    public var total: Int? { lock.lock(); defer { lock.unlock() }; return counted ? max(sum, files) : nil }
    /// На что уходит время: для журнала, без имён.
    private var story = [String]()
    public var notes: [String] { lock.lock(); defer { lock.unlock() }; return story }
    public func note(_ s: String) { lock.lock(); story.append(String(format: "%.1f с: ", Date().timeIntervalSince(began)) + s); lock.unlock() } // не надпись

    /// Считает файлы, пока удаление уже идёт. Вызывать в стороне от главного потока.
    public func count(_ roots: [String]) {
        for root in roots where !isStopped {
            guard let st = info(root) else { continue }
            guard isDirectory(st) else { see(root, 1); continue }
            if root.hasPrefix("/Volumes/"), let at = Smb.place(root), let smb = Smb(host: at.host, share: at.share) {
                walk(at.inside, 12) { d in guard smb.isAlive, let l = smb.list(d) else { return [] }; self.see(d, l.filter { !$0.isDir }.count); return l.filter { $0.isDir && !$0.isLink }.map { d + "\\" + $0.name } }
                smb.close()
            } else {
                walk(root, 4) { d in guard let now = info(d), isDirectory(now), let l = try? listDirectory(d, bare: true) else { return [] }; self.see(d, l.filter { !$0.isDir || $0.isLink }.count); return l.filter { $0.isDir && !$0.isLink }.map { join(d, $0.name) } }
            }
        }
        lock.lock(); counted = !halted; lock.unlock()
    }
    private func walk(_ top: String, _ hands: Int, _ open: @escaping (String) -> [String]) {
        let gate = NSCondition()
        var stack = [top], busy = 0
        DispatchQueue.concurrentPerform(iterations: hands) { _ in
            while true {
                gate.lock()
                while stack.isEmpty && busy > 0 && !self.isStopped { _ = gate.wait(until: Date().addingTimeInterval(0.05)) }
                guard !self.isStopped, let d = stack.popLast() else { gate.broadcast(); gate.unlock(); return }
                busy += 1; gate.unlock()
                let more = open(d)
                gate.lock(); stack += more; busy -= 1; gate.broadcast(); gate.unlock()
            }
        }
    }

    /// Ушло мимо этого класса: в корзину целой папкой или руками Docker.
    public func add(files n: Int, bytes b: Int64) { lock.lock(); files += n; bytes += b; lock.unlock() }

    public static let stopped = tr("остановлено", "stopped")
    /// Для проверок: притормозить на каждом файле, как это делает сеть.
    public static var brake: UInt32 = 0

    private final class Dir {
        let path: String, up: Dir?
        /// Сколько ещё не кончено: она сама и её вложенные.
        var left = 1
        init(_ p: String, _ u: Dir?) { path = p; up = u }
    }

    /// nil — на этом месте пусто; иначе причина. Ссылки удаляет сами, туда, куда они ведут, не заходит.
    public func erase(_ root: String, workers: Int? = nil) -> String? {
        if let why = Guarded.why(root) { return why }
        guard let st = info(root) else { return nil }
        guard isDirectory(st) else { return isStopped ? Eraser.stopped : drop(root, Int64(st.st_size)) }
        if root.hasPrefix("/Volumes/") {
            if let done = eraseDirectly(root) { self.note("напрямую: " + (done.why ?? "готово") + ", файлов \(snapshot().files)"); return done.why } // не надпись
            // Дальше те же папки пойдут под другими именами: прежний счёт им не годится.
            lock.lock(); known = [:]; sum = files; lock.unlock()
            self.note("обычным путём, по одному") // не надпись
        }
        let gate = NSCondition()
        var stack = [Dir(root, nil)], busy = 0, trouble: String?
        func note(_ why: String?) { if let why { gate.lock(); if trouble == nil { trouble = why }; gate.unlock() } }
        DispatchQueue.concurrentPerform(iterations: workers ?? (root.hasPrefix("/Volumes/") ? 8 : 4)) { _ in
            while true {
                gate.lock()
                while stack.isEmpty && busy > 0 && !self.isStopped { _ = gate.wait(until: Date().addingTimeInterval(0.05)) }
                guard !self.isStopped, let d = stack.popLast() else { gate.broadcast(); gate.unlock(); return }
                busy += 1
                gate.unlock()

                var kids = [Dir]()
                // Пока мы шли сюда, папку могли подменить ссылкой: по ней не идём.
                if let now = info(d.path), isDirectory(now) {
                    var list = try? listDirectory(d.path, bare: true)
                    if list == nil { self.unlock(d.path); list = try? listDirectory(d.path, bare: true) }
                    if list == nil { note(tr("не открылась папка «\((d.path as NSString).lastPathComponent)»", "couldn't open the folder “\((d.path as NSString).lastPathComponent)”")) }
                    self.lock.lock(); self.path = d.path; self.lock.unlock()
                    self.see(d.path, (list ?? []).filter { !$0.isDir || $0.isLink }.count)
                    for e in list ?? [] {
                        if self.isStopped { break }
                        let p = join(d.path, e.name)
                        if e.isDir && !e.isLink { kids.append(Dir(p, d)) } else { note(self.drop(p, e.size)) }
                    }
                } else if info(d.path) != nil { note(self.drop(d.path, 0)) }

                gate.lock()
                if self.isStopped { busy -= 1; gate.broadcast(); gate.unlock(); return }
                d.left += kids.count - 1
                stack += kids.reversed()
                var end: Dir? = d.left == 0 ? d : nil
                gate.broadcast()
                gate.unlock()
                // Опустела папка — убираем её, а за ней, может быть, и те, в которых она лежала.
                while let x = end {
                    note(self.leave(x.path))
                    gate.lock()
                    end = nil
                    if let u = x.up { u.left -= 1; if u.left == 0 { end = u } }
                    gate.unlock()
                }
                gate.lock(); busy -= 1; gate.broadcast(); gate.unlock()
            }
        }
        if info(root) == nil { return nil }
        return isStopped ? Eraser.stopped : trouble ?? tr("место сразу заняли снова", "something took its place right away")
    }

    /// Сетевой диск: удаляем мимо системы, сотнями за раз. nil — так нельзя или не вышло, тогда остаток уберёт обычный путь.
    private func eraseDirectly(_ root: String) -> (why: String?, Void)? {
        guard let at = Smb.place(root) else { note("напрямую нельзя: диск не сетевой, вход не гостевой или необычное имя"); return nil } // не надпись
        guard let smb = Smb(host: at.host, share: at.share) else { note("напрямую нельзя: роутер или мак не пустил"); return nil } // не надпись
        defer { smb.close() }
        // Прежде чем удалять, убеждаемся, что это та самая папка: у системы и у нас один и тот же номер на диске.
        // Роутер номеров не даёт — сверяем содержимое.
        guard let st = info(root) else { return nil }
        if smb.number(at.inside) != UInt64(st.st_ino) {
            func plain(_ l: [String]) -> Set<String> { Set(l.filter { !$0.hasPrefix("._") && $0.unicodeScalars.allSatisfy { !(0xE000...0xF8FF).contains($0.value) && !":\\*?\"<>|".unicodeScalars.contains($0) } }.map(\.precomposedStringWithCanonicalMapping)) }
            guard let seen = try? listDirectory(root, bare: true).map(\.name), let real = smb.list(at.inside)?.map(\.name), !plain(seen).isEmpty, plain(seen) == plain(real) else { note("напрямую нельзя: не уверен, что это та же папка"); return nil } // не надпись
        }
        // Роутер отвечает «удалено» чуть раньше, чем удалит, и папка в этот миг ещё не пуста. Поэтому проходим, пока не станет чисто.
        for pass in 0..<6 {
            if pass > 0 { usleep([60_000, 200_000, 500_000, 1_000_000, 2_000_000][pass - 1]) }
            if isStopped { return (Eraser.stopped, ()) }
            guard smb.isAlive else { return nil }
            let stuck = sweep(smb, at.inside, root, first: pass == 0)
            // Пусто, а сама папка «уже удаляется»: её на несколько секунд придержал мак. Исчезнет без нас.
            let now = smb.look(at.inside)
            if now == Smb.noFile || now == Smb.noPath || (now == Smb.leaving && pass > 1) {
                // Спутник папки со служебными отметками мака без неё не нужен.
                var side = at.inside.components(separatedBy: "\\"); side[side.count - 1] = "._" + side[side.count - 1]
                _ = smb.remove([side.joined(separator: "\\")], dirs: false)
                return (nil, ())
            }
            // Что-то не далось и во второй раз — это уже не задержка: пусть разберётся обычный путь, он назовёт причину.
            note("проход \(pass + 1), файлов \(snapshot().files), не далось \(stuck)") // не надпись
            if stuck > 0 && pass > 0 { break }
        }
        return isStopped ? (Eraser.stopped, ()) : nil
    }
    private func sweep(_ smb: Smb, _ top: String, _ shown: String, first: Bool) -> Int {
        let gate = NSCondition()
        var stack = [Dir(top, nil)], busy = 0, stuck = 0
        DispatchQueue.concurrentPerform(iterations: 24) { _ in
            while true {
                gate.lock()
                while stack.isEmpty && busy > 0 && !self.isStopped && smb.isAlive { _ = gate.wait(until: Date().addingTimeInterval(0.05)) }
                guard !self.isStopped, smb.isAlive, let d = stack.popLast() else { gate.broadcast(); gate.unlock(); return }
                busy += 1
                gate.unlock()

                let list = smb.list(d.path) ?? []
                self.see(d.path, list.filter { !$0.isDir }.count)
                let name = { (i: Smb.Item) in d.path + "\\" + i.name }
                self.lock.lock(); self.path = shown + d.path.dropFirst(top.count).replacingOccurrences(of: "\\", with: "/"); self.lock.unlock()
                let files = list.filter { !$0.isDir }
                for from in stride(from: 0, to: files.count, by: 128) where !self.isStopped {
                    let part = Array(files[from..<min(files.count, from + 128)])
                    let count = { (i: Int) in if first { self.add(files: 1, bytes: part[i].size) } }
                    let bad = smb.remove(part.map(name), dirs: false, each: count)
                    if !bad.isEmpty {
                        let again = bad.map { name(part[$0]) }
                        smb.unlock(again)
                        let still = smb.remove(again, dirs: false) { count(bad[$0]) }
                        gate.lock(); stuck += still.count; gate.unlock()
                    }
                }
                // Ссылку на папку удаляем саму, внутрь не идём.
                let links = list.filter { $0.isDir && $0.isLink }
                if !links.isEmpty && !self.isStopped { _ = smb.remove(links.map(name), dirs: true) }
                let kids = list.filter { $0.isDir && !$0.isLink }.map { Dir(name($0), d) }

                gate.lock()
                if self.isStopped { busy -= 1; gate.broadcast(); gate.unlock(); return }
                d.left += kids.count - 1
                stack += kids.reversed()
                var end: Dir? = d.left == 0 ? d : nil
                gate.broadcast()
                gate.unlock()
                while let x = end {
                    _ = smb.remove([x.path], dirs: true)
                    gate.lock()
                    end = nil
                    if let u = x.up { u.left -= 1; if u.left == 0 { end = u } }
                    gate.unlock()
                }
                gate.lock(); busy -= 1; gate.broadcast(); gate.unlock()
            }
        }
        return stuck
    }

    private func drop(_ p: String, _ size: Int64) -> String? {
        if Eraser.brake > 0 { usleep(Eraser.brake) }
        if unlink(p) != 0, errno != ENOENT {
            let first = errno
            if first == EPERM || first == EACCES { unlock((p as NSString).deletingLastPathComponent); unlock(p) }
            if unlink(p) != 0, errno != ENOENT { return "«\((p as NSString).lastPathComponent)»: \(FSError(errno).text)" }
        }
        lock.lock(); files += 1; bytes += size; lock.unlock()
        return nil
    }
    private func leave(_ p: String) -> String? {
        if rmdir(p) == 0 || errno == ENOENT || errno == ENOTDIR { return nil }
        if errno == EPERM || errno == EACCES { unlock((p as NSString).deletingLastPathComponent); unlock(p); if rmdir(p) == 0 || errno == ENOENT { return nil } }
        // Не пусто — значит, что-то внутри не удалилось, и причина уже записана.
        return errno == ENOTEMPTY || errno == EEXIST ? nil : "«\((p as NSString).lastPathComponent)»: \(FSError(errno).text)"
    }
    /// Замок «только чтение» и отметка «не изменять» стоят на своих же файлах, и снять их вправе хозяин.
    private func unlock(_ p: String) {
        guard let st = info(p), st.st_mode & S_IFMT != S_IFLNK else { return }
        lchflags(p, 0)
        chmod(p, st.st_mode | S_IRUSR | S_IWUSR | (isDirectory(st) ? S_IXUSR : 0))
    }
}

/// Корзина Windows прячет имена: лежат `$R…`, а как это звалось, записано рядом в `$I…`.
public enum WindowsBin {
    public static func name(_ d: Data) -> (name: String, size: Int64)? {
        guard d.count > 28 else { return nil }
        func int<T: FixedWidthInteger>(_ at: Int, _ t: T.Type) -> T { d.withUnsafeBytes { T(littleEndian: $0.loadUnaligned(fromByteOffset: at, as: T.self)) } }
        let kind = int(0, Int64.self), size = int(8, Int64.self), from = kind == 2 ? 28 : 24
        guard kind == 1 || kind == 2 else { return nil }
        var text = [UInt16](), at = from
        while at + 1 < d.count, text.count < 2048 { let c = int(at, UInt16.self); if c == 0 { break }; text.append(c); at += 2 }
        let path = String(decoding: text, as: UTF16.self)
        guard let last = path.split(separator: "\\").last else { return nil }
        return (String(last), max(0, size))
    }
    /// Что лежит в корзине, от большого к малому. Записи бывают и в самой папке, и на уровень глубже.
    static func inside(_ bin: String) -> [(name: String, size: Int64)] {
        var out = [(name: String, size: Int64)](), left = 400
        func look(_ dir: String, _ deep: Bool) {
            for e in (try? listDirectory(dir, bare: true)) ?? [] where left > 0 {
                if e.isDir { if deep && e.name.hasPrefix("S-") { look(join(dir, e.name), false) }; continue }
                guard e.name.hasPrefix("$I"), e.size < 5000 else { continue }
                left -= 1
                if let d = FileManager.default.contents(atPath: join(dir, e.name)), let n = name(d) { out.append(n) }
            }
        }
        look(bin, true)
        return out.sorted { $0.size > $1.size }
    }
}
