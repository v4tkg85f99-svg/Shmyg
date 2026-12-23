import CoreServices
import CryptoKit
import Darwin
import Foundation

/// Полки «Уборки».
public enum Shelf: String, CaseIterable {
    case builds, devCache, appCache, logs, partial, temp
    /// Убирает не «Шмыг», а хозяин места, и вернуть уже нельзя.
    case docker, trash
    case installers, unpacked, versions, leftovers, bigFiles, folders, apps
    case copies
    /// Только показываем: решать, что внутри лишнее, должна сама программа или человек.
    case hidden, bins
}

public struct Finding: Equatable {
    public let path: String
    public let shelf: Shelf
    /// Сколько на самом деле освободится.
    public var bytes: Int64
    /// Сколько это «весит» на вид. Больше, если часть места общая с другими файлами.
    public var apparent: Int64
    /// Когда этим последний раз пользовались, если известно.
    public let used: Double?
    /// Почему это здесь и что будет, если убрать.
    public var note: String
    /// Выбрать можно, но «выбрать всё» пропускает: проект в работе и подобное.
    public var careful = false
    /// Кто держит это прямо сейчас: выбрать нельзя.
    public var holder: String?
    /// Для копии — где лежит та, что останется.
    public var keeper: String?
    /// Что именно уйдёт. Часто это не вся папка, а только узнанные части.
    public var parts: [String]
    /// Сколько внутри файлов. Нужно, чтобы показать ход удаления: время уходит на каждый файл, а не на гигабайты.
    public var files = 1
    /// Приметы частей на момент просмотра: подменили папку — убирать уже нельзя.
    public var marks: [UInt64] = []

    public init(path: String, shelf: Shelf, bytes: Int64, used: Double?, note: String, careful: Bool = false, parts: [String]? = nil, apparent: Int64? = nil) {
        self.path = path; self.shelf = shelf; self.bytes = bytes; self.used = used; self.note = note; self.careful = careful
        self.parts = parts ?? [path]; self.apparent = apparent ?? bytes
    }
    public var busy: Bool { holder != nil }
    /// Одна папка может встретиться на двух полках: её кэш и её данные.
    public var id: String { shelf.rawValue + ":" + path }
}

public func diskSpan(_ days: Double) -> String {
    let d = Int(days)
    func p(_ n: Int, _ a: String, _ b: String, _ c: String) -> String { count(n, a, b, c) }
    if d < 1 { return tr("сегодня", "today") }
    if d < 31 { return p(d, tr("день", "day"), tr("дня", "days"), tr("дней", "days")) + tr(" назад", " ago") }
    if d < 365 { return p(d / 30, tr("месяц", "month"), tr("месяца", "months"), tr("месяцев", "months")) + tr(" назад", " ago") }
    return p(d / 365, tr("год", "year"), tr("года", "years"), tr("лет", "years")) + tr(" назад", " ago")
}

/// Просматривает диск и раскладывает находки. Ничего не меняет.
///
/// Держится на трёх правилах. Хлам — это то, что умеет вернуться само, и рядом есть этому доказательство.
/// Сомнительное отдаётся человеку с объяснением. Обещаем ровно столько места, сколько освободится.
public final class Audit {
    public struct Progress {
        public var files = 0, bytes: Int64 = 0, path = "", stage = ""
        /// Номер шага от 0 до 3 и что уже легло на полки.
        public var step = 0
        public var shelves = [Shelf: Int64]()
    }
    struct Node { let path: String, parent: Int; var files = 0, bytes: Int64 = 0, active = 0.0, depth: Int, temp = false, inode: UInt64 = 0 }
    struct Big { let path: String, size: Int64, disk: Int64, own: Int64; var active: Double; let solo: Bool, plain: Bool, inode: UInt64 }
    struct Heap {
        let path: String, shelf: Shelf
        var note: String, files = 0
        /// Проект, к которому относится сборка.
        var project = -1
        var parts = [String](), marks = [UInt64]()
        var bytes: Int64 = 0, seen: Int64 = 0, active = 0.0
        var careful = false, loose = false
        /// Имена одного и того же файла: место освободится, только если уходят все.
        var links = [UInt64: (Int, Int, Int64)]()
        /// Из чего состоит, по верхним папкам.
        var inner = [String: Int64]()
        var freed: Int64 { bytes + links.values.reduce(0) { $0 + ($1.0 >= $1.1 ? $1.2 : 0) } }
    }
    struct AppInfo { let path: String, bytes: Int64, used: Double }
    enum Kind { case plain, cargo }
    struct Job { let path: String, node: Int, heap: Int, depth: Int, inside: Bool; var kind = Kind.plain, skip = Set<String>(), temp = false, tag = "", app = "" }

    public let home: String
    let now: Double
    private(set) var nodes = [Node](), bigs = [Big](), heaps = [Heap](), apps = [AppInfo](), copies = [Finding](), extra = [Finding]()
    public private(set) var progress = Progress()
    public private(set) var denied = [String]()
    private var repos = [String](), unsaved = [String: String](), busy = Busy()
    private let lock = NSLock()
    private let appRoots: [String], drives: [String], temps: [String]
    private let lastUsed: (String, Double) -> [String: Double]
    private let installed: (String) -> Bool
    private let live: Bool
    /// Внешний или сетевой диск: ни «Библиотеки», ни программ мака там нет, зато бывает корзина Windows.
    public let foreign: Bool
    private let bigSize: Int64, copySize: Int64, heapSize: Int64, folderSize: Int64

    /// scale нужен проверкам: на макете файлы маленькие. installed — знает ли мак программу с таким именем.
    public init(home: String = NSHomeDirectory(), apps: [String] = ["/Applications", NSHomeDirectory() + "/Applications"], drives: [String] = [], temps: [String] = [], now: Double = Date().timeIntervalSince1970, scale: Int64 = 1, foreign: Bool = false,
                installed: @escaping (String) -> Bool = { _ in true }, lastUsed: @escaping (String, Double) -> [String: Double] = Audit.spotlight) {
        self.home = home; appRoots = apps; self.drives = drives; self.temps = temps; self.now = now; self.lastUsed = lastUsed; self.installed = installed
        live = scale == 1; self.foreign = foreign
        bigSize = 100_000_000 / scale; copySize = 20_000_000 / scale; heapSize = 20_000_000 / scale; folderSize = 100_000_000 / scale
    }
    /// Макет для проверок: файлы в нём крошечные.
    public var isMock: Bool { !live }
    public func snapshot() -> Progress { lock.lock(); defer { lock.unlock() }; return progress }
    private func stage(_ s: String, _ n: Int) { lock.lock(); progress.stage = s; progress.step = n; lock.unlock() }

    /// Что и когда открывали: журнал ведёт сам мак.
    public static func spotlight(_ root: String, _ since: Double) -> [String: Double] {
        let f = ISO8601DateFormatter()
        guard let q = MDQueryCreate(nil, "kMDItemLastUsedDate >= $time.iso(\(f.string(from: Date(timeIntervalSince1970: since))))" as CFString, nil, nil) else { return [:] }
        MDQuerySetSearchScope(q, [root] as CFArray, 0)
        guard MDQueryExecute(q, CFOptionFlags(kMDQuerySynchronous.rawValue)) else { return [:] }
        var out = [String: Double]()
        for i in 0..<MDQueryGetResultCount(q) {
            guard let raw = MDQueryGetResultAtIndex(q, i) else { continue }
            let item = Unmanaged<MDItem>.fromOpaque(raw).takeUnretainedValue()
            guard let p = MDItemCopyAttribute(item, kMDItemPath) as? String, let d = MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date else { continue }
            out[p] = d.timeIntervalSince1970
        }
        return out
    }
    static func used(_ path: String) -> Double? {
        guard let i = MDItemCreate(nil, path as CFString) else { return nil }
        let dates = [kMDItemLastUsedDate, kMDItemDateAdded].compactMap { MDItemCopyAttribute(i, $0) as? Date }.map(\.timeIntervalSince1970)
        return dates.max()
    }

    private let turn = NSLock()
    public func run(cancelled: @escaping () -> Bool) {
        // Прежний просмотр остановили, но он ещё договаривает: ждём его и начинаем с чистого листа.
        turn.lock(); defer { turn.unlock() }
        nodes = []; bigs = []; heaps = []; apps = []; copies = []; extra = []; denied = []; repos = []; unsaved = [:]; busy = Busy()
        orphans = [:]; vendors = []; ids = []; chrome = [:]; left = [:]
        lock.lock(); progress = Progress(); lock.unlock()
        if cancelled() { return }
        stage(tr("Смотрю папки", "Looking through folders"), 0)
        if !foreign { prepare() }
        if cancelled() { return }
        walk(cancelled)
        if cancelled() { return }
        nameBins()
        stage(tr("Узнаю, чем пользовались", "Finding out what was used"), 1)
        let seen = foreign ? [:] : lastUsed(home, now - 400 * 86_400)
        var index = [String: Int]()
        for (i, n) in nodes.enumerated() { index[n.path] = i }
        for (p, t) in seen {
            var q = p
            while q.count >= home.count { if let i = index[q] { nodes[i].active = max(nodes[i].active, t) }; if q == home { break }; q = (q as NSString).deletingLastPathComponent }
        }
        for i in bigs.indices { if let t = seen[bigs[i].path] { bigs[i].active = max(bigs[i].active, t) } }
        heaps = heaps.filter { $0.shelf != .builds || !tracked($0.path) }
        if cancelled() { return }
        stage(tr("Проверяю программы", "Checking apps"), 2)
        findApps(cancelled)
        findBins(cancelled)
        if live && !foreign { findOwned() }
        if cancelled() { return }
        stage(tr("Ищу одинаковые файлы", "Looking for identical files"), 3)
        findCopies(cancelled)
        if cancelled() { return }
        if live { busy = Busy.now() }
        if !foreign { checkGit(cancelled) }
        stage("", 3)
    }

    // MARK: Обход

    private var toolPaths = [String: String](), old = [String: String](), orphans = [String: Bool](), vendors = Set<String>(), ids = Set<String>()
    private var chrome = [String: Int](), left = [String: Int]()

    private func prepare() {
        toolPaths = Dictionary(Rules.tools.map { (home + "/" + $0.0, $0.1) }, uniquingKeysWith: { a, _ in a })
        old = oldVersions()
        // Имена всех установленных программ вместе с помощниками внутри них.
        for root in appRoots + ["/System/Applications", "/System/Library/CoreServices"] {
            for e in (try? listDirectory(root, bare: true)) ?? [] where e.isDir {
                if e.name.hasSuffix(".app") { collect(join(root, e.name)) } else if !e.isLink { for x in (try? listDirectory(join(root, e.name), bare: true)) ?? [] where x.isDir && x.name.hasSuffix(".app") { collect(join(join(root, e.name), x.name)) } }
            }
        }
        vendors = Set(ids.map(Audit.vendor))
    }
    private static func vendor(_ id: String) -> String { id.lowercased().split(separator: ".").prefix(2).joined(separator: ".") }
    private func collect(_ app: String) {
        func one(_ p: String) { if let id = NSDictionary(contentsOfFile: p + "/Contents/Info.plist")?["CFBundleIdentifier"] as? String { ids.insert(id.lowercased()) } }
        one(app)
        for sub in ["Contents/Library/LoginItems", "Contents/XPCServices", "Contents/PlugIns", "Contents/Frameworks", "Contents/Applications", "Contents/MacOS"] {
            for e in (try? listDirectory(app + "/" + sub, bare: true)) ?? [] where e.isDir && [".app", ".xpc", ".appex"].contains(where: e.name.hasSuffix) { one(app + "/" + sub + "/" + e.name) }
        }
    }
    /// Хозяина больше нет: ни программы, ни её помощников, ни другой программы того же издателя.
    private func orphan(_ name: String) -> String? {
        var id = name
        for tail in [".savedState", ".binarycookies"] where id.hasSuffix(tail) { id = String(id.dropLast(tail.count)) }
        guard Rules.isBundle(id), !id.lowercased().hasPrefix("com.apple."), !id.lowercased().hasPrefix("group.") else { return nil }
        if let known = orphans[id] { return known ? id : nil }
        let gone = !ids.contains(id.lowercased()) && !vendors.contains(Audit.vendor(id)) && !installed(id)
        orphans[id] = gone
        return gone ? id : nil
    }

    private func oldVersions() -> [String: String] {
        var out = [String: String]()
        func newest(_ l: [String]) -> String? { l.max { $0.compare($1, options: .numeric) == .orderedAscending } }
        // Node: основную называет сам nvm.
        let node = home + "/.nvm/versions/node", have = ((try? listDirectory(node, bare: true)) ?? []).filter { $0.isDir }.map(\.name)
        if have.count > 1 {
            let wish = ((try? String(contentsOfFile: home + "/.nvm/alias/default", encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let fit = have.filter { $0 == wish || $0 == "v" + wish || $0.hasPrefix("v" + wish + ".") }
            if let keep = newest(fit) ?? newest(have) { for v in have where v != keep { out[node + "/" + v] = tr("Старая версия Node. Основная — \(keep)", "Old Node version. The main one is \(keep)") } }
        }
        // Rust: основную называет rustup.
        let chains = home + "/.rustup/toolchains", list = ((try? listDirectory(chains, bare: true)) ?? []).filter { $0.isDir && !$0.isLink }.map(\.name)
        if list.count > 1, let text = try? String(contentsOfFile: home + "/.rustup/settings.toml", encoding: .utf8) { for v in list where !text.contains(v) && !list.contains(where: { $0 != v && text.contains("\"" + v.split(separator: "-")[0] + "\"") && $0.hasPrefix(v) }) { out[chains + "/" + v] = tr("Версия Rust, не выбранная основной", "A Rust version that isn't the default") } }
        // Gradle: нужна только та, что записана в проектах; новейшую оставляем.
        let dists = home + "/.gradle/wrapper/dists", g = ((try? listDirectory(dists, bare: true)) ?? []).filter { $0.isDir }.map(\.name)
        if g.count > 1, let keep = newest(g) { for v in g where v != keep { out[dists + "/" + v] = tr("Старая версия Gradle. Скачается снова, если проекту нужна именно она", "Old Gradle version. It downloads again if a project needs it") } }
        return out
    }

    /// Что делать с папкой, которую встретили. Вызывается под замком.
    private enum Verdict { case pass, heap(Heap, only: [String]? = nil), join(Int), node(inside: Bool), cargo }
    private func judge(_ job: Job, _ e: Entry, _ p: String, _ names: Set<String>) -> Verdict {
        let library = home + "/Library", dir = job.path, hidden = job.heap >= 0 && heaps[job.heap].shelf == .hidden
        func made(_ s: Shelf, _ note: String, careful: Bool = false) -> Verdict { var h = Heap(path: p, shelf: s, note: note); h.careful = careful; return .heap(h) }
        func cacheChild() -> Verdict {
            if Rules.models.contains(e.name) { return made(.hidden, tr("Скачанные нейросети. Скачать снова можно, но долго", "Downloaded AI models. They can be downloaded again, but it takes long")) }
            if let n = Rules.caches[e.name] { return made(.devCache, n) }
            return made(.devCache, tr("По названию это кэш, но чей — непонятно. Проверь, не твой ли это проект", "The name says cache, but whose is unclear. Check that it isn't your project"), careful: true)
        }
        if job.temp { return .node(inside: false) }
        if foreign {
            if job.heap >= 0 { return .join(job.heap) }
            if job.depth == 0 {
                if e.name == "$RECYCLE.BIN" { return made(.trash, tr("Корзина Windows. С мака её не видно, а место она держит", "Windows Recycle Bin. You can't see it from the Mac, yet it takes up space")) }
                if e.name == ".Trashes" { return made(.trash, tr("Корзина этого диска. Файлы уже выброшены, но место занимают", "This disk's own Trash. The files are already discarded but take up space")) }
                if e.name.hasPrefix(".") || e.name == "System Volume Information" { return .pass }
            }
            // Резервная копия с Windows: временное и кэши лежат в AppData.
            if dir.hasSuffix("/AppData/Local") {
                if e.name == "Temp" { return made(.temp, tr("Временные файлы Windows. Нужны были только той программе, что их создала", "Windows temporary files. Only the program that made them needed them")) }
                if e.name == "CrashDumps" { return made(.logs, tr("Отчёты о падениях программ Windows", "Windows crash reports")) }
                if e.name == "npm-cache" { return made(.devCache, tr("Скачанные пакеты npm. Скачаются снова", "Downloaded npm packages. They download again")) }
            }
            if dir.hasSuffix("/AppData/Local/pip"), e.name.lowercased() == "cache" { return made(.devCache, tr("Скачанные пакеты Python (pip). Скачаются снова", "Downloaded Python packages (pip). They download again")) }
            return project(e, p, dir, names)
        }
        // Уже внутри находки: дробим только «данные программ», остальное считаем целиком.
        if job.heap >= 0 && !hidden { return .join(job.heap) }
        if let n = toolPaths[p] { return made(.devCache, n) }
        if let n = old[p] { return made(.versions, n) }
        if dir == home + "/.cache" { return cacheChild() }

        if dir == library {
            switch e.name {
            case "Caches", "Application Support", "Developer", "pnpm", "Containers", "HTTPStorages", "WebKit", "Saved Application State": return .node(inside: true)
            case "Logs": return made(.logs, tr("Журналы работы программ. Нужны, только если что-то чинят", "App logs. Needed only when something is being repaired"))
            default: return .pass
            }
        }
        if [library + "/Caches", library + "/Application Support", library + "/Containers", library + "/HTTPStorages", library + "/WebKit", library + "/Saved Application State"].contains(dir) {
            if e.name.hasPrefix("com.apple.") || ["AddressBook", "CallHistoryDB", "MobileSync", "Knowledge", "CloudDocs", "FileProvider"].contains(e.name) { return .pass }
            // Всё, что осталось от одной удалённой программы, собираем в одну находку.
            if let id = orphan(e.name) {
                if let h = left[id] { heaps[h].parts.append(p); heaps[h].marks.append(e.inode); return .join(h) }
                left[id] = heaps.count
                return made(.leftovers, tr("Программы «\(id)» на маке уже нет, а её файлы остались", "“\(id)” is no longer on this Mac, but its files remain"))
            }
            if dir == library + "/Caches" {
                if let n = Rules.caches[e.name] { return made(.appCache, n) }
                if e.name.hasSuffix(".ShipIt") || e.name.lowercased().hasSuffix("updater") { return made(.appCache, tr("Скачанное обновление программы. Уже установлено или скачается снова", "A downloaded app update. Already installed or downloads again")) }
                return made(.appCache, "")
            }
            if dir == library + "/Application Support" { return made(.hidden, tr("Данные программы «\(e.name)»", "Data of “\(e.name)”")) }
            if dir == library + "/Containers" { return made(.hidden, e.name == "com.docker.docker" ? tr("Docker хранит всё в одном файле. Лишнее он убирает сам, смотри полку «Docker»", "Docker keeps everything in one file. It removes the excess itself, see the “Docker” shelf") : tr("Данные программы «\(e.name)»", "Data of “\(e.name)”")) }
            return .pass
        }
        if dir.hasPrefix(library + "/"), !hidden { return .pass }

        if job.depth == 0, e.name.hasPrefix(".") {
            if e.name == ".cache" { return .node(inside: true) }
            if e.name == ".Trash" { return made(.trash, tr("Уже выброшено, но место ещё занимает", "Already discarded but still takes up space")) }
            return made(.hidden, Rules.personalData.contains(e.name) ? tr("Настройки, ключи и переписка программы «\(e.name.dropFirst())»", "Settings, keys and chats of “\(e.name.dropFirst())”") : tr("Скрытая папка, её завела программа «\(e.name.dropFirst())»", "A hidden folder made by “\(e.name.dropFirst())”"))
        }
        if hidden {
            // Кэши внутри программ на Chromium: берём их, только если рядом её собственные приметы.
            if !job.app.isEmpty, Rules.chromium.contains(e.name), !names.isDisjoint(with: Rules.chromiumSigns) {
                if let h = chrome[job.app] { heaps[h].parts.append(p); heaps[h].marks.append(e.inode); return .join(h) }
                chrome[job.app] = heaps.count
                return .heap(Heap(path: job.app, shelf: .appCache, note: tr("Кэш программы «\((job.app as NSString).lastPathComponent)». Создастся заново, входы и переписка остаются", "Cache of “\((job.app as NSString).lastPathComponent)”. It will be made again; logins and chats stay"), parts: [p], marks: [e.inode]))
            }
            if dir.hasPrefix(library + "/Containers/"), p.hasSuffix("/Data/Library/Caches") { return made(.appCache, tr("Кэш программы «\(p.dropFirst(library.count + 12).split(separator: "/")[0])». Создастся заново", "Cache of “\(p.dropFirst(library.count + 12).split(separator: "/")[0])”. It will be made again")) }
            // ~/.программа/cache и ~/.программа/logs
            if (dir as NSString).deletingLastPathComponent == home, !Rules.personalData.contains((dir as NSString).lastPathComponent) {
                if e.name == "logs" || e.name == "log" { return made(.logs, tr("Журналы программы «\((dir as NSString).lastPathComponent.dropFirst())»", "Logs of “\((dir as NSString).lastPathComponent.dropFirst())”")) }
                if e.name.lowercased() == "cache" || e.name == ".cache" || e.name == "caches" { return .node(inside: true) }
            }
            return .join(job.heap)
        }
        if ["cache", "Cache", ".cache", "caches"].contains((dir as NSString).lastPathComponent), ((dir as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent == home { return cacheChild() }

        return project(e, p, dir, names)
    }
    /// Проекты узнаём одинаково на любом диске.
    private func project(_ e: Entry, _ p: String, _ dir: String, _ names: Set<String>) -> Verdict {
        if e.name == "target", names.contains("Cargo.toml") { return .cargo }
        if e.name == "target", names.contains("pom.xml") { return .heap(Heap(path: p, shelf: .builds, note: tr("Сборка Java. Соберётся заново: mvn package", "Java build. Builds again: mvn package")), only: ["classes", "generated-sources", "maven-status", "test-classes", "surefire-reports"]) }
        if let b = Rules.build(e.name, beside: names.contains, inside: { Set(((try? listDirectory(p, bare: true)) ?? []).map(\.name)) }) {
            var h = Heap(path: p, shelf: .builds, note: b.note)
            h.loose = b.loose
            return .heap(h, only: b.parts)
        }
        if e.name == ".git" { repos.append(dir); return .node(inside: true) }
        return .node(inside: e.isPackage)
    }

    private func walk(_ cancelled: @escaping () -> Bool) {
        let closed: Set<String> = Set(["Library/Mobile Documents", "Library/CloudStorage", "Library/Group Containers"].map { home + "/" + $0 })
        nodes = [Node(path: home, parent: -1, depth: 0)]
        var stack = [Job(path: home, node: 0, heap: -1, depth: 0, inside: false)], working = 0
        for t in temps { stack.append(Job(path: t, node: nodes.count, heap: -1, depth: 0, inside: false, temp: true)); nodes.append(Node(path: t, parent: -1, depth: 0, temp: true)) }
        let gate = NSCondition(), bin = home + "/.local/bin", me = getuid()

        DispatchQueue.concurrentPerform(iterations: 8) { _ in
            while true {
                gate.lock()
                while stack.isEmpty && working > 0 && !cancelled() { _ = gate.wait(until: Date().addingTimeInterval(0.1)) }
                guard !cancelled(), let job = stack.popLast() else { gate.broadcast(); gate.unlock(); return }
                working += 1
                gate.unlock()

                var list = [Entry](), shut = false
                do {
                    list = try listDirectory(job.path, full: true)
                    // Сетевой диск округляет каждую мелочь до четверти мегабайта: верим только самому размеру.
                    if self.foreign { for i in list.indices { list[i].disk = list[i].size; list[i].own = list[i].size } }
                } catch { shut = (error as? FSError)?.denied == true && job.depth < 3 }
                let names = Set(list.map(\.name))
                // target и его ветки: сборкой считаем только то, где лежит учётная книга cargo.
                let profile = job.kind == .cargo && Rules.isCargoProfile(names)
                var bytes: Int64 = 0, disk: Int64 = 0, active = 0.0, count = 0
                var found = [Big](), fresh = [Heap](), next = [(Entry, String)](), tied = [(UInt64, Int, Int64)]()
                let counted = job.heap >= 0
                for e in list {
                    if e.isLink || e.name == ".DS_Store" || e.name == ".localized" || job.skip.contains(e.name) { continue }
                    let p = join(job.path, e.name)
                    if e.isDir { if !closed.contains(p) { next.append((e, p)) }; continue }
                    count += 1
                    disk += e.disk
                    if e.links > 1 { if counted { tied.append((e.inode, Int(e.links), e.own)) } else { bytes += e.own / Int64(e.links) } } else { bytes += e.own }
                    let touched = max(e.mtime, e.born)
                    active = max(active, touched)
                    if job.path == bin, e.name.hasSuffix(".bak"), let base = names.first(where: { e.name.hasPrefix($0 + ".") && $0 != e.name && !$0.hasSuffix(".bak") }) {
                        var h = Heap(path: p, shelf: .versions, note: tr("Прошлая версия программы «\(base)». Новая лежит рядом", "A past version of “\(base)”. The new one is next to it"), parts: [p], marks: [e.inode])
                        h.bytes = e.own; h.seen = e.disk; h.active = touched
                        fresh.append(h); bytes -= e.own; continue
                    }
                    if counted || job.inside { continue }
                    let x = e.ext, age = self.now - touched
                    if job.temp { continue }
                    if Rules.downloaded.contains(x), age > 3 * 86_400 {
                        var h = Heap(path: p, shelf: .partial, note: tr("Недокачанный файл, открыть его нельзя", "An unfinished download, it can't be opened"), parts: [p], marks: [e.inode])
                        h.bytes = e.own; h.seen = e.disk; h.active = touched
                        fresh.append(h); bytes -= e.own; continue
                    }
                    if job.path.contains("/.") { continue }
                    if e.size >= min(self.copySize, self.bigSize) || Rules.installer.contains(x) || Rules.archive.contains(x) {
                        found.append(Big(path: p, size: e.size, disk: e.disk, own: e.own, active: touched, solo: e.links == 1, plain: Rules.archive.contains(x) && names.contains((e.name as NSString).deletingPathExtension), inode: e.inode))
                    }
                }

                gate.lock()
                if shut { self.denied.append(job.path) }
                self.bigs += found; self.heaps += fresh
                self.lock.lock()
                self.progress.files += count; self.progress.bytes += disk
                if counted { self.progress.shelves[self.heaps[job.heap].shelf, default: 0] += bytes }
                if job.depth < 5 { self.progress.path = job.path }
                self.lock.unlock()
                if counted {
                    self.heaps[job.heap].bytes += bytes; self.heaps[job.heap].seen += disk; self.heaps[job.heap].files += count
                    self.heaps[job.heap].active = max(self.heaps[job.heap].active, active)
                    if !job.tag.isEmpty { self.heaps[job.heap].inner[job.tag, default: 0] += disk }
                    for (i, n, own) in tied { let was = self.heaps[job.heap].links[i]; self.heaps[job.heap].links[i] = ((was?.0 ?? 0) + 1, n, max(was?.2 ?? 0, own)) }
                } else {
                    var n = job.node
                    while n >= 0 { self.nodes[n].bytes += bytes; self.nodes[n].files += count - fresh.count; self.nodes[n].active = max(self.nodes[n].active, active); n = self.nodes[n].parent }
                }
                func node(_ e: Entry, _ p: String, inside: Bool) -> Int {
                    // Узел нужен у верхних уровней и у самих проектов: по нему видно, живой ли проект.
                    guard !inside, job.depth < (job.temp ? 7 : 6) else { return job.node }
                    self.nodes.append(Node(path: p, parent: job.node, depth: job.depth + 1, temp: job.temp, inode: e.inode))
                    return self.nodes.count - 1
                }
                var profileHeap = -1
                if profile {
                    var h = Heap(path: job.path, shelf: .builds, note: tr("Сборка Rust. Соберётся заново: cargo build", "Rust build. Builds again: cargo build"))
                    h.project = self.owner(job.node)
                    profileHeap = self.heaps.count
                    self.heaps.append(h)
                }
                for (e, p) in next {
                    if profile, Rules.cargo.contains(e.name) {
                        self.heaps[profileHeap].parts.append(p); self.heaps[profileHeap].marks.append(e.inode)
                        stack.append(Job(path: p, node: job.node, heap: profileHeap, depth: job.depth + 1, inside: true))
                        continue
                    }
                    if job.kind == .cargo && !profile { stack.append(Job(path: p, node: node(e, p, inside: false), heap: -1, depth: job.depth + 1, inside: false, kind: job.tag.count < 2 ? .cargo : .plain, tag: job.tag + "·")); continue }
                    let app = job.path == self.home + "/Library/Application Support" ? p : job.app
                    switch self.judge(job, e, p, names) {
                    case .pass: continue
                    case .join(let h):
                        let top = h == job.heap && job.tag.isEmpty && self.heaps[h].path == job.path ? e.name : job.tag
                        stack.append(Job(path: p, node: job.node, heap: h, depth: job.depth + 1, inside: true, tag: h == job.heap ? top : "", app: app))
                    case .cargo: stack.append(Job(path: p, node: node(e, p, inside: false), heap: -1, depth: job.depth + 1, inside: false, kind: .cargo))
                    case .node(let inside):
                        if job.temp, e.inode != 0 { var st = stat(); if lstat(p, &st) != 0 || st.st_uid != me { continue } }
                        stack.append(Job(path: p, node: node(e, p, inside: inside), heap: -1, depth: job.depth + 1, inside: inside || job.inside, temp: job.temp, app: app))
                    case .heap(var h, let only):
                        h.project = job.node
                        let id = self.heaps.count
                        if let only {
                            h.parts = only.map { join(p, $0) }
                            h.marks = h.parts.map(Audit.inode)
                            self.heaps.append(h)
                            for q in h.parts { stack.append(Job(path: q, node: job.node, heap: id, depth: job.depth + 2, inside: true)) }
                            // Остальное в этой папке положила не сборка: смотрим на него как на обычные файлы.
                            stack.append(Job(path: p, node: node(e, p, inside: false), heap: -1, depth: job.depth + 1, inside: false, skip: Set(only)))
                        } else {
                            if h.parts.isEmpty { h.parts = [p]; h.marks = [e.inode] }
                            self.heaps.append(h)
                            stack.append(Job(path: p, node: job.node, heap: id, depth: job.depth + 1, inside: true, app: app))
                        }
                    }
                }
                working -= 1
                gate.broadcast()
                gate.unlock()
            }
        }
    }
    /// Проект, которому принадлежит target: папка на уровень выше него.
    private func owner(_ n: Int) -> Int { var i = n; while i >= 0 { if (nodes[i].path as NSString).lastPathComponent == "target" { return max(0, nodes[i].parent) }; i = nodes[i].parent }; return n }
    static func inode(_ p: String) -> UInt64 { info(p).map { UInt64($0.st_ino) } ?? 0 }

    /// Папка записана в Git вместе с исходниками: это уже не сборка, а часть проекта.
    func tracked(_ path: String) -> Bool {
        var root = (path as NSString).deletingLastPathComponent
        while root.count > home.count {
            if access(root + "/.git", F_OK) == 0 {
                guard let d = FileManager.default.contents(atPath: root + "/.git/index") else { return false }
                return d.range(of: Data((path.dropFirst(root.count + 1) + "/").utf8)) != nil
            }
            root = (root as NSString).deletingLastPathComponent
        }
        return false
    }

    /// Заброшенные папки с работой, которой больше нигде нет: незаписанные правки и неотправленные коммиты.
    private func checkGit(_ cancelled: @escaping () -> Bool) {
        let old = stale(now - 30 * 86_400).map { nodes[$0].path }
        let pairs = repos.compactMap { r in old.first { r == $0 || r.hasPrefix($0 + "/") }.map { ($0, r) } }.prefix(40)
        let gate = NSLock(), safe = ["-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null"]
        DispatchQueue.concurrentPerform(iterations: pairs.count) { i in
            if cancelled() { return }
            let (folder, repo) = pairs[pairs.startIndex + i]
            let dirty = ask("/usr/bin/git", safe + ["status", "--porcelain", "--untracked-files=no"], seconds: 6, in: repo).map { !$0.isEmpty } ?? true
            let alone = ask("/usr/bin/git", safe + ["log", "--branches", "--not", "--remotes", "--oneline", "-1"], seconds: 6, in: repo).map { !$0.isEmpty } ?? true
            if dirty || alone { gate.lock(); unsaved[folder] = dirty ? tr("есть правки, не записанные в Git", "has edits not saved in Git") : tr("есть коммиты, которых больше нигде нет", "has commits that exist nowhere else"); gate.unlock() }
        }
    }

    // MARK: Программы, корзины, хозяева

    private func findApps(_ cancelled: @escaping () -> Bool) {
        for root in appRoots {
            var list = [String]()
            for e in (try? listDirectory(root)) ?? [] where e.isDir && !e.isLink {
                if e.ext == "app" { list.append(e.name) } else if e.isFolder { for x in (try? listDirectory(join(root, e.name))) ?? [] where x.ext == "app" && x.isDir && !x.isLink { list.append(e.name + "/" + x.name) } }
            }
            weighFolders(root, list, cancelled: cancelled) { name, size in
                let p = join(root, name)
                guard let id = Bundle(path: p)?.bundleIdentifier, !id.hasPrefix("com.apple.") else { return }
                let t = lastUsed(p, 0)[p] ?? Audit.used(p) ?? { var st = stat(); return lstat(p, &st) == 0 ? Double(st.st_mtimespec.tv_sec) : now }()
                apps.append(AppInfo(path: p, bytes: size.bytes, used: t))
            }
        }
    }
    /// Корзина Windows на внешнем или сетевом диске: файлы удалены, а место занято. На маке её не видно.
    /// «Корзина, 17 ГБ» ничего не говорит о том, что пропадёт. Называем самое крупное внутри.
    private func nameBins() {
        for i in heaps.indices where heaps[i].shelf == .trash {
            let p = heaps[i].path, win = p.hasSuffix("/$RECYCLE.BIN")
            let names = win ? WindowsBin.inside(p).map { "\($0.name) (\(formatSize($0.size)))" } : ((try? listDirectory(p)) ?? []).filter { $0.name != ".DS_Store" }.sorted { $0.mtime > $1.mtime }.map(\.name)
            if !names.isEmpty { heaps[i].note = tr("Внутри: ", "Inside: ") + names.prefix(4).joined(separator: ", ") + (names.count > 4 ? tr(" и ещё \(names.count - 4)", " and \(names.count - 4) more") : "") }
        }
    }

    private func findBins(_ cancelled: @escaping () -> Bool) {
        for v in drives {
            weighFolders(v, ["$RECYCLE.BIN"], workers: 3, cancelled: cancelled) { name, size in
                if size.bytes >= heapSize { extra.append(Finding(path: join(v, name), shelf: .bins, bytes: size.bytes, used: nil, note: tr("Корзина Windows на диске «\((v as NSString).lastPathComponent)». Файлы в ней уже удалены, но место занимают", "Windows Recycle Bin on “\((v as NSString).lastPathComponent)”. The files are already deleted but take up space"))) }
            }
        }
    }
    /// Место, которым распоряжается сама программа: спрашиваем у неё.
    private func findOwned() {
        for p in Docker.usage() where p.free >= heapSize {
            // Тома — это базы данных и чужие данные. Их не предлагаем никогда.
            if p.kind == "Build Cache" { extra.append(Finding(path: "docker:builder", shelf: .docker, bytes: p.free, used: nil, note: tr("Промежуточные слои старых сборок. Соберутся заново, следующая сборка образа пойдёт дольше", "Intermediate layers of old builds. They build again; the next image build will take longer"))) }
            if p.kind == "Images" { extra.append(Finding(path: "docker:images", shelf: .docker, bytes: p.free, used: nil, note: tr("Образы, на которых ничего не запущено. Скачанные вернутся, а собранные у тебя придётся собирать заново", "Images nothing runs on. Downloaded ones come back, the ones you built will have to be built again"), careful: true)) }
        }
    }

    /// Сколько освободится и чей это клон: копия, сделанная самим маком, места почти не занимает, и удалять её незачем.
    static func clone(_ path: String) -> (own: Int64, id: UInt64)? {
        var list = attrlist()
        list.bitmapcount = 5
        list.forkattr = 0x8 | 0x100
        var buf = [UInt8](repeating: 0, count: 64)
        guard getattrlist(path, &list, &buf, buf.count, UInt32(FSOPT_NOFOLLOW) | 0x20) == 0 else { return nil }
        return buf.withUnsafeBytes { b in (b.loadUnaligned(fromByteOffset: 4, as: Int64.self), b.loadUnaligned(fromByteOffset: 12, as: UInt64.self)) }
    }

    /// Быстрый отпечаток: размер, начало, середина и конец. Полная сверка — перед самим удалением.
    static func print(_ path: String, _ size: Int64) -> String? {
        let fd = open(path, O_RDONLY | O_NOFOLLOW)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        _ = fcntl(fd, F_NOCACHE, 1)
        var h = SHA256()
        let part = 256 * 1024
        var buf = [UInt8](repeating: 0, count: part)
        for at in Set([0, size / 4, size / 2, size * 3 / 4, max(0, size - Int64(part))]).sorted() {
            let n = pread(fd, &buf, part, off_t(at))
            guard n >= 0 else { return nil }
            h.update(data: buf[0..<n])
        }
        return h.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private func findCopies(_ cancelled: @escaping () -> Bool) {
        let groups = Dictionary(grouping: bigs.filter { $0.size >= copySize && $0.solo && Rules.personal.contains(($0.path as NSString).pathExtension.lowercased()) }, by: \.size).values.filter { $0.count > 1 }.map { Array($0) }
        var same = [[Big]]()
        let gate = NSLock()
        DispatchQueue.concurrentPerform(iterations: groups.count) { i in
            if cancelled() { return }
            var by = [String: [Big]]()
            for b in groups[i] { if let k = Audit.print(b.path, b.size) { by[k, default: []].append(b) } }
            let hits = by.values.filter { $0.count > 1 }
            gate.lock(); same += hits; gate.unlock()
        }
        for group in same {
            // Чем больше в пути дат вроде 2026-10-30, тем вернее это чья-то резервная копия.
            func dates(_ p: String) -> Int { p.components(separatedBy: "/").filter { $0.range(of: #"\d{4}-\d{2}-\d{2}"#, options: .regularExpression) != nil }.count }
            // Только по словам и только внутри этого диска: «old» есть и в слове «folder».
            func rank(_ p: String) -> Int {
                let l = String(p.dropFirst(home.count)).lowercased().precomposedStringWithCanonicalMapping, words = Set(l.split { !$0.isLetter }.map(String.init))
                return dates(l) + (l.hasPrefix("/downloads/") ? 2 : 0) + (Audit.looksLikeBackup(p, home) || !words.isDisjoint(with: ["copy", "old", "копия", "старое", "старые"]) ? 3 : 0) // не надпись
                    // Файл из папки сборки мог появиться сам; тот, что человек положил и назвал отдельно, дороже.
                    + (words.isDisjoint(with: ["build", "outputs", "dist", "target", "release", "debug"]) ? 0 : 4)
            }
            // Остаётся та, что лежит на своём месте: не в «Загрузках» и не в резервной копии, а среди равных — старшая.
            let order = group.sorted { (rank($0.path), $0.active, $0.path) < (rank($1.path), $1.active, $1.path) }
            let keep = order[0]
            for b in order.dropFirst() {
                // Копия, сделанная самим маком, места почти не занимает, и удалять её незачем.
                if b.own < b.size / 4 { continue }
                var f = Finding(path: b.path, shelf: .copies, bytes: b.own, used: b.active, note: tr("Такой же файл остаётся на месте", "An identical file stays in place"), apparent: b.disk)
                f.keeper = keep.path; f.marks = [b.inode]
                copies.append(f)
            }
        }
    }

    // MARK: Итог

    /// Самые верхние папки, где всё старое. Внутрь них дальше не смотрим.
    private func stale(_ limit: Double, temp: Bool = false) -> [Int] {
        var kids = [Int: [Int]](), out = [Int]()
        for (i, n) in nodes.enumerated() where n.parent >= 0 && n.temp == temp { kids[n.parent, default: []].append(i) }
        func look(_ i: Int) {
            for k in kids[i] ?? [] {
                let n = nodes[k]
                if !temp && (n.path.hasPrefix(home + "/Library") || n.path.dropFirst(home.count).contains("/.")) { continue }
                let anchor = !temp && n.depth == 1 && Rules.anchors.contains((n.path as NSString).lastPathComponent)
                if !anchor && n.active > 0 && n.active < limit { if n.bytes >= (temp ? heapSize : folderSize) { out.append(k) }; continue }
                look(k)
            }
        }
        for (i, n) in nodes.enumerated() where n.parent < 0 && n.temp == temp { look(i) }
        return out
    }

    static func looksLikeBackup(_ p: String, _ home: String) -> Bool { let l = String(p.dropFirst(home.count)).lowercased().precomposedStringWithCanonicalMapping; return ["backup", "бэкап", "бекап", "резерв", "копия", "архив", "bekap"].contains { l.contains($0) } } // не надпись

    /// Находки при выбранном сроке. Диск заново не читается. Каждый байт попадает только на одну полку.
    public func findings(months: Int, ignoring: Set<String> = []) -> [Finding] {
        let limit = now - Double(months) * 30.4 * 86_400, day = 86_400.0
        var out = [Finding]()
        func skip(_ p: String) -> Bool { ignoring.contains { p == $0 || p.hasPrefix($0 + "/") } }

        for h in heaps where !skip(h.path) && !h.parts.isEmpty {
            let least: Int64 = [.partial, .leftovers].contains(h.shelf) ? heapSize / 10 : h.shelf == .hidden ? heapSize * 25 : h.shelf == .trash ? 1 : heapSize
            // Мерило — что освободится. «Весит 8 ГБ, вернёт 50 МБ» не находка, а обман; но совсем пропажей это тоже не считаем.
            guard h.freed >= least || (h.shelf == .hidden && h.seen >= least) else { continue }
            var note = h.note, careful = h.careful, used: Double? = h.active > 0 ? h.active : nil
            if h.shelf == .builds {
                let project = h.project >= 0 ? nodes[h.project].active : 0
                used = h.active > 0 ? h.active : project
                // Сборку давно не трогали — она не нужна, даже если над самим проектом работают.
                if now - project < 21 * day && now - h.active < 14 * day { careful = true; note += tr(". Проект в работе: следующая сборка пойдёт с нуля", ". The project is active: the next build starts from scratch") }
                else if h.loose { careful = true; note += tr(". Точных версий рядом не записано, могут поставиться другие", ". No exact versions are recorded next to it, so different ones may install") }
            }
            if h.shelf == .versions || h.shelf == .leftovers { if now - h.active < 60 * day && h.shelf == .leftovers { continue } }
            if h.shelf == .hidden {
                let top = h.inner.sorted { $0.value > $1.value }.prefix(3).filter { $0.value >= h.seen / 10 }
                if !top.isEmpty { note += tr(". Больше всего: ", ". Most of it: ") + top.map { "\($0.key) \(formatSize($0.value))" }.joined(separator: ", ") }
            }
            // Остатки одной программы лежат в нескольких местах. Главное из них выбираем всегда одинаково, а не то, что попалось первым.
            let main = h.shelf == .leftovers ? h.parts.filter { !$0.hasSuffix(".plist") }.min() ?? h.parts.min()! : h.path
            var f = Finding(path: main, shelf: h.shelf, bytes: h.shelf == .hidden ? h.seen : h.freed, used: used, note: note, careful: careful, parts: h.parts, apparent: h.seen)
            f.marks = h.marks; f.files = max(1, h.files)
            out.append(f)
        }

        for i in stale(now - 3 * day, temp: true) where !skip(nodes[i].path) {
            let n = nodes[i]
            var f = Finding(path: n.path, shelf: .temp, bytes: n.bytes, used: n.active, note: tr("Временная папка, которую программа за собой не убрала. При перезагрузке мак стёр бы её сам", "A temporary folder that an app left behind. macOS would erase it on restart"), careful: now - n.active < 7 * day)
            f.marks = [n.inode]; f.files = max(1, n.files)
            out.append(f)
        }

        let empty = stale(limit).map { nodes[$0] }.filter { !skip($0.path) }
        for n in empty {
            var f = Finding(path: n.path, shelf: .folders, bytes: n.bytes, used: n.active, note: unsaved[n.path].map { tr("Осторожно: ", "Careful: ") + $0 } ?? (Audit.looksLikeBackup(n.path, home) ? tr("Похоже на резервную копию. Убирай, только если она точно больше не нужна", "Looks like a backup. Remove it only if you surely don't need it") : tr("Внутри ничего не менялось и не открывалось", "Nothing inside was changed or opened")), careful: unsaved[n.path] != nil || Audit.looksLikeBackup(n.path, home))
            f.marks = [n.inode]; f.files = max(1, n.files)
            out.append(f)
        }
        func covered(_ p: String) -> Bool { empty.contains { p.hasPrefix($0.path + "/") } }

        var taken = Set<String>()
        // Внешний диск — хранилище, там «давно не трогали» почти всё. Поэтому копии из старых папок показываем отдельно, а папка легче на их вес.
        for c in copies where (foreign || !covered(c.path)) && !skip(c.path) {
            out.append(c); taken.insert(c.path)
            if let i = out.firstIndex(where: { $0.shelf == .folders && c.path.hasPrefix($0.path + "/") }) { out[i].bytes -= c.bytes; out[i].files -= 1 }
        }
        out.removeAll { $0.shelf == .folders && $0.bytes < heapSize }
        for b in bigs where !covered(b.path) && !taken.contains(b.path) && !skip(b.path) && b.own > 0 {
            let ext = (b.path as NSString).pathExtension.lowercased()
            func add(_ s: Shelf, _ note: String) { var f = Finding(path: b.path, shelf: s, bytes: b.own, used: b.active, note: note, apparent: b.disk); f.marks = [b.inode]; out.append(f) }
            if Rules.installer.contains(ext) {
                if now - b.active > 30 * day && b.own >= heapSize / 4 { add(.installers, tr("Установщик. Если программа уже стоит, он не нужен", "An installer. If the app is already installed, it isn't needed")) }
            } else if b.plain && now - b.active > 14 * day && b.own >= heapSize / 4 { add(.unpacked, tr("Архив, рядом лежит распакованная папка", "An archive with its unpacked folder next to it")) }
            else if b.size >= bigSize && b.active < limit { add(.bigFiles, tr("Большой файл, последний раз трогали ", "A large file, last touched ") + diskSpan((now - b.active) / day)) }
        }
        for a in apps where a.used < limit && a.bytes >= heapSize && !skip(a.path) { out.append(Finding(path: a.path, shelf: .apps, bytes: a.bytes, used: a.used, note: tr("Программу не открывали с тех пор. Её настройки останутся", "The app hasn't been opened since. Its settings stay"))) }
        out += extra.filter { !skip($0.path) }
        for i in out.indices where out[i].shelf == .folders && out.contains(where: { out[i].holds($0) }) { out[i].note += tr(". Уйдёт вся целиком, вместе с тем, что из неё показано отдельно", ". It goes as a whole, together with what is listed separately from it") }
        for i in out.indices where ![.hidden, .bins, .docker, .trash].contains(out[i].shelf) { out[i].holder = out[i].parts.lazy.compactMap { self.busy.holder($0) }.first }
        return out.sorted { $0.bytes > $1.bytes }
    }
}

/// Побайтовая сверка: перед тем как убрать копию, убеждаемся, что она действительно копия.
public func sameContent(_ a: String, _ b: String) -> Bool {
    let x = open(a, O_RDONLY | O_NOFOLLOW), y = open(b, O_RDONLY | O_NOFOLLOW)
    defer { if x >= 0 { close(x) }; if y >= 0 { close(y) } }
    var s = stat(), t = stat()
    guard x >= 0, y >= 0, fstat(x, &s) == 0, fstat(y, &t) == 0, s.st_size == t.st_size, !(s.st_ino == t.st_ino && s.st_dev == t.st_dev) else { return false }
    let n = 4 << 20
    let p = UnsafeMutableRawPointer.allocate(byteCount: n, alignment: 16), q = UnsafeMutableRawPointer.allocate(byteCount: n, alignment: 16)
    defer { p.deallocate(); q.deallocate() }
    while true {
        let i = read(x, p, n)
        guard i >= 0 else { return false }
        if i == 0 { return true }
        var got = 0
        while got < i { let j = read(y, q + got, i - got); if j <= 0 { return false }; got += j }
        if memcmp(p, q, i) != 0 { return false }
    }
}

/// Последняя проверка перед корзиной. С момента просмотра диск мог измениться, поэтому каждое правило проверяется заново.
extension Finding {
    /// Другая находка целиком лежит внутри этой.
    public func holds(_ f: Finding) -> Bool { f.id != id && !f.parts.isEmpty && f.parts.allSatisfy { p in parts.contains { p.hasPrefix($0 + "/") } } }
}

public enum Sweep {
    /// Что убирать и в каком порядке. Вложенное уходит вместе со своей папкой. Копии — последними: если вместе с чем-то ушёл
    /// и оригинал, проверка это увидит и последний экземпляр не тронет.
    public static func order(_ l: [Finding]) -> [Finding] {
        let top = l.filter { f in !l.contains { $0.holds(f) } }
        return top.filter { $0.shelf != .copies } + top.filter { $0.shelf == .copies }
    }
    /// Сколько уйдёт на самом деле, вместе со всем, что лежит внутри.
    public static func weight(_ l: [Finding], among all: [Finding]) -> Int64 {
        order(l).reduce(0) { sum, f in sum + f.bytes + (f.shelf == .folders ? all.reduce(0) { $0 + (f.holds($1) ? $1.bytes : 0) } : 0) }
    }
    /// nil — можно; иначе понятная причина отказа.
    public static func refusal(_ f: Finding, home: String = NSHomeDirectory(), apps: [String] = ["/Applications", NSHomeDirectory() + "/Applications"], temps: [String] = [], busy: Busy = Busy(), running: (String) -> Bool = { _ in false }) -> String? {
        if [.hidden, .bins, .docker, .trash].contains(f.shelf) { return tr("здесь решать тебе самому", "this one is for you to decide") }
        guard !f.parts.isEmpty else { return tr("нечего убирать", "nothing to remove") }
        for (i, p) in f.parts.enumerated() {
            guard let st = info(p) else { return tr("этого уже нет на диске", "it is no longer on the disk") }
            if st.st_mode & S_IFMT == S_IFLNK { return tr("теперь это ссылка, а не то, что было", "it is now a link, not what it was") }
            if i < f.marks.count, f.marks[i] != 0, f.marks[i] != UInt64(st.st_ino) { return st.st_mode & S_IFMT == S_IFDIR ? tr("на этом месте уже другая папка", "there is another folder in its place now") : tr("на этом месте уже другой файл", "there is another file in its place now") }
            // Путь должен вести туда, куда кажется: ни ссылок по дороге, ни «..».
            guard let r = realpath(p, nil) else { return tr("этого уже нет на диске", "it is no longer on the disk") }
            let real = String(cString: r); free(r)
            guard real == p || real == "/private" + p || "/private" + real == p else { return tr("путь ведёт не туда, куда кажется", "the path doesn't lead where it seems to") }
            let inHome = p.hasPrefix(home + "/"), inApps = apps.contains { p.hasPrefix($0 + "/") }, inTemp = temps.contains { p.hasPrefix($0 + "/") }
            guard inHome || (f.shelf == .apps && inApps) || (f.shelf == .temp && inTemp) else { return tr("лежит вне домашней папки", "it is outside your home folder") }
            let dir = (p as NSString).deletingLastPathComponent, name = (p as NSString).lastPathComponent
            if dir == home && (Rules.anchors.contains(name) || Rules.personalData.contains(name) || [".Trash", "$RECYCLE.BIN", "System Volume Information"].contains(name)) { return tr("это основная папка, её убирать нельзя", "it is a main folder and can't be removed") }
            if dir == home + "/Library" { return tr("это системная папка, её убирать нельзя", "it is a system folder and can't be removed") }
            if let who = busy.holder(p) { return tr("сейчас открыто программой «\(who)»", "now in use by “\(who)”") }
        }
        let name = (f.path as NSString).lastPathComponent, dir = (f.path as NSString).deletingLastPathComponent
        switch f.shelf {
        case .builds:
            let inside = Set(((try? listDirectory(f.path)) ?? []).map(\.name)), beside = Set(((try? listDirectory(dir)) ?? []).map(\.name))
            if !Rules.isCargoProfile(inside), Rules.build(name, beside: beside.contains, inside: { inside }) == nil, !(name == "target" && beside.contains("pom.xml")) { return tr("рядом больше нет файла проекта, по которому это соберётся заново", "the project file it would be built from is no longer next to it") }
            if Rules.isCargoProfile(inside) {
                var up = dir, ok = false
                for _ in 0..<4 { if access(up + "/Cargo.toml", F_OK) == 0 { ok = true; break }; up = (up as NSString).deletingLastPathComponent }
                if !ok { return tr("рядом больше нет файла проекта, по которому это соберётся заново", "the project file it would be built from is no longer next to it") }
            }
        case .copies:
            guard let k = f.keeper, sameContent(k, f.path) else { return tr("файлы уже не одинаковые", "the files are no longer identical") }
        case .bigFiles, .installers, .unpacked, .partial:
            if let u = f.used, let st = info(f.path), Double(st.st_mtimespec.tv_sec) > u + 60 { return tr("файл изменился с тех пор, как я его видел", "the file has changed since I looked at it") }
        case .apps: if running(f.path) { return tr("программа сейчас открыта", "the app is running now") }
        case .appCache, .leftovers: if running(name) { return tr("программа сейчас открыта, закрой её сначала", "the app is running now, close it first") }
        default: break
        }
        return nil
    }

    public static func count(_ l: [Finding], among all: [Finding]) -> Int {
        order(l).reduce(0) { sum, f in sum + f.files + (f.shelf == .folders ? all.reduce(0) { $0 + (f.holds($1) ? $1.files : 0) } : 0) }
    }

    /// Убирает наверняка: снимает запреты, если мешают они, и проверяет, что на месте действительно пусто.
    /// forever — мимо корзины: там, где её нет.
    public static func evict(_ paths: [String], forever: Bool, by eraser: Eraser = Eraser()) -> (moved: [Moved], left: [String]) {
        var moved = [Moved](), left = [String]()
        for p in paths where info(p) != nil {
            if eraser.isStopped { left.append(Eraser.stopped); break }
            if forever { if let why = eraser.erase(p) { left.append(why) }; continue }
            func once() -> String? {
                var to: NSURL?
                do { try FileManager.default.trashItem(at: URL(fileURLWithPath: p), resultingItemURL: &to); if let q = to?.path { moved.append(Moved(from: p, to: q)) }; return nil } catch { return error.localizedDescription }
            }
            guard var why = once() else { if info(p) != nil { left.append(tr("место сразу заняли снова", "something took its place right away")) }; continue }
            unlock(p)
            if let again = once() { why = again } else { why = "" }
            if info(p) != nil { left.append(why.isEmpty ? tr("место сразу заняли снова", "something took its place right away") : why) }
        }
        return (moved, left)
    }
    /// Замок «только чтение» и отметка «не изменять» ставятся на свои же файлы, и снять их вправе хозяин.
    private static func unlock(_ p: String) {
        guard let st = info(p), st.st_mode & S_IFMT != S_IFLNK else { return }
        lchflags(p, 0)
        chmod(p, st.st_mode | S_IRUSR | S_IWUSR | (isDirectory(st) ? S_IXUSR : 0))
    }
}
