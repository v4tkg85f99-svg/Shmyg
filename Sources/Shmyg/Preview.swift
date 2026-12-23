import AppKit
import ImageIO
import ShmygCore

/// Справа: что выбрано. Ничего не выбрано — из чего состоит папка.
final class PreviewPane: Panel {
    private let art = ArtView()
    private let title = NSTextField(wrappingLabelWithString: "")
    private let kind = NSTextField(labelWithString: "")
    private let mix = MixBar()
    private let facts = NSStackView()
    private var token = 0

    init() {
        super.init(Theme.sidebar, edges: [.minX])
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        title.textColor = Theme.text
        title.alignment = .center
        title.maximumNumberOfLines = 4
        title.lineBreakMode = .byTruncatingMiddle
        title.isSelectable = false
        kind.font = .systemFont(ofSize: 12)
        kind.textColor = Theme.dim
        kind.alignment = .center
        facts.orientation = .vertical
        facts.alignment = .leading
        facts.spacing = 11
        for v in [art, title, kind, mix, facts] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v) }
        var c = [art.topAnchor.constraint(equalTo: topAnchor, constant: 22), art.heightAnchor.constraint(equalToConstant: 170),
                 title.topAnchor.constraint(equalTo: art.bottomAnchor, constant: 16), kind.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 4),
                 mix.topAnchor.constraint(equalTo: kind.bottomAnchor, constant: 18), facts.topAnchor.constraint(equalTo: mix.bottomAnchor, constant: 4)]
        for v in [art, title, kind, mix, facts] as [NSView] {
            c += [v.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20), v.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20)]
        }
        NSLayoutConstraint.activate(c)
    }
    required init?(coder: NSCoder) { fatalError() }

    private func fact(_ name: String, _ value: String, words: Bool = false) {
        let n = NSTextField(labelWithString: name), v = NSTextField(wrappingLabelWithString: value)
        n.font = .systemFont(ofSize: 11); n.textColor = Theme.faint
        v.font = .systemFont(ofSize: 12.5); v.textColor = Theme.text
        v.maximumNumberOfLines = words ? 9 : 4
        v.lineBreakMode = words ? .byWordWrapping : .byCharWrapping
        let s = NSStackView(views: [n, v])
        s.orientation = .vertical; s.alignment = .leading; s.spacing = 1
        facts.addArrangedSubview(s)
        v.widthAnchor.constraint(lessThanOrEqualTo: facts.widthAnchor).isActive = true
    }

    /// «Мой мак»: сколько места всего и что это за машина.
    func showMac(_ drives: [Node]) {
        token += 1
        facts.arrangedSubviews.forEach { $0.removeFromSuperview() }
        mix.parts = []
        art.isThumb = false
        art.image = Art.disk(.inner)
        title.stringValue = Host.current().localizedName ?? tr("Мой мак", "My Mac")
        let real = drives.filter { $0.offline == nil && Disks.of($0.path) != .image }
        kind.stringValue = plural(real.count, tr("диск", "disk"), tr("диска", "disks"), tr("дисков", "disks"))
        let free = real.compactMap(\.space).reduce(Int64(0)) { $0 + $1.free }
        if free > 0 { fact(tr("Свободно на всех", "Free on all disks"), formatSize(free)) }
        for (n, v) in Machine.facts { fact(n, v) }
    }

    func show(_ picked: [Entry], in dir: String, all: [Entry], free: Int64?, weighed: Bool) {
        token += 1
        let t = token
        facts.arrangedSubviews.forEach { $0.removeFromSuperview() }
        mix.parts = []
        art.isThumb = false
        if picked.count == 1 {
            let e = picked[0], p = join(dir, e.name)
            title.stringValue = (e.name as NSString).lastPathComponent
            kind.stringValue = Kind.name(e)
            art.image = Art.icon(e, path: p, large: true) { [weak self] i in if self?.token == t { self?.art.image = i } }
            if !e.isDir || e.size > 0 { fact(tr("Размер", "Size"), formatSize(e.size)) }
            if e.isFolder {
                diskQueue.async { [weak self] in
                    guard let inside = try? listDirectory(p).filter({ !$0.isHidden }) else { return }
                    let d = inside.filter(\.isFolder).count, f = inside.count - d
                    onMain { if self?.token == t { self?.kind.stringValue = inside.isEmpty ? tr("Пустая папка", "Empty folder") : [d > 0 ? plural(d, tr("папка", "folder"), tr("папки", "folders"), tr("папок", "folders")) : "", f > 0 ? plural(f, tr("файл", "file"), tr("файла", "files"), tr("файлов", "files")) : ""].filter { !$0.isEmpty }.joined(separator: ", ") } }
                }
            }
            fact(tr("Изменён", "Modified"), humanDate(e.mtime))
            fact(tr("Где лежит", "Location"), ((p as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath)
            guard Thumbs.suits(e, path: p, small: false) else { return }
            let put: (NSImage) -> Void = { [weak self] i in if self?.token == t { self?.art.isThumb = true; self?.art.image = i } }
            if let ready = Thumbs.get(e, path: p, side: 320, done: put).0 { put(ready) }
            if Kind.of(e) == .image {
                diskQueue.async { [weak self] in
                    guard let s = CGImageSourceCreateWithURL(URL(fileURLWithPath: p) as CFURL, nil), let d = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any],
                          let w = d[kCGImagePropertyPixelWidth] as? Int, let h = d[kCGImagePropertyPixelHeight] as? Int else { return }
                    onMain { if self?.token == t { self?.fact(tr("Размеры", "Dimensions"), "\(w) × \(h)") } }
                }
            }
            return
        }
        let list = picked.isEmpty ? all : picked
        title.stringValue = picked.isEmpty ? Place.title(dir) : tr("Выбрано: \(picked.count)", "Selected: \(picked.count)")
        let folders = list.filter(\.isFolder).count
        kind.stringValue = [folders > 0 ? plural(folders, tr("папка", "folder"), tr("папки", "folders"), tr("папок", "folders")) : "", list.count > folders ? plural(list.count - folders, tr("файл", "file"), tr("файла", "files"), tr("файлов", "files")) : ""].filter { !$0.isEmpty }.joined(separator: ", ")
        art.image = picked.isEmpty ? Art.folder(Place.emblem(dir)) : Art.stack(picked.prefix(3).map { Art.icon($0, path: join(dir, $0.name), large: true) { _ in } })
        if picked.isEmpty && Disks.isRoot(dir) {
            let k = Disks.of(dir)
            art.image = Art.disk(k)
            fact(k.title, k.about, words: true)
        }
        var sums = [Kind: Int64]()
        for e in list { sums[Kind.of(e), default: 0] += e.size }
        mix.parts = sums.filter { $0.value > 0 }.sorted { $0.value > $1.value }.map { ($0.key, $0.value) }
        let bytes = sums.values.reduce(0, +)
        if bytes > 0 { fact(folders > 0 && !weighed ? tr("Файлы здесь, без папок", "Files here, without folders") : tr("Всего", "Total"), formatSize(bytes)) }
        if picked.isEmpty, let free { fact(tr("Свободно на диске", "Free on disk"), formatSize(free)) }
    }
}

/// Полоса «чем занята папка» с подписями.
final class MixBar: NSView {
    var parts = [(Kind, Int64)]() { didSet { invalidateIntrinsicContentSize(); needsDisplay = true } }
    private var shown: [(Kind, Int64)] { Array(parts.prefix(5)) }
    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: parts.isEmpty ? 0 : 24 + CGFloat(shown.count) * 21 + 8) }
    override func draw(_ r: NSRect) {
        let total = Double(parts.reduce(0) { $0 + $1.1 })
        guard total > 0 else { return }
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: bounds.width, height: 10), xRadius: 5, yRadius: 5).addClip()
        Theme.press.setFill(); NSRect(x: 0, y: 0, width: bounds.width, height: 10).fill()
        var x: CGFloat = 0
        for (k, n) in parts {
            let w = bounds.width * CGFloat(Double(n) / total)
            k.color.setFill()
            NSRect(x: x, y: 0, width: max(1, w - 1.5), height: 10).fill()
            x += w
        }
        NSGraphicsContext.restoreGraphicsState()
        for (i, (k, n)) in shown.enumerated() {
            let y = 24 + CGFloat(i) * 21
            fillRound(NSRect(x: 0, y: y + 4, width: 8, height: 8), 4, k.color)
            (k.plural as NSString).draw(at: NSPoint(x: 15, y: y), withAttributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: Theme.dim])
            let a: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium), .foregroundColor: Theme.text]
            let s = formatSize(n) as NSString
            s.draw(at: NSPoint(x: bounds.width - s.size(withAttributes: a).width, y: y), withAttributes: a)
        }
    }
}

/// Короткое сообщение внизу с возможностью вернуть.
final class Toast: NSView {
    private let label = NSTextField(labelWithString: "")
    private let button = NSButton(title: tr("Вернуть", "Undo"), target: nil, action: nil)
    private var turn = 0
    init() {
        super.init(frame: .zero)
        isHidden = true
        label.textColor = .white
        label.font = .systemFont(ofSize: 13)
        label.lineBreakMode = .byTruncatingMiddle
        label.setContentCompressionResistancePriority(.init(200), for: .horizontal)
        button.isBordered = false
        button.attributedTitle = NSAttributedString(string: tr("Вернуть", "Undo"), attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: Theme.hex(0x5FE3D4)])
        button.target = self
        button.action = #selector(undo)
        let s = NSStackView(views: [label, button])
        s.spacing = 16
        s.translatesAutoresizingMaskIntoConstraints = false
        addSubview(s)
        NSLayoutConstraint.activate([s.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16), s.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
                                     s.centerYAnchor.constraint(equalTo: centerYAnchor), heightAnchor.constraint(equalToConstant: 40), widthAnchor.constraint(lessThanOrEqualToConstant: 460)])
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ r: NSRect) { fillRound(bounds, 10, Theme.toast) }
    @objc private func undo() { isHidden = true; History.undo() }
    func say(_ text: String, undo: Bool = true) {
        button.isHidden = !undo
        turn += 1
        let t = turn
        label.stringValue = text
        isHidden = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in if self?.turn == t { self?.isHidden = true } }
    }
    func hide() { isHidden = true }
}
