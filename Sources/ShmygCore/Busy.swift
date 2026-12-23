import Darwin
import Foundation

/// Какие программы прямо сейчас держат какие файлы. Рабочая папка не в счёт: открытый в ней Терминал ничему не мешает.
public struct Busy {
    private var paths = [(String, pid_t)](), names = [pid_t: String]()
    /// Для проверок: путь и имя программы.
    public init(_ list: [(String, String)] = []) { for (i, x) in list.enumerated() { paths.append((x.0, pid_t(-i - 1))); names[pid_t(-i - 1)] = x.1 }; paths.sort { $0.0 < $1.0 } }

    public static func executable(_ pid: pid_t) -> String? {
        var raw = [CChar](repeating: 0, count: 4096)
        return proc_pidpath(pid, &raw, 4096) > 0 ? String(cString: raw) : nil
    }
    /// Служебные части самого мака не трогаем и помехой не считаем: индексатор или предпросмотр отпустит файл сам.
    static func isSystem(_ exe: String) -> Bool { exe.hasPrefix("/System/") && !exe.hasPrefix("/System/Applications/") || exe.hasPrefix("/usr/libexec/") || exe.hasPrefix("/usr/sbin/") || exe.hasPrefix("/sbin/") }

    public static func now() -> Busy {
        var pids = [pid_t](repeating: 0, count: 8192), me = Busy()
        let n = Int(proc_listallpids(&pids, Int32(pids.count * 4)))
        for pid in pids.prefix(max(0, n)) where pid > 1 && pid != getpid() {
            guard let exe = executable(pid), !isSystem(exe) else { continue }
            // Имя, понятное человеку: программа целиком, а не её помощник внутри.
            me.names[pid] = exe.components(separatedBy: "/").first { $0.hasSuffix(".app") }.map { String($0.dropLast(4)) } ?? (exe as NSString).lastPathComponent
            me.paths.append((exe, pid))
            let need = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
            guard need > 0 else { continue }
            var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(need) / MemoryLayout<proc_fdinfo>.stride + 16)
            let got = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &fds, Int32(fds.count * MemoryLayout<proc_fdinfo>.stride))
            for f in fds.prefix(max(0, Int(got)) / MemoryLayout<proc_fdinfo>.stride) where f.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) {
                var i = vnode_fdinfowithpath()
                guard proc_pidfdinfo(pid, f.proc_fd, PROC_PIDFDVNODEPATHINFO, &i, Int32(MemoryLayout<vnode_fdinfowithpath>.size)) > 0, i.pvip.vip_vi.vi_type == 1 else { continue }
                let p = withUnsafePointer(to: &i.pvip.vip_path) { String(cString: UnsafeRawPointer($0).assumingMemoryBound(to: CChar.self)) }
                if p.count > 1 { me.paths.append((p, pid)) }
            }
        }
        me.paths.sort { $0.0 < $1.0 }
        return me
    }

    public func name(_ pid: pid_t) -> String? { names[pid] }
    /// Все, кто держит этот путь или что-то внутри него.
    public func holders(_ path: String) -> Set<pid_t> {
        var out = Set<pid_t>()
        func from(_ key: String) -> Int { var lo = 0, hi = paths.count; while lo < hi { let m = (lo + hi) / 2; if paths[m].0 < key { lo = m + 1 } else { hi = m } }; return lo }
        for p in path.hasPrefix("/private/") ? [path, String(path.dropFirst(8))] : path.hasPrefix("/var/") || path.hasPrefix("/tmp/") ? [path, "/private" + path] : [path] {
            var i = from(p)
            while i < paths.count, paths[i].0 == p { out.insert(paths[i].1); i += 1 }
            i = from(p + "/")
            while i < paths.count, paths[i].0.hasPrefix(p + "/") { out.insert(paths[i].1); i += 1 }
        }
        return out
    }
    public func holder(_ path: String) -> String? { holders(path).compactMap { names[$0] }.min() }
}

/// Запуск чужой программы с пределом по времени. Нет ответа — нет и находки.
public func ask(_ tool: String, _ args: [String], seconds: Double = 10, in dir: String? = nil) -> String? {
    guard access(tool, X_OK) == 0 else { return nil }
    let t = Process(), out = Pipe()
    t.executableURL = URL(fileURLWithPath: tool)
    t.arguments = args
    if let dir { t.currentDirectoryURL = URL(fileURLWithPath: dir) }
    t.environment = ["HOME": NSHomeDirectory(), "PATH": "/usr/bin:/bin:/usr/local/bin:/opt/homebrew/bin", "LC_ALL": "C", "GIT_OPTIONAL_LOCKS": "0"]
    t.standardOutput = out
    t.standardError = FileHandle.nullDevice
    t.standardInput = FileHandle.nullDevice
    guard (try? t.run()) != nil else { return nil }
    let late = DispatchWorkItem { if t.isRunning { t.terminate() } }
    DispatchQueue.global().asyncAfter(deadline: .now() + seconds, execute: late)
    let d = out.fileHandleForReading.readDataToEndOfFile()
    t.waitUntilExit()
    late.cancel()
    return t.terminationStatus == 0 ? String(decoding: d, as: UTF8.self) : nil
}

/// Docker хранит всё в одном файле, и руками его трогать нельзя. Зато он сам знает, что у него лишнее.
public enum Docker {
    public static var tool: String? { ["/usr/local/bin/docker", "/opt/homebrew/bin/docker", NSHomeDirectory() + "/.docker/bin/docker"].first { access($0, X_OK) == 0 } }

    public struct Part { public let kind: String, free: Int64, total: Int64 }
    public static func parse(_ text: String) -> [Part] {
        text.split(separator: "\n").compactMap { line in
            guard let j = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any], let k = j["Type"] as? String else { return nil }
            return Part(kind: k, free: bytes(j["Reclaimable"] as? String ?? ""), total: bytes(j["Size"] as? String ?? ""))
        }
    }
    /// «21.45GB (71%)» — единицы у Docker десятичные.
    static func bytes(_ s: String) -> Int64 {
        let word = s.split(separator: " ").first.map(String.init) ?? ""
        let digits = word.prefix { $0.isNumber || $0 == "." }, unit = word.dropFirst(digits.count).uppercased()
        let k: Double = ["B": 1, "KB": 1e3, "MB": 1e6, "GB": 1e9, "TB": 1e12][unit] ?? 0
        return Int64((Double(digits) ?? 0) * k)
    }
    static func usage() -> [Part] { tool.flatMap { ask($0, ["system", "df", "--format", "json"], seconds: 12) }.map(parse) ?? [] }
}
