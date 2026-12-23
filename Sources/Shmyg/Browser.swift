import AppKit
import Quartz
import ShmygCore

final class Browser: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate,
    NSMenuItemValidation, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    static var all = [Browser]()
    static var jobs = 0

    var path = NSHomeDirectory()
    var entries = [Entry]()
    var rows = [Entry]()
    var tabs = [Tab]()
    var at = 0
    var tab: Tab { tabs[at] }
    var past: [String] { get { tab.past } set { tab.past = newValue } }
    var future: [String] { get { tab.future } set { tab.future = newValue } }
    static var closed = [String]()
    var pendingScroll: CGFloat?
    var generation = 0
    /// Поиск во вложенных папках: включён; ещё идёт; что нашёл; куда не пустили; упёрся в предел.
    var searching = false, seeking = false
    var found = [Entry]()
    var denied = [String]()
    var overflow = false
    var wantsFirst = false
    let wide = NSButton(title: "", target: nil, action: nil)
    /// Поле, в котором сейчас набирают новое имя.
    var namer: Namer?
    var renaming: String? { namer?.path }
    var pendingRename = false
    var again = false
    var weights = [String: Int64]()
    var weighing: Generation? { didSet { oldValue?.stop() } }
    /// Что считается сейчас; где число неполное; что уже спрашивали в этот заход.
    var inflight = Set<String>(), partials = Set<String>(), checked = Set<String>()
    var arrived = [(String, FolderSize)]()
    var watcher: DispatchSourceFileSystemObject?
    var reloadQueued = false
    var cutPaths = Set<String>()
    var free: Int64?
    var job: CopyJob?
    var onLoaded: (() -> Void)?

    let table = FileTable()
    let side = Sidebar()
    let bar = PathBar()
    let grid = TileGrid()
    let tileLayout = TileLayout()
    let gridScroll = NSScrollView(), tableScroll = NSScrollView()
    let preview = PreviewPane()
    let mac = MyMac(), macScroll = NSScrollView()
    var isMac: Bool { path == Place.mac }
    /// Поверх окна что-то открыто, например «Уборка»: пока не закроют, окно не отзывается.
    var veil: Veil?
    /// Сколько раз поиск готовился заранее: при запуске должно быть ноль.
    var warmed = 0
    var createB: FlatButton!
    let toast = Toast(), card = JobCard()
    /// То, что сейчас удаляется: в списке бледнеет и исчезает по мере удаления.
    var leaving = Set<String>()
    private var toastLift: NSLayoutConstraint!
    let accessBar = AccessBar()
    var accessHeight: NSLayoutConstraint!
    func checkAccess() { let on = Access.asks; accessBar.isHidden = !on; accessHeight.constant = on ? 38 : 0 }
    lazy var searchBox = SearchBox(target: self, clear: #selector(clearSearch))
    var filter: PlainField { searchBox.field }
    lazy var strip = TabStrip(target: self, add: #selector(newTab(_:)), list: #selector(tabList(_:)))
    var cutB: FlatButton!, copyB: FlatButton!, pasteB: FlatButton!, renameB: FlatButton!, trashB: FlatButton!, sortB: FlatButton!, refreshB: FlatButton!, cleanB: FlatButton!
    var listB: FlatButton!, tilesB: FlatButton!, previewB: FlatButton!
    let emptyArt = ArtView()
    let busy = NSProgressIndicator()
    var clock: Timer?
    let status = NSTextField(labelWithString: "")
    let message = NSTextField(wrappingLabelWithString: "")
    let access = NSButton(title: tr("Открыть настройки доступа", "Open access settings"), target: nil, action: nil)
    let spinner = NSProgressIndicator()
    var backB: FlatButton!, forwardB: FlatButton!, upB: FlatButton!

    var field: SortField { SortField(rawValue: UserDefaults.standard.string(forKey: "sort") ?? "") ?? .name }
    var ascending: Bool { UserDefaults.standard.object(forKey: "ascending") as? Bool ?? true }
    var hidden: Bool { UserDefaults.standard.bool(forKey: "hidden") }

    var tilesOn: Bool { UserDefaults.standard.string(forKey: "view") == "tiles" }
    var previewOn: Bool { UserDefaults.standard.object(forKey: "preview") as? Bool ?? true }
    var fileView: NSView { isMac ? mac : tilesOn ? grid : table }

    /// Выделение — одно на список и плитку.
    var picked: IndexSet {
        get { tilesOn ? grid.selectionIndexes : table.selectedRowIndexes }
        set {
            if tilesOn { grid.selectionIndexes = newValue } else { table.selectRowIndexes(newValue, byExtendingSelection: false) }
            selectionChanged()
        }
    }
    func reveal(row: Int) {
        guard row < rows.count else { return }
        if tilesOn { grid.scrollToItems(at: [IndexPath(item: row, section: 0)], scrollPosition: .nearestHorizontalEdge) } else { table.scrollRowToVisible(row) }
    }

    @discardableResult
    static func open(_ path: String, tabOf parent: NSWindow? = nil) -> Browser {
        if let b = parent?.windowController as? Browser { b.addTab(path); return b }
        let b = Browser(path)
        all.append(b)
        b.window!.makeKeyAndOrderFront(nil)
        b.focusTable()
        b.go(path)
        return b
    }

    init(_ start: String) {
        let w = BrowserWindow(contentRect: NSRect(x: 0, y: 0, width: 1240, height: 780),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        super.init(window: w)
        w.browser = self
        w.delegate = self
        w.isReleasedWhenClosed = false
        w.isRestorable = false
        w.initialFirstResponder = table
        w.tabbingMode = .disallowed
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.backgroundColor = Theme.surface
        w.minSize = NSSize(width: 900, height: 560)
        tabs = [Tab(start)]
        w.center()
        if quiet { w.setFrameOrigin(NSPoint(x: -6000, y: 0)) } else { w.setFrameAutosaveName("main") }
        build(w.contentView!)
        let n = NotificationCenter.default
        n.addObserver(self, selector: #selector(refresh(_:)), name: .filesChanged, object: nil)
        n.addObserver(self, selector: #selector(clipChanged), name: .clipChanged, object: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    func button(_ symbol: String, _ label: String, _ text: String, _ action: Selector, keys: String = "", off: String = "", caption: String = "", menu: Bool = false) -> FlatButton {
        FlatButton(symbol, label, text, keys: keys, off: off, caption: caption, chevron: menu, target: self, action: action)
    }

    func build(_ root: NSView) {
        // Адрес и переходы
        backB = button("arrow.left", tr("Назад", "Back"), tr("Вернуться в папку, где был до этого", "Return to the folder you were in before"), #selector(back(_:)), keys: "⌥←", off: tr("Возвращаться пока некуда", "Nowhere to go back to yet"))
        forwardB = button("arrow.right", tr("Вперёд", "Forward"), tr("Снова в папку, из которой вернулся", "Return to the folder you came back from"), #selector(forward(_:)), keys: "⌥→", off: tr("Сначала вернись назад", "Go back first"))
        upB = button("arrow.up", tr("Выше", "Up"), tr("В папку, внутри которой лежит эта", "To the folder that contains this one"), #selector(up(_:)), keys: "Backspace", off: tr("Выше ничего нет", "There is nothing above"))
        let jumpB = button("hare.fill", tr("Прыжок", "Jump"), tr("Набери пару букв имени и сразу окажешься в папке. Раскладка не важна", "Type a couple of letters of a name and land in that folder. Any keyboard layout works"), #selector(jump(_:)), keys: "⌘P", caption: tr("Прыжок", "Jump"))
        jumpB.symbolSize = 14
        jumpB.tint = Theme.accent
        filter.delegate = self
        // Курсор ещё только встал в поиск, а папки уже читаются. Сетевой диск заранее не гоняем.
        searchBox.ready = { [weak self] in
            guard let self, !isNetworkPath(self.path), quiet || Access.full else { return }
            // Курсор мог попасть сюда сам, например при открытии окна. Готовимся, только если он здесь остался.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                guard let self, self.filter.currentEditor() != nil, self.window?.isKeyWindow == true || quiet else { return }
                let p = self.isMac ? NSHomeDirectory() : self.path, h = self.hidden
                self.warmed += 1
                diskQueue.async { Catalogs.warm(p, hidden: h) }
            }
        }
        bar.go = { [weak self] in self?.go($0) }
        bar.open = { [weak self] in self?.open(typed: $0, $1) }
        bar.done = { [weak self] in self?.focusTable() }
        bar.setContentHuggingPriority(.init(1), for: .horizontal)
        let top = NSStackView(views: [backB, forwardB, upB, bar, jumpB, searchBox])
        top.spacing = 3
        top.setCustomSpacing(8, after: upB)
        top.setCustomSpacing(6, after: bar)
        top.setCustomSpacing(8, after: jumpB)
        top.edgeInsets = NSEdgeInsets(top: 0, left: 10, bottom: 0, right: 12)

        // Команды
        createB = button("plus.circle.fill", tr("Создать", "New"), tr("Новая папка или текстовый файл прямо здесь", "A new folder or text file right here"), #selector(createMenu(_:)), keys: "⇧⌘N", caption: tr("Создать", "New"), menu: true)
        createB.tint = Theme.accent
        cutB = button("scissors", tr("Вырезать", "Cut"), tr("Забрать отсюда, чтобы вставить в другую папку", "Take it from here to paste into another folder"), #selector(cut(_:)), keys: "⌘X", off: tr("Сначала выбери файл", "Select a file first"))
        copyB = button("doc.on.doc", tr("Копировать", "Copy"), tr("Запомнить, чтобы вставить копию в другом месте", "Remember it to paste a copy somewhere else"), #selector(copy(_:)), keys: "⌘C", off: tr("Сначала выбери файл", "Select a file first"))
        pasteB = button("doc.on.clipboard", tr("Вставить", "Paste"), tr("Положить сюда то, что вырезал или скопировал", "Put what you cut or copied here"), #selector(paste(_:)), keys: "⌘V", off: tr("Пока нечего: сначала скопируй или вырежи файл", "Nothing yet: copy or cut a file first"))
        renameB = button("pencil", tr("Переименовать", "Rename"), tr("Дать файлу или папке другое имя", "Give a file or folder another name"), #selector(rename(_:)), keys: "F2", off: tr("Выбери один файл или папку", "Select one file or folder"))
        trashB = button("trash", tr("В корзину", "Move to Trash"), tr("Удалить. Вернуть можно через ⌘Z", "Delete. ⌘Z brings it back"), #selector(trash(_:)), keys: "Delete", off: tr("Сначала выбери файл", "Select a file first"))
        sortB = button("arrow.up.arrow.down", tr("Порядок", "Sort"), tr("Расставить файлы по имени, дате, типу или размеру", "Arrange files by name, date, type or size"), #selector(sortMenu(_:)), caption: tr("Порядок", "Sort"), menu: true)
        sortB.symbolSize = 12
        refreshB = button("arrow.clockwise", tr("Обновить", "Refresh"), tr("Прочитать папку заново и пересчитать размеры", "Read the folder again and recount sizes"), #selector(renew(_:)), keys: "F5", caption: tr("Обновить", "Refresh"))
        refreshB.symbolSize = 12.5
        cleanB = button("sparkles", tr("Уборка", "Cleanup"), tr("Покажет, что на диске хлам, что давно забыто и где лежат одинаковые файлы. Сама ничего не удаляет", "Shows what is junk on the disk, what is long forgotten and where identical files are. Deletes nothing by itself"), #selector(cleanup(_:)), keys: "⇧⌘U", caption: tr("Уборка", "Cleanup"))
        listB = button("list.bullet", tr("Списком", "List"), tr("Строками, с датой, типом и размером", "Rows with date, type and size"), #selector(showList(_:)), keys: "⌥⌘1")
        tilesB = button("square.grid.2x2", tr("Плиткой", "Tiles"), tr("Крупно, с миниатюрами. Размер меняют ⌘= и ⌘-", "Large, with thumbnails. ⌘= and ⌘- change the size"), #selector(showTiles(_:)), keys: "⌥⌘2")
        previewB = button("sidebar.right", tr("Панель сведений", "Details Panel"), tr("Показать или убрать панель справа", "Show or hide the panel on the right"), #selector(togglePreview(_:)), keys: "⌥⌘P")
        let gap = NSView()
        gap.setContentHuggingPriority(.init(1), for: .horizontal)
        let tools = NSStackView(views: [createB, Divider(), cutB, copyB, pasteB, renameB, trashB, Divider(), refreshB, sortB, cleanB, gap, listB, tilesB, Divider(), previewB])
        tools.spacing = 2
        tools.edgeInsets = NSEdgeInsets(top: 0, left: 10, bottom: 0, right: 12)

        // Список
        for (id, title, width, asc) in [("name", tr("Имя", "Name"), 420.0, true), ("date", tr("Изменён", "Modified"), 150.0, false), ("type", tr("Тип", "Type"), 150.0, true), ("size", tr("Размер", "Size"), 104.0, false)] {
            let c = NSTableColumn(identifier: .init(id))
            c.title = title
            c.width = width
            c.minWidth = 70
            c.sortDescriptorPrototype = NSSortDescriptor(key: id, ascending: asc)
            c.resizingMask = id == "name" ? [.autoresizingMask, .userResizingMask] : .userResizingMask
            table.addTableColumn(c)
        }
        let header = FlatHeader()
        header.frame.size.height = 32
        table.headerView = header
        table.cornerView = nil
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.autosaveName = "columns3"
        table.autosaveTableColumns = true
        table.sortDescriptors = [NSSortDescriptor(key: field.rawValue, ascending: ascending)]
        table.browser = self
        table.dataSource = self
        table.delegate = self
        table.rowHeight = 31
        table.intercellSpacing = .zero
        table.style = .plain
        table.backgroundColor = Theme.surface
        table.focusRingType = .none
        table.allowsMultipleSelection = true
        table.target = self
        table.doubleAction = #selector(doubleClicked)
        table.setAccessibilityLabel(tr("Файлы", "Files"))

        // Плитка
        tileLayout.side = CGFloat(UserDefaults.standard.object(forKey: "tile") as? Double ?? 124)
        grid.collectionViewLayout = tileLayout
        grid.browser = self
        grid.dataSource = self
        grid.delegate = self
        grid.isSelectable = true
        grid.allowsMultipleSelection = true
        grid.allowsEmptySelection = true
        grid.backgroundColors = [Theme.surface]
        grid.register(Tile.self, forItemWithIdentifier: Tile.id)
        grid.setAccessibilityLabel(tr("Файлы плиткой", "Files as tiles"))
        for v in [table, grid] as [NSView] { v.registerForDraggedTypes([.fileURL]) }
        for local in [true, false] {
            table.setDraggingSourceOperationMask([.copy, .move], forLocal: local)
            grid.setDraggingSourceOperationMask([.copy, .move], forLocal: local)
        }

        side.go = { [weak self] in self?.go($0); self?.focusTable() }
        side.drop = { [weak self] in self?.transfer($0, into: $1, move: $2 == .move) }
        strip.pick = { [weak self] in self?.pickTab($0) }
        strip.close = { [weak self] in self?.dropTab($0) }
        strip.move = { [weak self] in self?.moveTab($0, $1) }
        strip.tear = { [weak self] i, p in
            self?.tearTab(i, at: p)
        }
        strip.menuFor = { [weak self] in self?.tabMenu($0) }
        strip.dropMode = { [weak self] i, t in
            guard let self else { return [] }
            if let t { return dropOperation(i, into: self.tabs[t].path) }
            return Clip.paths(i.draggingPasteboard).isEmpty ? [] : .copy
        }
        strip.dropped = { [weak self] i, t in
            guard let self else { return false }
            if let t { return self.accept(i, into: self.tabs[t].path) }
            // Рядом с вкладками: каждая брошенная папка открывается своей вкладкой, у файла — папка, где он лежит.
            let paths = Clip.paths(i.draggingPasteboard)
            diskQueue.async {
                var dirs = [String]()
                for p in paths {
                    var d: ObjCBool = false
                    guard FileManager.default.fileExists(atPath: p, isDirectory: &d) else { continue }
                    let to = d.boolValue ? p : (p as NSString).deletingLastPathComponent
                    if !dirs.contains(to) { dirs.append(to) }
                }
                onMain { dirs.prefix(10).forEach { self.addTab($0) } }
            }
            return !paths.isEmpty
        }
        bar.dropMode = { dropOperation($0, into: $1) }
        bar.dropped = { [weak self] in self?.accept($0, into: $1) ?? false }

        // Пусто, ошибка, загрузка
        emptyArt.image = Art.hare
        message.alignment = .center
        message.textColor = Theme.dim
        message.font = .systemFont(ofSize: 14)
        message.isSelectable = false
        access.target = self
        access.action = #selector(openPrivacy)
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        let middle = PassStack(views: [emptyArt, message, wide, access, spinner])
        middle.orientation = .vertical
        middle.spacing = 10
        wide.target = self
        wide.action = #selector(searchWider)
        for v in [message, access, emptyArt, wide] as [NSView] { v.isHidden = true }

        let files = Panel(Theme.surface), sideBack = Panel(Theme.sidebar, edges: [.maxX])
        func fillIn(_ parent: NSView, _ child: NSView, right: CGFloat = 0) {
            child.translatesAutoresizingMaskIntoConstraints = false
            parent.addSubview(child)
            NSLayoutConstraint.activate([child.topAnchor.constraint(equalTo: parent.topAnchor), child.bottomAnchor.constraint(equalTo: parent.bottomAnchor),
                                         child.leadingAnchor.constraint(equalTo: parent.leadingAnchor), child.trailingAnchor.constraint(equalTo: parent.trailingAnchor, constant: -right)])
        }
        mac.autoresizingMask = [.width]
        mac.setAccessibilityLabel(tr("Диски", "Disks"))
        mac.go = { [weak self] in self?.side.enter($0) }
        mac.tidy = { [weak self] n in if Disks.of(n.path) == .image { Sidebar.eject(n.path, n.title) } else { Cleanup.show(in: self, disk: n.path) } }
        mac.menuFor = { [weak self] n in let m = NSMenu(); self?.side.fill(m, for: n); return m }
        side.changed = { [weak self] in if let self, self.isMac { self.showMac() } }
        for (scroll, doc) in [(tableScroll, table), (gridScroll, grid), (macScroll, mac)] as [(NSScrollView, NSView)] {
            scroll.documentView = doc
            slim(scroll)
            scroll.automaticallyAdjustsContentInsets = false
            fillIn(files, scroll)
        }
        tableScroll.contentInsets.bottom = 8
        fillIn(sideBack, side.scroll, right: 1)
        for v in [middle, toast, card] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; files.addSubview(v) }
        NSLayoutConstraint.activate([middle.centerXAnchor.constraint(equalTo: files.centerXAnchor), middle.centerYAnchor.constraint(equalTo: files.centerYAnchor),
                                     middle.widthAnchor.constraint(lessThanOrEqualTo: files.widthAnchor, constant: -40),
                                     emptyArt.widthAnchor.constraint(equalToConstant: 120), emptyArt.heightAnchor.constraint(equalToConstant: 120),
                                     toast.centerXAnchor.constraint(equalTo: files.centerXAnchor),
                                     card.centerXAnchor.constraint(equalTo: files.centerXAnchor), card.bottomAnchor.constraint(equalTo: files.bottomAnchor, constant: -16), card.leadingAnchor.constraint(greaterThanOrEqualTo: files.leadingAnchor, constant: 16)])
        toastLift = toast.bottomAnchor.constraint(equalTo: files.bottomAnchor, constant: -16)
        toastLift.isActive = true

        let split = ThinSplit()
        split.isVertical = true
        split.dividerStyle = .thin
        split.addArrangedSubview(sideBack)
        split.addArrangedSubview(files)
        split.addArrangedSubview(preview)
        split.setHoldingPriority(.init(260), forSubviewAt: 0)
        split.setHoldingPriority(.init(259), forSubviewAt: 2)
        for (v, w) in [(sideBack, 170.0), (files, 320.0), (preview, 220.0)] as [(NSView, Double)] { v.widthAnchor.constraint(greaterThanOrEqualToConstant: w).isActive = true }
        for v in [sideBack, preview] as [NSView] { v.widthAnchor.constraint(lessThanOrEqualToConstant: 420).isActive = true }

        // Низ
        status.font = .systemFont(ofSize: 11.5)
        status.textColor = Theme.dim
        status.lineBreakMode = .byTruncatingMiddle
        status.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        status.setContentHuggingPriority(.init(1), for: .horizontal)
        busy.style = .spinning
        busy.controlSize = .mini
        busy.isDisplayedWhenStopped = false
        busy.toolTip = tr("Считаю размеры папок", "Counting folder sizes")
        let bottom = NSStackView(views: [status, busy])
        bottom.edgeInsets = NSEdgeInsets(top: 0, left: 17, bottom: 0, right: 14)

        let topBack = Panel(Theme.surface), toolsBack = Panel(Theme.surface, edges: [.minY]), bottomBack = Panel(Theme.sidebar, edges: [.maxY])
        for (p, c) in [(topBack, top), (toolsBack, tools), (bottomBack, bottom)] { fillIn(p, c) }
        let all: [(NSView, CGFloat?)] = [(strip, 42), (topBack, 44), (toolsBack, 40), (accessBar, 0), (split, nil), (bottomBack, 28)]
        var above = root.topAnchor
        var c = [NSLayoutConstraint]()
        for (v, h) in all {
            v.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(v)
            c += [v.leadingAnchor.constraint(equalTo: root.leadingAnchor), v.trailingAnchor.constraint(equalTo: root.trailingAnchor), v.topAnchor.constraint(equalTo: above)]
            if let h { let k = v.heightAnchor.constraint(equalToConstant: h); c.append(k); if v === accessBar { accessHeight = k } }
            above = v.bottomAnchor
        }
        c += [above.constraint(equalTo: root.bottomAnchor), bar.heightAnchor.constraint(equalToConstant: 32), searchBox.heightAnchor.constraint(equalToConstant: 32), searchBox.widthAnchor.constraint(equalToConstant: 220)]
        NSLayoutConstraint.activate(c)
        accessBar.changed = { Browser.all.forEach { $0.checkAccess() } }
        checkAccess()
        applyView()
        root.layoutSubtreeIfNeeded()
        split.setPosition(246, ofDividerAt: 0)
        split.setPosition(split.bounds.width - 270, ofDividerAt: 1)
        // «5 мин назад» не застывает.
        clock = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Catalogs.sweep()
            guard let self, !self.tilesOn, self.renaming == nil, self.window?.isVisible == true else { return }
            let r = self.table.rows(in: self.table.visibleRect)
            self.table.reloadData(forRowIndexes: IndexSet(integersIn: r.location..<min(self.rows.count, r.location + r.length)), columnIndexes: [self.table.column(withIdentifier: .init("date"))])
        }
    }

    // MARK: Переходы

    func typed(_ text: String) { open(typed: text) { [weak self] problem in if let problem, let self { self.bar.edit(); self.toast.say(problem, undo: false) } } }

    /// Переходит, только если есть куда; иначе говорит почему.
    func open(typed text: String, _ answer: @escaping (String?) -> Void) {
        if text.contains("://"), !text.hasPrefix("file://") {
            guard let u = URL(string: text), NSWorkspace.shared.open(u) else { answer(tr("Такой адрес открыть нечем", "Nothing can open this address")); return }
            answer(nil)
            return
        }
        let p = (Place.expand(text, from: path) as NSString).standardizingPath
        let place = text.contains("/") ? nil : Place.named(text)
        diskQueue.async { [weak self] in
            var st = stat()
            var to = p
            var code: Int32 = stat(p, &st) == 0 ? 0 : errno
            if code == ENOENT, let place { to = place; code = stat(place, &st) == 0 ? 0 : errno }
            let isDir = code == 0 && st.st_mode & S_IFMT == S_IFDIR
            onMain {
                guard let self else { return }
                if code != 0 { answer(code == ENOENT || code == ENOTDIR ? tr("Такой папки нет", "No such folder") : FSError(code).text); return }
                answer(nil)
                if isDir { self.go(to) } else { self.go((to as NSString).deletingLastPathComponent, select: [(to as NSString).lastPathComponent]) }
            }
        }
    }

    func go(_ to: String, select: Set<String> = [], record: Bool = true, scroll: CGFloat? = nil) {
        namer?.finish(aside: true)
        if record && to != path && generation > 0 { past.append(path); future = [] }
        path = to
        tab.path = to
        pendingScroll = scroll
        filter.stringValue = ""
        searchBox.clear.isHidden = true
        stopSearch()
        filter.placeholderString = to == Place.mac ? tr("Найти в «Домой»", "Search in Home") : tr("Найти в «\(Place.title(to))»", "Search in “\(Place.title(to))”")
        toast.hide()
        bar.show(to)
        strip.show(tabs.map(\.path), active: at)
        window?.title = Place.title(to)
        placeLights()
        side.highlight(to)
        weights = [:]
        weighing = nil
        inflight = []; partials = []; checked = []; arrived = []
        if !isMac {
            Visits.add(to)
            // Впервые открыли личную папку — теперь её можно и посчитать.
            if Access.opened.insert(to).inserted && !isNetworkPath(to) { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { Sizes.reopen() } }
        }
        applyView()
        load(select: select, fresh: true)
    }

    /// Страница со всеми дисками. Файлов на ней нет, поэтому и читать нечего.
    func showMac() {
        mac.show(side.drives)
        if let c = macScroll.contentView as NSClipView? { mac.setFrameSize(NSSize(width: c.bounds.width, height: max(c.bounds.height, mac.frame.height))) }
        for v in [message, access, emptyArt, wide] as [NSView] { v.isHidden = true }
        spinner.stopAnimation(nil)
        updateStatus()
        showPreview()
    }

    func load(select: Set<String>, fresh: Bool) {
        if isMac {
            generation += 1
            loadedGeneration = generation
            watcher?.cancel(); watcher = nil
            entries = []; rows = []
            reloadFiles()
            showMac()
            if fresh { side.measureDisks() }
            onMain { [weak self] in self?.onLoaded?(); self?.onLoaded = nil }
            return
        }
        generation += 1
        let g = generation, p = path, f = field, a = ascending, w = weights
        again = false
        if fresh {
            watcher?.cancel()
            watcher = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                guard let self, self.generation == g, self.loadedGeneration != g else { return }
                self.entries = []; self.rows = self.found; self.reloadFiles()
                self.message.isHidden = true; self.access.isHidden = true; self.emptyArt.isHidden = true
                self.spinner.startAnimation(nil)
            }
        }
        diskQueue.async { [weak self] in
            let result = Result {
                var e = try listDirectory(p)
                if !w.isEmpty { for i in e.indices where e[i].isDir { e[i].size = w[e[i].name] ?? 0 } }
                return sortEntries(e, by: f, ascending: a)
            }
            onMain {
                guard let self, self.generation == g else { return }
                // Известные размеры видны сразу, вместе с самим списком.
                if case .success(let list) = result { self.recall(list) }
                let result = result.map { list -> [Entry] in
                    guard !self.weights.isEmpty else { return list }
                    var e = list
                    for i in e.indices where e[i].isDir { e[i].size = self.weights[e[i].name] ?? 0 }
                    return e
                }
                self.loadedGeneration = g
                self.spinner.stopAnimation(nil)
                let keep = fresh || !select.isEmpty ? select : self.selectedNames()
                if fresh, g == 1, case .failure(let e) = result, (e as? FSError)?.code == ENOENT, p != NSHomeDirectory() {
                    self.go(NSHomeDirectory(), record: false)
                    return
                }
                if !fresh, select.isEmpty, case .success(let e) = result, e == self.entries {
                    // Ничего не поменялось — не трогаем список, чтобы он не мигал.
                    self.weighMissing()
                    if self.again { self.refresh(nil) }
                    return
                }
                var error: FSError?
                switch result {
                case .success(let e): self.entries = e
                case .failure(let e): self.entries = []; error = e as? FSError
                }
                self.show(keep: keep, scroll: fresh || !select.isEmpty)
                if let error { self.fail(error) }
                if self.watcher == nil && error == nil { self.watch(p, g) }
                if error == nil { self.weighMissing() }
                if fresh && f == .size && !self.weights.isEmpty { self.resort() }
                if self.pendingRename { self.pendingRename = false; self.rename(nil) }
                self.onLoaded?()
                self.onLoaded = nil
                if self.again { self.refresh(nil) }
            }
            let free = freeSpace(p)
            onMain { if let self, self.generation == g { self.free = free; self.updateStatus(); self.showPreview() } }
        }
    }
    var loadedGeneration = 0

    func fail(_ e: FSError) {
        message.stringValue = e.denied ? tr("Нет доступа к этой папке", "No access to this folder") : e.text
        message.isHidden = false
        emptyArt.isHidden = false
        access.isHidden = !e.denied
    }

    var problem: String? { message.isHidden ? nil : message.stringValue }

    @objc func openPrivacy() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
    }

    /// Папка сама показывает чужие изменения.
    func watch(_ p: String, _ g: Int) {
        diskQueue.async { [weak self] in
            let fd = Darwin.open(p, O_EVTONLY)
            guard fd >= 0 else { return }
            let s = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .delete, .rename], queue: .main)
            s.setEventHandler { self?.queueReload() }
            s.setCancelHandler { diskQueue.async { Darwin.close(fd) } }
            s.resume()
            onMain {
                guard let self, self.path == p, self.watcher == nil, g <= self.generation else { s.cancel(); return }
                self.watcher = s
            }
        }
    }

    func queueReload() {
        guard !reloadQueued else { return }
        reloadQueued = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            self?.reloadQueued = false
            self?.refresh(nil)
        }
    }

    func show(keep: Set<String>, scroll: Bool) {
        if isMac { showMac(); return }
        let q = Query(filter.stringValue)
        rows = here(q) + found
        reloadFiles()
        let waiting = !q.isEmpty && seeking
        message.stringValue = q.isEmpty ? tr("Здесь пусто", "Nothing here") : waiting ? tr("Ищу во всех папках внутри…", "Searching all the folders inside…") : tr("Ничего не нашлось", "Nothing found")
        message.isHidden = !rows.isEmpty
        emptyArt.isHidden = !rows.isEmpty || waiting
        wide.isHidden = !rows.isEmpty || !searching || waiting || wider == nil
        if let w = wider { wide.title = tr("Искать везде: «\(Place.title(w))»", "Search everywhere: “\(Place.title(w))”") }
        access.isHidden = !(rows.isEmpty && searching && !denied.isEmpty)
        var set = IndexSet()
        if !keep.isEmpty { for (i, e) in rows.enumerated() where keep.contains(e.name) { set.insert(i) } }
        picked = set
        if let y = pendingScroll, scroll, let clip = fileView.enclosingScrollView?.contentView { fileView.layoutSubtreeIfNeeded(); clip.scroll(to: NSPoint(x: 0, y: y)); fileView.enclosingScrollView?.reflectScrolledClipView(clip) }
        else if scroll { if let r = set.first { reveal(row: r) } else if tilesOn { grid.scroll(.zero) } else { table.scrollRowToVisible(0) } }
        pendingScroll = nil
    }

    /// Подходящее в самой открытой папке. «Рабочий стол» находится и по-русски, хотя на диске он Desktop.
    func here(_ q: Query) -> [Entry] {
        let all = hidden ? entries : entries.filter { !$0.isHidden }
        if q.isEmpty { return all }
        let named = path == NSHomeDirectory() || path == "/"
        func pick(_ fits: ([UInt8]) -> Bool) -> [Entry] { all.filter { fits($0.key) || (named && fits(sortKey(Place.title(full($0))))) } }
        let straight = pick(q.exactly)
        return straight.isEmpty ? pick(q.inOtherLayout) : straight
    }
    /// Где искать шире, если здесь пусто.
    var wider: String? {
        let home = NSHomeDirectory()
        if path.hasPrefix(home + "/") { return home }
        if path.hasPrefix("/Volumes/") { let top = "/Volumes/" + volumeKey(path); return path == top ? nil : top }
        return path == "/" ? nil : "/"
    }
    /// Папка находки словами: «Рабочий стол › Проекты».
    func whereIs(_ e: Entry) -> String? {
        guard e.name.contains("/") else { return nil }
        var parts = e.name.split(separator: "/").dropLast().map(String.init)
        parts[0] = Place.title(join(path, parts[0]))
        // Важнее всего начало и папка, где файл лежит; середину длинного пути покажет подсказка.
        if parts.count > 3 { parts = [parts[0], "…", parts[parts.count - 1]] }
        return parts.joined(separator: " › ")
    }

    func full(_ e: Entry) -> String { join(path, e.name) }
    func selectedNames() -> Set<String> { Set(picked.compactMap { $0 < rows.count ? rows[$0].name : nil }) }
    var selected: [Entry] { picked.compactMap { $0 < rows.count ? rows[$0] : nil } }
    var selectedPaths: [String] { selected.map(full) }
    func focusTable() { if veil == nil && namer == nil { window?.makeFirstResponder(fileView) } }

    func updateStatus() {
        backB.isEnabled = !past.isEmpty
        forwardB.isEnabled = !future.isEmpty
        upB.isEnabled = !isMac
        let n = picked.count
        copyB.isEnabled = n > 0
        let fixed = n > 0 ? stuck : nil, nameless = n == 1 ? Guarded.whyName(selectedPaths[0]) : nil
        for b in [cutB, trashB] { b?.isEnabled = n > 0 && fixed == nil; b.flatMap(Hint.of)?.off = fixed ?? tr("Сначала выбери файл", "Select a file first") }
        renameB.isEnabled = n == 1 && nameless == nil
        Hint.of(renameB)?.off = nameless ?? tr("Выбери один файл или папку", "Select one file or folder")
        pasteB.isEnabled = !isMac && !Clip.paths().isEmpty
        guard job == nil, eraser == nil else { return }
        if isMac {
            let real = side.drives.filter { $0.offline == nil && Disks.of($0.path) != .image }
            status.stringValue = plural(real.count, tr("диск", "disk"), tr("диска", "disks"), tr("дисков", "disks")) + tr("   ·   нажми на диск, чтобы открыть", "   ·   click a disk to open it")
            return
        }
        let s = selected
        var t = plural(rows.count, tr("элемент", "item"), tr("элемента", "items"), tr("элементов", "items"))
        if searching {
            t = tr("Нашлось: \(rows.count)", "Found: \(rows.count)") + (found.isEmpty || found.count == rows.count ? "" : tr(", из них здесь \(rows.count - found.count)", ", \(rows.count - found.count) of them here"))
            if seeking { t += tr("   ·   ищу дальше…", "   ·   still searching…") }
            if overflow { t += tr("   ·   это первые \(found.count), уточни запрос", "   ·   these are the first \(found.count), narrow it down") }
            if !denied.isEmpty { t += tr("   ·   мак не пустил в: ", "   ·   macOS didn't let me into: ") + denied.map { Place.title(join(path, $0)) }.joined(separator: ", ") }
        }
        if !s.isEmpty {
            t += tr("   ·   выбрано \(s.count)", "   ·   \(s.count) selected")
            let bytes = s.reduce(Int64(0)) { $0 + $1.size }
            if bytes > 0 { t += ", " + formatSize(bytes) }
        }
        if let free, !searching { t += tr("   ·   свободно ", "   ·   free ") + formatSize(free) }
        status.stringValue = t
    }

    // MARK: Команды

    @objc func back(_ s: Any?) {
        guard let p = past.popLast() else { return }
        future.append(path)
        go(p, select: child(of: p), record: false)
    }
    @objc func forward(_ s: Any?) {
        guard let p = future.popLast() else { return }
        past.append(path)
        go(p, record: false)
    }
    @objc func up(_ s: Any?) {
        guard !isMac else { return }
        // Выше любого диска — страница со всеми дисками.
        if Disks.isRoot(path) { go(Place.mac); return }
        let p = (path as NSString).deletingLastPathComponent
        go(p, select: child(of: p))
    }
    func child(of p: String) -> Set<String> {
        (path as NSString).deletingLastPathComponent == p ? [(path as NSString).lastPathComponent] : []
    }
    /// Кнопка, F5, ⌘R и меню делают одно и то же: читают папку и размеры заново.
    @objc func renew(_ s: Any?) {
        namer?.finish(aside: true)
        refreshB.spin { [weak self] in self.map { $0.loadedGeneration != $0.generation } ?? false }
        Catalogs.expire()
        side.measureDisks()
        if isMac { load(select: [], fresh: false); return }
        weighMissing(force: true)
        if searching { find() }
        if loadedGeneration != generation { again = true } else { load(select: [], fresh: false) }
    }
    @objc func refresh(_ s: Any?) {
        guard renaming == nil else { return }
        if s is Notification { Catalogs.expire() }
        if searching && s != nil { find() }
        if loadedGeneration != generation { again = true }
        else { load(select: [], fresh: false) }
    }
    @objc func editPath(_ s: Any?) { bar.edit() }
    @objc func focusFilter(_ s: Any?) { window?.makeFirstResponder(filter) }
    /// Новая вкладка начинает с «Домой», а не плодит вторую такую же. Копию делает «Дублировать».
    @objc func newTab(_ s: Any?) { addTab(NSHomeDirectory(), reuse: false) }

    // MARK: Вкладки

    /// Папка уже открыта в соседней вкладке — переходим туда, а не открываем ещё одну такую же.
    func addTab(_ p: String, reuse: Bool = true) {
        if reuse, let i = tabs.firstIndex(where: { $0.path == p }) { pickTab(i); focusTable(); return }
        keepTab()
        tabs.insert(Tab(p), at: at + 1)
        at += 1
        go(p, record: false)
        focusTable()
    }
    func keepTab() {
        tab.selected = selectedNames()
        tab.scroll = fileView.enclosingScrollView?.contentView.bounds.origin.y ?? 0
    }
    func pickTab(_ i: Int) {
        guard tabs.indices.contains(i), i != at else { return }
        keepTab()
        at = i
        go(tab.path, select: tab.selected, record: false, scroll: tab.scroll)
        focusTable()
    }
    func dropTab(_ i: Int) {
        guard tabs.indices.contains(i) else { return }
        if tabs.count == 1 { window?.performClose(nil); return }
        Browser.closed.append(tabs[i].path)
        let current = i == at
        if !current { keepTab() }
        tabs.remove(at: i)
        if i < at || at == tabs.count { at -= 1 }
        if current { go(tab.path, select: tab.selected, record: false, scroll: tab.scroll); focusTable() } else { strip.show(tabs.map(\.path), active: at) }
    }
    func moveTab(_ a: Int, _ b: Int) {
        let now = tab
        tabs.insert(tabs.remove(at: a), at: b)
        at = tabs.firstIndex { $0 === now } ?? 0
        strip.show(tabs.map(\.path), active: at)
    }
    @objc func closeTab(_ s: Any?) { dropTab(at) }
    /// Закрыть разом всё, что не прошло отбор; выбранная остаётся выбранной, если уцелела.
    func keepTabs(_ stay: (Int) -> Bool) {
        let left = tabs.indices.filter(stay)
        guard !left.isEmpty, left.count < tabs.count else { return }
        keepTab()
        Browser.closed += tabs.indices.filter { !left.contains($0) }.map { tabs[$0].path }
        let now = tab, same = left.first { tabs[$0].path == now.path }
        let next = left.contains(at) ? now : tabs[same ?? left.min { abs($0 - at) < abs($1 - at) }!]
        tabs = left.map { tabs[$0] }
        at = tabs.firstIndex { $0 === next } ?? 0
        if next === now { strip.show(tabs.map(\.path), active: at) } else { go(next.path, select: next.selected, record: false, scroll: next.scroll) }
    }
    /// Лишние копии одной и той же папки.
    var twins: Int { tabs.count - Set(tabs.map(\.path)).count }
    func dropTwins() {
        let now = at
        keepTabs { i in i == now || (tabs[i].path != tabs[now].path && tabs.firstIndex { $0.path == tabs[i].path } == i) }
    }
    func tearTab(_ i: Int, at p: NSPoint) {
        guard tabs.count > 1 else { return }
        let to = tabs[i].path
        dropTab(i)
        Browser.closed.removeLast()
        Browser.open(to).window?.setFrameTopLeftPoint(NSPoint(x: p.x - 160, y: p.y + 20))
    }
    func tabMenu(_ i: Int) -> NSMenu {
        let m = NSMenu()
        m.autoenablesItems = false
        func add(_ t: String, _ sign: String, _ on: Bool = true, _ f: @escaping () -> Void) { let x = BlockItem(t, f); x.image = Icons.symbol(sign, t); x.isEnabled = on; m.addItem(x) }
        add(tr("Закрыть", "Close"), "xmark") { [weak self] in self?.dropTab(i) }
        add(tr("Закрыть остальные", "Close Others"), "xmark.rectangle", tabs.count > 1) { [weak self] in self?.keepTabs { $0 == i } }
        add(tr("Закрыть правее", "Close to the Right"), "arrow.right.to.line", i < tabs.count - 1) { [weak self] in self?.keepTabs { $0 <= i } }
        if twins > 0 { add(tr("Закрыть одинаковые (\(twins))", "Close Duplicates (\(twins))"), "square.on.square.dashed") { [weak self] in self?.dropTwins() } }
        m.addItem(.separator())
        add(tr("Дублировать", "Duplicate"), "plus.square.on.square") { [weak self] in if let self { self.pickTab(i); self.addTab(self.path, reuse: false) } }
        add(tr("В отдельное окно", "Move to New Window"), "macwindow.badge.plus", tabs.count > 1) { [weak self] in self?.tearTab(i, at: NSPoint(x: (self?.window?.frame.minX ?? 0) + 200, y: (self?.window?.frame.maxY ?? 600) - 40)) }
        return m
    }
    @objc func tabList(_ b: NSButton) {
        let m = NSMenu(), tails = TabStrip.tails(tabs.map(\.path))
        for (i, t) in tabs.enumerated() {
            let x = BlockItem(Place.title(t.path) + (tails[i].isEmpty ? "" : " — " + tails[i])) { [weak self] in self?.pickTab(i) }
            x.image = Icons.small(Art.folder(Place.emblem(t.path)))
            x.state = i == at ? .on : .off
            x.toolTip = t.path
            m.addItem(x)
        }
        m.addItem(.separator())
        if twins > 0 { m.addItem(BlockItem(tr("Закрыть одинаковые (\(twins))", "Close Duplicates (\(twins))")) { [weak self] in self?.dropTwins() }) }
        m.addItem(BlockItem(tr("Закрыть все, кроме этой", "Close All but This")) { [weak self] in if let self { let now = self.at; self.keepTabs { $0 == now } } })
        m.popUp(positioning: nil, at: NSPoint(x: 0, y: b.bounds.height + 5), in: b)
    }
    @objc func nextTab(_ s: Any?) { pickTab((at + 1) % tabs.count) }
    @objc func previousTab(_ s: Any?) { pickTab((at + tabs.count - 1) % tabs.count) }
    @objc func reopenTab(_ s: Any?) { if let p = Browser.closed.popLast() { addTab(p, reuse: false) } else { NSSound.beep() } }
    func openAside(_ r: Int) { if r < rows.count, rows[r].isFolder { addTab(full(rows[r])) } }

    // MARK: Вид

    func reloadFiles() {
        if tilesOn { grid.reloadData() } else { table.reloadData() }
        guard let n = namer else { return }
        // Файл, который переименовывали, исчез — и поле ни к чему.
        if rows.contains(where: { full($0) == n.path }) { if tilesOn { grid.layoutSubtreeIfNeeded() }; n.place() } else { onMain { [weak self] in if let self, self.namer === n, !self.rows.contains(where: { self.full($0) == n.path }) { n.close(); self.focusTable() } } }
    }
    func applyView() {
        // Прячем список, в котором стоял фокус, — фокус переходит туда, что теперь видно.
        let f = window?.firstResponder, mine = f === table || f === grid || f === mac || f === window
        defer { if mine && f !== fileView && veil == nil { focusTable() } }
        macScroll.isHidden = !isMac
        gridScroll.isHidden = !tilesOn || isMac
        tableScroll.isHidden = tilesOn || isMac
        for b in [createB, sortB, listB, tilesB] { b?.isEnabled = !isMac }
        preview.isHidden = !previewOn
        listB.isOn = !tilesOn
        tilesB.isOn = tilesOn
        previewB.isOn = previewOn
    }
    func setView(_ v: String) {
        Browser.all.forEach { $0.namer?.finish(aside: true) }
        let keep = selectedNames()
        UserDefaults.standard.set(v, forKey: "view")
        for b in Browser.all { b.applyView(); b.show(keep: b === self ? keep : [], scroll: b === self) }
        focusTable()
    }
    @objc func showList(_ s: Any?) { setView("list") }
    @objc func showTiles(_ s: Any?) { setView("tiles") }
    @objc func togglePreview(_ s: Any?) {
        UserDefaults.standard.set(!previewOn, forKey: "preview")
        Browser.all.forEach { $0.applyView(); $0.showPreview() }
    }
    @objc func bigger(_ s: Any?) { resizeTiles(24) }
    @objc func smaller(_ s: Any?) { resizeTiles(-24) }
    func resizeTiles(_ d: CGFloat) {
        if !tilesOn { setView("tiles") }
        tileLayout.side = min(268, max(100, tileLayout.side + d))
        UserDefaults.standard.set(Double(tileLayout.side), forKey: "tile")
        tileLayout.invalidateLayout()
    }
    func showPreview() { if previewOn && isMac { preview.showMac(side.drives) } else if previewOn { preview.show(selected, in: path, all: rows, free: free, weighed: !weights.isEmpty && inflight.isEmpty) } }
    func selectionChanged() {
        updateStatus()
        showPreview()
        if QLPreviewPanel.sharedPreviewPanelExists(), QLPreviewPanel.shared().isVisible { QLPreviewPanel.shared().reloadData() }
    }

    @objc func createMenu(_ b: NSButton) {
        let m = NSMenu()
        for (t, a, i) in [(tr("Папка", "Folder"), #selector(newFolder(_:)), Art.folder()), (tr("Текстовый файл", "Text File"), #selector(newFile(_:)), Art.file(.text, "txt", large: false))] {
            let x = NSMenuItem(title: t, action: a, keyEquivalent: "")
            x.target = self
            x.image = Icons.small(i)
            m.addItem(x)
        }
        m.popUp(positioning: nil, at: NSPoint(x: 0, y: b.bounds.height + 5), in: b)
    }
    @objc func sortMenu(_ b: NSButton) {
        let m = NSMenu()
        for (t, k, first) in [(tr("По имени", "By Name"), SortField.name, true), (tr("По дате", "By Date"), .date, false), (tr("По типу", "By Type"), .type, true), (tr("По размеру", "By Size"), .size, false)] {
            let i = BlockItem(t) { [weak self] in self?.table.sortDescriptors = [NSSortDescriptor(key: k.rawValue, ascending: first)] }
            i.state = field == k ? .on : .off
            m.addItem(i)
        }
        m.addItem(.separator())
        for (t, a) in [(tr("По возрастанию", "Ascending"), true), (tr("По убыванию", "Descending"), false)] {
            let i = BlockItem(t) { [weak self] in if let self { self.table.sortDescriptors = [NSSortDescriptor(key: self.field.rawValue, ascending: a)] } }
            i.state = ascending == a ? .on : .off
            m.addItem(i)
        }
        m.popUp(positioning: nil, at: NSPoint(x: 0, y: b.bounds.height + 5), in: b)
    }
    @objc func clearSearch() { clearFilter(); focusTable() }

    /// Кнопки окна — по центру шапки с вкладками.
    func placeLights() {
        guard let w = window, let close = w.standardWindowButton(.closeButton), let mini = w.standardWindowButton(.miniaturizeButton), let zoom = w.standardWindowButton(.zoomButton),
              let box = close.superview?.superview else { return }
        let whole = w.styleMask.contains(.fullScreen)
        strip.leftInset = whole ? 16 : 88
        if whole { return }
        let step = mini.frame.minX - close.frame.minX
        let f = NSRect(x: box.frame.minX, y: w.frame.height - 42, width: box.frame.width, height: 42)
        if box.frame != f { box.frame = f }
        for (i, b) in [close, mini, zoom].enumerated() {
            let o = NSPoint(x: 18 + CGFloat(i) * step, y: ((42 - b.frame.height) / 2).rounded())
            if b.frame.origin != o { b.setFrameOrigin(o) }
        }
    }

    var flatButtons: [FlatButton] {
        func walk(_ v: NSView) -> [FlatButton] { (v as? FlatButton).map { [$0] } ?? v.subviews.flatMap(walk) }
        return window?.contentView.map(walk) ?? []
    }

    // MARK: Клавиши

    func handleKey(_ e: NSEvent) -> Bool {
        Hint.hide()
        if veil != nil { return true }
        let f = e.modifierFlags.intersection([.command, .option, .control, .shift])
        // Коды клавиш, а не буквы: в русской раскладке всё работает так же.
        if f == .control || f == [.control, .shift] {
            switch e.keyCode {
            case 8: copy(nil)
            case 7: cut(nil)
            case 9: paste(nil)
            case 0: picked = IndexSet(integersIn: 0..<rows.count)
            case 6: History.undo()
            case 17: newTab(nil)
            case 13: closeTab(nil)
            case 35: jump(nil)
            case 48: f == .control ? nextTab(nil) : previousTab(nil)
            default: return false
            }
            return true
        }
        let digits: [UInt16: Int] = [18: 0, 19: 1, 20: 2, 21: 3, 23: 4, 22: 5, 26: 6, 28: 7, 25: 8]
        if f == .command, let d = digits[e.keyCode] { pickTab(d); return true }
        switch (e.keyCode, f) {
        case (36, []), (76, _): openSelected()
        case (120, _): rename(nil)
        case (51, []): up(nil)
        case (117, let m) where !m.contains(.shift): trash(nil)
        case (117, _): deleteForever(nil)
        case (96, _): renew(nil)
        case (49, []): quickLook(nil)
        case (123, .option): back(nil)
        case (124, .option): forward(nil)
        case (126, .option): up(nil)
        case (53, _): escape()
        default: return false
        }
        return true
    }
    @objc func toggleHidden(_ s: Any?) {
        UserDefaults.standard.set(!hidden, forKey: "hidden")
        for b in Browser.all { b.show(keep: b.selectedNames(), scroll: false); if b.searching { b.find() } }
    }

    @objc func doubleClicked() { if table.clickedRow >= 0 { openSelected() } }

    func openSelected() {
        let s = selected
        if s.count == 1, s[0].isFolder { go(full(s[0])); return }
        if s.count > 15, confirm(tr("Открыть \(s.count) файлов сразу?", "Open \(s.count) files at once?"), "", [tr("Открыть", "Open"), tr("Отмена", "Cancel")]) != 0 { return }
        for e in s {
            if e.isFolder { addTab(full(e)) } else { NSWorkspace.shared.open(URL(fileURLWithPath: full(e))) }
        }
    }

    func escape() {
        if !filter.stringValue.isEmpty { clearFilter() } else if !cutPaths.isEmpty { Clip.board.clearContents(); clipChanged() }
        else { picked = [] }
    }
    func clearFilter() {
        filter.stringValue = ""
        searchBox.clear.isHidden = true
        let keep = selectedNames()
        stopSearch()
        show(keep: keep, scroll: true)
    }

    /// Причина, если среди выбранного менять нельзя ничего.
    var stuck: String? {
        var first: String?
        for p in selectedPaths { guard let w = Guarded.why(p) else { return nil }; first = first ?? w }
        return first
    }
    /// Убирает из списка то, что трогать нельзя, и говорит об этом.
    func loose(_ paths: [String]) -> [String] {
        let held = paths.compactMap { p in Guarded.why(p).map { (p, $0) } }
        guard let (p, why) = held.first else { return paths }
        toast.say(held.count == 1 ? tr("«\((p as NSString).lastPathComponent)» не трогаю: \(Guarded.brief(why))", "“\((p as NSString).lastPathComponent)” stays as it is: \(Guarded.brief(why))") : tr("Не трогаю \(plural(held.count, "папку", "папки", "папок")): мак их менять не даёт", "\(plural(held.count, "folder stays", "folders stay", "folders stay")) as is: macOS doesn't let them change"), undo: false)
        let names = Set(held.map(\.0))
        return paths.filter { !names.contains($0) }
    }
    @objc func cut(_ s: Any?) { let p = loose(selectedPaths); if !p.isEmpty { Clip.put(p, cut: true) } }
    @objc func copy(_ s: Any?) { if !selected.isEmpty { Clip.put(selectedPaths, cut: false) } }
    @objc func paste(_ s: Any?) {
        let p = Clip.paths()
        guard !p.isEmpty, !isMac else { if !quiet { NSSound.beep() }; return }
        transfer(p, into: path, move: Clip.isCut, clipboard: Clip.isCut)
    }
    @objc func copyPath(_ s: Any?) {
        let p = selected.isEmpty ? [path] : selectedPaths
        Clip.board.clearContents()
        Clip.board.setString(p.joined(separator: "\n"), forType: .string)
        NotificationCenter.default.post(name: .clipChanged, object: nil)
    }
    @objc func clipChanged() {
        cutPaths = Clip.isCut ? Set(Clip.paths()) : []
        pasteB?.isEnabled = !isMac && !Clip.paths().isEmpty
        fade()
    }
    func isPale(_ p: String) -> Bool { cutPaths.contains(p) || leaving.contains(p) }
    func fade() {
        if tilesOn { for case let t as Tile in grid.visibleItems() { t.tile.art.isFaded = isPale(t.path) }; return }
        table.enumerateAvailableRowViews { v, r in if r < self.rows.count { v.alphaValue = self.isPale(self.full(self.rows[r])) ? 0.45 : 1 } }
    }

    func transfer(_ all: [String], into dest: String, move: Bool, clipboard: Bool = false) {
        let sources = move ? loose(all) : all
        guard !sources.isEmpty else { return }
        let j = CopyJob()
        let stamp = Clip.board.changeCount
        Browser.jobs += 1
        job = j
        status.stringValue = move ? tr("Переношу…", "Moving…") : tr("Копирую…", "Copying…")
        let what = sources.count == 1 ? tr("«\((sources[0] as NSString).lastPathComponent)»", "“\((sources[0] as NSString).lastPathComponent)”") : plural(sources.count, tr("объект", "item"), tr("объекта", "items"), tr("объектов", "items"))
        let doing = (move ? tr("Переношу ", "Moving ") : tr("Копирую ", "Copying ")) + what, began = Date()
        card.begin(doing) { j.cancel() }
        toastLift.constant = -16 - JobCard.size.height - 10
        var last = Date.distantPast
        j.progress = { [weak self] done, total, name in
            guard Date().timeIntervalSince(last) > 0.1 else { return }
            last = Date()
            onMain {
                guard let self, self.job === j else { return }
                let part = j.part.map { min(0.995, $0) }, f = j.files, whole = NumberFormatter.whole
                self.card.show(doing, [part.map { remaining(since: began, $0) } ?? "", tr("\(formatSize(done)) из \(formatSize(total))", "\(formatSize(done)) of \(formatSize(total))"), f.total > 1 ? tr("\(whole(f.done)) из \(whole(f.total)) файлов", "\(whole(f.done)) of \(whole(f.total)) files") : "", f.total < 2 && sources.count > 1 || name != (sources[0] as NSString).lastPathComponent ? name : ""].filter { !$0.isEmpty }.joined(separator: "   ·   "), done: part)
            }
        }
        let many = sources.count > 1
        j.ask = { name, can in
            DispatchQueue.main.sync {
                if quiet { KeysCheck.complaints.append(tr("«\(name)» здесь уже есть", "“\(name)” already exists here")); return (.skip, false) }
                let a = NSAlert()
                a.messageText = tr("«\(name)» здесь уже есть", "“\(name)” already exists here")
                a.informativeText = can ? tr("Прежний файл уйдёт в корзину; если у диска её нет, он удалится совсем.", "The old file goes to the Trash; if the disk has none, it is deleted for good.") : tr("Папку целиком не заменяю, чтобы не потерять её содержимое.", "I don't replace whole folders, so that nothing inside is lost.")
                var actions: [Conflict] = [.keepBoth, .skip, .cancel]
                a.addButton(withTitle: tr("Оставить оба", "Keep Both"))
                if can { a.addButton(withTitle: tr("Заменить", "Replace")); actions.insert(.replace, at: 1) }
                a.addButton(withTitle: tr("Пропустить", "Skip"))
                a.addButton(withTitle: tr("Отмена", "Cancel"))
                if many { a.showsSuppressionButton = true; a.suppressionButton?.title = tr("Так же для остальных", "Do the same for the rest") }
                let r = a.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
                return (actions[min(max(r, 0), actions.count - 1)], a.suppressionButton?.state == .on)
            }
        }
        // Перенос внутри диска мгновенный, он не ждёт чужого долгого копирования.
        let quick = move && sources.allSatisfy { volumeKey($0) == volumeKey(dest) }
        if quick { History.begin() }
        (quick ? diskQueue : copyQueue).async { [weak self] in
            let r = j.run(sources, into: dest, move: move)
            onMain {
                Sizes.mine((r.created.isEmpty && r.moved.isEmpty ? [] : [dest]) + r.moved.map { ($0.from as NSString).deletingLastPathComponent })
                Browser.jobs -= 1
                if quick { History.end(r.moved) } else { History.add(r.moved) }
                if clipboard, !r.moved.isEmpty, Clip.board.changeCount == stamp { Clip.board.clearContents() }
                NotificationCenter.default.post(name: .clipChanged, object: nil)
                if let self {
                    if self.job === j { self.job = nil; self.settle() }
                    if r.created.count + r.moved.count > 0, !quick { Journal.write(["\(move ? "перенос" : "копирование"): объектов \(sources.count), файлов \(j.files.done), всего \(String(format: "%.1f", Date().timeIntervalSince(began))) с, " + (j.verified ? "напрямую" : "обычным путём")]) } // не надпись
                    if self.path == dest && !self.searching {
                        self.load(select: Set((r.moved.map(\.to) + r.created).map { ($0 as NSString).lastPathComponent }), fresh: false)
                    }
                    self.updateStatus()
                }
                for b in Browser.all where b !== self || b.path != dest { b.refresh(nil) }
                report(r.errors)
            }
        }
    }
    /// Сколько удалений идёт сейчас на сетевых дисках.
    final class Clearing { private let lock = NSLock(); private var n = 0; var on: Bool { lock.lock(); defer { lock.unlock() }; return n > 0 }; func add(_ k: Int) { lock.lock(); n += k; lock.unlock() } }
    static let clearing = Clearing()
    private func settle() { if job == nil && eraser == nil { card.end(); toastLift.constant = -16 } }
    /// Идущее удаление насовсем: сколько ушло, видно внизу, и его можно остановить.
    var eraser: Eraser?

    @objc func trash(_ s: Any?) {
        if path == NSHomeDirectory() + "/.Trash" { deleteForever(s); return }
        let p = loose(selectedPaths)
        guard !p.isEmpty else { return }
        History.begin()
        diskQueue.async {
            let r = moveToTrash(p)
            onMain {
                History.end(r.moved)
                NotificationCenter.default.post(name: .filesChanged, object: nil)
                if !r.moved.isEmpty { self.toast.say(r.moved.count == 1 ? tr("«\((r.moved[0].from as NSString).lastPathComponent)» в корзине", "“\((r.moved[0].from as NSString).lastPathComponent)” is in the Trash") : tr("В корзине: ", "In the Trash: ") + plural(r.moved.count, tr("объект", "item"), tr("объекта", "items"), tr("объектов", "items"))) }
                if !r.refused.isEmpty { self.eraseAsking(r.refused, tr("Корзина их не принимает: на этом диске её нет или нет доступа.", "The Trash won't take them: this disk has none, or there is no access.")) }
            }
        }
    }
    @objc func deleteForever(_ s: Any?) { if !selected.isEmpty { eraseAsking(selectedPaths, "") } }

    func eraseAsking(_ all: [String], _ why: String) {
        let p = loose(all)
        guard !p.isEmpty else { return }
        let what = p.count == 1 ? "«\((p[0] as NSString).lastPathComponent)»" : plural(p.count, tr("объект", "item"), tr("объекта", "items"), tr("объектов", "items"))
        // Первая кнопка — «Отмена»: Enter по привычке ничего не удалит.
        guard confirm(tr("Удалить \(what) навсегда?", "Delete \(what) forever?"), why + (why.isEmpty ? "" : " ") + tr("Вернуть будет нельзя.", "This can't be undone."), [tr("Отмена", "Cancel"), tr("Удалить навсегда", "Delete Forever")], style: .critical) == 1 else { return }
        let e = Eraser(), began = Date(), doing = tr("Удаляю ", "Deleting ") + what
        eraser = e
        Browser.jobs += 1
        leaving = Set(p); fade()
        let remote = p.contains(where: isNetworkPath)
        if remote { Browser.clearing.add(1) }
        card.begin(doing) { e.stop() }
        toastLift.constant = -16 - JobCard.size.height - 10
        let clock = Timer(timeInterval: 0.15, repeats: true) { [weak self] t in
            guard let self, self.eraser === e else { t.invalidate(); return }
            let s = e.snapshot(), all = e.total, whole = NumberFormatter.whole
            let part = all.map { min(0.995, Double(s.files) / Double(max(1, $0))) }
            self.card.show(doing, [part.map { remaining(since: began, $0) } ?? "", all.map { tr("\(whole(s.files)) из \(whole($0)) файлов", "\(whole(s.files)) of \(whole($0)) files") } ?? tr("удалено файлов: \(whole(s.files))", "files deleted: \(whole(s.files))")].filter { !$0.isEmpty }.joined(separator: "   ·   "), done: part)
        }
        RunLoop.main.add(clock, forMode: .common)
        // Считаем и удаляем одновременно: ждать подсчёта незачем.
        DispatchQueue.global(qos: .userInitiated).async { e.count(p) }
        diskQueue.async {
            var errors = [String]()
            for x in p where !e.isStopped {
                let why = e.erase(x)
                if let why, why != Eraser.stopped { errors.append(why.hasPrefix("«") || why.hasPrefix("“") ? why : tr("«\((x as NSString).lastPathComponent)»: \(why)", "“\((x as NSString).lastPathComponent)”: \(why)")) }
                onMain { self.leaving.remove(x); if why == nil { self.vanish(x) } else { self.fade() } }
            }
            let sum = e.snapshot()
            if remote { Browser.clearing.add(-1) }
            onMain {
                clock.invalidate()
                Browser.jobs -= 1
                self.leaving = []; self.fade()
                if self.eraser === e { self.eraser = nil; self.settle(); self.updateStatus() }
                let whole = NumberFormatter.whole
                self.toast.say(e.isStopped ? tr("Остановлено. Успело уйти файлов: \(whole(sum.files))", "Stopped. Files already gone: \(whole(sum.files))") : tr("Удалено файлов: \(whole(sum.files))", "Files deleted: \(whole(sum.files))"), undo: false)
                Journal.write(["удаление: объектов \(p.count), файлов \(sum.files), \(formatSize(sum.bytes)), всего \(String(format: "%.1f", Date().timeIntervalSince(began))) с" + (e.isStopped ? ", остановлено" : "")] + e.notes) // не надпись
                Sizes.mine(p.map { ($0 as NSString).deletingLastPathComponent }); NotificationCenter.default.post(name: .filesChanged, object: nil); report(errors)
            }
        }
    }
    /// Удалённое пропадает из списка сразу, не дожидаясь остальных.
    private func vanish(_ p: String) {
        guard (p as NSString).deletingLastPathComponent == path, !searching else { return }
        let name = (p as NSString).lastPathComponent
        guard entries.contains(where: { $0.name == name }) else { return }
        entries.removeAll { $0.name == name }
        show(keep: selectedNames().subtracting([name]), scroll: false)
        updateStatus()
    }

    @objc func newFolder(_ s: Any?) { create(true, tr("Новая папка", "New Folder")) }
    @objc func newFile(_ s: Any?) { create(false, tr("Новый файл.txt", "New File.txt")) }
    func create(_ folder: Bool, _ name: String) {
        guard !isMac else { return }
        let p = path
        if !filter.stringValue.isEmpty { clearFilter() }
        diskQueue.async { [weak self] in
            let r = Result { try createItem(in: p, folder: folder, name: name) }
            onMain {
                guard let self else { return }
                switch r {
                case .success(let made):
                    guard self.path == p else { return }
                    self.pendingRename = true
                    self.load(select: [(made as NSString).lastPathComponent], fresh: false)
                case .failure(let e): report([(e as? FSError)?.text ?? e.localizedDescription])
                }
            }
        }
    }

    @objc func rename(_ s: Any?) {
        guard picked.count == 1, let r = picked.first, r < rows.count else { return }
        if let why = Guarded.whyName(full(rows[r])) { toast.say(tr("«\((rows[r].name as NSString).lastPathComponent)» не переименовать: \(Guarded.brief(why))", "“\((rows[r].name as NSString).lastPathComponent)” can't be renamed: \(Guarded.brief(why))"), undo: false); return }
        namer?.finish(aside: true)
        reveal(row: r)
        if tilesOn { grid.layoutSubtreeIfNeeded() }
        let n = Namer(self, row: r)
        namer = n
        n.open()
    }

    func control(_ c: NSControl, textView: NSTextView, doCommandBy s: Selector) -> Bool {
        if c === filter {
            if s == #selector(NSResponder.insertNewline(_:)) {
                // Enter — к находкам; второй Enter откроет первую.
                if !searching { find() }
                if rows.isEmpty { wantsFirst = true } else { takeFirst() }
                return true
            }
            if s == #selector(NSResponder.moveDown(_:)) {
                focusTable()
                if picked.isEmpty && !rows.isEmpty { picked = [0] }
                return true
            }
            if s == #selector(NSResponder.cancelOperation(_:)) { clearFilter(); focusTable(); return true }
            return false
        }
        return false
    }

    func controlTextDidChange(_ n: Notification) {
        guard n.object as? NSTextField === filter else { return }
        searchBox.clear.isHidden = filter.stringValue.isEmpty
        // На странице дисков искать негде: ищем в домашней папке, курсор остаётся в поле.
        if isMac && !filter.stringValue.isEmpty {
            let text = filter.stringValue
            go(NSHomeDirectory())
            filter.stringValue = text
            searchBox.clear.isHidden = false
            filter.currentEditor()?.selectedRange = NSRange(location: (text as NSString).length, length: 0)
        }
        let q = Query(filter.stringValue)
        wantsFirst = false
        guard !q.isEmpty else { stopSearch(); show(keep: selectedNames(), scroll: true); return }
        live = nil
        // Одна буква найдёт полдиска, поэтому вглубь идём со второй. Уже найденное сужаем сразу, не дожидаясь нового обхода.
        if filter.stringValue.count > 1 {
            found = found.filter { q.matches($0.key) }
            seeking = true
            show(keep: selectedNames(), scroll: false)
            find()
            return
        } else { stopSearch() }
        show(keep: selectedNames(), scroll: false)
    }

    func stopSearch() {
        live = nil
        if seeking { busy.stopAnimation(nil) }
        searching = false; seeking = false; overflow = false; wantsFirst = false
        found = []; denied = []
    }
    func takeFirst() {
        wantsFirst = false
        focusTable()
        if picked.isEmpty { picked = [0]; reveal(row: 0) }
    }
    @objc func searchWider() {
        guard let to = wider else { return }
        let text = filter.stringValue
        go(to)
        filter.stringValue = text
        searchBox.clear.isHidden = false
        find()
    }

    /// Ищет во всех вложенных папках. Сначала подходящее здесь, под ним — находки из глубины, лучшие выше.
    func find() {
        let q = Query(filter.stringValue)
        guard !q.isEmpty else { return }
        let token = Generation(), p = path, h = hidden, began = Date()
        live = token
        searching = true; seeking = true; overflow = false; denied = []
        busy.toolTip = tr("Ищу во вложенных папках", "Searching the folders inside")
        busy.startAnimation(nil)
        updateStatus()
        var box = [(rank: Int, entry: Entry)]()
        // Пока человек не начал выбирать, список вправе переставляться; потом новое только дописывается в конец.
        func put(_ me: Browser, last: Bool) {
            let top = (me.fileView.enclosingScrollView?.contentView.bounds.minY ?? 0) < 40
            if me.picked.isEmpty && top && (last || Date().timeIntervalSince(began) < 1.5) { box.sort { $0.rank != $1.rank ? $0.rank < $1.rank : naturalCompare($0.entry.key, $1.entry.key) < 0 } }
            me.found = box.map(\.entry)
            me.show(keep: me.selectedNames(), scroll: false)
            if me.wantsFirst && !me.rows.isEmpty { me.takeFirst() }
        }
        diskQueue.async { [weak self] in
            let end = search(p, q, hidden: h, deepOnly: true, workers: isNetworkPath(p) ? 4 : 6, remember: true, cancelled: { token.stopped }) { hits in
                let ranked = hits.map { (rank: q.rank($0), entry: $0) }
                onMain {
                    guard let self, !token.stopped else { return }
                    box += ranked
                    put(self, last: false)
                }
            }
            onMain {
                guard let self, !token.stopped else { return }
                self.seeking = false
                self.overflow = end.cut
                self.denied = end.denied
                if let all = end.fresh { box = all.map { (rank: q.rank($0), entry: $0) } }
                self.busy.stopAnimation(nil)
                put(self, last: true)
                self.updateStatus()
                self.onLoaded?()
            }
        }
    }
    var live: Generation? { didSet { oldValue?.stop() } }

    @objc func compress(_ s: Any?) {
        let items = selected, p = path
        guard !items.isEmpty, !searching else { return }
        let base = items.count == 1 ? items[0].name : (p as NSString).lastPathComponent
        diskQueue.async {
            let zip = join(p, freeOrSame(p, base + ".zip"))
            let t = Process()
            t.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
            t.currentDirectoryURL = URL(fileURLWithPath: p)
            // tar пишет имена в UTF-8: на Windows русские названия не превратятся в кашу.
            t.arguments = ["--format", "zip", "-cf", zip] + items.map { "./" + $0.name }
            t.environment = ["COPYFILE_DISABLE": "1", "LC_ALL": "ru_RU.UTF-8"]
            var ok = false
            do { try t.run(); t.waitUntilExit(); ok = t.terminationStatus == 0 } catch {}
            if !ok { unlink(zip) }
            onMain { NotificationCenter.default.post(name: .filesChanged, object: nil); if !ok { report([tr("Архив собрать не вышло", "Couldn't make the archive")]) } }
        }
    }

    @objc func jump(_ s: Any?) { Jump.show(over: self) }
    @objc func cleanup(_ s: Any?) { Cleanup.show(in: self) }

    // MARK: Размеры папок

    /// Что уже известно, видно сразу. На диске мака известное всегда верно: за этим следит карта.
    func recall(_ list: [Entry]) {
        let dirs = list.filter { $0.isDir && !$0.isLink && weights[$0.name] == nil }
        if dirs.isEmpty { return }
        if !isNetworkPath(path) {
            for (n, s) in Sizes.tree.known(in: path, dirs.map(\.name)) where !(s.partial && s.bytes == 0) { weights[n] = s.bytes; if s.partial { partials.insert(n) } }
            return
        }
        for e in dirs {
            guard let k = SizeBook.get(join(path, e.name)) else { continue }
            weights[e.name] = k.size.bytes
            if k.size.partial { partials.insert(e.name) }
            // По сети журнала перемен нет: число показываем сразу, а раз в сутки сверяем.
            if k.age < (k.size.partial ? 60 : isRemote(path) ? 86_400 : 1800) { checked.insert(e.name) }
        }
    }

    /// По сети считать долго, поэтому такой подсчёт не бросаем, когда человек ушёл из папки: вернётся — всё готово.
    static var far = [String: Set<String>]()

    /// Считает только то, чего ещё не знаем.
    func weighMissing(force: Bool = false) {
        Sizes.start()
        let local = !isNetworkPath(path)
        let need = entries.filter { e in
            guard e.isDir, !e.isLink, hidden || !e.isHidden, !inflight.contains(e.name) else { return false }
            return force || (local ? weights[e.name] == nil && !checked.contains(e.name) : !checked.contains(e.name))
        }.map(\.name)
        guard !need.isEmpty, local || !Browser.clearing.on else { return }
        let p = path, skip = Browser.shy()
        inflight.formUnion(need)
        checked.formUnion(need)
        repaintSizes()
        if !local {
            let fresh = need.filter { !(Browser.far[p]?.contains($0) ?? false) }
            guard !fresh.isEmpty else { return }
            Browser.far[p, default: []].formUnion(fresh)
            let workers = isRemote(p) ? 3 : 6
            DispatchQueue.global(qos: .utility).async {
                // Пока на сетевом диске что-то удаляется, размеры не считаем: роутер у них один на двоих.
                weighFolders(p, fresh, workers: workers, skip: skip, cancelled: { Browser.clearing.on }) { name, size in
                    onMain {
                        Browser.far[p]?.remove(name)
                        for b in Browser.all where b.path == p { b.arrive(name, size) }
                    }
                }
                // Прервали — недосчитанное посчитаем после удаления.
                onMain {
                    guard let left = Browser.far[p]?.intersection(fresh), !left.isEmpty else { return }
                    Browser.far[p]?.subtract(left)
                    for b in Browser.all where b.path == p { b.inflight.subtract(left); b.checked.subtract(left); b.repaintSizes() }
                }
            }
            return
        }
        let token = weighing ?? Generation()
        if weighing == nil { weighing = token }
        Sizes.queue.async { [weak self] in
            if token.stopped { return }
            // «Обновить» — единственный случай, когда посчитанному не верим и смотрим всё заново.
            if force { Sizes.tree.changed([], deep: Set(need.map { join(p, $0) }), skip: skip, cancelled: { token.stopped }) }
            Sizes.tree.count(p, need, skip: skip, cancelled: { token.stopped }) { name, size in onMain { if let self, !token.stopped { self.arrive(name, size) } } }
        }
    }

    /// Карта обновилась: берём из неё новые числа. Диск при этом не трогаем.
    func sizesMoved() {
        guard !isMac, !isNetworkPath(path), !entries.isEmpty else { return }
        let dirs = entries.filter { $0.isDir && !$0.isLink && !inflight.contains($0.name) }.map(\.name)
        let now = Sizes.tree.known(in: path, dirs)
        for n in dirs {
            if let s = now[n] { if weights[n] != s.bytes || partials.contains(n) != s.partial { arrive(n, s) } } else if weights[n] != nil { checked.remove(n); weights[n] = nil }
        }
        weighMissing()
    }

    /// Готовые числа ставим пачками: сотня маленьких папок не дёргает список сотню раз.
    func arrive(_ name: String, _ size: FolderSize) {
        arrived.append((name, size))
        guard arrived.count == 1 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.07) { [weak self] in
            guard let self, !self.arrived.isEmpty else { return }
            let new = Dictionary(self.arrived, uniquingKeysWith: { _, b in b })
            self.arrived = []
            for (n, s) in new {
                self.inflight.remove(n)
                // Не пустили совсем — честнее не показывать ничего, чем ноль.
                if s.partial && s.bytes == 0 { self.weights[n] = nil; self.partials.remove(n); continue }
                self.weights[n] = s.bytes
                if s.partial { self.partials.insert(n) } else { self.partials.remove(n) }
            }
            for i in self.entries.indices where new[self.entries[i].name] != nil { self.entries[i].size = self.weights[self.entries[i].name] ?? 0 }
            for i in self.rows.indices where new[self.rows[i].name] != nil { self.rows[i].size = self.weights[self.rows[i].name] ?? 0 }
            if self.inflight.isEmpty && self.field == .size && !self.searching && self.renaming == nil { self.resort() } else { self.repaintSizes() }
            self.updateStatus()
            if self.inflight.isEmpty || self.selected.contains(where: { new[$0.name] != nil }) { self.showPreview() }
        }
    }
    func repaintSizes() {
        guard !tilesOn, !rows.isEmpty else { return }
        let r = table.rows(in: table.visibleRect), end = min(rows.count, r.location + r.length)
        guard r.location < end else { return }
        table.reloadData(forRowIndexes: IndexSet(integersIn: r.location..<end), columnIndexes: [table.column(withIdentifier: .init("size"))])
    }

    /// Куда сами не заходим, чтобы мак не засыпал вопросами о доступе: личные папки, в которые человек ещё не заглядывал,
    /// данные других программ, медиатеки. Число у таких папок помечено «>».
    static func shy() -> (String) -> Bool {
        let home = NSHomeDirectory(), open = Access.full, seen = Access.opened
        let closed = Set(["/Desktop", "/Documents", "/Downloads", "/Pictures", "/Movies", "/Music"].map { home + $0 }.filter { d in !open && !quiet && !seen.contains { $0 == d || $0.hasPrefix(d + "/") } }
            + (open ? [] : ["/Library/Containers", "/Library/Group Containers"].map { home + $0 })
            // Облачные папки не обходим никогда: от одного взгляда мак начал бы скачивать их содержимое.
            + ["/Library/Mobile Documents", "/Library/CloudStorage"].map { home + $0 } + ["/Volumes", "/System/Volumes", "/dev"])
        return { closed.contains($0) || (!open && ($0.hasSuffix(".photoslibrary") || $0.hasSuffix(".musiclibrary") || $0.hasSuffix(".tvlibrary"))) }
    }

    @objc func properties(_ s: Any?) {
        let paths = selected.isEmpty ? [path] : selectedPaths
        let first = selected.first
        diskQueue.async {
            var b: Int64 = 0, f = 0, d = 0
            for p in paths { let m = measure(p); b += m.bytes; f += m.files; d += m.folders }
            onMain {
                var t = tr("Размер: \(formatSize(b)) (\(b.formatted()) байт)\n", "Size: \(formatSize(b)) (\(b.formatted()) bytes)\n")
                if f + d > 1 || first?.isFolder == true || first == nil { t += tr("Внутри: \(plural(f, "файл", "файла", "файлов")), \(plural(d, "папка", "папки", "папок"))\n", "Inside: \(plural(f, "file", "files", "files")), \(plural(d, "folder", "folders", "folders"))\n") }
                if paths.count == 1, let e = first { t += tr("Тип: \(Kind.name(e))\nИзменён: \(dateFormat.string(from: Date(timeIntervalSince1970: e.mtime)))\n", "Type: \(Kind.name(e))\nModified: \(dateFormat.string(from: Date(timeIntervalSince1970: e.mtime)))\n") }
                t += paths.count == 1 ? tr("Путь: \(paths[0])", "Path: \(paths[0])") : ""
                _ = confirm(paths.count == 1 ? (paths[0] as NSString).lastPathComponent : plural(paths.count, tr("объект", "item"), tr("объекта", "items"), tr("объектов", "items")), t, [tr("Закрыть", "Close")])
            }
        }
    }

    @objc func reveal(_ s: Any?) {
        NSWorkspace.shared.activateFileViewerSelecting((selected.isEmpty ? [path] : selectedPaths).map { URL(fileURLWithPath: $0) })
    }
    @objc func terminal(_ s: Any?) {
        let dir = selected.first.map { $0.isFolder ? full($0) : path } ?? path
        NSWorkspace.shared.open([URL(fileURLWithPath: dir)], withApplicationAt: URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app"), configuration: NSWorkspace.OpenConfiguration())
    }

    func validateMenuItem(_ i: NSMenuItem) -> Bool {
        if veil != nil { return false }
        let n = picked.count
        // На странице дисков нет ни файлов, ни пути.
        if isMac, [#selector(paste(_:)), #selector(newFolder(_:)), #selector(newFile(_:)), #selector(copyPath(_:)), #selector(properties(_:)), #selector(reveal(_:)), #selector(terminal(_:))].contains(i.action) { return false }
        switch i.action {
        case #selector(showList(_:)): i.state = tilesOn ? .off : .on; return true
        case #selector(showTiles(_:)): i.state = tilesOn ? .on : .off; return true
        case #selector(togglePreview(_:)): i.state = previewOn ? .on : .off; return true
        case #selector(reopenTab(_:)): return !Browser.closed.isEmpty
        case #selector(toggleHidden(_:)): i.state = hidden ? .on : .off; return true
        case #selector(copy(_:)), #selector(quickLook(_:)): return n > 0
        case #selector(cut(_:)), #selector(trash(_:)), #selector(deleteForever(_:)): return n > 0 && stuck == nil
        case #selector(compress(_:)): return n > 0 && !searching
        case #selector(rename(_:)): return n == 1 && Guarded.whyName(selectedPaths[0]) == nil
        case #selector(paste(_:)): return !Clip.paths().isEmpty
        case #selector(back(_:)): return !past.isEmpty
        case #selector(forward(_:)): return !future.isEmpty
        case #selector(up(_:)): return !isMac
        default: return true
        }
    }

    func contextMenu() -> NSMenu {
        let m = NSMenu()
        let signs: [Selector: String] = [#selector(cut(_:)): "scissors", #selector(copy(_:)): "doc.on.doc", #selector(paste(_:)): "doc.on.clipboard", #selector(copyPath(_:)): "link",
                                         #selector(rename(_:)): "pencil", #selector(compress(_:)): "shippingbox", #selector(trash(_:)): "trash", #selector(newFolder(_:)): "folder.badge.plus",
                                         #selector(newFile(_:)): "doc.badge.plus", #selector(renew(_:)): "arrow.clockwise", #selector(terminal(_:)): "terminal", #selector(reveal(_:)): "arrow.up.forward.app", #selector(properties(_:)): "info.circle"]
        func add(_ t: String, _ a: Selector) {
            let i = NSMenuItem(title: t, action: a, keyEquivalent: "")
            i.target = self
            if let s = signs[a] { i.image = Icons.symbol(s, t) }
            m.addItem(i)
        }
        let s = selected
        if !s.isEmpty {
            m.addItem(BlockItem(tr("Открыть", "Open")) { [weak self] in self?.openSelected() })
            if s.count == 1, s[0].isFolder {
                let p = full(s[0])
                m.addItem(BlockItem(tr("Открыть в новой вкладке", "Open in New Tab")) { [weak self] in self?.addTab(p) })
            } else if s.count == 1 {
                let u = URL(fileURLWithPath: full(s[0]))
                let with = NSMenuItem(title: tr("Открыть с помощью", "Open With"), action: nil, keyEquivalent: "")
                let sub = NSMenu()
                for app in NSWorkspace.shared.urlsForApplications(toOpen: u).prefix(15) {
                    let i = BlockItem(app.deletingPathExtension().lastPathComponent) { NSWorkspace.shared.open([u], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()) }
                    i.image = Icons.sized(NSWorkspace.shared.icon(forFile: app.path))
                    sub.addItem(i)
                }
                with.submenu = sub
                if sub.numberOfItems > 0 { m.addItem(with) }
            }
            m.addItem(.separator())
            add(tr("Вырезать", "Cut"), #selector(cut(_:)))
            add(tr("Копировать", "Copy"), #selector(copy(_:)))
        }
        add(tr("Вставить", "Paste"), #selector(paste(_:)))
        add(tr("Копировать путь", "Copy Path"), #selector(copyPath(_:)))
        m.addItem(.separator())
        if !s.isEmpty {
            add(tr("Переименовать", "Rename"), #selector(rename(_:)))
            add(tr("Сжать в ZIP", "Compress to ZIP"), #selector(compress(_:)))
            add(tr("В корзину", "Move to Trash"), #selector(trash(_:)))
            if let why = stuck {
                let i = NSMenuItem(title: why.split(separator: ",").first.map(String.init) ?? why, action: nil, keyEquivalent: "")
                i.image = Icons.symbol("lock.fill", why)
                i.isEnabled = false
                m.addItem(i)
            }
        } else {
            add(tr("Обновить", "Refresh"), #selector(renew(_:)))
            add(tr("Новая папка", "New Folder"), #selector(newFolder(_:)))
            add(tr("Новый текстовый файл", "New Text File"), #selector(newFile(_:)))
        }
        m.addItem(.separator())
        add(tr("Открыть в Терминале", "Open in Terminal"), #selector(terminal(_:)))
        add(tr("Показать в Finder", "Show in Finder"), #selector(reveal(_:)))
        add(tr("Свойства", "Properties"), #selector(properties(_:)))
        return m
    }

    // MARK: Таблица

    func numberOfRows(in t: NSTableView) -> Int { rows.count }

    func tableView(_ t: NSTableView, viewFor c: NSTableColumn?, row: Int) -> NSView? {
        guard let c, row < rows.count else { return nil }
        let e = rows[row]
        if c.identifier.rawValue == "name" {
            let v = t.makeView(withIdentifier: c.identifier, owner: nil) as? NameCell ?? { let v = NameCell(); v.identifier = c.identifier; return v }()
            let p = full(e)
            v.textField?.isEditable = false
            v.textField?.drawsBackground = false
            v.show(e, at: whereIs(e), marking: filter.stringValue)
            v.toolTip = searching ? p : nil
            v.art.isFaded = e.isHidden
            v.art.isThumb = false
            v.objectValue = p
            v.art.image = Art.icon(e, path: p, large: false) { [weak v] i in if v?.objectValue as? String == p { v?.art.image = i } }
            if Thumbs.suits(e, path: p, small: true) {
                let put: (NSImage) -> Void = { [weak v] i in if v?.objectValue as? String == p { v?.art.isThumb = true; v?.art.image = i } }
                if let ready = Thumbs.get(e, path: p, side: 42, done: put).0 { put(ready) }
            }
            return v
        }
        if c.identifier.rawValue == "size" {
            let v = t.makeView(withIdentifier: c.identifier, owner: nil) as? SizeCell ?? { let v = SizeCell(); v.identifier = c.identifier; return v }()
            let known = e.isDir ? weights[e.name] ?? (searching ? Sizes.known(full(e))?.bytes : nil) : e.size
            v.bytes = known
            v.waits = known == nil && inflight.contains(e.name)
            v.isPartial = partials.contains(e.name)
            v.toolTip = v.isPartial ? tr("На деле больше: внутри есть папки, куда мак не пускает", "It is really larger: macOS doesn't let me into some folders inside") : v.waits ? tr("Считаю…", "Counting…")
                : known != nil ? nil : tr("Зайди в эту папку, и размер появится. Сам я туда не лезу, чтобы мак не спрашивал о доступе. С «Полным доступом к диску» размеры видны сразу", "Open this folder and its size will appear. I stay out so that macOS doesn't ask for access. With Full Disk Access sizes show at once")
            return v
        }
        let v = t.makeView(withIdentifier: c.identifier, owner: nil) as? TextCell ?? { let v = TextCell(); v.identifier = c.identifier; return v }()
        switch c.identifier.rawValue {
        case "date":
            v.textField?.stringValue = humanDate(e.mtime)
            v.textField?.textColor = Date().timeIntervalSince1970 - e.mtime < 3600 ? Theme.accent : Theme.dim
        default: v.textField?.stringValue = Kind.name(e)
        }
        return v
    }

    func tableView(_ t: NSTableView, rowViewForRow r: Int) -> NSTableRowView? { HoverRow() }
    func tableView(_ t: NSTableView, didAdd v: NSTableRowView, forRow r: Int) {
        v.alphaValue = r < rows.count && isPale(full(rows[r])) ? 0.45 : 1
    }
    func tableView(_ t: NSTableView, typeSelectStringFor c: NSTableColumn?, row: Int) -> String? {
        c?.identifier.rawValue == "name" && row < rows.count ? (rows[row].name as NSString).lastPathComponent : nil
    }
    func tableViewSelectionDidChange(_ n: Notification) {
        selectionChanged()
    }

    func tableView(_ t: NSTableView, sortDescriptorsDidChange old: [NSSortDescriptor]) {
        guard let d = t.sortDescriptors.first, let k = d.key, SortField(rawValue: k) != nil else { return }
        UserDefaults.standard.set(k, forKey: "sort")
        UserDefaults.standard.set(d.ascending, forKey: "ascending")
        resort()
    }
    func resort() {
        let e = entries, g = generation, f = field, a = ascending, deep = found
        diskQueue.async { [weak self] in
            let sorted = sortEntries(e, by: f, ascending: a), deepSorted = sortEntries(deep, by: f, ascending: a)
            onMain {
                guard let self, self.generation == g, self.entries.count == e.count else { return }
                self.entries = sorted
                if self.found.count == deep.count { self.found = deepSorted }
                self.show(keep: self.selectedNames(), scroll: false)
            }
        }
    }

    func tableView(_ t: NSTableView, draggingSession s: NSDraggingSession, willBeginAt p: NSPoint, forRowIndexes r: IndexSet) { if r.count > 1 { s.draggingFormation = .pile } }
    func tableView(_ t: NSTableView, pasteboardWriterForRow r: Int) -> NSPasteboardWriting? { URL(fileURLWithPath: full(rows[r])) as NSURL }

    func target(_ row: Int, _ op: NSTableView.DropOperation) -> String? {
        op == .on && row >= 0 && row < rows.count && rows[row].isFolder ? full(rows[row]) : nil
    }
    func tableView(_ t: NSTableView, validateDrop i: NSDraggingInfo, proposedRow r: Int, proposedDropOperation op: NSTableView.DropOperation) -> NSDragOperation {
        if let d = target(r, op) { return Clip.paths(i.draggingPasteboard).contains(d) ? [] : dropOperation(i, into: d) }
        if searching || isMac { return [] }
        t.setDropRow(-1, dropOperation: .on)
        return dropOperation(i, into: path)
    }
    func tableView(_ t: NSTableView, acceptDrop i: NSDraggingInfo, row r: Int, dropOperation op: NSTableView.DropOperation) -> Bool {
        accept(i, into: target(r, op) ?? path)
    }
    @discardableResult
    func accept(_ i: NSDraggingInfo, into d: String) -> Bool {
        let o = dropOperation(i, into: d)
        guard o != [] else { return false }
        let p = Clip.paths(i.draggingPasteboard)
        onMain { self.transfer(p, into: d, move: o == .move) }
        return true
    }

    // MARK: Быстрый просмотр

    @objc func quickLook(_ s: Any?) {
        guard let p = QLPreviewPanel.shared() else { return }
        if p.isVisible { p.orderOut(nil) } else if !selected.isEmpty { p.makeKeyAndOrderFront(nil) }
    }
    func numberOfPreviewItems(in p: QLPreviewPanel!) -> Int { selected.count }
    func previewPanel(_ p: QLPreviewPanel!, previewItemAt i: Int) -> QLPreviewItem! {
        let s = selectedPaths
        return i < s.count ? URL(fileURLWithPath: s[i]) as NSURL : nil
    }
    func previewPanel(_ p: QLPreviewPanel!, handle e: NSEvent!) -> Bool {
        guard e.type == .keyDown, [125, 126].contains(e.keyCode) else { return false }
        fileView.keyDown(with: e)
        return true
    }

    // MARK: Окно

    func windowDidBecomeKey(_ n: Notification) {
        placeLights()
        clipChanged()
        checkAccess()
        side.measureDisks()
        if generation > 0 && loadedGeneration == generation { refresh(nil) }
    }
    func windowDidResize(_ n: Notification) { placeLights() }
    func windowDidResignKey(_ n: Notification) { Hint.hide(); bar.suggest.hide() }
    func windowDidEnterFullScreen(_ n: Notification) { placeLights() }
    func windowDidExitFullScreen(_ n: Notification) { placeLights() }
    func windowWillClose(_ n: Notification) {
        if veil != nil { Cleanup.shared?.dismiss() }
        bar.suggest.hide()
        clock?.invalidate()
        watcher?.cancel()
        live = nil
        weighing = nil
        generation += 1
        NotificationCenter.default.removeObserver(self)
        Browser.all.removeAll { $0 === self }
    }
}

final class Generation {
    let lock = NSLock()
    var flag = false
    var stopped: Bool { lock.lock(); defer { lock.unlock() }; return flag }
    func stop() { lock.lock(); flag = true; lock.unlock() }
}

private func freeOrSame(_ dir: String, _ name: String) -> String {
    FileManager.default.fileExists(atPath: join(dir, name)) ? freeName(dir, name, isDir: false) : name
}
