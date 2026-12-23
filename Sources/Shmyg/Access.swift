import AppKit
import ShmygCore

/// Полный доступ к диску: один переключатель вместо отдельного вопроса про каждую папку.
enum Access {
    /// Включён ли. Пробуем открыть то, что без него закрыто; вопросов такая проба не вызывает.
    /// Места разные, потому что от версии к версии macOS их переносит: чего нет на этом маке, то ничего и не доказывает.
    static var full: Bool { probes.first { $0.1 != nil }?.1 ?? false }
    static var probes: [(String, Bool?)] {
        let home = NSHomeDirectory()
        return ["/Library/Application Support/com.apple.TCC/TCC.db", home + "/Library/Application Support/com.apple.TCC/TCC.db", home + "/Library/Safari", home + "/Library/Mail", home + "/.Trash"].map { p in
            let fd = open(p, O_RDONLY)
            if fd >= 0 { close(fd); return (p, true) }
            return (p, errno == EPERM ? false : nil)
        }
    }
    /// Папки, которые человек открыл сам с момента запуска: про них мак уже спросил и получил ответ.
    static var opened = Set<String>()
    static var later: Bool { get { UserDefaults.standard.bool(forKey: "accessLater") } set { UserDefaults.standard.set(newValue, forKey: "accessLater") } }
    static var asks: Bool { quiet ? args.contains("--access") : !later && !full }
    static func settings() { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!) }
}

/// Полоска под кнопками. Показывается, только пока доступа нет, и уходит насовсем по «Не сейчас».
final class AccessBar: Panel {
    var changed: () -> Void = {}
    init() {
        super.init(Theme.surface, edges: [.minY])
        let t = NSTextField(labelWithString: tr("Чтобы мак не спрашивал про каждую папку, включи «Шмыг» в «Полном доступе к диску». Один раз", "To stop macOS asking about every folder, turn on “Shmyg” in Full Disk Access. Just once"))
        t.font = .systemFont(ofSize: 12.5)
        t.textColor = Theme.text
        t.lineBreakMode = .byTruncatingTail
        t.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        t.setContentHuggingPriority(.init(1), for: .horizontal)
        let open = FlatButton("lock.open.fill", tr("Открыть настройки", "Open Settings"), tr("Откроет нужный раздел. Включи переключатель у «Шмыга» и перезапусти его", "Opens the right page. Turn on the switch next to “Shmyg” and restart it"), caption: tr("Открыть настройки", "Open Settings"), target: self, action: #selector(go))
        open.tint = Theme.accent
        let no = FlatButton("xmark", tr("Не сейчас", "Not Now"), tr("Больше не напоминать. Мак будет спрашивать, когда ты сам открываешь папку", "Don't remind me again. macOS will ask when you open a folder yourself"), target: self, action: #selector(hide))
        no.symbolSize = 11
        let s = NSStackView(views: [t, open, no])
        s.edgeInsets = NSEdgeInsets(top: 0, left: 18, bottom: 0, right: 12)
        s.translatesAutoresizingMaskIntoConstraints = false
        addSubview(s)
        NSLayoutConstraint.activate([s.leadingAnchor.constraint(equalTo: leadingAnchor), s.trailingAnchor.constraint(equalTo: trailingAnchor), s.topAnchor.constraint(equalTo: topAnchor), s.bottomAnchor.constraint(equalTo: bottomAnchor)])
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ r: NSRect) { super.draw(r); Theme.select.setFill(); NSRect(x: 0, y: 1, width: bounds.width, height: bounds.height - 1).fill() }
    @objc private func go() { Access.settings() }
    @objc private func hide() { Access.later = true; changed() }
}
