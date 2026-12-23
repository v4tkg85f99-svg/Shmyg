import Darwin
import Foundation

public struct Entry: Equatable {
    /// Имя, а в результатах поиска — путь относительно папки поиска.
    public var name: String
    public var isDir: Bool
    public var isLink: Bool
    public var isHidden: Bool
    public var size: Int64
    public var mtime: Double
    /// Готовый ключ сортировки: нижний регистр, «ё» рядом с «е».
    public var key: [UInt8]
    /// Только для «Уборки»: сколько занято на диске, когда появился здесь, сколько у файла имён.
    public var disk: Int64 = 0
    public var born = 0.0
    public var links: UInt32 = 1
    /// Сколько освободится, если убрать именно этот файл: общее с клонами место не освободится.
    public var own: Int64 = 0
    public var inode: UInt64 = 0

    public init(name: String, isDir: Bool, isLink: Bool, isHidden: Bool, size: Int64, mtime: Double, key: [UInt8], disk: Int64 = 0, born: Double = 0, links: UInt32 = 1) {
        self.name = name; self.isDir = isDir; self.isLink = isLink; self.isHidden = isHidden; self.size = size; self.mtime = mtime; self.key = key; self.disk = disk; self.born = born; self.links = links
    }

    public var ext: String { isDir && !isPackage ? "" : Entry.ext(of: name) }
    public var isPackage: Bool { isDir && Entry.packages.contains(Entry.ext(of: name)) }
    /// Папка, в которую заходят (а не программа, которую запускают).
    public var isFolder: Bool { isDir && !isPackage }

    static let packages: Set<String> = [
        "app", "bundle", "framework", "rtfd", "xcodeproj", "photoslibrary", "pages", "key", "numbers", "prefpane", "plugin", "kext",
    ]

    static func ext(of name: String) -> String {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return "" }
        let e = name[name.index(after: dot)...]
        return e.contains("/") ? "" : e.lowercased()
    }
}

public struct FSError: Error {
    public let code: Int32
    public init(_ code: Int32) { self.code = code }
    public var denied: Bool { code == EACCES || code == EPERM }
    /// То же, но про файл, с которым что-то делали, а не про открытую папку.
    public var itemText: String { code == ENOENT ? tr("на прежнем месте уже нет, обнови папку", "it is no longer there, refresh the folder") : text }
    public var text: String {
        switch code {
        case EACCES, EPERM: return tr("Нет доступа", "No access")
        case ENOENT: return tr("Такой папки нет", "No such folder")
        case ENOTDIR: return tr("Это не папка", "This isn't a folder")
        case ENOSPC: return tr("На диске кончилось место", "The disk is full")
        case EROFS: return tr("Диск доступен только для чтения", "The disk is read-only")
        case EEXIST: return tr("Такое имя уже занято", "This name is already taken")
        case ETIMEDOUT, EHOSTDOWN, ENETDOWN, ENOTCONN, EHOSTUNREACH: return tr("Сетевой диск не отвечает", "The network disk doesn't answer")
        default: return String(cString: strerror(code))
        }
    }
}

public func join(_ dir: String, _ name: String) -> String {
    dir.hasSuffix("/") ? dir + name : dir + "/" + name
}

public func sortKey(_ s: String) -> [UInt8] {
    var ascii = true
    var out = [UInt8]()
    out.reserveCapacity(s.utf8.count)
    for b in s.utf8 {
        if b >= 0x80 { ascii = false; break }
        out.append(b >= 65 && b <= 90 ? b + 32 : b)
    }
    if ascii { return out }
    let folded = s.precomposedStringWithCanonicalMapping.lowercased().replacingOccurrences(of: "ё", with: "е") // не надпись
    return Array(folded.utf8)
}

/// «файл2» раньше «файл10».
public func naturalCompare(_ a: [UInt8], _ b: [UInt8]) -> Int {
    a.withUnsafeBufferPointer { a in
        b.withUnsafeBufferPointer { b in
            var i = 0, j = 0
            let n = a.count, m = b.count
            func digit(_ x: UInt8) -> Bool { x >= 48 && x <= 57 }
            while i < n && j < m {
                if digit(a[i]) && digit(b[j]) {
                    while i < n && a[i] == 48 { i += 1 }
                    while j < m && b[j] == 48 { j += 1 }
                    let si = i, sj = j
                    while i < n && digit(a[i]) { i += 1 }
                    while j < m && digit(b[j]) { j += 1 }
                    if i - si != j - sj { return (i - si) - (j - sj) }
                    for k in 0..<(i - si) where a[si + k] != b[sj + k] {
                        return Int(a[si + k]) - Int(b[sj + k])
                    }
                } else {
                    if a[i] != b[j] { return Int(a[i]) - Int(b[j]) }
                    i += 1; j += 1
                }
            }
            return (n - i) - (m - j)
        }
    }
}

public func contains(_ hay: [UInt8], _ needle: [UInt8]) -> Bool {
    if needle.isEmpty { return true }
    return hay.withUnsafeBytes { h in
        needle.withUnsafeBytes { n in memmem(h.baseAddress!, h.count, n.baseAddress!, n.count) != nil }
    }
}

private let layoutPairs: [(Character, Character)] = Array(zip("qwertyuiop[]asdfghjkl;'zxcvbnm,.`", "йцукенгшщзхъфывапролджэячсмитьбюё")) // не надпись
private let layoutMap = Dictionary(layoutPairs.flatMap { [($0.0, $0.1), ($0.1, $0.0)] }, uniquingKeysWith: { a, _ in a })

/// То же, набранное в другой раскладке: «ghjtrns» ↔ «проекты».
public func swapLayout(_ s: String) -> String { String(s.lowercased().map { layoutMap[$0] ?? $0 }) }

/// Насколько папка подходит под набранные буквы; nil — не подходит.
public func fuzzy(_ hay: [UInt8], _ needle: [UInt8]) -> Int? {
    if needle.isEmpty { return 0 }
    if hay == needle { return 1000 }
    if hay.starts(with: needle) { return 800 - min(hay.count - needle.count, 100) }
    if contains(hay, needle) { return 600 - min(hay.count, 100) }
    var i = 0, gaps = 0
    for b in hay { if i < needle.count && b == needle[i] { i += 1 } else if i > 0 && i < needle.count { gaps += 1 } }
    return i == needle.count ? 300 - min(gaps * 10, 250) : nil
}

/// Вся папка одним проходом: getattrlistbulk отдаёт имена вместе с размерами и датами,
/// без отдельного запроса на каждый файл. На сетевом диске это главное.
/// bare — без ключа сортировки: для подсчёта он не нужен.
public func listDirectory(_ path: String, full: Bool = false, bare: Bool = false) throws -> [Entry] {
    let fd = open(path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
    guard fd >= 0 else { throw FSError(errno) }
    defer { close(fd) }

    let cName: UInt32 = 0x1, cType: UInt32 = 0x8, cMtime: UInt32 = 0x400
    let cFlags: UInt32 = 0x40000, cError: UInt32 = 0x2000_0000, cReturned: UInt32 = 0x8000_0000
    let fLength: UInt32 = 0x200
    var list = attrlist()
    list.bitmapcount = 5
    let cBorn: UInt32 = 0x200, cChanged: UInt32 = 0x800, cInode: UInt32 = 0x200_0000, fLinks: UInt32 = 0x1, fDisk: UInt32 = 0x4
    list.commonattr = cReturned | cName | cError | cType | cMtime | cFlags | (full ? cBorn | cChanged | cInode : 0)
    list.fileattr = fLength | (full ? fLinks | fDisk : 0)
    if full { list.forkattr = 0x8 }
    let options: UInt64 = full ? 0x20 : 0

    let size = 256 * 1024
    let buf = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 16)
    defer { buf.deallocate() }
    var out = [Entry]()

    while true {
        let count = getattrlistbulk(fd, &list, buf, size, options)
        if count < 0 {
            if errno == EINTR { continue }
            throw FSError(errno)
        }
        if count == 0 { break }
        var rec = UnsafeRawPointer(buf)
        for _ in 0..<count {
            let length = Int(rec.loadUnaligned(as: UInt32.self))
            defer { rec += length }
            var p = rec + 4
            let common = p.loadUnaligned(as: UInt32.self)
            let file = p.loadUnaligned(fromByteOffset: 12, as: UInt32.self), fork = p.loadUnaligned(fromByteOffset: 16, as: UInt32.self)
            p += 20
            if common & cError != 0 { p += 4 }
            guard common & cName != 0 else { continue }
            let nameOffset = Int(p.loadUnaligned(as: Int32.self))
            let name = String(cString: (p + nameOffset).assumingMemoryBound(to: CChar.self))
            p += 8
            var type: UInt32 = 1
            if common & cType != 0 { type = p.loadUnaligned(as: UInt32.self); p += 4 }
            var born = 0.0
            if common & cBorn != 0 { born = Double(p.loadUnaligned(as: Int64.self)); p += 16 }
            var mtime = 0.0
            if common & cMtime != 0 {
                mtime = Double(p.loadUnaligned(as: Int64.self))
                p += 16
            }
            // У файлов из архива дата бывает древней. Когда он попал на этот диск, честно говорит только дата перемены записи о нём.
            if common & cChanged != 0 { born = max(born, Double(p.loadUnaligned(as: Int64.self))); p += 16 }
            var flags: UInt32 = 0
            if common & cFlags != 0 { flags = p.loadUnaligned(as: UInt32.self); p += 4 }
            var inode: UInt64 = 0
            if common & cInode != 0 { inode = p.loadUnaligned(as: UInt64.self); p += 8 }
            var links: UInt32 = 1, disk: Int64 = 0
            if file & fLinks != 0 { links = p.loadUnaligned(as: UInt32.self); p += 4 }
            if file & fDisk != 0 { disk = p.loadUnaligned(as: Int64.self); p += 8 }
            var bytes: Int64 = 0
            if file & fLength != 0 { bytes = p.loadUnaligned(as: Int64.self); p += 8 }
            // Диск не умеет клонов — своё у файла всё.
            let own = full && fork & 0x8 != 0 ? p.loadUnaligned(as: Int64.self) : disk

            var isDir = type == 2
            let isLink = type == 5
            if isLink {
                var st = stat()
                if stat(join(path, name), &st) == 0 { isDir = st.st_mode & S_IFMT == S_IFDIR }
            }
            var made = Entry(name: name, isDir: isDir, isLink: isLink,
                             isHidden: name.hasPrefix(".") || flags & 0x8000 != 0,
                             size: bytes, mtime: mtime, key: full || bare ? [] : sortKey(name), disk: disk, born: born, links: links)
            made.own = own; made.inode = inode
            out.append(made)
        }
    }
    return out
}

public enum SortField: String { case name, date, type, size }

public func sortEntries(_ e: [Entry], by field: SortField, ascending: Bool) -> [Entry] {
    let exts = field == .type ? e.map { $0.ext } : []
    let folders = e.map { $0.isFolder }
    let order = e.indices.sorted { x, y in
        if folders[x] != folders[y] { return folders[x] }
        let a = e[x], b = e[y]
        var c = 0
        switch field {
        case .name: break
        case .date: c = a.mtime < b.mtime ? -1 : a.mtime > b.mtime ? 1 : 0
        case .size: c = a.size < b.size ? -1 : a.size > b.size ? 1 : 0
        case .type: c = exts[x] < exts[y] ? -1 : exts[x] > exts[y] ? 1 : 0
        }
        if c == 0 {
            c = naturalCompare(a.key, b.key)
            if field != .name { return c == 0 ? x < y : c < 0 }
        }
        if c == 0 { return x < y }
        return ascending ? c < 0 : c > 0
    }
    return order.map { e[$0] }
}

public struct Volume: Equatable {
    public let path: String
    public let name: String
    public let isNetwork: Bool
    /// Адрес для повторного подключения, без пароля.
    public let address: String?
}

/// Список дисков из ядра, без обращения к самим дискам: зависший сетевой не задержит.
public func volumes() -> [Volume] {
    // Картинки для описания: чужому незачем знать, какие диски подключены.
    if CommandLine.arguments.contains("--demo") { return allVolumes().filter { $0.path == "/" } }
    return allVolumes()
}
private func allVolumes() -> [Volume] {
    var ptr: UnsafeMutablePointer<statfs>?
    let n = getmntinfo_r_np(&ptr, MNT_NOWAIT)
    guard n > 0, let ptr else { return [] }
    defer { free(ptr) }
    var out = [Volume]()
    for i in 0..<Int(n) {
        var fs = ptr[i]
        let path = withUnsafePointer(to: &fs.f_mntonname) { String(cString: UnsafeRawPointer($0).assumingMemoryBound(to: CChar.self)) }
        let from = withUnsafePointer(to: &fs.f_mntfromname) { String(cString: UnsafeRawPointer($0).assumingMemoryBound(to: CChar.self)) }
        let type = withUnsafePointer(to: &fs.f_fstypename) { String(cString: UnsafeRawPointer($0).assumingMemoryBound(to: CChar.self)) }
        guard path == "/" || (path.hasPrefix("/Volumes/") && fs.f_flags & 0x0010_0000 == 0) else { continue }
        var address: String?
        if type == "smbfs", from.hasPrefix("//") {
            var rest = String(from.dropFirst(2))
            if let at = rest.firstIndex(of: "@") {
                let user = rest[..<at].split(separator: ":", omittingEmptySubsequences: false)[0]
                rest = user + "@" + rest[rest.index(after: at)...]
            }
            address = "smb://" + rest
        }
        out.append(Volume(path: path, name: path == "/" ? tr("Диск мака", "Mac Disk") : (path as NSString).lastPathComponent,
                          isNetwork: fs.f_flags & 0x1000 == 0, address: address))
    }
    return out
}

public func capacity(_ path: String) -> (free: Int64, total: Int64)? {
    var fs = statfs()
    guard statfs(path, &fs) == 0, fs.f_blocks > 0 else { return nil }
    return (Int64(fs.f_bavail) * Int64(fs.f_bsize), Int64(fs.f_blocks) * Int64(fs.f_bsize))
}

public func freeSpace(_ path: String) -> Int64? {
    var fs = statfs()
    guard statfs(path, &fs) == 0 else { return nil }
    return Int64(fs.f_bavail) * Int64(fs.f_bsize)
}

public func formatSize(_ n: Int64) -> String {
    if n < 1024 { return tr("\(n) Б", "\(n) B") }
    var v = Double(n), i = -1
    while v >= 1024 && i < 3 { v /= 1024; i += 1 }
    let unit = [tr("КБ", "KB"), tr("МБ", "MB"), tr("ГБ", "GB"), tr("ТБ", "TB")][i]
    return (v < 10 ? String(format: "%.1f", v).replacingOccurrences(of: ".", with: Tongue.isRussian ? "," : ".") : String(Int(v.rounded()))) + " " + unit
}
