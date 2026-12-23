import CryptoKit
import Darwin
import dnssd
import Foundation

/// Мак спрашивает человека, пускать ли программу в домашнюю сеть. Пока он думает, программе стоит сказать, чего она ждёт.
public enum LocalNetwork {
    public static var waiting: () -> Void = {}
    /// Видно ли диск напрямую: для отчёта о доступах.
    public static func reaches(_ path: String) -> Bool { Smb.place(path + "/x").flatMap { Smb(host: $0.host, share: $0.share) }.map { $0.close(); return true } ?? false }
}

/// Для проверок: разбор адреса диска и вход, без сети.
public enum SmbCheck {
    public static func address(_ from: String) -> [String]? { Smb.split(from).map { [$0.host, $0.share, $0.inside] } }
    public static func md4(_ s: String) -> String { Ntlm.md4(Array(s.utf8)).map { String(format: "%02x", $0) }.joined() }
}

/// Разговор с сетевым диском напрямую, мимо системы.
/// Мак удаляет по сети файл за файлом: несколько запросов на каждый и ожидание после каждого. Здесь «открой и удали при закрытии»
/// уходит одной посылкой, а посылок в пути сразу сотни, поэтому задержка Wi-Fi платится один раз на всех.
/// Входит только гостем, как обычно и подключают диск на роутере. Не вышло — вызывающий удаляет обычным путём.
final class Smb {
    struct Item { let name: String, isDir: Bool, isLink: Bool, size: Int64, born: Double, changed: Double }
    struct Reply { let status: UInt32, body: [UInt8] }
    static let ok: UInt32 = 0, noFile: UInt32 = 0xC000_0034, noPath: UInt32 = 0xC000_003A, noMore: UInt32 = 0x8000_0006, pending: UInt32 = 0x103, needMore: UInt32 = 0xC000_0016
    /// Уже удаляется, но кто-то его ещё держит: исчезнет сам, как только отпустят.
    static let leaving: UInt32 = 0xC000_0056

    private let fd: Int32
    private var session: UInt64 = 0, tree: UInt32 = 0
    private let state = NSCondition(), writing = NSLock()
    private var nextID: UInt64 = 0, credits = 1, dead = false
    private var waiting = [UInt64: (Reply) -> Void]()
    /// Каким куском сервер согласен отдавать списки.
    private var chunk: UInt32 = 65_536

    init?(host: String, share: String, port: UInt16 = 445) {
        guard let s = Smb.dial(host, port) else { return nil }
        fd = s
        Thread { [weak self] in while let me = self, me.receive() {} }.start()
        guard greet(), enter(), mount("\\\\\(host)\\\(share)") else { close(); return nil }
    }
    deinit { Darwin.close(fd) }
    func close() { shutdown(fd, SHUT_RDWR); fail() }
    var isAlive: Bool { state.lock(); defer { state.unlock() }; return !dead }

    // MARK: Провод

    /// Мак не пускает программу в домашнюю сеть, пока человек не разрешит, и до ответа отвечает «нет дороги».
    /// Диск при этом подключён, значит, дорога есть: ждём ответа. Отказали — больше в этот запуск не спрашиваем.
    private static let gate = NSLock()
    private static var refused = false
    private static func dial(_ name: String, _ port: UInt16) -> Int32? {
        gate.lock(); let no = refused; gate.unlock()
        if no { return nil }
        let host = resolve(name), end = Date().addingTimeInterval(25)
        var told = false
        while true {
            if let s = connect(to: host, port) { return s }
            guard errno == EHOSTUNREACH || errno == EPERM || errno == ENETUNREACH else { return nil }
            if Date() > end { gate.lock(); refused = true; gate.unlock(); return nil }
            if !told { told = true; LocalNetwork.waiting() }
            usleep(500_000)
        }
    }
    /// «Keenetic._smb._tcp.local» — так зовёт роутер боковая панель Finder. Превращаем в обычное имя.
    static func resolve(_ host: String) -> String {
        guard let r = host.range(of: "._smb._tcp") else { return host }
        final class Box { var host: String? }
        let box = Box()
        var ref: DNSServiceRef?
        let e = DNSServiceResolve(&ref, 0, 0, String(host[..<r.lowerBound]), "_smb._tcp", "local", { _, _, _, code, _, target, _, _, _, ctx in
            if code == 0, let target, let ctx { Unmanaged<Box>.fromOpaque(ctx).takeUnretainedValue().host = String(cString: target) }
        }, Unmanaged.passUnretained(box).toOpaque())
        guard e == 0, let ref else { return host }
        defer { DNSServiceRefDeallocate(ref) }
        var p = pollfd(fd: DNSServiceRefSockFD(ref), events: Int16(POLLIN), revents: 0)
        if poll(&p, 1, 3000) > 0 { DNSServiceProcessResult(ref) }
        return box.host ?? host
    }
    private static func connect(to host: String, _ port: UInt16) -> Int32? {
        var hints = addrinfo(), list: UnsafeMutablePointer<addrinfo>?
        hints.ai_socktype = SOCK_STREAM
        guard getaddrinfo(host, String(port), &hints, &list) == 0 else { errno = ENOENT; return nil }
        var why: Int32 = 0
        defer { freeaddrinfo(list) }
        var a = list
        while let i = a {
            let s = socket(i.pointee.ai_family, SOCK_STREAM, IPPROTO_TCP)
            if s >= 0 {
                var on: Int32 = 1, wait: Int32 = 4, t = timeval(tv_sec: 25, tv_usec: 0)
                setsockopt(s, IPPROTO_TCP, TCP_NODELAY, &on, 4); setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &on, 4)
                setsockopt(s, IPPROTO_TCP, TCP_CONNECTIONTIMEOUT, &wait, 4)
                setsockopt(s, SOL_SOCKET, SO_SNDTIMEO, &t, socklen_t(MemoryLayout<timeval>.size))
                if Darwin.connect(s, i.pointee.ai_addr, i.pointee.ai_addrlen) == 0 { return s }
                why = errno
                Darwin.close(s)
            }
            a = i.pointee.ai_next
        }
        errno = why
        return nil
    }
    private func read(_ n: Int) -> [UInt8]? {
        var b = [UInt8](repeating: 0, count: n), at = 0
        while at < n { let k = b.withUnsafeMutableBytes { recv(fd, $0.baseAddress! + at, n - at, 0) }; if k <= 0 { return nil }; at += k }
        return b
    }
    /// Один ответ; в нём может быть несколько сцепленных.
    private func receive() -> Bool {
        guard let h = read(4), h[0] == 0, case let n = Int(h[1]) << 16 | Int(h[2]) << 8 | Int(h[3]), n >= 64, n < 16_000_000, let b = read(n) else { fail(); return false }
        var at = 0
        while at + 64 <= n, b[at] == 0xFE, b[at + 1] == 0x53 {
            let step = Int(b.u32(at + 20)), end = step == 0 ? n : min(n, at + step), status = b.u32(at + 8), id = b.u64(at + 24)
            state.lock()
            credits += Int(b.u16(at + 14))
            if session == 0 { session = b.u64(at + 40) }
            if b.u16(at + 12) == 3 { tree = b.u32(at + 36) }
            // «Подожди» — ещё не ответ.
            let f = status == Smb.pending ? nil : waiting.removeValue(forKey: id)
            state.broadcast()
            state.unlock()
            f?(Reply(status: status, body: Array(b[(at + 64)..<end])))
            if step == 0 { break }
            at += step
        }
        return true
    }
    private func fail() {
        state.lock(); dead = true
        let all = waiting; waiting = [:]
        state.broadcast(); state.unlock()
        all.values.forEach { $0(Reply(status: 0xFFFF_FFFF, body: [])) }
    }

    /// Отправляет команды одной посылкой: вторая и дальше работают с тем, что открыла первая.
    func send(_ parts: [(UInt16, [UInt8])], _ done: @escaping (Int, Reply) -> Void) {
        writing.lock()
        state.lock()
        while credits < parts.count && !dead { if !state.wait(until: Date().addingTimeInterval(30)) { dead = true } }
        if dead { state.unlock(); writing.unlock(); for i in parts.indices { done(i, Reply(status: 0xFFFF_FFFF, body: [])) }; return }
        var out = [UInt8](), from = nextID
        nextID += UInt64(parts.count); credits -= parts.count
        for (i, (command, body)) in parts.enumerated() {
            let id = from; from += 1
            waiting[id] = { done(i, $0) }
            var m: [UInt8] = [0xFE, 0x53, 0x4D, 0x42]
            m.put(UInt16(64)); m.put(UInt16(command == 0 ? 0 : 1)); m.put(UInt32(0)); m.put(command); m.put(UInt16(256))
            m.put(UInt32(i > 0 ? 4 : 0)); m.put(UInt32(0)); m.put(id); m.put(UInt32(0)); m.put(tree); m.put(session)
            m += [UInt8](repeating: 0, count: 16); m += body
            if i < parts.count - 1 { while m.count % 8 != 0 { m.append(0) }; m.set(UInt32(m.count), at: 20) }
            out += m
        }
        state.unlock()
        let n = out.count, wire = [0, UInt8(n >> 16 & 255), UInt8(n >> 8 & 255), UInt8(n & 255)] + out
        var at = 0
        while at < wire.count { let k = wire.withUnsafeBytes { Darwin.send(fd, $0.baseAddress! + at, wire.count - at, 0) }; if k <= 0 { break }; at += k }
        writing.unlock()
        if at < wire.count { fail() }
    }
    func ask(_ parts: [(UInt16, [UInt8])]) -> [Reply] {
        let g = DispatchGroup(), l = NSLock()
        var out = [Reply](repeating: Reply(status: 0xFFFF_FFFF, body: []), count: parts.count)
        parts.forEach { _ in g.enter() }
        send(parts) { i, r in l.lock(); out[i] = r; l.unlock(); g.leave() }
        if g.wait(timeout: .now() + 40) == .timedOut { close() }
        l.lock(); defer { l.unlock() }
        return out
    }

    // MARK: Вход

    private func greet() -> Bool {
        var b = [UInt8](); b.put(UInt16(36)); b.put(UInt16(2)); b.put(UInt16(1)); b.put(UInt16(0)); b.put(UInt32(0))
        b += (0..<16).map { _ in UInt8.random(in: 0...255) }; b.put(UInt64(0)); b.put(UInt16(0x0202)); b.put(UInt16(0x0210))
        let r = ask([(0, b)])[0]
        guard r.status == Smb.ok, r.body.count >= 64 else { return false }
        // Подпись обязательна — гостю её ставить нечем.
        if r.body.u16(2) & 2 != 0 { return false }
        chunk = min(65_536, max(4096, r.body.u32(28)))
        return true
    }
    private func enter() -> Bool {
        func setup(_ token: [UInt8]) -> Reply {
            var b = [UInt8](); b.put(UInt16(25)); b.append(0); b.append(1); b.put(UInt32(0)); b.put(UInt32(0)); b.put(UInt16(88)); b.put(UInt16(token.count)); b.put(UInt64(0))
            return ask([(1, b + token)])[0]
        }
        let first = setup(Ntlm.wrap(Ntlm.hello, first: true))
        guard first.status == Smb.needMore, let answer = Ntlm.answer(first.body, user: "GUEST", password: "") else { return false }
        let second = setup(Ntlm.wrap(answer, first: false))
        // Подписи сервер не требует (проверено в greet), а помечает ли он гостя гостем, зависит от роутера.
        return second.status == Smb.ok
    }
    private func mount(_ path: String) -> Bool {
        let p = path.wide
        var b = [UInt8](); b.put(UInt16(9)); b.put(UInt16(0)); b.put(UInt16(72)); b.put(UInt16(p.count))
        return ask([(3, b + p)])[0].status == Smb.ok
    }

    // MARK: Дело

    func open(_ path: String, access: UInt32, options: UInt32, make: Bool = false) -> [UInt8] {
        let n = path.wide
        var b = [UInt8](); b.put(UInt16(57)); b.append(0); b.append(0); b.put(UInt32(2)); b.put(UInt64(0)); b.put(UInt64(0))
        b.put(access); b.put(UInt32(0)); b.put(UInt32(7)); b.put(UInt32(make ? 2 : 1)); b.put(options); b.put(UInt16(120)); b.put(UInt16(n.count)); b.put(UInt32(0)); b.put(UInt32(0))
        return b + (n.isEmpty ? [0] : n)
    }
    private var last: [UInt8] { [UInt8](repeating: 0xFF, count: 16) }
    var shut: [UInt8] { var b = [UInt8](); b.put(UInt16(24)); b.put(UInt16(0)); b.put(UInt32(0)); return b + last }
    private func query(_ id: [UInt8]) -> [UInt8] {
        let star = "*".wide
        var b = [UInt8](); b.put(UInt16(33)); b.append(1); b.append(0); b.put(UInt32(0)); b += id; b.put(UInt16(96)); b.put(UInt16(star.count)); b.put(chunk)
        return b + star
    }

    /// Есть ли что-то по этому пути. nil — сервер не ответил внятно.
    func exists(_ path: String) -> Bool? {
        let s = look(path)
        return s == Smb.ok || s == Smb.leaving ? true : s == Smb.noFile || s == Smb.noPath ? false : nil
    }
    func look(_ path: String) -> UInt32 { ask([(5, open(path, access: 0x80, options: 0x20_0000)), (6, shut)])[0].status }
    /// Номер файла на диске: мак показывает его же, и по нему видно, что речь об одном и том же.
    func number(_ path: String) -> UInt64? {
        var b = [UInt8](); b.put(UInt16(41)); b.append(1); b.append(6); b.put(UInt32(8)); b.put(UInt16(0)); b.put(UInt16(0)); b.put(UInt32(0)); b.put(UInt32(0)); b.put(UInt32(0)); b += last + [0]
        let r = ask([(5, open(path, access: 0x80, options: 0x20_0000)), (16, b), (6, shut)])[1]
        guard r.status == Smb.ok, r.body.u32(4) == 8, case let at = Int(r.body.u16(2)) - 64, at >= 8, at + 8 <= r.body.count else { return nil }
        let n = r.body.u64(at)
        return n == 0 || n == .max ? nil : n
    }
    private static func time(_ t: UInt64) -> Double { t == 0 ? 0 : Double(t) / 1e7 - 11_644_473_600 }
    /// Всё содержимое папки; nil — не вышло.
    func list(_ path: String) -> [Item]? {
        var out = [Item]()
        let first = ask([(5, open(path, access: 0x81, options: 0x20_0001)), (14, query(last))])
        guard first[0].status == Smb.ok, first[0].body.count >= 80 else { return nil }
        let id = Array(first[0].body[64..<80])
        var r = first[1], good = true
        while true {
            if r.status == Smb.noMore { break }
            guard r.status == Smb.ok, r.body.count >= 8 else { good = false; break }
            let from = Int(r.body.u16(2)) - 64, len = Int(r.body.u32(4))
            guard from >= 0, from + len <= r.body.count else { good = false; break }
            var at = from
            while at + 64 <= from + len {
                let step = Int(r.body.u32(at)), n = Int(r.body.u32(at + 60)), a = r.body.u32(at + 56)
                guard at + 64 + n <= from + len else { good = false; break }
                let name = String(decoding: stride(from: at + 64, to: at + 64 + n, by: 2).map { r.body.u16($0) }, as: UTF16.self)
                if name != "." && name != ".." { out.append(Item(name: name, isDir: a & 0x10 != 0, isLink: a & 0x400 != 0, size: Int64(bitPattern: r.body.u64(at + 40)), born: Smb.time(r.body.u64(at + 8)), changed: Smb.time(r.body.u64(at + 24)))) }
                if step == 0 { break }
                at += step
            }
            if !good { break }
            r = ask([(14, query(id))])[0]
        }
        var b = [UInt8](); b.put(UInt16(24)); b.put(UInt16(0)); b.put(UInt32(0))
        send([(6, b + id)]) { _, _ in }
        return good ? out : nil
    }
    /// Снимает отметку «только чтение»: с ней Windows и роутеры удалять не дают.
    func unlock(_ paths: [String]) {
        let g = DispatchGroup()
        var info = [UInt8](repeating: 0, count: 32); info.put(UInt32(0x20)); info.put(UInt32(0)) // «архивный»: «обычный» Keenetic пропускает мимо ушей
       
        var b = [UInt8](); b.put(UInt16(33)); b.append(1); b.append(4); b.put(UInt32(40)); b.put(UInt16(96)); b.put(UInt16(0)); b.put(UInt32(0)); b += last + info
        for p in paths { for _ in 0..<3 { g.enter() }; send([(5, open(p, access: 0x180, options: 0x20_0000)), (17, b), (6, shut)]) { _, _ in g.leave() } }
        if g.wait(timeout: .now() + 60) == .timedOut { close() }
    }
    /// Удаляет сразу много: посылки уходят одна за другой, ответы собираются потом. В ответе — кто не удалился.
    func remove(_ paths: [String], dirs: Bool, each: @escaping (Int) -> Void = { _ in }) -> [Int] {
        let g = DispatchGroup(), l = NSLock()
        var bad = [Int]()
        for (i, p) in paths.enumerated() {
            g.enter(); g.enter()
            // DELETE | READ_ATTRIBUTES; удалить при закрытии, ссылку не раскрывать, и вид совпадает с ожидаемым.
            send([(5, open(p, access: 0x1_0080, options: 0x1000 | 0x20_0000 | (dirs ? 1 : 0x40))), (6, shut)]) { k, r in
                if k == 0 { if r.status == Smb.ok || r.status == Smb.noFile || r.status == Smb.noPath { each(i) } else if r.status != Smb.leaving { l.lock(); bad.append(i); l.unlock() } }
                g.leave()
            }
        }
        if g.wait(timeout: .now() + 60) == .timedOut { close() }
        l.lock(); defer { l.unlock() }
        return bad.sorted()
    }
}

extension Smb {
    /// Где на самом деле лежит путь: сервер, общая папка и дорога внутри неё. nil — диск не сетевой или подключён не гостем.
    static func place(_ path: String) -> (host: String, share: String, inside: String)? {
        var f = statfs()
        guard statfs((path as NSString).deletingLastPathComponent, &f) == 0 else { return nil }
        func text<T>(_ v: T) -> String { withUnsafeBytes(of: v) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) } }
        guard text(f.f_fstypename) == "smbfs" else { return nil }
        let top = text(f.f_mntonname)
        guard path.hasPrefix(top + "/"), let p = split(text(f.f_mntfromname)) else { return nil }
        let way = path.dropFirst(top.count + 1).split(separator: "/").map(String.init)
        guard !way.isEmpty, !way.contains("."), !way.contains("..") else { return nil }
        return (p.host, p.share, (p.inside.isEmpty ? "" : p.inside + "\\") + way.map(Smb.wireName).joined(separator: "\\"))
    }
    /// «//GUEST:@192.168.1.1/USBDISK/папка» на части.
    static func split(_ from: String) -> (host: String, share: String, inside: String)? {
        guard from.hasPrefix("//") else { return nil }
        var parts = from.dropFirst(2).split(separator: "/").map(String.init)
        guard parts.count >= 2 else { return nil }
        var host = parts.removeFirst(), user = ""
        if let at = host.lastIndex(of: "@") { user = String(host[..<at]); host = String(host[host.index(after: at)...]) }
        user = String(user.split(separator: ";").last ?? "").split(separator: ":").first.map(String.init) ?? ""
        guard user.isEmpty || user.lowercased() == "guest", let h = host.removingPercentEncoding, !h.isEmpty else { return nil }
        let clean = parts.map { $0.removingPercentEncoding ?? $0 }
        return (h, clean[0], clean.dropFirst().joined(separator: "\\"))
    }
}

/// Вход по NTLMv2. Для гостя пароль пустой, но порядок слов тот же.
enum Ntlm {
    private static let sign = Array("NTLMSSP\0".utf8), flags: UInt32 = 0xA088_8205
    static var hello: [UInt8] { var b = sign; b.put(UInt32(1)); b.put(flags); b.put(UInt64(0)); b.put(UInt64(0)); return b }

    static func answer(_ blob: [UInt8], user: String, password: String) -> [UInt8]? {
        guard let at = (0..<max(0, blob.count - 48)).first(where: { Array(blob[$0..<($0 + 8)]) == sign }) else { return nil }
        let m = Array(blob[at...])
        guard m.u32(8) == 2 else { return nil }
        let challenge = Array(m[24..<32]), n = Int(m.u16(40)), o = Int(m.u32(44))
        guard o + n <= m.count else { return nil }
        let info = Array(m[o..<(o + n)])
        var time = UInt64((Date().timeIntervalSince1970 + 11_644_473_600) * 1e7), i = 0
        while i + 4 <= info.count, info.u16(i) != 0 { let l = Int(info.u16(i + 2)); if info.u16(i) == 7, l == 8, i + 12 <= info.count { time = info.u64(i + 4) }; i += 4 + l }
        let mine = (0..<8).map { _ in UInt8.random(in: 0...255) }, key = mac(md4(password.wide), user.uppercased().wide)
        var temp: [UInt8] = [1, 1, 0, 0, 0, 0, 0, 0]; temp.put(time); temp += mine + [0, 0, 0, 0] + info + [0, 0, 0, 0]
        let nt = mac(key, challenge + temp) + temp, lm = mac(key, challenge + mine) + mine, name = user.wide
        var b = sign, off = 64, tail = [UInt8](); b.put(UInt32(3))
        func field(_ v: [UInt8]) { b.put(UInt16(v.count)); b.put(UInt16(v.count)); b.put(UInt32(off)); off += v.count; tail += v }
        field(lm); field(nt); field([]); field(name); field([]); field([]); b.put(flags)
        return b + tail
    }
    static func wrap(_ t: [UInt8], first: Bool) -> [UInt8] {
        func der(_ tag: UInt8, _ v: [UInt8]) -> [UInt8] { [tag] + (v.count < 128 ? [UInt8(v.count)] : v.count < 256 ? [0x81, UInt8(v.count)] : [0x82, UInt8(v.count >> 8), UInt8(v.count & 255)]) + v }
        let token = der(0xA2, der(4, t))
        if !first { return der(0xA1, der(0x30, token)) }
        let kind: [UInt8] = [6, 10, 0x2B, 6, 1, 4, 1, 0x82, 0x37, 2, 2, 10]
        return der(0x60, [6, 6, 0x2B, 6, 1, 5, 5, 2] + der(0xA0, der(0x30, der(0xA0, der(0x30, kind)) + token)))
    }
    private static func mac(_ k: [UInt8], _ d: [UInt8]) -> [UInt8] { Array(HMAC<Insecure.MD5>.authenticationCode(for: d, using: SymmetricKey(data: k))) }
    static func md4(_ input: [UInt8]) -> [UInt8] {
        var m = input + [0x80]; while m.count % 64 != 56 { m.append(0) }; m.put(UInt64(input.count * 8))
        var h: [UInt32] = [0x6745_2301, 0xEFCD_AB89, 0x98BA_DCFE, 0x1032_5476]
        func rol(_ x: UInt32, _ n: UInt32) -> UInt32 { x << n | x >> (32 - n) }
        for p in stride(from: 0, to: m.count, by: 64) {
            let x = (0..<16).map { m.u32(p + $0 * 4) }
            var (a, b, c, d) = (h[0], h[1], h[2], h[3])
            for i in 0..<48 {
                let r = i / 16, s: [UInt32] = [[3, 7, 11, 19], [3, 5, 9, 13], [3, 9, 11, 15]][r]
                let k = r == 0 ? i : r == 1 ? (i % 4) * 4 + (i % 16) / 4 : [0, 8, 4, 12, 2, 10, 6, 14, 1, 9, 5, 13, 3, 11, 7, 15][i - 32]
                let f = r == 0 ? (b & c) | (~b & d) : r == 1 ? (b & c) | (b & d) | (c & d) : b ^ c ^ d
                let t = rol(a &+ f &+ x[k] &+ [0, 0x5A82_7999, 0x6ED9_EBA1][r], s[i % 4])
                (a, d, c, b) = (d, c, b, t)
            }
            h[0] = h[0] &+ a; h[1] = h[1] &+ b; h[2] = h[2] &+ c; h[3] = h[3] &+ d
        }
        var out = [UInt8](); h.forEach { out.put($0) }
        return out
    }
}

extension String { var wide: [UInt8] { utf16.flatMap { [UInt8($0 & 255), UInt8($0 >> 8)] } } }
extension Array where Element == UInt8 {
    func u16(_ i: Int) -> UInt16 { i + 2 <= count ? UInt16(self[i]) | UInt16(self[i + 1]) << 8 : 0 }
    func u32(_ i: Int) -> UInt32 { UInt32(u16(i)) | UInt32(u16(i + 2)) << 16 }
    func u64(_ i: Int) -> UInt64 { UInt64(u32(i)) | UInt64(u32(i + 4)) << 32 }
    mutating func put<T: FixedWidthInteger>(_ v: T) { Swift.withUnsafeBytes(of: v.littleEndian) { append(contentsOf: $0) } }
    mutating func set(_ v: UInt32, at i: Int) { for k in 0..<4 { self[i + k] = UInt8(v >> UInt32(k * 8) & 255) } }
}
