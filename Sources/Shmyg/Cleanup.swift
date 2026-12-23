import AppKit
import Quartz
import ShmygCore

extension Shelf {
    /// Это уходит сразу насовсем, мимо корзины. В списке такая строка ничем не отличается, но перед уборкой об этом спросим.
    var hasOwner: Bool { self == .docker || self == .trash }
    enum Trust { case safe, look, show }
    var trust: Trust {
        switch self {
        case .builds, .devCache, .appCache, .logs, .partial, .temp, .docker, .trash: return .safe
        case .hidden, .bins: return .show
        default: return .look
        }
    }
    var title: String {
        switch self {
        case .builds: return tr("Сборки проектов", "Project Builds")
        case .devCache: return tr("Скачанные пакеты", "Downloaded Packages")
        case .appCache: return tr("Кэш программ", "App Caches")
        case .logs: return tr("Журналы", "Logs")
        case .partial: return tr("Недокачанное", "Unfinished Downloads")
        case .temp: return tr("Временные папки", "Temporary Folders")
        case .docker: return "Docker"
        case .trash: return tr("Корзина", "Trash")
        case .versions: return tr("Старые версии", "Old Versions")
        case .leftovers: return tr("Остатки программ", "App Leftovers")
        case .installers: return tr("Старые установщики", "Old Installers")
        case .unpacked: return tr("Распакованные архивы", "Unpacked Archives")
        case .bigFiles: return tr("Большие файлы", "Large Files")
        case .folders: return tr("Заброшенные папки", "Forgotten Folders")
        case .apps: return tr("Программы", "Applications")
        case .copies: return tr("Одинаковые файлы", "Identical Files")
        case .hidden: return tr("Данные программ", "App Data")
        case .bins: return tr("Корзина Windows", "Windows Recycle Bin")
        }
    }
    var about: String {
        switch self {
        case .builds: return tr("То, что проект создаёт сам: сборки и скачанные библиотеки. Беру только узнанные части: твои файлы, даже если лежат в той же папке, остаются.", "What a project makes by itself: builds and downloaded libraries. I take only the parts I recognize: your own files stay, even in the same folder.")
        case .devCache: return tr("Пакеты, которые npm, cargo, pip и другие держат про запас. Уберёшь — скачаются снова, когда понадобятся.", "Packages that npm, cargo, pip and others keep in reserve. Remove them and they download again when needed.")
        case .appCache: return tr("Временные файлы программ. Уберёшь — программа создаст их заново, первый запуск будет медленнее. Настройки и твои данные лежат в другом месте.", "Temporary app files. Remove them and the app makes them again; its first start will be slower. Settings and your data live elsewhere.")
        case .logs: return tr("Записи о том, как работали программы. Нужны, только если что-то чинят.", "Records of how apps worked. Needed only when something is being repaired.")
        case .partial: return tr("Загрузки, которые оборвались. Открыть такой файл нельзя.", "Downloads that broke off. Such a file can't be opened.")
        case .temp: return tr("Рабочие папки, которые программы за собой не убрали и три дня не трогали. При перезагрузке мак стёр бы их сам.", "Working folders that apps left behind and haven't touched for three days. macOS would erase them on restart.")
        case .docker: return tr("Docker хранит всё в одном файле, и лишнее оттуда может убрать только он сам. Тома с базами данных не предлагаю никогда. Вернуть убранное нельзя, но оно соберётся заново.", "Docker keeps everything in one file, and only Docker can remove the excess. Volumes with databases are never offered. What is removed can't be restored, but it builds again.")
        case .trash: return tr("Выброшенное занимает место, пока корзину не очистят. После очистки вернуть файлы будет нельзя.", "Discarded files take up space until the Trash is emptied. After that they can't be brought back.")
        case .versions: return tr("Прошлые версии инструментов, рядом с которыми стоит новая. Если какой-то проект просит именно старую, она поставится снова.", "Past versions of tools that have a newer one next to them. If a project asks for the old one, it installs again.")
        case .leftovers: return tr("Программу удалили, а её папки остались. Показываю, только если на маке нет ни её, ни других программ того же издателя и файлы не трогали два месяца.", "The app is gone but its folders remain. Shown only if neither it nor other apps by the same developer are on this Mac and the files haven't been touched for two months.")
        case .installers: return tr("Установщики .dmg и .pkg старше месяца. Программа уже стоит — файл больше не нужен.", ".dmg and .pkg installers older than a month. The app is installed, so the file is no longer needed.")
        case .unpacked: return tr("Архивы, рядом с которыми лежит папка с таким же именем. Похоже, их уже распаковали.", "Archives with a folder of the same name next to them. Looks like they are already unpacked.")
        case .bigFiles: return tr("Большие файлы, которые давно не меняли и не открывали. Если их читает какая-то программа напрямую, мак этого не видит, поэтому проверь сам.", "Large files that haven't been changed or opened for a long time. If an app reads them directly, macOS doesn't see it, so check for yourself.")
        case .folders: return tr("Папки, где за это время не изменился и не открывался ни один файл. Показываю самую верхнюю такую папку.", "Folders where no file was changed or opened in that time. The topmost such folder is shown.")
        case .apps: return tr("Программы, которые давно не открывали. Настройки останутся, поставить снова можно в любой момент.", "Apps you haven't opened for a long time. Their settings stay, and you can install them again at any moment.")
        case .copies: return tr("Файлы с одинаковым содержимым. Один всегда остаётся, где именно, написано у каждого. Перед удалением сверяю их целиком, байт в байт.", "Files with the same content. One always stays; each row says which. Before deleting I compare them in full, byte by byte.")
        case .hidden: return tr("Что занимают программы вне твоих папок. Только показываю: лишнее убирают в самой программе, например игры в Steam.", "What apps take up outside your folders. For information only: remove the excess in the app itself, for example games in Steam.")
        case .bins: return tr("На мак эта корзина не похожа, поэтому её не видно, а место она держит. Очистить её проще всего с компьютера на Windows.", "This bin doesn't look like the Mac's own, so you can't see it, yet it takes up space. It is easiest to empty from a Windows computer.")
        }
    }
    var symbol: String {
        switch self {
        case .builds: return "hammer.fill"
        case .devCache: return "shippingbox.fill"
        case .appCache: return "bolt.horizontal.fill"
        case .logs: return "text.alignleft"
        case .partial: return "arrow.down.app.fill"
        case .temp: return "clock.fill"
        case .docker: return "cube.box.fill"
        case .trash: return "trash.fill"
        case .versions: return "clock.arrow.circlepath"
        case .leftovers: return "puzzlepiece.fill"
        case .installers: return "opticaldisc.fill"
        case .unpacked: return "archivebox.fill"
        case .bigFiles: return "doc.fill"
        case .folders: return "folder.fill"
        case .apps: return "square.grid.2x2.fill"
        case .copies: return "doc.on.doc.fill"
        case .hidden: return "gearshape.fill"
        case .bins: return "trash.circle"
        }
    }
    static func color(_ t: Trust) -> NSColor { t == .safe ? Theme.accent : t == .look ? Theme.hex(0xF0A03C) : Theme.hex(0x8A97A5) }
}

/// Идущая уборка: сколько всего, сколько уже ушло и сколько ещё ждать.
final class Work {
    let files: Int, bytes: Int64, eraser = Eraser(), began = Date()
    /// Что происходит сейчас: «Закрываю программы», «Docker убирает лишнее».
    var stage = "", dirty = false
    private var shown = 0.0
    init(files: Int, bytes: Int64) { self.files = max(1, files); self.bytes = max(1, bytes) }
    /// Время уходит в основном на число файлов, поэтому оно и главное. Назад не едет.
    var done: Double {
        let s = eraser.snapshot()
        shown = max(shown, min(0.995, 0.75 * min(1, Double(s.files) / Double(files)) + 0.25 * min(1, Double(s.bytes) / Double(bytes))))
        return shown
    }
    var percent: Int { Int(done * 100) }
    var left: String {
        let t = Date().timeIntervalSince(began), d = done
        guard t > 4, d > 0.01 else { return "" }
        let s = t * (1 - d) / d
        return s < 60 ? tr("осталось меньше минуты", "less than a minute left") : s < 3600 ? tr("осталось около \(Int(s / 60) + 1) мин", "about \(Int(s / 60) + 1) min left") : tr("осталось около \(Int(s / 3600)) ч \(Int(s / 60) % 60) мин", "about \(Int(s / 3600)) h \(Int(s / 60) % 60) min left")
    }
}

/// Один диск в «Уборке»: свой просмотр, свои находки, свой выбор. Пока смотрим один, другой продолжает считаться.
final class Desk {
    let root: String, name: String
    var audit: Audit
    var all = [Finding](), lines = [Cleanup.Line](), picked = Set<String>(), scope = Cleanup.Scope.all
    var running = false, scanning = false, stopped = false, seen = false
    var live = [Shelf: Int64](), token = Generation(), dropped = [String]()
    /// Есть ли у диска корзина. Нет — всё удаляется сразу насовсем.
    var hasTrash = true
    var space: (free: Int64, total: Int64)?
    init(_ root: String, _ name: String, _ audit: Audit) { self.root = root; self.name = name; self.audit = audit }
    var isMac: Bool { !audit.foreign }
    var work: Work?
    /// Где уборка идёт прямо сейчас, даже если её окно закрыли.
    static var active = [Desk]()
    /// Когда закончили просмотр и разложены ли находки по полкам.
    var at: Date?, sorted = true
    var isSlow: Bool { !isMac && Disks.of(root).isRemote }
    /// Внешний диск, тем более сетевой, читается долго. Начатое доводим до конца и помним, даже если уборку закрыли.
    static var kept = [String: Desk]()
}

/// «Уборка»: показывает, что занимает место зря. Сама не удаляет ничего, а выбранное уносит только в корзину.
final class Cleanup: Panel, NSTableViewDataSource, NSTableViewDelegate, NSMenuItemValidation, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    private(set) static var shared: Cleanup?
    /// Открывается внутри окна, поверх всего. Второй раз не открывается: показываем то окно, где она уже есть.
    /// disk — корень диска, на котором нажали «Уборка»; без него открываем там, где стоит человек.
    static func show(in window: Browser? = nil, disk: String? = nil) {
        func at(_ l: [Desk]) -> Int? { disk.flatMap { d in l.firstIndex { d == "/" ? $0.isMac : $0.root == d } } }
        if let c = shared { if let i = at(c.desks) { c.choose(i) }; c.host?.window?.makeKeyAndOrderFront(nil); return }
        let b = window ?? NSApp.keyWindow?.windowController as? Browser ?? Browser.all.first ?? Browser.open(NSHomeDirectory())
        let list = found(), c = Cleanup(list)
        // Начинаем с того диска, на котором человек стоит. Остальные ждут, пока их выберут.
        // А если где-то уборка уже идёт, показываем её.
        c.point(at(list) ?? list.firstIndex { $0.work != nil } ?? list.firstIndex { !$0.isMac && (b.path == $0.root || b.path.hasPrefix($0.root + "/")) } ?? 0)
        c.put(over: b)
        c.enter()
    }
    /// Проверки подставляют сюда свои диски.
    static var found: () -> [Desk] = { disks() }
    /// Мак и каждый подключённый диск. Открытые установщики .dmg — не диски.
    static func disks() -> [Desk] {
        [Desk.kept[NSHomeDirectory()] ?? Desk(NSHomeDirectory(), tr("Диск мака", "Mac Disk"), fresh())] + volumes().filter { $0.path != "/" && Disks.of($0.path) != .image && Disks.of($0.path) != .inner }.map { Desk.kept[$0.path] ?? Desk($0.path, $0.name, abroad($0.path)) }
    }
    static func abroad(_ root: String) -> Audit { Audit(home: root, apps: [], foreign: true) }
    static let temps: [String] = ["/private/tmp", (NSTemporaryDirectory() as NSString).standardizingPath]
    static func fresh() -> Audit {
        Audit(temps: temps,
              // Мак помнит программы, даже если они лежат не в «Программах».
              installed: { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil })
    }
    private(set) weak var host: Browser?
    private var veil: Veil?
    func put(over b: Browser) {
        guard let root = b.window?.contentView else { return }
        Cleanup.shared = self
        host = b
        let v = Veil(self, least: NSSize(width: 980, height: 680), most: NSSize(width: 1180, height: 860))
        veil = v
        b.veil = v
        v.cover(root, focus: list)
        b.window?.makeKeyAndOrderFront(nil)
    }
    /// Закрыть можно в любой момент: и проверка внешнего диска, и начатая уборка дойдут до конца сами.
    @objc func dismiss() {
        for d in desks { if d.work != nil { Desk.kept[d.root] = d } else if d.isMac { d.token.stop() } else if d.seen && !d.stopped { d.picked = []; d.scope = .all; Desk.kept[d.root] = d } }
        timer?.invalidate()
        Hint.hide()
        if QLPreviewPanel.sharedPreviewPanelExists(), QLPreviewPanel.shared().isVisible { QLPreviewPanel.shared().orderOut(nil) }
        // Просмотр занимает память; закрыли — отдаём, в следующий раз посмотрим свежим взглядом.
        NotificationCenter.default.removeObserver(self)
        Cleanup.shared = nil
        host?.veil = nil
        veil?.lift()
        host?.checkAccess()
        host?.focusTable()
        host?.refresh(nil)
    }
    /// ⌘W закрывает уборку, а не вкладку под ней.
    @objc func closeTab(_ s: Any?) { dismiss() }
    override func cancelOperation(_ s: Any?) { dismiss() }

    enum Line: Equatable { case all, head(String, Shelf.Trust), shelf(Shelf) }
    /// Что открыто справа: всё сразу, целая группа или одна полка.
    enum Scope: Equatable { case all, group(Shelf.Trust), shelf(Shelf) }
    let desks: [Desk]
    private(set) var cur: Desk
    // Всё, что ниже, относится к открытому сейчас диску.
    var scope: Scope { get { cur.scope } set { cur.scope = newValue } }
    var shelf: Shelf? { if case .shelf(let s) = scope { return s } else { return nil } }
    private func shows(_ f: Finding, _ s: Scope) -> Bool {
        switch s {
        case .all: return f.shelf.trust != .show
        case .group(let t): return f.shelf.trust == t
        case .shelf(let x): return f.shelf == x
        }
    }
    private func line(_ s: Scope) -> Int? {
        lines.firstIndex { l in
            switch (l, s) {
            case (.all, .all): return true
            case (.head(_, let a), .group(let b)): return a == b
            case (.shelf(let a), .shelf(let b)): return a == b
            default: return false
            }
        }
    }
    var audit: Audit { cur.audit }
    var home: String { cur.root }
    var all: [Finding] { get { cur.all } set { cur.all = newValue } }
    var lines: [Line] { get { cur.lines } set { cur.lines = newValue } }
    var picked: Set<String> { get { cur.picked } set { cur.picked = newValue } }
    var running: Bool { cur.running }
    var scanning: Bool { cur.scanning }
    private(set) var rows = [Finding]()
    private var timer: Timer?
    var months: Int { get { UserDefaults.standard.object(forKey: "cleanupMonths") as? Int ?? 3 } set { UserDefaults.standard.set(newValue, forKey: "cleanupMonths") } }
    var ignored: Set<String> { get { Set(UserDefaults.standard.stringArray(forKey: "cleanupIgnore") ?? []) } set { UserDefaults.standard.set(Array(newValue), forKey: "cleanupIgnore") } }

    let headline = NSTextField(labelWithString: ""), sub = NSTextField(labelWithString: "")
    let map = SpaceBar()
    let shelves = ShelfTable(), list = SweepTable()
    private let about = AboutCard()
    private let period = NSSegmentedControl(labels: [tr("1 мес", "1 mo"), tr("3 мес", "3 mo"), tr("6 мес", "6 mo"), tr("год", "1 year")], trackingMode: .selectOne, target: nil, action: nil)
    let total = NSTextField(labelWithString: ""), note = NSTextField(labelWithString: "")
    let allB = NSButton(title: tr("Выбрать всё", "Select All"), target: nil, action: nil), safeB = NSButton(title: tr("Только безопасное", "Safe Only"), target: nil, action: nil), noneB = NSButton(title: tr("Снять", "Clear"), target: nil, action: nil)
    let go = BigButton()
    private(set) var again: FlatButton!, halt: FlatButton!, shut: FlatButton!
    let disksB = NSSegmentedControl(labels: [], trackingMode: .selectOne, target: nil, action: nil)
    private let empty = NSTextField(labelWithString: "")
    private let spin = NSProgressIndicator()
    let toast = Toast()

    convenience init(_ audit: Audit, home: String) { self.init([Desk(home, tr("Диск", "Disk"), audit)]) }
    init(_ desks: [Desk]) {
        self.desks = desks; cur = desks[0]
        super.init(Theme.surface)
        build(self)
        NotificationCenter.default.addObserver(self, selector: #selector(filesChanged), name: .filesChanged, object: nil)
    }
    required init?(coder: NSCoder) { fatalError() }
    // Щелчок по пустому месту карточки остаётся в ней.
    override func mouseDown(with e: NSEvent) { window?.makeFirstResponder(list) }
    override func keyDown(with e: NSEvent) { if e.keyCode == 53 { dismiss() } else { super.keyDown(with: e) } }

    private func build(_ root: NSView) {
        headline.font = .systemFont(ofSize: 24, weight: .bold)
        headline.textColor = Theme.text
        sub.font = .systemFont(ofSize: 12.5)
        sub.textColor = Theme.dim
        again = FlatButton("arrow.clockwise", tr("Проверить заново", "Check Again"), tr("Ещё раз просмотреть диск. Занимает меньше минуты", "Look through the disk once more"), keys: "⌘R", caption: tr("Проверить заново", "Check Again"), target: self, action: #selector(rescan))
        halt = FlatButton("stop.fill", tr("Остановить", "Stop"), tr("Прервать. Что уже удалено, не вернётся, всё остальное останется на месте", "Interrupt. What is already deleted won't come back; everything else stays"), caption: tr("Остановить", "Stop"), target: self, action: #selector(stop))
        halt.symbolSize = 11
        shut = FlatButton("xmark", tr("Закрыть уборку", "Close Cleanup"), tr("Вернуться к файлам", "Back to your files"), keys: "Esc", target: self, action: #selector(dismiss))
        shut.symbolSize = 13
        halt.tint = Kind.pdf.color
        disksB.segmentCount = desks.count
        for (i, d) in desks.enumerated() { disksB.setLabel(d.name, forSegment: i); disksB.setImage(Icons.symbol(d.isMac ? "internaldrive" : Disks.of(d.root).symbol, d.name), forSegment: i) }
        disksB.selectedSegment = 0
        disksB.target = self
        disksB.action = #selector(diskChosen)
        disksB.controlSize = .large
        disksB.isHidden = desks.count < 2
        Hint.attach(disksB, tr("Какой диск разбирать", "Which disk to clean"), tr("Каждый проверяется отдельно. Пока смотришь один, другой продолжает считаться", "Each is checked separately. While you look at one, the other keeps counting"))
        spin.style = .spinning
        spin.controlSize = .small
        spin.isDisplayedWhenStopped = false
        for t in [shelves, list] as [NSTableView] {
            t.addTableColumn(NSTableColumn(identifier: .init("one")))
            t.headerView = nil
            t.style = .plain
            t.backgroundColor = .clear
            t.intercellSpacing = .zero
            t.focusRingType = .none
            t.dataSource = self
            t.delegate = self
            t.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        }
        shelves.setAccessibilityLabel(tr("Полки", "Shelves"))
        list.setAccessibilityLabel(tr("Находки", "Findings"))
        list.owner = self
        shelves.owner = self
        list.allowsMultipleSelection = true
        period.target = self
        period.action = #selector(periodChanged)
        period.selectedSegment = [1, 3, 6, 12].firstIndex(of: months) ?? 1
        period.controlSize = .regular
        Hint.attach(period, tr("Что считать забытым", "What counts as forgotten"), tr("Сколько времени файл должен пролежать без дела. Диск заново не читается", "How long a file has to lie unused. The disk is not read again"))
        for (b, a) in [(allB, #selector(pickEverything)), (safeB, #selector(pickSafe)), (noneB, #selector(pickNone))] { b.target = self; b.action = a; b.bezelStyle = .rounded }
        Hint.attach(allB, tr("Выбрать всё", "Select All"), tr("Отметит каждую находку в этом списке, и спорные, и занятые программами. Кого придётся закрыть, спрошу перед уборкой", "Checks every finding in this list, including doubtful ones and those in use. I'll ask before closing any app"))
        Hint.attach(safeB, tr("Только безопасное", "Safe Only"), tr("Отметит то, что вернётся само, если понадобится. Спорное, забытое, копии и занятое программами не тронет", "Checks what comes back by itself when needed. Leaves doubtful, forgotten, duplicate and in-use items alone"))
        Hint.attach(noneB, tr("Снять", "Clear"), tr("Убрать все галочки в этом списке", "Uncheck everything in this list"))
        let choose = NSStackView(views: [allB, safeB, noneB])
        choose.spacing = 6
        go.target = self
        go.action = #selector(sweep)
        go.keyEquivalent = ""
        total.font = .systemFont(ofSize: 13, weight: .semibold)
        total.textColor = Theme.text
        note.font = .systemFont(ofSize: 11.5)
        note.textColor = Theme.dim
        empty.font = .systemFont(ofSize: 14)
        empty.textColor = Theme.dim
        empty.alignment = .center
        empty.maximumNumberOfLines = 3

        let top = Panel(Theme.surface, edges: [.minY]), side = Panel(Theme.sidebar, edges: [.maxX]), body = Panel(Theme.surface), foot = Panel(Theme.sidebar, edges: [.maxY])
        let menuScroll = NSScrollView(), listScroll = NSScrollView()
        for (s, d) in [(menuScroll, shelves as NSView), (listScroll, list)] { s.documentView = d; slim(s); s.automaticallyAdjustsContentInsets = false }
        menuScroll.contentInsets = NSEdgeInsets(top: 8, left: 0, bottom: 10, right: 0)
        func add(_ v: NSView, to p: NSView) { v.translatesAutoresizingMaskIntoConstraints = false; p.addSubview(v) }
        for v in [top, side, body, foot] { add(v, to: root) }
        for v in [headline, sub, map, again, halt, spin, shut, disksB] as [NSView] { add(v, to: top) }
        let extra: CGFloat = desks.count < 2 ? 0 : 38
        add(menuScroll, to: side)
        for v in [about, period, choose, listScroll, empty, toast] as [NSView] { add(v, to: body) }
        for v in [total, note, go] as [NSView] { add(v, to: foot) }
        sub.lineBreakMode = .byTruncatingMiddle
        sub.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        note.lineBreakMode = .byTruncatingTail
        note.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo: root.topAnchor), top.leadingAnchor.constraint(equalTo: root.leadingAnchor), top.trailingAnchor.constraint(equalTo: root.trailingAnchor), top.heightAnchor.constraint(equalToConstant: 132 + extra),
            disksB.leadingAnchor.constraint(equalTo: top.leadingAnchor, constant: 22), disksB.topAnchor.constraint(equalTo: top.topAnchor, constant: 16),
            headline.topAnchor.constraint(equalTo: top.topAnchor, constant: 20 + extra), headline.leadingAnchor.constraint(equalTo: top.leadingAnchor, constant: 24),
            sub.topAnchor.constraint(equalTo: headline.bottomAnchor, constant: 3), sub.leadingAnchor.constraint(equalTo: headline.leadingAnchor), sub.trailingAnchor.constraint(lessThanOrEqualTo: extra > 0 ? top.trailingAnchor : again.leadingAnchor, constant: -16),
            shut.trailingAnchor.constraint(equalTo: top.trailingAnchor, constant: -14), shut.topAnchor.constraint(equalTo: top.topAnchor, constant: 18),
            again.trailingAnchor.constraint(equalTo: shut.leadingAnchor, constant: -6), again.topAnchor.constraint(equalTo: shut.topAnchor),
            halt.trailingAnchor.constraint(equalTo: again.trailingAnchor), halt.topAnchor.constraint(equalTo: again.topAnchor),
            spin.leadingAnchor.constraint(equalTo: headline.trailingAnchor, constant: 12), spin.centerYAnchor.constraint(equalTo: headline.centerYAnchor),
            map.leadingAnchor.constraint(equalTo: headline.leadingAnchor), map.trailingAnchor.constraint(equalTo: top.trailingAnchor, constant: -24), map.topAnchor.constraint(equalTo: sub.bottomAnchor, constant: 12), map.heightAnchor.constraint(equalToConstant: 40),
            side.topAnchor.constraint(equalTo: top.bottomAnchor), side.leadingAnchor.constraint(equalTo: root.leadingAnchor), side.widthAnchor.constraint(equalToConstant: 268), side.bottomAnchor.constraint(equalTo: foot.topAnchor),
            menuScroll.topAnchor.constraint(equalTo: side.topAnchor), menuScroll.leadingAnchor.constraint(equalTo: side.leadingAnchor), menuScroll.trailingAnchor.constraint(equalTo: side.trailingAnchor, constant: -1), menuScroll.bottomAnchor.constraint(equalTo: side.bottomAnchor),
            body.topAnchor.constraint(equalTo: top.bottomAnchor), body.leadingAnchor.constraint(equalTo: side.trailingAnchor), body.trailingAnchor.constraint(equalTo: root.trailingAnchor), body.bottomAnchor.constraint(equalTo: foot.topAnchor),
            about.topAnchor.constraint(equalTo: body.topAnchor, constant: 14), about.leadingAnchor.constraint(equalTo: body.leadingAnchor, constant: 18), about.trailingAnchor.constraint(equalTo: body.trailingAnchor, constant: -18),
            choose.topAnchor.constraint(equalTo: about.bottomAnchor, constant: 10), choose.leadingAnchor.constraint(equalTo: about.leadingAnchor),
            period.centerYAnchor.constraint(equalTo: choose.centerYAnchor), period.trailingAnchor.constraint(equalTo: about.trailingAnchor),
            listScroll.topAnchor.constraint(equalTo: choose.bottomAnchor, constant: 8), listScroll.leadingAnchor.constraint(equalTo: body.leadingAnchor), listScroll.trailingAnchor.constraint(equalTo: body.trailingAnchor), listScroll.bottomAnchor.constraint(equalTo: body.bottomAnchor),
            empty.centerXAnchor.constraint(equalTo: body.centerXAnchor), empty.centerYAnchor.constraint(equalTo: body.centerYAnchor),
            toast.centerXAnchor.constraint(equalTo: body.centerXAnchor), toast.bottomAnchor.constraint(equalTo: body.bottomAnchor, constant: -14),
            foot.leadingAnchor.constraint(equalTo: root.leadingAnchor), foot.trailingAnchor.constraint(equalTo: root.trailingAnchor), foot.bottomAnchor.constraint(equalTo: root.bottomAnchor), foot.heightAnchor.constraint(equalToConstant: 60),
            total.leadingAnchor.constraint(equalTo: foot.leadingAnchor, constant: 24), total.topAnchor.constraint(equalTo: foot.topAnchor, constant: 13),
            note.leadingAnchor.constraint(equalTo: total.leadingAnchor), note.topAnchor.constraint(equalTo: total.bottomAnchor, constant: 2), note.trailingAnchor.constraint(lessThanOrEqualTo: go.leadingAnchor, constant: -16),
            go.trailingAnchor.constraint(equalTo: foot.trailingAnchor, constant: -20), go.centerYAnchor.constraint(equalTo: foot.centerYAnchor),
        ])
        refresh()
    }

    // MARK: Просмотр диска

    @objc func rescan() {
        guard !running else { return }
        cur.audit = cur.isMac ? Cleanup.fresh() : Cleanup.abroad(cur.root)
        scan()
    }
    @objc private func diskChosen() { choose(disksB.selectedSegment) }
    /// Для снимков: встать на диск, ничего не запуская.
    func point(_ i: Int) { cur = desks[i]; disksB.selectedSegment = i }
    func choose(_ i: Int) {
        guard desks.indices.contains(i), desks[i] !== cur else { return }
        point(i)
        toast.hide()
        enter()
    }
    /// Показать открытый диск: ещё не смотрели — посмотреть, смотрели — сразу готовое.
    func enter() {
        if !cur.seen { scan() } else { if !cur.sorted && !cur.scanning { sort(cur) }; clock(); refresh(); tick() }
        if !rows.isEmpty { list.scrollRowToVisible(0) }
    }

    private func clock() {
        guard timer?.isValid != true else { return }
        let t = Timer(timeInterval: 0.12, repeats: true) { [weak self] me in
            guard let self, self.desks.contains(where: { $0.scanning || $0.work != nil }) else { me.invalidate(); return }
            self.tick()
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
    func scan(then: (() -> Void)? = nil) {
        let d = cur, t = Generation(), a = d.audit
        d.token.stop()
        d.token = t
        d.running = true; d.scanning = true; d.stopped = false; d.seen = true
        d.all = []; d.picked = []; d.scope = .all; d.lines = []; d.live = [:]
        measure(d)
        refresh()
        tick()
        clock()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            a.run(cancelled: { t.stopped })
            // Корзины может не быть: на сетевых дисках её обычно и нет. Узнаём до вопроса, а не после удаления.
            let trash = Cleanup.bin(d)
            onMain {
                guard !t.stopped else { return }
                if !a.isMock { UserDefaults.standard.set([Double(a.snapshot().bytes), Double(a.snapshot().files)], forKey: "cleanupPace" + (d.isMac ? "" : ":" + d.name)) }
                d.running = false; d.scanning = false; d.hasTrash = trash; d.at = Date(); d.sorted = false
                guard let self, Cleanup.shared === self || self.window != nil else { return }
                self.sort(d)
                if d === self.cur { self.refresh() }
                then?()
            }
        }
    }
    @objc func stop() {
        if let w = cur.work { w.eraser.stop(); tick(); return }
        guard scanning else { return }
        cur.token.stop()
        cur.running = false; cur.scanning = false; cur.stopped = true
        cur.lines = []; cur.live = [:]
        refresh()
    }
    static func bin(_ d: Desk) -> Bool { d.isMac || (try? FileManager.default.url(for: .trashDirectory, in: .userDomainMask, appropriateFor: URL(fileURLWithPath: d.root), create: false)) != nil }
    /// Сетевой диск может задуматься, поэтому место на нём спрашиваем в стороне.
    private func measure(_ d: Desk) {
        diskQueue.async { [weak self] in
            let s = capacity(d.root), trash = Cleanup.bin(d)
            onMain { if d.scanning { d.hasTrash = trash; self?.updateFoot() }; if let s { d.space = s; if let self, d === self.cur { d.scanning ? self.tick() : self.refresh() } } }
        }
    }

    /// Ход уборки: проценты, сколько ушло из скольких, сколько ждать.
    private func show(_ w: Work) {
        if w.dirty { w.dirty = false; refresh() }
        let s = w.eraser.snapshot(), whole = NumberFormatter.whole
        headline.stringValue = w.eraser.isStopped ? tr("Останавливаю…", "Stopping…") : w.stage.isEmpty ? tr("Удаляю · \(w.percent)%", "Deleting · \(w.percent)%") : w.stage
        let name = s.path.hasPrefix(home + "/") ? String(s.path.dropFirst(home.count + 1)) : (s.path as NSString).lastPathComponent
        sub.stringValue = [w.left, s.files > 0 ? tr("\(whole(s.files)) из \(whole(max(w.files, s.files))) файлов", "\(whole(s.files)) of \(whole(max(w.files, s.files))) files") : "", name].filter { !$0.isEmpty }.joined(separator: "   ·   ")
        map.erase(done: w.done, gone: min(s.bytes, w.bytes), left: max(0, w.bytes - s.bytes))
        halt.isEnabled = !w.eraser.isStopped
    }

    /// Полоса, счётчики и полки растут прямо по ходу просмотра.
    private func tick() {
        if let w = cur.work { show(w); return }
        guard scanning else { return }
        let p = audit.snapshot()
        headline.stringValue = p.stage.isEmpty ? tr("Начинаю…", "Starting…") : p.stage + "…"
        sub.stringValue = p.step == 0 ? tr("Просмотрено файлов: \(p.files.formatted(.number.locale(Locale(identifier: "ru_RU"))))   \((p.path as NSString).abbreviatingWithTildeInPath)", "Files checked: \(NumberFormatter.whole(p.files))   \((p.path as NSString).abbreviatingWithTildeInPath)") : tr("Шаг \(p.step + 1) из 4. Ничего не удаляю, только смотрю", "Step \(p.step + 1) of 4. Deleting nothing, only looking")
        if cur.isSlow { sub.stringValue = tr("Просмотрено файлов: \(p.files.formatted(.number.locale(Locale(identifier: "ru_RU")))). По сети это несколько минут, можно закрыть: проверка продолжится", "Files checked: \(NumberFormatter.whole(p.files)). Over the network this takes a few minutes; you can close this, the check goes on") }
        cur.live = p.shelves
        let shown = Shelf.allCases.filter { cur.live[$0, default: 0] > 1_000_000 || (cur.live[$0] != nil && audit.isMock) }
        var next: [Line] = shown.isEmpty ? [] : [.all]
        for (name, trust) in Cleanup.groups { let has = shown.filter { $0.trust == trust }; if !has.isEmpty { next.append(.head(name, trust)); next += has.map(Line.shelf) } }
        if next != lines { lines = next; shelves.reloadData() } else if !lines.isEmpty {
            shelves.enumerateAvailableRowViews { v, r in if r < self.lines.count, let c = v.view(atColumn: 0) as? ShelfCell { self.fill(c, self.lines[r]) } }
        }
        guard let c = cur.space else { return }
        // Сколько всего предстоит, знаем по прошлому разу; в первый раз прикидываем по занятому месту.
        // Большие файлы идут рывками, мелкие ровно, поэтому считаем и по объёму, и по числу.
        let pace = UserDefaults.standard.array(forKey: "cleanupPace" + (cur.isMac ? "" : ":" + cur.name)) as? [Double] ?? [Double(c.total - c.free) * 0.75, 2_000_000]
        let done = p.step == 0 ? min(0.9, 0.9 * (Double(p.bytes) / max(1, pace[0]) + Double(p.files) / max(1, pace[1])) / 2) : [0.9, 0.92, 0.94, 0.97][p.step]
        let trash = cur.live.reduce(Int64(0)) { $0 + ($1.key.trust == .safe ? $1.value : 0) }
        map.scan(total: c.total, free: c.free, done: done, seen: p.bytes, trash: trash)
    }
    private static let groups: [(String, Shelf.Trust)] = [(tr("Хлам, вернётся сам", "Junk, comes back by itself"), .safe), (tr("Забытое, реши сам", "Forgotten, you decide"), .look), (tr("Для сведения", "For information"), .show)]
    private func fill(_ v: ShelfCell, _ line: Line) {
        switch line {
        case .all: v.show(line, scanning ? cur.live.reduce(0) { $0 + ($1.key.trust != .show ? $1.value : 0) } : sum(.safe) + sum(.look), picked.count)
        case .shelf(let s): v.show(line, scanning ? cur.live[s, default: 0] : sum(s), all.filter { $0.shelf == s && picked.contains($0.id) }.count)
        case .head(_, let k): v.show(line, sum(k), 0)
        }
    }

    func reload() { sort(cur); refresh() }
    private func sort(_ d: Desk) {
        d.sorted = true
        d.all = d.audit.findings(months: months, ignoring: ignored)
        // Кэш подписываем именем программы, а если её на маке уже нет — так и говорим.
        for i in d.all.indices where d.all[i].shelf == .appCache && d.all[i].note.isEmpty { d.all[i] = named(d.all[i]) }
        d.picked.formIntersection(d.all.map(\.id))
        d.lines = d.all.contains { $0.shelf.trust != .show } ? [.all] : []
        func sum(_ s: Shelf) -> Int64 { d.all.reduce(0) { $0 + ($1.shelf == s ? $1.bytes : 0) } }
        for (name, trust) in Cleanup.groups {
            let has = Shelf.allCases.filter { s in s.trust == trust && d.all.contains { $0.shelf == s } }.sorted { sum($0) > sum($1) }
            if !has.isEmpty { d.lines.append(.head(name, trust)); d.lines += has.map(Line.shelf) }
        }
        if d === cur, line(d.scope) == nil { d.scope = .all }
    }
    private func named(_ f: Finding) -> Finding {
        let id = (f.path as NSString).lastPathComponent
        let app = id.contains(".") ? NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) : nil
        let text = app.map { tr("Кэш программы «\($0.deletingPathExtension().lastPathComponent)». Создастся заново", "Cache of “\($0.deletingPathExtension().lastPathComponent)”. It will be made again") }
            ?? (id.split(separator: ".").count > 2 ? tr("Кэш программы, которой на маке уже нет", "Cache of an app that is no longer on this Mac") : tr("Кэш «\(id)». Программа создаст его заново", "Cache “\(id)”. The app will make it again"))
        var g = Finding(path: f.path, shelf: f.shelf, bytes: f.bytes, used: f.used, note: text, careful: f.careful, parts: f.parts, apparent: f.apparent)
        g.holder = f.holder; g.marks = f.marks; g.keeper = f.keeper
        return g
    }
    func sum(_ s: Shelf, _ fit: (Finding) -> Bool = { _ in true }) -> Int64 { all.reduce(0) { $0 + ($1.shelf == s && fit($1) ? $1.bytes : 0) } }
    private func sum(_ t: Shelf.Trust, _ fit: (Finding) -> Bool = { _ in true }) -> Int64 { all.reduce(0) { $0 + ($1.shelf.trust == t && fit($1) ? $1.bytes : 0) } }

    func refresh() {
        rows = all.filter { shows($0, scope) }
        running ? spin.startAnimation(nil) : spin.stopAnimation(nil)
        shelves.reloadData()
        if !scanning, let i = line(scope) { shelves.selectRowIndexes([i], byExtendingSelection: false) }
        list.reloadData()
        again.isHidden = scanning || cur.work != nil
        again.isEnabled = !running
        halt.isHidden = !scanning && cur.work == nil
        halt.isEnabled = true
        if cur.stopped {
            headline.stringValue = tr("Проверка остановлена", "Check stopped")
            sub.stringValue = tr("Ничего не тронуто. Нажми «Проверить заново», когда будет удобно", "Nothing was touched. Click “Check Again” whenever you like")
            if let c = cur.space { map.show(total: c.total, free: c.free, parts: []) }
        } else if !running {
            let safe = sum(.safe) { !$0.careful && !$0.busy && $0.shelf != .trash }, active = sum(.builds) { $0.careful }, look = sum(.look)
            headline.stringValue = all.isEmpty ? tr("Чисто", "All clean") : tr("Можно спокойно убрать ", "Safe to remove: ") + formatSize(safe)
            sub.stringValue = [active > 0 ? tr("ещё \(formatSize(active)) — сборки проектов в работе", "\(formatSize(active)) more are builds of active projects") : "", look > 0 ? tr("\(formatSize(look)) стоит посмотреть самому", "\(formatSize(look)) worth a look yourself") : "", cur.isMac ? "" : cur.at.map { tr("проверено ", "checked ") + humanDate($0.timeIntervalSince1970).lowercased() } ?? "", tr("просмотрено \(audit.snapshot().files.formatted(.number.locale(Locale(identifier: "ru_RU")))) файлов", "\(NumberFormatter.whole(audit.snapshot().files)) files checked")].filter { !$0.isEmpty }.joined(separator: "   ·   ")
            if let c = cur.space { map.show(total: c.total, free: c.free, parts: [(tr("хлам", "junk"), Shelf.color(.safe), sum(.safe)), (tr("забытое", "forgotten"), Shelf.color(.look), look)]) }
        }
        let none = all.isEmpty || running && scanning
        about.isHidden = none
        switch scope {
        case .all: about.show(tr("Всё сразу", "Everything"), tr("Все находки одним списком, тяжёлые сверху. «Только безопасное» отмечает то, что вернётся само. Забытое и копии — твои файлы, взгляни на них, прежде чем убирать.", "All findings in one list, heaviest first. “Safe Only” checks what comes back by itself. Forgotten and duplicate items are your files: look at them before removing."), "", Theme.accent)
        case .group(let t): about.show(Cleanup.groups.first { $0.1 == t }?.0 ?? "", t == .safe ? tr("Всё, что программы и проекты создадут заново, если понадобится.", "Everything that apps and projects make again when needed.") : t == .look ? tr("Твои файлы, которые давно не трогали, и одинаковые копии. Прежде чем убрать, взгляни.", "Your files that haven't been touched for a long time, and identical copies. Take a look before removing.") : tr("Только показываю, что занимает место. Убирать это надо в самих программах.", "I only show what takes up space. It has to be removed in the apps themselves."), "", Shelf.color(t))
        case .shelf(let s): about.show(s.title, s.about, s.trust == .safe ? tr("вернётся само", "comes back by itself") : s.trust == .look ? tr("проверь глазами", "take a look") : tr("только показываю", "information only"), Shelf.color(s.trust))
        }
        period.isHidden = none || !(scope == .all || scope == .group(.look) || shelf == .bigFiles || shelf == .folders || shelf == .apps)
        let every = able, safe = easy, any = every.contains { picked.contains($0.id) }
        func size(_ l: [Finding]) -> String { formatSize(l.reduce(0) { $0 + $1.bytes }) }
        for b in [allB, safeB, noneB] { b.isHidden = none || scope == .group(.show) || shelf?.trust == .show }
        // Одинаковый выбор двумя кнопками только путает: вторая нужна, когда есть из чего выбирать.
        if safe.isEmpty || safe.count == every.count { safeB.isHidden = true }
        allB.title = tr("Выбрать всё · ", "Select All · ") + size(every)
        safeB.title = tr("Только безопасное · ", "Safe Only · ") + size(safe)
        safeB.isEnabled = !running; period.isEnabled = !running
        allB.isEnabled = !running && !every.isEmpty && !every.allSatisfy { picked.contains($0.id) }
        noneB.isEnabled = any && !running
        empty.stringValue = scanning ? tr("Полки слева уже наполняются.\nЗакончу — у каждой находки будет написано, почему она здесь", "The shelves on the left are filling up.\nWhen I'm done, every finding will say why it is here") : cur.stopped ? "" : all.isEmpty && !running ? tr("Лишнего не нашёл", "Found nothing to remove") : ""
        updateFoot()
    }
    private func updateFoot() {
        let p = all.filter { picked.contains($0.id) }, bytes = Sweep.weight(p, among: all)
        total.stringValue = p.isEmpty ? tr("Ничего не выбрано", "Nothing selected") : tr("Выбрано: \(p.count), \(formatSize(bytes))", "Selected: \(p.count), \(formatSize(bytes))")
        let forever = p.filter { $0.shelf.hasOwner || !cur.hasTrash }
        note.stringValue = p.isEmpty ? (cur.hasTrash ? tr("Отметь, что убрать. Всё уходит в корзину, откуда можно вернуть", "Check what to remove. Everything goes to the Trash, and you can bring it back") : tr("Отметь, что убрать. На этом диске корзины нет: удаляется сразу насовсем", "Check what to remove. This disk has no Trash: files are deleted for good right away")) : p.contains { $0.careful } && forever.isEmpty ? tr("Есть то, что стоит проверить: причина написана у каждого", "Some items are worth checking: each says why") : forever.isEmpty ? tr("Место освободится, когда очистишь корзину", "The space is freed once you empty the Trash") : forever.count == p.count ? tr("Уйдёт сразу насовсем, место освободится тут же", "Deleted for good right away, and the space is freed at once") : tr("\(formatSize(Sweep.weight(forever, among: all))) уйдёт насовсем, остальное в корзину", "\(formatSize(Sweep.weight(forever, among: all))) goes for good, the rest to the Trash")
        go.caption = (forever.isEmpty && cur.hasTrash ? tr("В корзину", "Move to Trash") : tr("Убрать", "Remove")) + (p.isEmpty ? "" : " · " + formatSize(bytes))
        go.isEnabled = !p.isEmpty && !running
    }

    // MARK: Выбор

    func pickShelf(_ s: Shelf) { open(.shelf(s)) }
    func open(_ s: Scope) { scope = s; refresh(); if !rows.isEmpty { list.scrollRowToVisible(0) } }
    /// Для проверок: подложить находки, которых на макете не бывает.
    func add(_ l: [Finding]) { all += l; all.sort { $0.bytes > $1.bytes }; refresh() }
    /// Всё, что в этом списке вообще можно убрать.
    var able: [Finding] { rows.filter { $0.shelf.trust != .show } }
    /// Вернётся само и без оговорок. Корзина сюда не входит: в ней чьи-то файлы.
    var easy: [Finding] { able.filter { !$0.careful && !$0.busy && $0.shelf.trust == .safe && $0.shelf != .trash } }

    func toggle(_ r: Int) {
        guard r >= 0, r < rows.count, rows[r].shelf.trust != .show, !running else { return }
        let p = rows[r].id
        if picked.contains(p) { picked.remove(p) } else { picked.insert(p) }
        repaint()
    }
    @objc func pickEverything() { if running { return }; picked.formUnion(able.map(\.id)); repaint() }
    /// Именно «только»: лишнее, отмеченное раньше в этом списке, снимается.
    @objc func pickSafe() { if running { return }; picked.subtract(able.map(\.id)); picked.formUnion(easy.map(\.id)); repaint() }
    @objc func pickNone() { if running { return }; picked.subtract(rows.map(\.id)); repaint() }
    private func repaint() {
        let keep = list.selectedRowIndexes
        refresh()
        list.selectRowIndexes(keep, byExtendingSelection: false)
    }
    @objc private func periodChanged() { months = [1, 3, 6, 12][period.selectedSegment]; reload() }
    func ignore(_ f: Finding) { ignored.insert(f.path); reload() }

    /// Перед корзиной каждая находка проверяется заново; что не прошло — остаётся на месте, с причиной.
    @objc func sweep() {
        // Папка и то, что внутри неё, выбраны вместе — хватит самой папки.
        let chosen = all.filter { picked.contains($0.id) }
        let list = Sweep.order(chosen)
        guard !list.isEmpty, !running else { return }
        let d = cur
        // Сначала узнаём, кто держит эти файлы прямо сейчас: с просмотра могло пройти время.
        d.running = true
        refresh()
        headline.stringValue = tr("Смотрю, кто держит эти файлы…", "Checking which apps use these files…")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let programs = Stopper.plan(Busy.now(), list)
            onMain {
                d.running = false
                guard let self, self.window != nil else { return }
                guard self.agree(d, list, programs) else { self.refresh(); return }
                self.carry(d, list, programs)
            }
        }
    }

    /// Один вопрос на всё: что уйдёт в корзину, что насовсем и какие программы закроются.
    private func agree(_ d: Desk, _ list: [Finding], _ programs: [Stopper.Program]) -> Bool {
        func size(_ l: [Finding]) -> String { formatSize(Sweep.weight(l, among: d.all)) }
        let own = list.filter { $0.shelf.hasOwner }, rest = list.filter { !$0.shelf.hasOwner }
        let look = rest.filter { $0.shelf.trust == .look || $0.careful }.count, many = plural(rest.count, tr("объект", "item"), tr("объекта", "items"), tr("объектов", "items"))
        if own.isEmpty && programs.isEmpty && d.hasTrash {
            let ask = tr("Уберу \(many) на \(size(rest)). Вернуть можно через ⌘Z или из корзины.", "\(many), \(size(rest)), will go to the Trash. You can bring them back with ⌘Z or from the Trash.") + (look > 0 ? tr(" Среди них \(look) из тех, что лучше проверить глазами.", " Worth a look first: \(look).") : "")
            return quiet || confirm(tr("Убрать в корзину?", "Move to Trash?"), ask, [tr("В корзину", "Move to Trash"), tr("Отмена", "Cancel")]) == 0
        }
        // Есть необратимое — спрашиваем строже: первой стоит «Отмена», и Enter по привычке ничего не сделает.
        var lines = [String]()
        if !programs.isEmpty {
            let names = programs.prefix(8).map { $0.pids.count > 1 ? "\($0.name) (\($0.pids.count))" : $0.name }.joined(separator: ", ") + (programs.count > 8 ? tr(" и ещё \(programs.count - 8)", " and \(programs.count - 8) more") : "")
            lines.append(tr("Закрою программы: \(names). Сохрани в них работу. Кто не закроется сам за 15 секунд, того остановлю.", "I will close these apps: \(names). Save your work in them. Any app that doesn't close within 15 seconds will be stopped."))
        }
        for f in own {
            lines.append(f.shelf == .trash ? tr("Насовсем: всё, что сейчас в корзине, \(formatSize(f.bytes)).", "For good: everything now in the Trash, \(formatSize(f.bytes)).") + (f.note.hasPrefix(tr("Внутри: ", "Inside: ")) ? " " + f.note + "." : "")
                : f.path == "docker:builder" ? tr("Насовсем: старые слои сборок Docker, \(formatSize(f.bytes)). Соберутся заново.", "For good: old Docker build layers, \(formatSize(f.bytes)). They build again.") : tr("Насовсем: неиспользуемые образы Docker, \(formatSize(f.bytes)). Собранные у тебя придётся собирать снова.", "For good: unused Docker images, \(formatSize(f.bytes)). The ones you built yourself will have to be built again."))
        }
        if own.contains(where: { $0.shelf == .docker }) { lines.append(tr("Контейнеры, тома и базы данных Docker останутся.", "Docker containers, volumes and databases stay.")) }
        if !rest.isEmpty {
            lines.append(d.hasTrash ? tr("В корзину: \(many) на \(size(rest)), их можно вернуть.", "To the Trash: \(many), \(size(rest)). You can bring them back.") : tr("Насовсем: \(many) на \(size(rest)). На диске «\(d.name)» корзины нет, вернуть будет нельзя.", "For good: \(many), \(size(rest)). The disk “\(d.name)” has no Trash, so they can't be brought back."))
            // Своё называем по именам: «10 объектов на 57 ГБ» не говорит, что среди них вся резервная копия.
            let mine = rest.filter { $0.shelf.trust == .look }
            if !mine.isEmpty { lines.insert((d.hasTrash ? tr("Среди них твои файлы: ", "Your own files among them: ") : tr("НАСОВСЕМ УЙДУТ ТВОИ ФАЙЛЫ: ", "YOUR FILES WILL BE DELETED FOR GOOD: ")) + mine.prefix(6).map { tr("«\(($0.path as NSString).lastPathComponent)» (\(size([$0])), \(NumberFormatter.whole(Sweep.count([$0], among: d.all))) файлов)", "“\(($0.path as NSString).lastPathComponent)” (\(size([$0])), \(NumberFormatter.whole(Sweep.count([$0], among: d.all))) files)") }.joined(separator: ", ") + (mine.count > 6 ? tr(" и ещё \(mine.count - 6)", " and \(mine.count - 6) more") : "") + ".", at: d.hasTrash ? lines.count : 0) }
            else if look > 0 { lines.append(tr("Среди них \(look) из тех, что лучше проверить глазами.", "Worth a look first: \(look).")) }
        }
        return confirm(tr("Убрать \(size(list))?", "Remove \(size(list))?"), lines.joined(separator: "\n\n"), [tr("Отмена", "Cancel"), tr("Убрать", "Remove")], style: .critical) == 1
    }

    private func carry(_ d: Desk, _ list: [Finding], _ programs: [Stopper.Program]) {
        let own = list.filter { $0.shelf.hasOwner }, rest = list.filter { !$0.shelf.hasOwner }, root = d.root, forever = !d.hasTrash, owner = Cleanup.owner, known = d.all
        let w = Work(files: Sweep.count(list, among: known), bytes: Sweep.weight(list, among: known)), e = w.eraser
        d.running = true; d.work = w
        Desk.active.append(d)
        w.stage = programs.isEmpty ? "" : tr("Закрываю программы…", "Closing apps…")
        clock(); Cleanup.pulse()
        refresh(); tick()
        History.begin()
        // Окно могут закрыть, поэтому дальше всё держится за диск, а не за него.
        func stage(_ t: String) { onMain { w.stage = t } }
        func gone(_ f: Finding) { onMain { d.all.removeAll { $0.id == f.id || f.holds($0) }; d.picked.remove(f.id); w.dirty = true } }
        let remote = isNetworkPath(root)
        if remote { Browser.clearing.add(1) }
        DispatchQueue.global(qos: .userInitiated).async {
            let before = capacity(root)?.free ?? 0
            var moved = [Moved](), kept = [String](), binned: Int64 = 0, done = Set<String>()
            // Не закрылась даже принудительно — файлы всё равно убираем: маку это не мешает, а человек согласился.
            let stubborn = e.isStopped ? [] : Stopper.stop(programs)
            // Сначала то, что уходит насовсем: иначе вместе со старой корзиной стёрлось бы и только что убранное.
            for f in own where !e.isStopped {
                stage(f.shelf == .docker ? tr("Docker убирает лишнее…", "Docker is removing the excess…") : "")
                if let problem = owner(f, root, e) { if problem != Eraser.stopped { kept.append(problem) } } else { if f.shelf == .docker { e.add(files: f.files, bytes: f.bytes) }; done.insert(f.id); gone(f) }
            }
            stage("")
            for f in rest where !e.isStopped {
                let name = (f.path as NSString).lastPathComponent
                if let why = Sweep.refusal(f, home: root, temps: Cleanup.temps) { kept.append("«\(name)»: \(why)"); continue }
                let r = Sweep.evict(f.parts, forever: forever, by: e)
                moved += r.moved
                if r.left.isEmpty {
                    done.insert(f.id)
                    if !forever { binned += Sweep.weight([f], among: known); e.add(files: Sweep.count([f], among: known), bytes: Sweep.weight([f], among: known)) }
                    gone(f)
                } else if r.left[0] != Eraser.stopped { kept.append("«\(name)»: \(r.left[0])") }
            }
            let halted = e.isStopped, sum = e.snapshot()
            if remote { Browser.clearing.add(-1) }
            var got: Int64 = 0
            if forever || !own.isEmpty {
                // Диск отдаёт место не мгновенно: ждём, пока число перестанет расти, и говорим, сколько прибавилось на самом деле.
                if !halted { stage(tr("Проверяю, сколько освободилось…", "Checking how much was freed…")) }
                var after = capacity(root)?.free ?? before, calm = 0
                while calm < 3 && !quiet { Thread.sleep(forTimeInterval: 0.7); let n = capacity(root)?.free ?? after; if n <= after + 50_000_000 { calm += 1 } else { calm = 0 }; after = max(after, n) }
                got = max(0, after - before)
            }
            // Остановили на полпути — смотрим, что из находок ещё существует.
            let alive = halted ? Set(known.filter { f in f.shelf == .docker || f.parts.contains { access($0, F_OK) == 0 } }.map(\.id)) : []
            onMain {
                History.end(moved)
                d.running = false; d.work = nil
                Desk.active.removeAll { $0 === d }
                let gone = moved.map(\.from)
                d.dropped += gone
                let whole = known.filter { done.contains($0.id) }
                d.all.removeAll { f in done.contains(f.id) || whole.contains { $0.holds(f) } || (halted && !alive.contains(f.id)) || (!gone.isEmpty && f.parts.allSatisfy { p in gone.contains { p == $0 || p.hasPrefix($0 + "/") } }) }
                d.picked = []
                Cleanup.addTrash(d, binned)
                d.lines.removeAll { l in
                    switch l {
                    case .all: return !d.all.contains { $0.shelf.trust != .show }
                    case .head(_, let t): return !d.all.contains { $0.shelf.trust == t }
                    case .shelf(let s): return !d.all.contains { $0.shelf == s }
                    }
                }
                let gave = (forever || !own.isEmpty) && sum.files > 0 ? tr("Освобождено \(formatSize(got))", "Freed \(formatSize(got))") : ""
                let text = halted ? tr("Остановлено. Успело уйти файлов: \(NumberFormatter.whole(sum.files)). Остальное на месте", "Stopped. Files already gone: \(NumberFormatter.whole(sum.files)). The rest is in place")
                    : binned > 0 ? (gave.isEmpty ? tr("В корзине: \(formatSize(binned)). Очисти её, чтобы освободить место", "In the Trash: \(formatSize(binned)). Empty it to free the space") : gave + tr(", в корзине ещё \(formatSize(binned))", ", \(formatSize(binned)) more in the Trash")) : done.isEmpty ? "" : gave
                Cleanup.ended(d, text, undo: binned > 0)
                Journal.write(["уборка: находок \(list.count), файлов \(sum.files), \(formatSize(sum.bytes)), всего \(String(format: "%.1f", Date().timeIntervalSince(w.began))) с" + (halted ? ", остановлено" : "")] + e.notes) // не надпись
                Cleanup.pulse()
                Browser.all.first?.side.measureDisks()
                NotificationCenter.default.post(name: .filesChanged, object: Cleanup.shared)
                if !stubborn.isEmpty { kept.append(tr("Не закрылись: ", "Didn't close: ") + stubborn.joined(separator: ", ") + tr(". Файлы всё равно убраны", ". The files were removed anyway")) }
                if !kept.isEmpty { report(kept) }
            }
        }
    }
    /// Уборка кончилась: если окно открыто — показываем итог в нём, если нет — внизу главного.
    private static func ended(_ d: Desk, _ text: String, undo: Bool) {
        if d.isMac { Desk.kept[d.root] = nil }
        guard let c = shared, c.desks.contains(where: { $0 === d }) else {
            if !text.isEmpty { Browser.all.first?.toast.say(tr("Уборка, \(d.name). \(text)", "Cleanup, \(d.name). \(text)"), undo: undo) }
            return
        }
        c.measure(d)
        guard d === c.cur else { return }
        if c.line(c.scope) == nil { c.scope = c.lines.contains(.all) ? .all : .group(.show) }
        c.refresh()
        if !text.isEmpty { c.toast.say(text, undo: undo) }
    }
    /// Пока уборка идёт, проценты видны на кнопке «Уборка» в каждом окне.
    private static var beat: Timer?
    static func pulse() {
        let label = Desk.active.first?.work.map { tr("Уборка · \($0.percent)%", "Cleanup · \($0.percent)%") } ?? tr("Уборка", "Cleanup")
        for b in Browser.all where b.cleanB.caption != label { b.cleanB.caption = label }
        for b in Browser.all where b.isMac { for c in b.mac.cards { c.progress(Desk.active.first { $0.isMac ? c.node.path == "/" : $0.root == c.node.path }?.work?.percent) } }
        if Desk.active.isEmpty { beat?.invalidate(); beat = nil; return }
        guard beat == nil else { return }
        let t = Timer(timeInterval: 0.5, repeats: true) { _ in pulse() }
        RunLoop.main.add(t, forMode: .common)
        beat = t
    }
    /// Вернули из корзины — находка возвращается в список.
    @objc private func filesChanged(_ n: Notification) {
        guard n.object as? Cleanup !== self, !cur.dropped.isEmpty, !running else { return }
        let back = cur.dropped.filter { FileManager.default.fileExists(atPath: $0) }
        guard !back.isEmpty else { return }
        cur.dropped.removeAll { back.contains($0) }
        let gone = cur.dropped
        reload()
        all.removeAll { f in f.parts.contains { p in gone.contains { p == $0 || p.hasPrefix($0 + "/") } } }
        refresh()
    }

    /// Убранное теперь в корзине: показываем её полку, иначе непонятно, почему места не прибавилось.
    private static func addTrash(_ d: Desk, _ bytes: Int64) {
        guard bytes > 0, d.isMac, !d.audit.isMock else { return }
        let old = d.all.first { $0.shelf == .trash }
        d.all.removeAll { $0.shelf == .trash }
        d.all.append(Finding(path: d.root + "/.Trash", shelf: .trash, bytes: (old?.bytes ?? 0) + bytes, used: nil, note: tr("Уже выброшено, но место ещё занимает", "Already discarded but still takes up space")))
        d.all.sort { $0.bytes > $1.bytes }
        if !d.lines.contains(.shelf(.trash)) { d.lines.insert(.shelf(.trash), at: min(2, d.lines.count)) }
    }

    /// Убирает то, чем распоряжается не «Шмыг». В ответе — что не вышло. Проверки подставляют сюда своё и настоящего не касаются.
    static var owner: (Finding, String, Eraser) -> String? = { f, home, eraser in
        if f.shelf == .trash {
            // desktop.ini корзине Windows нужен: без него она на самой Windows покажется обычной папкой.
            let inside = ((try? listDirectory(f.path, bare: true)) ?? []).filter { $0.name != "desktop.ini" }.map { join(f.path, $0.name) }
            let left = Sweep.evict(inside, forever: true, by: eraser).left
            return left.isEmpty ? nil : left.contains(Eraser.stopped) ? Eraser.stopped : tr("В корзине осталось \(left.count): \(left[0])", "Left in the Trash: \(left.count). \(left[0])")
        }
        let args = f.path == "docker:builder" ? ["builder", "prune", "--all", "--force"] : ["image", "prune", "--all", "--force"]
        return Docker.tool.flatMap { ask($0, args, seconds: 900) } == nil ? tr("Docker не ответил. Проверь, что он запущен", "Docker didn't answer. Check that it is running") : nil
    }

    func reveal(_ f: Finding) {
        let dir = (f.path as NSString).deletingLastPathComponent
        guard let b = host ?? Browser.all.first else { return }
        dismiss()
        b.addTab(dir)
        b.go(dir, select: [(f.path as NSString).lastPathComponent], record: false)
        b.window?.makeKeyAndOrderFront(nil)
    }

    // MARK: Таблицы

    func numberOfRows(in t: NSTableView) -> Int { t === shelves ? lines.count : rows.count }
    func tableView(_ t: NSTableView, heightOfRow r: Int) -> CGFloat { t === shelves ? (r < lines.count && { if case .head = lines[r] { return true } else { return false } }() ? 34 : 38) : 54 }
    func tableView(_ t: NSTableView, rowViewForRow r: Int) -> NSTableRowView? { HoverRow() }
    func tableView(_ t: NSTableView, shouldSelectRow r: Int) -> Bool { !(t === shelves && scanning) }
    func tableView(_ t: NSTableView, viewFor c: NSTableColumn?, row: Int) -> NSView? {
        if t === shelves {
            let v = t.makeView(withIdentifier: .init("line"), owner: nil) as? ShelfCell ?? { let v = ShelfCell(); v.identifier = .init("line"); return v }()
            fill(v, lines[row])
            return v
        }
        let v = t.makeView(withIdentifier: .init("find"), owner: nil) as? FindingCell ?? { let v = FindingCell(); v.identifier = .init("find"); return v }()
        let f = rows[row]
        v.show(f, home: home, on: picked.contains(f.id), kind: shelf == nil)
        v.toggle = { [weak self] in self?.toggle(row) }
        return v
    }
    func tableViewSelectionDidChange(_ n: Notification) {
        if n.object as? NSTableView === shelves {
            let r = shelves.selectedRow
            guard r >= 0, r < lines.count else { return }
            let to: Scope
            switch lines[r] { case .all: to = .all; case .head(_, let t): to = .group(t); case .shelf(let s): to = .shelf(s) }
            if to != scope { open(to) }
        } else if QLPreviewPanel.sharedPreviewPanelExists(), QLPreviewPanel.shared().isVisible { QLPreviewPanel.shared().reloadData() }
    }
    func contextMenu(_ r: Int) -> NSMenu? {
        guard r >= 0, r < rows.count else { return nil }
        let f = rows[r], m = NSMenu()
        func add(_ t: String, _ sign: String, _ run: @escaping () -> Void) { let i = BlockItem(t, run); i.image = Icons.symbol(sign, t); m.addItem(i) }
        add(tr("Показать в папке", "Show in Folder"), "folder") { [weak self] in self?.reveal(f) }
        if let k = f.keeper { add(tr("Показать тот, что останется", "Show the One That Stays"), "doc.on.doc") { [weak self] in self?.reveal(Finding(path: k, shelf: .copies, bytes: 0, used: nil, note: "")) } }
        if f.shelf.trust != .show {
            m.addItem(.separator())
            add(tr("Больше не предлагать", "Don't Suggest Again"), "eye.slash") { [weak self] in self?.ignore(f) }
            if !ignored.isEmpty { add(tr("Снова предлагать скрытое (\(ignored.count))", "Suggest Hidden Items Again (\(ignored.count))"), "eye") { [weak self] in self?.ignored = []; self?.reload() } }
        }
        return m
    }
    func validateMenuItem(_ i: NSMenuItem) -> Bool { true }
    @objc func quickLook(_ s: Any?) { guard let p = QLPreviewPanel.shared() else { return }; if p.isVisible { p.orderOut(nil) } else if list.selectedRow >= 0 { p.makeKeyAndOrderFront(nil) } }
    func numberOfPreviewItems(in p: QLPreviewPanel!) -> Int { list.selectedRowIndexes.count }
    func previewPanel(_ p: QLPreviewPanel!, previewItemAt i: Int) -> QLPreviewItem! { let s = Array(list.selectedRowIndexes); return i < s.count && s[i] < rows.count ? URL(fileURLWithPath: rows[s[i]].path) as NSURL : nil }

}

final class ShelfTable: FileTable {
    weak var owner: Cleanup?
    override func keyDown(with e: NSEvent) { if e.keyCode == 53 { owner?.dismiss() } else { super.keyDown(with: e) } }
    override func menu(for e: NSEvent) -> NSMenu? { nil }
}

final class SweepTable: NSTableView {
    weak var owner: Cleanup?
    override func keyDown(with e: NSEvent) {
        switch e.keyCode {
        case 53: owner?.dismiss()
        case 49: selectedRowIndexes.forEach { owner?.toggle($0) }
        case 36, 76: if selectedRow >= 0, let o = owner { o.reveal(o.rows[selectedRow]) }
        case 6 where e.modifierFlags.contains(.command) || e.modifierFlags.contains(.control): History.undo()
        default: super.keyDown(with: e)
        }
    }
    override func mouseDown(with e: NSEvent) {
        super.mouseDown(with: e)
        let r = row(at: convert(e.locationInWindow, from: nil))
        if e.clickCount == 2, r >= 0, let o = owner { o.reveal(o.rows[r]) }
    }
    override func menu(for e: NSEvent) -> NSMenu? {
        let r = row(at: convert(e.locationInWindow, from: nil))
        if r >= 0 { selectRowIndexes([r], byExtendingSelection: false) }
        return owner?.contextMenu(r)
    }
    override func acceptsPreviewPanelControl(_ p: QLPreviewPanel!) -> Bool { true }
    override func beginPreviewPanelControl(_ p: QLPreviewPanel!) { p.dataSource = owner; p.delegate = owner }
    override func endPreviewPanelControl(_ p: QLPreviewPanel!) { p.dataSource = nil; p.delegate = nil }
}

private func label(_ s: String, _ size: CGFloat, _ w: NSFont.Weight, _ c: NSColor, tail: Bool = true) -> NSAttributedString {
    let p = NSMutableParagraphStyle()
    p.lineBreakMode = tail ? .byTruncatingTail : .byTruncatingMiddle
    return NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size, weight: w), .foregroundColor: c, .paragraphStyle: p])
}

final class ShelfCell: NSTableCellView {
    private var line: Cleanup.Line?, bytes: Int64 = 0, marked = 0
    override var isFlipped: Bool { true }
    func show(_ l: Cleanup.Line, _ b: Int64, _ m: Int) {
        line = l; bytes = b; marked = m
        switch l { case .all: setAccessibilityLabel(tr("Всё сразу, ", "Everything, ") + formatSize(b)); case .shelf(let s): setAccessibilityLabel(s.title + ", " + formatSize(b)); case .head(let t, _): setAccessibilityLabel(t + ", " + formatSize(b)) }
        needsDisplay = true
    }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
    override func draw(_ r: NSRect) {
        guard let line else { return }
        let size = NSAttributedString(string: formatSize(bytes), attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium), .foregroundColor: Theme.text]), w = ceil(size.size().width)
        func row(_ sign: String, _ name: String, _ c: NSColor, _ weight: NSFont.Weight) {
            drawSymbol(sign, in: NSRect(x: 16, y: 0, width: 22, height: bounds.height), size: 12.5, weight: .medium, color: c)
            label(name, 13, weight, Theme.text).draw(with: NSRect(x: 46, y: 11, width: bounds.width - 46 - w - 26 - (marked > 0 ? 22 : 0), height: 18), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            size.draw(at: NSPoint(x: bounds.width - w - 18, y: 12))
            if marked > 0 { drawSymbol("checkmark.circle.fill", in: NSRect(x: bounds.width - w - 40, y: 0, width: 18, height: bounds.height), size: 11, weight: .bold, color: Theme.accent) }
        }
        switch line {
        case .all: row("tray.full.fill", tr("Всё сразу", "Everything"), Theme.text, .semibold)
        case .shelf(let s): row(s.symbol, s.title, Shelf.color(s.trust), .regular)
        case .head(let t, let k):
            fillRound(NSRect(x: 19, y: 14, width: 7, height: 7), 3.5, Shelf.color(k))
            label(t, 11, .semibold, Theme.faint).draw(with: NSRect(x: 32, y: 10, width: bounds.width - 48, height: 16), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
    }
}

final class FindingCell: NSTableCellView {
    var toggle: () -> Void = {}
    private var f: Finding?, on = false, home = "", kind = false
    private let art = ArtView()
    override init(frame: NSRect) { super.init(frame: frame); addSubview(art) }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    private var fixed: Bool { f.map { $0.shelf.trust == .show } ?? true }
    private var box: NSRect { NSRect(x: 20, y: (bounds.height - 18) / 2, width: 18, height: 18) }
    override func layout() {
        super.layout()
        art.frame = NSRect(x: 50, y: (bounds.height - 30) / 2, width: 30, height: 30)
    }

    /// kind — подписать, с какой полки находка: нужно в общем списке.
    func show(_ f: Finding, home: String, on: Bool, kind: Bool) {
        self.f = f; self.on = on; self.home = home; self.kind = kind
        let dir = ![.partial, .installers, .unpacked, .bigFiles, .copies, .apps].contains(f.shelf) && !f.path.hasSuffix(".bak")
        let e = Entry(name: (f.path as NSString).lastPathComponent, isDir: dir || f.shelf == .apps, isLink: false, isHidden: false, size: f.bytes, mtime: 0, key: [])
        art.image = f.shelf.hasOwner ? Art.badge(f.shelf.symbol, f.shelf == .docker ? Theme.hex(0x2F8FE8) : Theme.hex(0x74869A)) : Art.icon(e, path: f.path, large: false) { [weak self] i in if self?.f?.path == f.path { self?.art.image = i } }
        toolTip = f.busy ? tr("Держит программа «\(f.holder ?? "")». Отметишь — закрою её перед уборкой\n", "In use by “\(f.holder ?? "")”. Check it and I'll close the app before removing\n") + f.path : f.shelf == .docker ? nil : f.parts.count > 1 ? tr("Уйдёт только это:\n", "Only this will go:\n") + f.parts.prefix(12).joined(separator: "\n") : f.path
        setAccessibilityLabel(title + ", " + formatSize(f.bytes) + ". " + f.note)
        setAccessibilityValue(on ? 1 : 0)
        needsDisplay = true
    }
    /// node_modules у каждого проекта одинаковый, поэтому вперёд идёт имя проекта.
    private var title: String {
        guard let f else { return "" }
        let own = (f.path as NSString).lastPathComponent
        if f.path == "docker:builder" { return tr("Старые слои сборок", "Old build layers") }
        if f.path == "docker:images" { return tr("Неиспользуемые образы", "Unused images") }
        if f.shelf == .trash { return own == "$RECYCLE.BIN" ? tr("Корзина Windows", "Windows Recycle Bin") : tr("Корзина", "Trash") }
        if let s = split { return s.name }
        if f.shelf == .builds, let r = f.path.range(of: "/target/") { return ((String(f.path[..<r.lowerBound])) as NSString).lastPathComponent + " / target/" + f.path[r.upperBound...] }
        return f.shelf == .builds ? ((f.path as NSString).deletingLastPathComponent as NSString).lastPathComponent + " / " + own : own
    }
    /// _cacache и mod никому ни о чём не говорят: у известного кэша вперёд идёт то, что это такое.
    private var split: (name: String, rest: String)? {
        guard let f, !f.careful, f.shelf == .devCache || f.shelf == .appCache, let dot = f.note.range(of: ". ") else { return nil }
        return (String(f.note[..<dot.lowerBound]), String(f.note[dot.upperBound...]))
    }
    private var place: String {
        guard let f else { return "" }
        if f.shelf == .docker || f.shelf == .trash { return "" }
        let dir = split == nil ? (f.path as NSString).deletingLastPathComponent : f.path
        guard dir.hasPrefix(home) else { return dir == "/Applications" ? tr("Программы", "Applications") : dir }
        var parts = dir.dropFirst(home.count).split(separator: "/").map(String.init)
        if parts.isEmpty { return home.hasPrefix("/Volumes/") ? (home as NSString).lastPathComponent : tr("Домой", "Home") }
        parts[0] = Place.title(home + "/" + parts[0])
        return parts.joined(separator: " › ")
    }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { fixed ? .staticText : .checkBox }
    override func accessibilityPerformPress() -> Bool { toggle(); return true }
    // Щелчок по галочке и вокруг неё; остальная строка просто выделяется.
    override func mouseDown(with e: NSEvent) { if !fixed && convert(e.locationInWindow, from: nil).x < 48 { toggle() } else { super.mouseDown(with: e) } }

    override func draw(_ r: NSRect) {
        guard let f else { return }
        if !fixed {
            let p = NSBezierPath(roundedRect: box.insetBy(dx: 0.75, dy: 0.75), xRadius: 5, yRadius: 5)
            if on { Theme.accent.setFill(); p.fill(); drawSymbol("checkmark", in: box, size: 10, weight: .heavy, color: Theme.surface) } else { Theme.faint.setStroke(); p.lineWidth = 1.5; p.stroke() }
        }
        let size = label(formatSize(f.bytes), 13.5, .semibold, Theme.text), w = ceil(size.size().width)
        size.draw(at: NSPoint(x: bounds.width - w - 22, y: 9))
        let when = label(f.used.map { diskSpan(max(0, (Date().timeIntervalSince1970 - $0) / 86_400)) } ?? "", 11, .regular, Theme.faint), ww = ceil(when.size().width)
        when.draw(at: NSPoint(x: bounds.width - ww - 22, y: 29))
        let room = bounds.width - 92 - max(w, ww) - 36
        let name = NSMutableAttributedString(attributedString: label(title, 13.5, .medium, Theme.text, tail: false))
        name.append(label("    " + place, 11.5, .regular, Theme.faint))
        name.draw(with: NSRect(x: 92, y: 9, width: room, height: 19), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        let warn = f.careful || f.busy
        // Если на вид папка весит заметно больше, чем вернёт, говорим об этом сразу.
        let shared = f.shelf.trust != .show && f.apparent > f.bytes * 5 / 4 && f.apparent - f.bytes > 50_000_000 ? tr("На вид \(formatSize(f.apparent)), остальное общее с другими файлами. ", "Looks like \(formatSize(f.apparent)), but the rest is shared with other files. ") : ""
        let why = shared + (f.holder.map { tr("Держит программа «\($0)», закрою её перед уборкой", "In use by “\($0)”, I'll close it before removing") } ?? f.keeper.map { tr("Остаётся: ", "Stays: ") + ($0.hasPrefix(home) ? (home.hasPrefix("/Volumes/") ? (home as NSString).lastPathComponent : "~") + $0.dropFirst(home.count) : $0) } ?? split?.rest ?? f.note)
        var x: CGFloat = 92
        if kind {
            let tag = label(f.shelf.title, 11, .semibold, Shelf.color(f.shelf.trust)), tw = ceil(tag.size().width) + 14
            fillRound(NSRect(x: x, y: 28, width: tw, height: 17), 5, Shelf.color(f.shelf.trust).withAlphaComponent(0.14))
            tag.draw(at: NSPoint(x: x + 7, y: 29.5))
            x += tw + 8
        }
        if warn { drawSymbol("exclamationmark.triangle.fill", in: NSRect(x: x - 1, y: 27, width: 15, height: 18), size: 9.5, weight: .medium, color: Shelf.color(.look)); x += 17 }
        label(why, 11.5, .regular, warn ? Shelf.color(.look) : Theme.dim, tail: f.keeper == nil).draw(with: NSRect(x: x, y: 29, width: room - (x - 92), height: 17), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}

/// Что это за полка и чем грозит её уборка.
final class AboutCard: NSView {
    private let title = NSTextField(labelWithString: ""), text = NSTextField(wrappingLabelWithString: ""), badge = NSTextField(labelWithString: "")
    private var tone = Theme.accent
    init() {
        super.init(frame: .zero)
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        title.textColor = Theme.text
        text.font = .systemFont(ofSize: 12.5)
        text.textColor = Theme.dim
        text.isSelectable = false
        badge.font = .systemFont(ofSize: 11, weight: .semibold)
        for v in [title, text, badge] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v) }
        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: topAnchor, constant: 12), title.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            badge.centerYAnchor.constraint(equalTo: title.centerYAnchor), badge.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            text.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 4), text.leadingAnchor.constraint(equalTo: title.leadingAnchor), text.trailingAnchor.constraint(equalTo: badge.trailingAnchor),
            text.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }
    func show(_ name: String, _ words: String, _ mark: String, _ color: NSColor) {
        tone = color
        title.stringValue = name
        text.stringValue = words
        badge.stringValue = mark
        badge.textColor = color
        needsDisplay = true
    }
    override func draw(_ r: NSRect) {
        fillRound(bounds, 10, Theme.field)
        fillRound(NSRect(x: 0, y: 10, width: 3, height: bounds.height - 20), 1.5, tone)
    }
}

/// Весь диск одной полосой. Во время просмотра заполняется на глазах, в конце плавно раскладывается на хлам, забытое и остальное.
final class SpaceBar: NSView {
    private struct Part { let name: String, color: NSColor, bytes: Int64 }
    private var total: Int64 = 0, free: Int64 = 0, parts = [Part]()
    private var goal = [CGFloat](), now = [CGFloat]()
    private(set) var scanning = false
    /// Какая часть занятого уже просмотрена.
    var filled: CGFloat { goal.reduce(0, +) }
    private var phase: CGFloat = 0, clock: Timer?
    override var isFlipped: Bool { true }

    func scan(total: Int64, free: Int64, done: Double, seen: Int64, trash: Int64) {
        let used = CGFloat(Double(total - free) / Double(total)), wide = used * CGFloat(done), t = seen > 0 ? wide * CGFloat(min(1, Double(trash) / Double(seen))) : 0
        set(total, free, [Part(name: tr("просмотрено", "checked"), color: Theme.hex(0x74869A), bytes: seen), Part(name: tr("хлам", "junk"), color: Shelf.color(.safe), bytes: trash)], [wide - t, t], true)
    }
    func show(total: Int64, free: Int64, parts: [(String, NSColor, Int64)]) {
        let rest = max(0, total - free - parts.reduce(0) { $0 + $1.2 })
        let all = [Part(name: tr("остальное", "other"), color: Theme.hex(0x74869A), bytes: rest)] + parts.map { Part(name: $0.0, color: $0.1, bytes: $0.2) }
        set(total, free, all, all.map { CGFloat(Double($0.bytes) / Double(max(1, total))) }, false)
    }
    /// Ход уборки: залитое ушло, по остальному бежит блик.
    func erase(done: Double, gone: Int64, left: Int64) {
        if !erasing { now = [] }
        set(max(1, gone + left), 0, [Part(name: tr("ушло", "gone"), color: Shelf.color(.safe), bytes: gone)], [CGFloat(done)], true)
        rest = (tr("осталось", "left"), left); erasing = true
    }
    private var rest: (String, Int64)?, erasing = false
    private func set(_ t: Int64, _ f: Int64, _ p: [Part], _ g: [CGFloat], _ s: Bool) {
        rest = nil; erasing = false
        if s && !scanning { now = [] }
        total = t; free = f; parts = p; goal = g; scanning = s
        while now.count < g.count { now.append(0) }
        now = Array(now.prefix(g.count))
        needsDisplay = true
        if window == nil || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { now = goal; return }
        guard clock == nil else { return }
        let c = Timer(timeInterval: 1 / 40, repeats: true) { [weak self] me in self?.step() ?? me.invalidate() }
        RunLoop.main.add(c, forMode: .common)
        clock = c
    }
    private func step() {
        for i in now.indices { now[i] += (goal[i] - now[i]) * 0.14 }
        phase += 0.012
        if phase > 1.25 { phase = -0.25 }
        needsDisplay = true
        if !scanning && !now.indices.contains(where: { abs(now[$0] - goal[$0]) > 0.0005 }) { now = goal; clock?.invalidate(); clock = nil }
    }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window == nil { clock?.invalidate(); clock = nil } }

    override func draw(_ r: NSRect) {
        let bar = NSRect(x: 0, y: 0, width: bounds.width, height: 12)
        fillRound(bar, 6, Theme.press)
        guard total > 0 else { return }
        let used = bounds.width * CGFloat(Double(total - free) / Double(total))
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: bar, xRadius: 6, yRadius: 6).addClip()
        if scanning {
            // Ещё не просмотренное: бледное, по нему бежит блик.
            let left = NSRect(x: 0, y: 0, width: used, height: 12)
            Theme.hex(0x74869A, 0.26).setFill(); left.fill()
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(rect: left).addClip()
            let glow = Theme.accent.faded(0.45), clear = Theme.accent.faded(0)
            NSGradient(colors: [clear, glow, clear])?.draw(in: NSRect(x: used * phase - 90, y: 0, width: 180, height: 12), angle: 0)
            NSGraphicsContext.restoreGraphicsState()
        }
        var x: CGFloat = 0
        for (i, p) in parts.enumerated() {
            let w = bounds.width * now[i]
            p.color.setFill()
            NSRect(x: x, y: 0, width: max(p.bytes > 0 ? 2 : 0, w - (scanning || i == parts.count - 1 ? 0 : 1.5)), height: 12).fill()
            x += w
        }
        NSGraphicsContext.restoreGraphicsState()
        x = 0
        for (t, c, n) in parts.map({ ($0.name, $0.color, $0.bytes) }) + [(rest?.0 ?? tr("свободно", "free"), Theme.press, rest?.1 ?? free)] {
            fillRound(NSRect(x: x, y: 25, width: 8, height: 8), 4, c)
            let s = NSMutableAttributedString(attributedString: label(t + " ", 11.5, .regular, Theme.dim))
            s.append(NSAttributedString(string: formatSize(n), attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold), .foregroundColor: Theme.text]))
            s.draw(at: NSPoint(x: x + 14, y: 21))
            x += 14 + ceil(s.size().width) + 22
        }
    }
}

/// Главная кнопка окна.
final class BigButton: NSButton {
    var caption = "" { didSet { invalidateIntrinsicContentSize(); needsDisplay = true; setAccessibilityLabel(caption) } }
    private var words: NSAttributedString { label(caption, 13.5, .semibold, isEnabled ? Theme.surface : Theme.faint) }
    init() { super.init(frame: .zero); isBordered = false; title = "" }
    required init?(coder: NSCoder) { fatalError() }
    override var isEnabled: Bool { didSet { needsDisplay = true } }
    override var intrinsicContentSize: NSSize { NSSize(width: ceil(words.size().width) + 58, height: 36) }
    override func draw(_ r: NSRect) {
        fillRound(bounds, 9, isEnabled ? (isHighlighted ? Theme.accent.faded(0.8) : Theme.accent) : Theme.press)
        drawSymbol("trash.fill", in: NSRect(x: 14, y: 0, width: 20, height: bounds.height), size: 12, weight: .semibold, color: isEnabled ? Theme.surface : Theme.faint)
        let s = words.size()
        words.draw(at: NSPoint(x: 40, y: (bounds.height - s.height) / 2))
    }
}

extension NumberFormatter {
    /// «209 488» и «209,488»
    static func whole(_ n: Int) -> String { n.formatted(.number.locale(Tongue.locale)) }
}
