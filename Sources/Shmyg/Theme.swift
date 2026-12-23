import AppKit
import ShmygCore
import UniformTypeIdentifiers

/// Все цвета в одном месте. Основа — значок: бирюзовый и тёплый жёлтый.
enum Theme {
    static func hex(_ h: Int, _ a: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a)
    }
    static func pair(_ light: NSColor, _ dark: NSColor) -> NSColor {
        NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light }
    }
    static let strip = pair(hex(0xD9E3E8), hex(0x0E1216))
    static let surface = pair(hex(0xFFFFFF), hex(0x1A2027))
    static let sidebar = pair(hex(0xF4F7F9), hex(0x151A20))
    static let field = pair(hex(0xEEF2F5), hex(0x11161B))
    static let text = pair(hex(0x16212B), hex(0xE9EEF3))
    static let dim = pair(hex(0x5C6B79), hex(0x94A2B1))
    static let faint = pair(hex(0x94A1AD), hex(0x5E6B79))
    static let line = pair(hex(0x0B2030, 0.09), hex(0xFFFFFF, 0.07))
    static let hover = pair(hex(0x0B2030, 0.05), hex(0xFFFFFF, 0.055))
    static let press = pair(hex(0x0B2030, 0.10), hex(0xFFFFFF, 0.11))
    static let accent = pair(hex(0x0B8F84), hex(0x35CDBD))
    static let select = pair(hex(0x12A394, 0.15), hex(0x35CDBD, 0.18))
    static let selectIdle = pair(hex(0x0B2030, 0.08), hex(0xFFFFFF, 0.09))
    static let toast = pair(hex(0x1D2A35), hex(0x2B3541))
}

extension NSColor {
    /// Та же краска, но прозрачнее; тему учитывает на момент рисования.
    func faded(_ k: CGFloat) -> NSColor { let c = usingColorSpace(.sRGB) ?? self; return c.withAlphaComponent(c.alphaComponent * k) }
}

func fillRound(_ r: NSRect, _ radius: CGFloat, _ c: NSColor) {
    c.setFill()
    NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius).fill()
}

func drawSymbol(_ name: String, in r: NSRect, size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor) {
    let c = color.usingColorSpace(.sRGB) ?? color
    let conf = NSImage.SymbolConfiguration(pointSize: size, weight: weight).applying(.init(paletteColors: name.hasSuffix("circle.fill") ? [Theme.surface.usingColorSpace(.sRGB) ?? .white, c] : [c]))
    guard let i = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(conf) else { return }
    i.draw(in: NSRect(x: (r.midX - i.size.width / 2).rounded(), y: (r.midY - i.size.height / 2).rounded(), width: i.size.width, height: i.size.height),
           from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
}

/// Заливка с тонкими границами; сама перекрашивается при смене темы.
class Panel: NSView {
    var fill: NSColor { didSet { needsDisplay = true } }
    var edges: Set<NSRectEdge> = []
    var movesWindow = false
    init(_ fill: NSColor, edges: Set<NSRectEdge> = []) { self.fill = fill; self.edges = edges; super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError() }
    override var mouseDownCanMoveWindow: Bool { movesWindow }
    override func draw(_ r: NSRect) {
        fill.setFill(); bounds.fill()
        Theme.line.setFill()
        if edges.contains(.minY) { NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill() }
        if edges.contains(.maxY) { NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1).fill() }
        if edges.contains(.minX) { NSRect(x: 0, y: 0, width: 1, height: bounds.height).fill() }
        if edges.contains(.maxX) { NSRect(x: bounds.width - 1, y: 0, width: 1, height: bounds.height).fill() }
    }
}

/// Кнопка с наведением: значок, подпись, стрелка меню — что задано.
final class FlatButton: NSButton {
    let symbol: String
    var caption: String { didSet { invalidateIntrinsicContentSize(); needsDisplay = true } }
    var chevron = false
    var isOn = false { didSet { needsDisplay = true; setAccessibilityValue(isOn ? tr("включено", "on") : tr("выключено", "off")) } }
    var symbolSize: CGFloat = 14
    var tint: NSColor?
    /// С подложкой: кнопка на карточке должна быть видна как кнопка.
    var isPill = false
    private var inside = false { didSet { needsDisplay = true } }
    private(set) var angle: CGFloat = 0
    private var wheel: Timer?
    /// Значок крутится, пока идёт дело, но не меньше одного оборота: нажатие всегда видно.
    func spin(while busy: @escaping () -> Bool) {
        guard wheel == nil else { return }
        let t = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] t in
            guard let self else { t.invalidate(); return }
            self.angle += 9
            if self.angle >= 360 { self.angle = 0; if !busy() { t.invalidate(); self.wheel = nil } }
            self.needsDisplay = true
        }
        RunLoop.main.add(t, forMode: .common)
        wheel = t
    }
    var isSpinning: Bool { wheel != nil }

    init(_ symbol: String, _ label: String, _ text: String, keys: String = "", off: String = "", caption: String = "", chevron: Bool = false, target: AnyObject?, action: Selector) {
        self.symbol = symbol; self.caption = caption; self.chevron = chevron
        super.init(frame: .zero)
        self.target = target; self.action = action
        isBordered = false
        title = ""
        setAccessibilityLabel(label)
        Hint.attach(self, label, text, keys: keys, off: off)
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
    }
    required init?(coder: NSCoder) { fatalError() }
    private var font12: NSFont { .systemFont(ofSize: 12.5, weight: .medium) }
    private var captionWidth: CGFloat { caption.isEmpty ? 0 : ceil((caption as NSString).size(withAttributes: [.font: font12]).width) }
    override var intrinsicContentSize: NSSize {
        NSSize(width: caption.isEmpty ? (chevron ? 42 : 32) : 32 + captionWidth + (chevron ? 22 : 10), height: 30)
    }
    override var mouseDownCanMoveWindow: Bool { false }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackHover()
    }
    override func mouseEntered(with e: NSEvent) { inside = true }
    override func mouseExited(with e: NSEvent) { inside = false }
    override func mouseDown(with e: NSEvent) { Hint.hide(); super.mouseDown(with: e) }
    override func draw(_ r: NSRect) {
        if isPill { fillRound(bounds, 8, Theme.select) }
        if isEnabled {
            if isHighlighted { fillRound(bounds, 7, Theme.press) } else if inside { fillRound(bounds, 7, Theme.hover) }
            if isOn { fillRound(bounds, 7, Theme.select) }
        }
        let color = !isEnabled ? Theme.faint.withAlphaComponent(0.55) : isOn ? Theme.accent : tint ?? Theme.text.withAlphaComponent(0.85)
        NSGraphicsContext.saveGraphicsState()
        if angle != 0 {
            let t = NSAffineTransform()
            t.translateX(by: 16, yBy: bounds.height / 2)
            t.rotate(byDegrees: angle)
            t.translateX(by: -16, yBy: -bounds.height / 2)
            t.concat()
        }
        drawSymbol(symbol, in: NSRect(x: 0, y: 0, width: 32, height: bounds.height), size: symbolSize, weight: .medium, color: color)
        NSGraphicsContext.restoreGraphicsState()
        if !caption.isEmpty {
            let a: [NSAttributedString.Key: Any] = [.font: font12, .foregroundColor: isEnabled ? (isOn ? Theme.accent : Theme.text) : Theme.faint]
            let h = (caption as NSString).size(withAttributes: a).height
            (caption as NSString).draw(at: NSPoint(x: 31, y: (bounds.height - h) / 2), withAttributes: a)
        }
        if chevron { drawSymbol("chevron.down", in: NSRect(x: bounds.width - 20, y: 0, width: 16, height: bounds.height), size: 8, weight: .bold, color: Theme.faint) }
    }
}

/// Тонкая полоса прокрутки без подложки, даже если в системе включены «всегда видимые».
final class SlimScroller: NSScroller {
    override class var isCompatibleWithOverlayScrollers: Bool { true }
    override class func scrollerWidth(for c: NSControl.ControlSize, scrollerStyle s: NSScroller.Style) -> CGFloat { 11 }
    override func drawKnobSlot(in r: NSRect, highlight: Bool) {}
    override func draw(_ r: NSRect) { if knobProportion < 1 { drawKnob() } }
    override func drawKnob() {
        let k = rect(for: .knob)
        fillRound(NSRect(x: bounds.midX - 3, y: k.minY + 2, width: 6, height: max(20, k.height - 4)), 3, Theme.faint.withAlphaComponent(0.55))
    }
}

func slim(_ s: NSScrollView) {
    s.verticalScroller = SlimScroller()
    s.hasVerticalScroller = true
    s.autohidesScrollers = true
    s.borderType = .noBorder
    s.drawsBackground = false
}

final class Divider: NSView {
    override var intrinsicContentSize: NSSize { NSSize(width: 13, height: 30) }
    override func draw(_ r: NSRect) { Theme.line.setFill(); NSRect(x: 6, y: 6, width: 1, height: bounds.height - 12).fill() }
}

final class PlainField: NSTextField {
    var focus: (Bool) -> Void = { _ in }
    override func becomeFirstResponder() -> Bool { let ok = super.becomeFirstResponder(); if ok { focus(true) }; return ok }
    override func textDidEndEditing(_ n: Notification) { super.textDidEndEditing(n); focus(false) }
    init(_ placeholder: String, size: CGFloat = 13) {
        super.init(frame: .zero)
        isBordered = false; drawsBackground = false; focusRingType = .none
        font = .systemFont(ofSize: size)
        textColor = Theme.text
        placeholderString = placeholder
        cell?.isScrollable = true
        cell?.wraps = false
        lineBreakMode = .byClipping
    }
    required init?(coder: NSCoder) { fatalError() }
}

/// Скруглённое поле с рамкой в фокусе: адрес и поиск.
class FieldBox: NSView {
    var focused = false { didSet { needsDisplay = true } }
    var isBad = false { didSet { needsDisplay = true } }
    override func draw(_ r: NSRect) {
        let p = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.75, dy: 0.75), xRadius: 8, yRadius: 8)
        Theme.field.setFill(); p.fill()
        (isBad ? Kind.pdf.color : focused ? Theme.accent : Theme.line).setStroke()
        p.lineWidth = focused ? 1.5 : 1
        p.stroke()
    }
}

final class SearchBox: FieldBox {
    let field = PlainField(tr("Поиск", "Search"))
    let clear: FlatButton
    var ready: () -> Void = {}
    init(target: AnyObject, clear action: Selector) {
        clear = FlatButton("xmark.circle.fill", tr("Очистить поиск", "Clear search"), tr("Снова показать все файлы папки", "Show all files in the folder again"), keys: "Esc", target: target, action: action)
        super.init(frame: .zero)
        clear.symbolSize = 12
        clear.tint = Theme.faint
        clear.isHidden = true
        field.focus = { [weak self] on in self?.focused = on; if on { self?.ready() } }
        field.setAccessibilityLabel(tr("Поиск в папке", "Search in folder"))
        Hint.attach(self, tr("Поиск", "Search"), tr("Ищет в этой папке и во всех внутри неё, сразу при наборе. Раскладка не важна", "Searches this folder and everything inside it as you type. Any keyboard layout works"), keys: "⌘F")
        for v in [field, clear] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v) }
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 30), field.trailingAnchor.constraint(equalTo: clear.leadingAnchor),
            field.centerYAnchor.constraint(equalTo: centerYAnchor), clear.trailingAnchor.constraint(equalTo: trailingAnchor), clear.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }
    // Щелчок по лупе или краю, когда уже печатают, ничего не сбрасывает.
    override func mouseDown(with e: NSEvent) { if field.currentEditor() == nil { window?.makeFirstResponder(field) } }
    override func draw(_ r: NSRect) {
        super.draw(r)
        drawSymbol("magnifyingglass", in: NSRect(x: 4, y: 0, width: 26, height: bounds.height), size: 12, weight: .medium, color: focused ? Theme.accent : Theme.dim)
    }
}

enum Kind: String, CaseIterable {
    case folder, app, image, video, audio, archive, code, text, pdf, sheet, slides, font, disk, base, exe, other

    var title: String {
        switch self {
        case .folder: return tr("Папка", "Folder")
        case .app: return tr("Программа", "Application")
        case .image: return tr("Картинка", "Image")
        case .video: return tr("Видео", "Video")
        case .audio: return tr("Звук", "Audio")
        case .archive: return tr("Архив", "Archive")
        case .code: return tr("Код", "Code")
        case .text: return tr("Текст", "Text")
        case .pdf: return tr("Документ", "Document")
        case .sheet: return tr("Таблица", "Spreadsheet")
        case .slides: return tr("Презентация", "Presentation")
        case .font: return tr("Шрифт", "Font")
        case .disk: return tr("Образ диска", "Disk image")
        case .base: return tr("База данных", "Database")
        case .exe: return tr("Программа Windows", "Windows program")
        case .other: return tr("Файл", "File")
        }
    }
    /// Название группы: в сводке папки речь о многих файлах сразу.
    var plural: String {
        switch self {
        case .folder: return tr("Папки", "Folders")
        case .app: return tr("Программы", "Applications")
        case .image: return tr("Картинки", "Images")
        case .video: return tr("Видео", "Video")
        case .audio: return tr("Музыка и звуки", "Music and sounds")
        case .archive: return tr("Архивы", "Archives")
        case .code: return tr("Файлы с кодом", "Code files")
        case .text: return tr("Тексты", "Texts")
        case .pdf: return tr("Документы", "Documents")
        case .sheet: return tr("Таблицы", "Spreadsheets")
        case .slides: return tr("Презентации", "Presentations")
        case .font: return tr("Шрифты", "Fonts")
        case .disk: return tr("Образы дисков", "Disk images")
        case .base: return tr("Базы данных", "Databases")
        case .exe: return tr("Программы Windows", "Windows programs")
        case .other: return tr("Другие файлы", "Other files")
        }
    }
    var symbol: String {
        switch self {
        case .folder: return "folder.fill"
        case .app: return "app.fill"
        case .image: return "photo.fill"
        case .video: return "play.fill"
        case .audio: return "music.note"
        case .archive: return "shippingbox.fill"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .text: return "text.alignleft"
        case .pdf: return "doc.richtext.fill"
        case .sheet: return "tablecells.fill"
        case .slides: return "chart.bar.fill"
        case .font: return "textformat"
        case .disk: return "opticaldisc.fill"
        case .base: return "cylinder.split.1x2.fill"
        case .exe: return "gearshape.fill"
        case .other: return "doc.fill"
        }
    }
    var color: NSColor {
        let h: [Kind: Int] = [.folder: 0xF5B335, .app: 0x2BB3A6, .image: 0x8B6CF0, .video: 0xE0568C, .audio: 0xF0803C, .archive: 0xB8894A, .code: 0x3D8BF2, .text: 0x74869A,
                              .pdf: 0xE2504A, .sheet: 0x2FA866, .slides: 0xEE8A2B, .font: 0x5C6BC0, .disk: 0x6E7F91, .base: 0x2A9DB5, .exe: 0x4F7FB8, .other: 0x8A97A5]
        return Theme.hex(h[self]!)
    }

    private static let byExt: [String: Kind] = {
        var m = [String: Kind]()
        func put(_ k: Kind, _ s: String) { s.split(separator: " ").forEach { m[String($0)] = k } }
        put(.image, "png jpg jpeg gif webp heic heif tiff tif bmp svg ico icns psd raw avif")
        put(.video, "mp4 mov mkv avi webm m4v flv wmv")
        put(.audio, "mp3 wav flac aac m4a ogg opus aiff wma")
        put(.archive, "zip rar 7z tar gz tgz bz2 xz zst jar")
        put(.code, "swift rs py js ts tsx jsx go c h cpp hpp cs java kt rb php sh command bash zsh ps1 bat cmd html css scss json yaml yml toml xml sql lua vue lock plist ipynb")
        put(.text, "txt md rtf log ini conf cfg env textclipping doc docx odt pages csv srt")
        put(.pdf, "pdf epub djvu")
        put(.sheet, "xls xlsx numbers ods tsv")
        put(.slides, "ppt pptx key odp")
        put(.font, "ttf otf woff woff2 ttc")
        put(.disk, "dmg iso img pkg")
        put(.base, "db sqlite sqlite3 dump mdb")
        put(.exe, "exe msi dll")
        return m
    }()
    private static var guessed = [String: Kind]()

    static func of(_ e: Entry) -> Kind {
        if e.isFolder { return .folder }
        let ext = e.ext
        if ext == "app" { return .app }
        if let k = byExt[ext] ?? guessed[ext] { return k }
        var k = Kind.other
        if let t = UTType(filenameExtension: ext), !ext.isEmpty {
            for (type, kind) in [(UTType.image, Kind.image), (.movie, .video), (.audio, .audio), (.archive, .archive), (.sourceCode, .code), (.font, .font), (.diskImage, .disk), (.text, .text)] where t.conforms(to: type) { k = kind; break }
        }
        guessed[ext] = k
        return k
    }
    static func name(_ e: Entry) -> String {
        if e.isFolder { return e.isLink ? tr("Ссылка на папку", "Link to a folder") : tr("Папка", "Folder") }
        let k = of(e)
        return k == .app || k == .exe && e.ext == "exe" || e.ext.isEmpty || e.ext.count > 6 ? k.title : k.title + " " + e.ext.uppercased()
    }
}

/// Известные места: название и значок вместо английского имени папки.
enum Place {
    private static let home = NSHomeDirectory()
    /// Не папка, а страница со всеми дисками. Выше неё ничего нет.
    static let mac = "shmyg:mac"
    private static let known: [String: (String, String, Int)] = [
        mac: (tr("Мой мак", "My Mac"), "desktopcomputer", 0x2BB3A6),
        home: (tr("Домой", "Home"), "house.fill", 0x2BB3A6), home + "/Desktop": (tr("Рабочий стол", "Desktop"), "menubar.dock.rectangle", 0x3D8BF2),
        home + "/Downloads": (tr("Загрузки", "Downloads"), "arrow.down.circle.fill", 0x2FA866), home + "/Documents": (tr("Документы", "Documents"), "doc.text.fill", 0x7C8CF0),
        home + "/Pictures": (tr("Картинки", "Pictures"), "photo.fill", 0x8B6CF0), home + "/Movies": (tr("Видео", "Movies"), "film.fill", 0xE0568C), home + "/Music": (tr("Музыка", "Music"), "music.note", 0xF0803C),
        "/Applications": (tr("Программы", "Applications"), "square.grid.2x2.fill", 0xEE8A2B), home + "/.Trash": (tr("Корзина", "Trash"), "trash.fill", 0x8A97A5), "/": (tr("Диск мака", "Mac Disk"), "internaldrive.fill", 0x74869A),
    ]
    static func title(_ p: String) -> String { known[p]?.0 ?? (p as NSString).lastPathComponent }
    static func symbol(_ p: String) -> String {
        known[p]?.1 ?? (Disks.isRoot(p) ? Disks.of(p).symbol : "folder.fill")
    }
    static func color(_ p: String) -> NSColor { known[p].map { Theme.hex($0.2) } ?? (Disks.isRoot(p) ? Disks.of(p).color : Theme.hex(0xF5B335)) }
    /// Набранное в полный путь: ~, кавычки и «\\ » из Терминала, file://, путь от текущей папки.
    static func expand(_ typed: String, from dir: String) -> String {
        var t = typed
        if t.count > 1, let q = t.first, q == t.last, q == "\"" || q == "'" { t = String(t.dropFirst().dropLast()) }
        if t.hasPrefix("file://"), let u = URL(string: t) { t = u.path }
        t = t.replacingOccurrences(of: "\\ ", with: " ")
        if t.hasPrefix("~") { t = NSHomeDirectory() + t.dropFirst() }
        return t.hasPrefix("/") ? t : join(dir == mac ? home : dir, t)
    }
    /// Известные места по русскому имени: «загр» → Загрузки.
    static func matching(_ text: String) -> [String] {
        func find(_ s: String) -> [String] { let k = sortKey(s); return known.filter { sortKey($0.value.0).starts(with: k) }.map(\.key).sorted() }
        let hits = find(text)
        return hits.isEmpty ? find(swapLayout(text)) : hits
    }
    static func named(_ text: String) -> String? { known.first { sortKey($0.value.0) == sortKey(text) }?.key }
    static func emblem(_ p: String) -> String? { p == "/" || p == mac ? nil : known[p]?.1 }
}

/// Рисованные папки и файлы: чёткие в любом размере, одинаковые по стилю.
enum Art {
    private static var cache = [String: NSImage]()
    private static func make(_ key: String, _ draw: @escaping (CGFloat) -> Void) -> NSImage {
        if let i = cache[key] { return i }
        let i = NSImage(size: NSSize(width: 256, height: 256), flipped: false) { r in
            NSGraphicsContext.saveGraphicsState()
            let t = NSAffineTransform()
            t.scale(by: r.width / 100)
            t.concat()
            draw(r.width)
            NSGraphicsContext.restoreGraphicsState()
            return true
        }
        cache[key] = i
        return i
    }
    private static func rr(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> NSBezierPath {
        NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r)
    }

    static func folder(_ emblem: String? = nil) -> NSImage {
        make("folder-" + (emblem ?? "")) { _ in
            Theme.hex(0xE0951B).setFill()
            rr(4, 16, 92, 62, 8).fill()
            rr(4, 56, 42, 30, 8).fill()
            Theme.hex(0xFFF6DF).setFill()
            rr(11, 30, 78, 42, 4).fill()
            NSGradient(starting: Theme.hex(0xFFD768), ending: Theme.hex(0xF8B32F))!.draw(in: rr(4, 14, 92, 52, 8), angle: -90)
            Theme.hex(0xFFFFFF, 0.45).setFill()
            NSRect(x: 12, y: 64, width: 76, height: 1.6).fill()
            if let emblem { drawSymbol(emblem, in: NSRect(x: 4, y: 14, width: 92, height: 50), size: 26, weight: .semibold, color: Theme.hex(0xA9660A, 0.75)) }
        }
    }

    static func file(_ k: Kind, _ ext: String, large: Bool) -> NSImage {
        let label = large && !ext.isEmpty && ext.count <= 5 ? ext.uppercased() : ""
        return make("file-\(k.rawValue)-\(label)") { _ in
            let page = NSBezierPath()
            page.move(to: NSPoint(x: 16, y: 12))
            page.appendArc(from: NSPoint(x: 16, y: 96), to: NSPoint(x: 60, y: 96), radius: 9)
            page.line(to: NSPoint(x: 60, y: 96))
            page.line(to: NSPoint(x: 84, y: 72))
            page.appendArc(from: NSPoint(x: 84, y: 4), to: NSPoint(x: 16, y: 4), radius: 9)
            page.appendArc(from: NSPoint(x: 16, y: 4), to: NSPoint(x: 16, y: 40), radius: 9)
            page.close()
            let top = k.color.blended(withFraction: 0.22, of: .white)!
            NSGradient(starting: top, ending: k.color)!.draw(in: page, angle: -90)
            let fold = NSBezierPath()
            fold.move(to: NSPoint(x: 60, y: 96)); fold.line(to: NSPoint(x: 60, y: 79))
            fold.appendArc(from: NSPoint(x: 60, y: 72), to: NSPoint(x: 67, y: 72), radius: 7)
            fold.line(to: NSPoint(x: 84, y: 72)); fold.close()
            Theme.hex(0xFFFFFF, 0.5).setFill(); fold.fill()
            drawSymbol(k.symbol, in: NSRect(x: 16, y: label.isEmpty ? 12 : 26, width: 68, height: 56), size: label.isEmpty ? 34 : 28, weight: .bold, color: .white)
            if !label.isEmpty {
                let a: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13, weight: .heavy), .foregroundColor: Theme.hex(0xFFFFFF, 0.95), .kern: 0.6]
                let s = (label as NSString).size(withAttributes: a)
                (label as NSString).draw(at: NSPoint(x: 50 - s.width / 2, y: 11), withAttributes: a)
            }
        }
    }

    /// Диск крупно: коробка с огоньком и знаком того, где он на самом деле.
    static func disk(_ k: DiskKind) -> NSImage {
        make("disk-" + k.symbol) { _ in
            NSGradient(starting: Theme.hex(0x5A6B7C), ending: Theme.hex(0x36434F))!.draw(in: rr(8, 14, 84, 72, 12), angle: -90)
            Theme.hex(0xFFFFFF, 0.14).setFill(); NSRect(x: 8, y: 34, width: 84, height: 1.4).fill()
            Theme.hex(0x35CDBD).setFill(); NSBezierPath(ovalIn: NSRect(x: 78, y: 21, width: 6, height: 6)).fill()
            Theme.hex(0xFFFFFF, 0.25).setFill(); rr(16, 22, 26, 3.6, 1.8).fill()
            drawSymbol(k.symbol, in: NSRect(x: 8, y: 36, width: 84, height: 50), size: 30, weight: .medium, color: k.isRemote ? Theme.hex(0x6FF2E1) : Theme.hex(0xE6ECF1))
        }
    }

    /// Не папка и не файл: цветной квадрат со знаком.
    static func badge(_ symbol: String, _ color: NSColor) -> NSImage {
        make("badge-" + symbol) { _ in
            NSGradient(starting: color.blended(withFraction: 0.22, of: .white)!, ending: color)!.draw(in: rr(8, 8, 84, 84, 20), angle: -90)
            drawSymbol(symbol, in: NSRect(x: 8, y: 8, width: 84, height: 84), size: 42, weight: .semibold, color: .white)
        }
    }

    /// Несколько выбранных — стопкой, веером.
    static func stack(_ all: [NSImage]) -> NSImage {
        NSImage(size: NSSize(width: 256, height: 256), flipped: false) { r in
            for (i, one) in all.enumerated().reversed() {
                NSGraphicsContext.saveGraphicsState()
                let t = NSAffineTransform()
                t.translateX(by: r.midX, yBy: r.midY - 20)
                t.rotate(byDegrees: [0, -11, 11][i])
                t.translateX(by: 0, yBy: CGFloat(i) * 12)
                t.concat()
                let s = NSShadow()
                s.shadowColor = Theme.hex(0x000000, 0.3); s.shadowBlurRadius = 8; s.shadowOffset = NSSize(width: 0, height: -3)
                s.set()
                one.draw(in: NSRect(x: -88, y: -88, width: 176, height: 176), from: .zero, operation: .sourceOver, fraction: 1)
                NSGraphicsContext.restoreGraphicsState()
            }
            return true
        }
    }

    /// Бегущий заяц одним контуром: знак программы.
    static func harePath() -> NSBezierPath {
        func P(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: x, y: y) }
        let p = NSBezierPath()
        p.move(to: P(96, 55))
        p.curve(to: P(80, 67.5), controlPoint1: P(95, 63), controlPoint2: P(88, 67.5))   // лоб
        p.curve(to: P(46, 86), controlPoint1: P(70, 77), controlPoint2: P(58, 85.5))     // ухо сверху
        p.curve(to: P(66, 64.5), controlPoint1: P(49, 77), controlPoint2: P(56, 69))     // ухо снизу
        p.curve(to: P(17, 53), controlPoint1: P(48, 71), controlPoint2: P(27, 68))       // спина
        p.curve(to: P(1, 21), controlPoint1: P(10, 42), controlPoint2: P(9, 30))         // круп и задняя нога
        p.curve(to: P(36, 37), controlPoint1: P(14, 21), controlPoint2: P(25, 28))
        p.curve(to: P(66, 41), controlPoint1: P(45, 43.5), controlPoint2: P(56, 44))     // живот
        p.curve(to: P(98, 27), controlPoint1: P(76, 34), controlPoint2: P(88, 27.5))     // передняя нога
        p.curve(to: P(81, 45.5), controlPoint1: P(95, 35.5), controlPoint2: P(89, 41))
        p.curve(to: P(96, 55), controlPoint1: P(88, 46), controlPoint2: P(96, 49))       // грудь и морда
        p.close()
        return p
    }

    /// Он же, тихо, на месте пустой папки.
    static let hare: NSImage = make("hare") { _ in
        Theme.faint.withAlphaComponent(0.45).setFill()
        harePath().fill()
    }

    static func appIcon(_ px: Int) -> NSImage { let i = NSImage(size: NSSize(width: px, height: px)); i.addRepresentation(appIconRep(px)); return i }
    static func appIconRep(_ px: Int) -> NSBitmapImageRep {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let t = NSAffineTransform()
        t.scale(by: CGFloat(px) / 1024); t.concat()
        let plate = rr(100, 100, 824, 824, 186)
        NSGradient(starting: Theme.hex(0x2A3540), ending: Theme.hex(0x0C1116))!.draw(in: plate, angle: -90)
        NSGraphicsContext.saveGraphicsState()
        plate.addClip()
        NSGradient(starting: Theme.hex(0x35CDBD, 0.20), ending: Theme.hex(0x35CDBD, 0))!.draw(fromCenter: NSPoint(x: 512, y: 540), radius: 0, toCenter: NSPoint(x: 512, y: 540), radius: 440, options: [])
        NSGraphicsContext.restoreGraphicsState()
        // Мелкому значку тонкая кромка только мешает.
        if px >= 64 { Theme.hex(0xFFFFFF, 0.12).setStroke(); let e = rr(102, 102, 820, 820, 184); e.lineWidth = 4; e.stroke() }
        let m = NSAffineTransform()
        let k: CGFloat = px <= 32 ? 7.0 : 6.4
        m.translateX(by: 512 - 49.5 * k, yBy: 512 - 53.5 * k); m.scale(by: k); m.concat()
        NSGradient(starting: Theme.hex(0x6FF2E1), ending: Theme.hex(0x17A899))!.draw(in: harePath(), angle: -90)
        NSGraphicsContext.current = nil
        return rep
    }

    /// Значок программы: shmyg --icon <папка.iconset>.
    static func writeIcon(to out: String) {
        try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
        for (name, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128), ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
            let rep = appIconRep(px)
            try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/icon_\(name).png"))
        }
    }

    /// Значок строки или плитки; настоящий значок программы догружается в стороне.
    static func icon(_ e: Entry, path: String, large: Bool, ready: @escaping (NSImage) -> Void) -> NSImage {
        if e.isFolder { return folder(Place.emblem(path)) }
        if e.isPackage && !isNetworkPath(path) {
            let key = "app-" + path
            if let i = cache[key] { return i }
            diskQueue.async {
                let i = NSWorkspace.shared.icon(forFile: path)
                i.size = NSSize(width: 256, height: 256)
                onMain { cache[key] = i; ready(i) }
            }
        }
        return file(Kind.of(e), e.ext, large: large)
    }
}
