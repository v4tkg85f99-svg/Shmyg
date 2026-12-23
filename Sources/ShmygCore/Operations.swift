import Darwin
import Foundation

public enum Conflict { case replace, keepBoth, skip, cancel }

public struct Moved {
    public let from: String
    public let to: String
    public init(from: String, to: String) { self.from = from; self.to = to }
}

func info(_ path: String) -> stat? {
    var st = stat()
    return lstat(path, &st) == 0 ? st : nil
}

func sameItem(_ a: String, _ b: String) -> Bool {
    guard let x = info(a), let y = info(b) else { return false }
    return x.st_dev == y.st_dev && x.st_ino == y.st_ino
}

func isDirectory(_ st: stat) -> Bool { st.st_mode & S_IFMT == S_IFDIR }

/// Переименование, которое никогда не затирает существующий файл.
public func renameExclusive(_ from: String, _ to: String) -> Int32 {
    if renamex_np(from, to, 4) == 0 { return 0 }
    let code = errno
    guard code == ENOTSUP || code == EINVAL || code == ENOSYS else { return code }
    if info(to) != nil { return EEXIST }
    guard errno == ENOENT else { return errno }
    return rename(from, to) == 0 ? 0 : errno
}

public func renameItem(_ path: String, to newName: String) throws -> String {
    guard !newName.isEmpty, newName != ".", newName != "..", !newName.contains("/") else { throw FSError(EINVAL) }
    if Guarded.why(path) != nil { throw FSError(EPERM) }
    let target = join((path as NSString).deletingLastPathComponent, newName)
    if target.utf8.elementsEqual(path.utf8) { return path }
    // Меняется только регистр букв: на диске мака это тот же самый файл.
    let code = sameItem(path, target) ? (rename(path, target) == 0 ? 0 : errno) : renameExclusive(path, target)
    if code != 0 { throw FSError(code) }
    return target
}

public func freeName(_ dir: String, _ name: String, isDir: Bool, copy: Bool = false) -> String {
    let ns = name as NSString
    let ext = isDir ? "" : ns.pathExtension
    let base = ext.isEmpty ? name : ns.deletingPathExtension
    let tail = ext.isEmpty ? "" : "." + ext
    if copy, info(join(dir, base + tr(" — копия", " copy") + tail)) == nil { return base + tr(" — копия", " copy") + tail }
    var i = 2
    while true {
        let candidate = (copy ? base + tr(" — копия", " copy") : base) + " (\(i))" + tail
        if info(join(dir, candidate)) == nil { return candidate }
        i += 1
    }
}

public func createItem(in dir: String, folder: Bool, name: String) throws -> String {
    let chosen = info(join(dir, name)) == nil ? name : freeName(dir, name, isDir: folder)
    let path = join(dir, chosen)
    if folder {
        if mkdir(path, 0o755) != 0 { throw FSError(errno) }
    } else {
        let fd = open(path, O_CREAT | O_EXCL | O_WRONLY, 0o644)
        if fd < 0 { throw FSError(errno) }
        close(fd)
    }
    return path
}

public func measure(_ path: String, cancelled: () -> Bool = { false }) -> (bytes: Int64, files: Int, folders: Int) {
    guard let st = info(path) else { return (0, 0, 0) }
    if !isDirectory(st) { return (st.st_size, 1, 0) }
    var bytes: Int64 = 0, files = 0, folders = 0
    var stack = [path]
    while let dir = stack.popLast(), !cancelled() {
        for e in (try? listDirectory(dir)) ?? [] {
            if e.isDir && !e.isLink { folders += 1; stack.append(join(dir, e.name)) } else { files += 1; bytes += e.size }
        }
    }
    return (bytes, files, folders)
}

/// В корзину. Что корзина не приняла (так бывает на сетевых дисках), возвращается отдельно:
/// навсегда такое удаляют только после явного согласия.
public func moveToTrash(_ paths: [String]) -> (moved: [Moved], refused: [String]) {
    var moved = [Moved](), refused = [String]()
    for p in paths {
        if Guarded.why(p) != nil { refused.append(p); continue }
        var result: NSURL?
        do {
            try FileManager.default.trashItem(at: URL(fileURLWithPath: p), resultingItemURL: &result)
            if let to = result?.path { moved.append(Moved(from: p, to: to)) }
        } catch { refused.append(p) }
    }
    return (moved, refused)
}

public final class CopyJob {
    public struct Outcome {
        public var moved = [Moved]()
        public var created = [String]()
        public var errors = [String]()
        public var cancelled = false
    }

    private let lock = NSLock()
    private var stop = false
    public var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return stop }
    public func cancel() { lock.lock(); stop = true; lock.unlock() }

    public var progress: (_ done: Int64, _ total: Int64, _ name: String) -> Void = { _, _, _ in }
    /// Второе значение — можно ли заменить: папки целиком не заменяем никогда.
    public var ask: (_ name: String, _ canReplace: Bool) -> (Conflict, forAll: Bool) = { _, _ in (.skip, false) }

    private var done: Int64 = 0, total: Int64 = 0, current = "", fileBytes: Int64 = 0, filesDone = 0, filesTotal = 0
    /// Копия уже сверена с тем, что лежит на диске.
    public internal(set) var verified = false
    /// Доля сделанного. Каждый файл сам по себе стоит времени, даже крошечный, поэтому считаем и байты, и штуки.
    public var part: Double? { lock.lock(); defer { lock.unlock() }; let all = Double(total) + Double(filesTotal) * 50_000; return all > 0 ? min(1, (Double(done) + Double(filesDone) * 50_000) / all) : nil }
    public var files: (done: Int, total: Int) { lock.lock(); defer { lock.unlock() }; return (filesDone, filesTotal) }
    func grow(files n: Int, bytes b: Int64) { lock.lock(); filesTotal += n; total += b; lock.unlock() }
    func advance(files n: Int, bytes b: Int64, _ name: String) {
        lock.lock(); filesDone += n; done += b; let d = done, t = total; lock.unlock()
        progress(d, t, name)
    }
    private var remembered: Conflict?
    /// Для проверок: вести себя так, будто источник на другом диске.
    var forceCopy = false

    public init() {}

    public func run(_ sources: [String], into dest: String, move: Bool) -> Outcome {
        var out = Outcome()
        guard let destInfo = { () -> stat? in var s = stat(); return stat(dest, &s) == 0 ? s : nil }() else {
            out.errors.append("\(dest): \(FSError(errno).text)")
            return out
        }
        func renames(_ st: stat) -> Bool { move && st.st_dev == destInfo.st_dev && !forceCopy }
        for s in sources { if let st = info(s), !renames(st) { let m = s.hasPrefix("/Volumes/") ? measureDirect(s) : nil, n = m.map { ($0.bytes, $0.files) } ?? { let x = measure(s, cancelled: { self.isCancelled }); return (x.bytes, x.files) }(); lock.lock(); total += n.0; filesTotal += n.1; lock.unlock() } }

        for source in sources {
            if isCancelled { break }
            let name = (source as NSString).lastPathComponent
            if move, let why = Guarded.why(source) { out.errors.append(tr("«\(name)» на месте. \(why)", "“\(name)” stays in place. \(why)")); continue }
            do {
                guard let st = info(source) else { throw FSError(errno) }
                let dir = isDirectory(st)
                if dir, let a = real(source), let b = real(dest), b == a || b.hasPrefix(a + "/") {
                    out.errors.append(tr("«\(name)»: папку нельзя положить в саму себя", "“\(name)”: a folder can't be put inside itself"))
                    continue
                }
                var target = join(dest, name)
                var replace = false
                if let existing = info(target) {
                    if sameItem(source, target) {
                        if move { continue }
                        target = join(dest, freeName(dest, name, isDir: dir, copy: true))
                    } else {
                        let can = !dir && !isDirectory(existing)
                        var choice = remembered
                        if choice == nil || (choice == .replace && !can) {
                            let answer = ask(name, can)
                            choice = answer.0
                            if answer.forAll { remembered = answer.0 }
                        }
                        switch choice! {
                        case .cancel: cancel(); continue
                        case .skip: continue
                        case .keepBoth: target = join(dest, freeName(dest, name, isDir: dir))
                        case .replace:
                            if !can { continue }
                            replace = true
                        }
                    }
                }
                if renames(st) {
                    do {
                        try place(source, target, replace)
                        out.moved.append(Moved(from: source, to: target))
                        continue
                    } catch let e as FSError where e.code == EXDEV {}
                }
                // Копия растёт под временным именем и встаёт на место только целиком.
                let part = join(dest, ".shmyg-\(UUID().uuidString.prefix(8)).part")
                do {
                    verified = false
                    if try !copyDirect(source, part) { try copyTree(source, part) }
                    if isCancelled { throw FSError(ECANCELED) }
                    if move && !verified && !matches(source, part) { throw FSError(EIO) }
                    try place(part, target, replace)
                } catch {
                    _ = Eraser().erase(part)
                    throw error
                }
                if move {
                    do {
                        if let why = Eraser().erase(source) { throw NSError(domain: why, code: 1) }
                        out.moved.append(Moved(from: source, to: target))
                    } catch {
                        out.created.append(target)
                        out.errors.append(tr("«\(name)»: скопировано, но исходник удалить не вышло", "“\(name)”: copied, but the original couldn't be deleted"))
                    }
                } else { out.created.append(target) }
            } catch let e as FSError {
                if e.code == ECANCELED { break }
                out.errors.append("«\(name)»: \(e.itemText)")
            } catch { out.errors.append("«\(name)»: \(error.localizedDescription)") }
        }
        out.cancelled = isCancelled
        return out
    }

    private func real(_ p: String) -> String? {
        guard let r = realpath(p, nil) else { return nil }
        defer { free(r) }
        return String(cString: r)
    }

    private func place(_ from: String, _ to: String, _ replace: Bool) throws {
        guard replace else {
            let code = renameExclusive(from, to)
            if code != 0 { throw FSError(code) }
            return
        }
        // Старый файл уходит в корзину, а где её нет — ждёт рядом, пока новый не встанет.
        let trash = moveToTrash([to])
        var aside: String
        if let m = trash.moved.first { aside = m.to } else {
            aside = to + ".shmyg-old-\(UUID().uuidString.prefix(8))"
            let code = renameExclusive(to, aside)
            if code != 0 { throw FSError(code) }
        }
        let code = renameExclusive(from, to)
        if code != 0 {
            _ = renameExclusive(aside, to)
            throw FSError(code)
        }
        if trash.moved.isEmpty { unlink(aside) }
    }

    /// Всё из источника есть в копии. Лишнее не мешает: сетевой диск заводит служебные «._» файлы.
    private func matches(_ a: String, _ b: String) -> Bool {
        guard let x = info(a), let y = info(b) else { return false }
        guard isDirectory(x) else { return x.st_mode & S_IFMT == y.st_mode & S_IFMT && x.st_size == y.st_size }
        guard isDirectory(y), let l = try? listDirectory(a), let r = try? listDirectory(b) else { return false }
        let byName = Dictionary(r.map { ($0.name, $0) }, uniquingKeysWith: { p, _ in p })
        for e in l {
            guard let o = byName[e.name], o.isLink == e.isLink, o.isDir == e.isDir else { return false }
            if e.isDir && !e.isLink {
                if !matches(join(a, e.name), join(b, e.name)) { return false }
            } else if !e.isLink && o.size != e.size { return false }
        }
        return true
    }

    private func copyTree(_ from: String, _ to: String) throws {
        if isCancelled { throw FSError(ECANCELED) }
        guard let st = info(from) else { throw FSError(errno) }
        if isDirectory(st) {
            if mkdir(to, 0o700) != 0 { throw FSError(errno) }
            for e in try listDirectory(from) { try copyTree(join(from, e.name), join(to, e.name)) }
            // Даты и права папки; сетевой диск принимает не все, это не ошибка.
            _ = copyfile(from, to, nil, copyfile_flags_t(1 | 2 | 4))
            return
        }
        let kind = st.st_mode & S_IFMT
        guard kind == S_IFREG || kind == S_IFLNK else { throw FSError(ENOTSUP) }
        current = (from as NSString).lastPathComponent
        fileBytes = 0
        progress(done, total, current)
        var code = copyFile(from, to, 1 << 24)
        if code == ENOTSUP || code == EPERM || code == EINVAL || code == ENOATTR {
            unlink(to)
            code = copyFile(from, to, 8 | 1 << 17 | 1 << 18)
            if code == 0 { _ = copyfile(from, to, nil, copyfile_flags_t(2 | 1 << 18)) }
        }
        if code != 0 { throw FSError(isCancelled ? ECANCELED : code) }
        fileBytes = 0
        advance(files: 1, bytes: st.st_size, current)
    }

    private func copyFile(_ from: String, _ to: String, _ flags: UInt32) -> Int32 {
        let state = copyfile_state_alloc()
        defer { copyfile_state_free(state) }
        let callback: @convention(c) (Int32, Int32, copyfile_state_t?, UnsafePointer<CChar>?, UnsafePointer<CChar>?, UnsafeMutableRawPointer?) -> Int32 = { what, stage, state, _, _, ctx in
            let job = Unmanaged<CopyJob>.fromOpaque(ctx!).takeUnretainedValue()
            if job.isCancelled { return 2 }
            if what == 4 && stage == 4, let state {
                var bytes: off_t = 0
                copyfile_state_get(state, 8, &bytes)
                job.progress(job.done + bytes, job.total, job.current)
            }
            return stage == 3 ? 2 : 0
        }
        copyfile_state_set(state, 6, unsafeBitCast(callback, to: UnsafeRawPointer.self))
        copyfile_state_set(state, 7, Unmanaged.passUnretained(self).toOpaque())
        return copyfile(from, to, state, copyfile_flags_t(flags)) == 0 ? 0 : (errno == 0 ? EIO : errno)
    }

    public static func forChecks(forceCopy: Bool) -> CopyJob { let j = CopyJob(); j.forceCopy = forceCopy; return j }
}
