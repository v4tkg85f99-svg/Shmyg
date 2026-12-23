import AppKit
import ShmygCore
import UniformTypeIdentifiers

/// Диск никогда не трогаем из главного потока: зависший сетевой диск не должен морозить окно.
let diskQueue = DispatchQueue(label: "shmyg.disk", qos: .userInitiated, attributes: .concurrent)
let copyQueue = DispatchQueue(label: "shmyg.copy", qos: .userInitiated)

func onMain(_ f: @escaping () -> Void) { DispatchQueue.main.async(execute: f) }

func isNetworkPath(_ path: String) -> Bool { path.hasPrefix("/Volumes/") }

/// Диск по сети. Внешний, вставленный в сам мак, сетевым не считается.
func isRemote(_ path: String) -> Bool {
    guard path.hasPrefix("/Volumes/") else { return false }
    return volumes().first { $0.path != "/" && (path == $0.path || path.hasPrefix($0.path + "/")) }?.isNetwork ?? true
}

/// Ключ диска по пути, без обращения к диску.
func volumeKey(_ path: String) -> String {
    let parts = path.split(separator: "/", maxSplits: 2)
    return parts.count >= 2 && parts[0] == "Volumes" ? String(parts[1]) : "/"
}

enum Icons {
    static func sized(_ i: NSImage, _ side: CGFloat = 18) -> NSImage {
        let c = i.copy() as! NSImage
        c.size = NSSize(width: side, height: side)
        return c
    }
    static func small(_ i: NSImage) -> NSImage { sized(i, 16) }
    static func symbol(_ name: String, _ label: String) -> NSImage {
        NSImage(systemSymbolName: name, accessibilityDescription: label) ?? NSImage()
    }
}

/// «Сегодня, 14:20» читается быстрее, чем дата.
func humanDate(_ t: Double) -> String {
    let ago = Date().timeIntervalSince1970 - t
    if ago >= 0 && ago < 60 { return tr("Только что", "Just now") }
    if ago >= 0 && ago < 3600 { return tr("\(Int(ago / 60)) мин назад", "\(Int(ago / 60)) min ago") }
    let d = Date(timeIntervalSince1970: t), today = Calendar.current.startOfDay(for: Date())
    if d >= today, d.timeIntervalSince(today) < 86_400 { return tr("Сегодня, ", "Today, ") + timeFormat.string(from: d) }
    if d < today, today.timeIntervalSince(d) <= 86_400 { return tr("Вчера, ", "Yesterday, ") + timeFormat.string(from: d) }
    return dateFormat.string(from: d)
}

private let timeFormat: DateFormatter = {
    let f = DateFormatter()
    f.locale = Tongue.locale
    f.dateFormat = "HH:mm"
    return f
}()

let dateFormat: DateFormatter = {
    let f = DateFormatter()
    f.locale = Tongue.locale
    f.dateFormat = Tongue.isRussian ? "dd.MM.yyyy HH:mm" : "MMM d, yyyy HH:mm"
    return f
}()

func plural(_ n: Int, _ one: String, _ few: String, _ many: String) -> String { count(n, one, few, many) }

func confirm(_ title: String, _ text: String, _ buttons: [String], style: NSAlert.Style = .informational) -> Int {
    // Проверка идёт сама по себе: окон не показывает, вопрос считает сбоем и выбирает безопасное.
    if quiet { KeysCheck.complaints.append(title); KeysCheck.details.append(text); return KeysCheck.answers.isEmpty ? 0 : KeysCheck.answers.removeFirst() }
    let a = NSAlert()
    a.messageText = title
    a.informativeText = text
    a.alertStyle = style
    buttons.forEach { a.addButton(withTitle: $0) }
    return a.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
}

func report(_ errors: [String]) {
    guard !errors.isEmpty else { return }
    if quiet { KeysCheck.complaints += errors; return }
    let shown = errors.prefix(12).joined(separator: "\n") + (errors.count > 12 ? tr("\nи ещё \(errors.count - 12)", "\nand \(errors.count - 12) more") : "")
    _ = confirm(tr("Не всё получилось", "Not everything worked"), shown, [tr("Понятно", "OK")], style: .warning)
}

/// Буфер обмена общий с Finder; «вырезано» помечаем своим типом рядом.
enum Clip {
    static var board = NSPasteboard.general
    static let cutType = NSPasteboard.PasteboardType("local.shmyg.cut")
    static func put(_ paths: [String], cut: Bool) {
        let pb = board
        pb.clearContents()
        pb.writeObjects(paths.map { URL(fileURLWithPath: $0) as NSURL })
        if cut { pb.setString("1", forType: cutType) }
        NotificationCenter.default.post(name: .clipChanged, object: nil)
    }
    static func paths(_ pb: NSPasteboard = board) -> [String] {
        (pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []).map(\.path)
    }
    static var isCut: Bool { board.string(forType: cutType) != nil }
}

extension Notification.Name {
    static let clipChanged = Notification.Name("shmyg.clip")
    static let filesChanged = Notification.Name("shmyg.files")
}

/// Отмена последних действий, общая на все окна.
enum History {
    private static var steps = [[Moved]]()
    static func add(_ m: [Moved]) {
        if m.isEmpty { return }
        Sizes.mine(m.flatMap { [($0.from as NSString).deletingLastPathComponent, ($0.to as NSString).deletingLastPathComponent] })
        steps.append(m)
        if steps.count > 50 { steps.removeFirst() }
    }
    static var isEmpty: Bool { steps.isEmpty && running == 0 }

    /// Быстрые действия отмечаются в начале и в конце. Иначе ⌘Z, нажатый сразу за Delete,
    /// успевал бы раньше записи об удалении и отменял предыдущее действие.
    private static var running = 0, waiting = 0
    static var idle: Bool { running == 0 && waiting == 0 }
    static func begin() { running += 1 }
    static func end(_ m: [Moved] = []) {
        running -= 1
        add(m)
        if running == 0 && waiting > 0 { waiting -= 1; undo() }
    }

    static func undo() {
        if running > 0 { waiting += 1; return }
        guard let step = steps.popLast() else { if !quiet { NSSound.beep() }; return }
        begin()
        diskQueue.async {
            var errors = [String]()
            for m in step.reversed() {
                let name = (m.from as NSString).lastPathComponent
                let dir = (m.from as NSString).deletingLastPathComponent
                var code: Int32 = 0
                if (m.to as NSString).deletingLastPathComponent == dir {
                    do { _ = try renameItem(m.to, to: name) } catch { code = (error as? FSError)?.code ?? EIO }
                } else { code = renameExclusive(m.to, m.from) }
                if code == EXDEV {
                    let r = CopyJob().run([m.to], into: dir, move: true)
                    errors += r.errors
                    if r.moved.isEmpty && r.errors.isEmpty { errors.append(tr("«\(name)»: на прежнем месте уже есть такой файл", "“\(name)”: there is already such a file in the old place")) }
                } else if code != 0 { errors.append("«\(name)»: \(FSError(code).itemText)") }
            }
            onMain {
                Sizes.mine(step.flatMap { [($0.from as NSString).deletingLastPathComponent, ($0.to as NSString).deletingLastPathComponent] })
                NotificationCenter.default.post(name: .filesChanged, object: nil)
                report(errors)
                end()
            }
        }
    }
}
