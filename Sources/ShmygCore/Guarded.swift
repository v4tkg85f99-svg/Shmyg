import Darwin
import Foundation

/// Папки, у которых нельзя менять имя и место: по ним мак и программы находят свои файлы.
/// Читать, копировать и класть внутрь можно сколько угодно.
public enum Guarded {
    /// Чья домашняя папка. Проверки подставляют сюда макет и настоящую не трогают.
    public static var home = NSHomeDirectory()
    static let library: Set<String> = ["accounts", "application scripts", "application support", "assistant", "audio", "autosave information", "biome", "caches", "calendars", "cloudstorage", "colors", "contacts", "containers",
                                       "cookies", "favorites", "fontcollections", "fonts", "group containers", "homekit", "httpstorages", "identityservices", "input methods", "internet plug-ins", "keyboard layouts", "keychains",
                                       "launchagents", "logs", "mail", "messages", "metadata", "mobile documents", "passes", "photos", "preferencepanes", "preferences", "printers", "reminders", "safari",
                                       "saved application state", "screen savers", "services", "sharing", "shortcuts", "sounds", "spelling", "spotlight", "suggestions", "webkit"]
    static let service: Set<String> = ["$recycle.bin", "system volume information", ".trashes", ".fseventsd", ".spotlight-v100", ".documentrevisions-v100", ".temporaryitems"]

    static let standard = tr("Это стандартная папка мака, по её имени и месту программы находят свои файлы", "It's a standard macOS folder, apps find their files by its name and place")
    static let system = tr("Это часть самой macOS", "It's part of macOS itself")

    /// nil — менять можно; иначе короткое объяснение для человека.
    public static func why(_ path: String, home: String = Guarded.home) -> String? {
        let p = settle(path), parts = p.split(separator: "/").map(String.init)
        guard let name = parts.last?.lowercased() else { return tr("Это весь диск мака, а не папка", "It's the whole Mac disk, not a folder") }
        if parts[0] == "Volumes" {
            if parts.count <= 2 { return tr("Это целый диск, а не папка", "It's a whole disk, not a folder") }
            // На чужом диске не спрашиваем систему о каждой папке: по сети это медленно, а своих запретов там нет.
            return parts.count == 3 && service.contains(name) ? tr("Это служебная папка диска", "It's a service folder of the disk") : nil
        }
        if parts.count == 1 || ["System", "bin", "sbin", "dev", "cores"].contains(parts[0]) || (parts[0] == "usr" && parts[1] != "local") { return system }
        let dir = "/" + parts.dropLast().joined(separator: "/")
        if dir == "/Users" { return tr("Это домашняя папка пользователя целиком", "It's a user's entire home folder") }
        if ["/Library", "/private", "/usr"].contains(dir) || p == "/Applications/Utilities" { return system }
        if same(dir, home), Rules.anchors.contains(where: { $0.lowercased() == name }) || name == ".trash" { return standard }
        if same(dir, home + "/Library"), library.contains(name) || name.hasPrefix("com.apple.") { return standard }
        var st = stat()
        if lstat(p, &st) == 0, st.st_flags & UInt32(SF_RESTRICTED) != 0 { return system }
        // Мак сам ставит на свои папки запрет «никому не удалять». Так узнаём и те, которых нет в списках.
        return sealed(p) ? tr("Мак запрещает её переименовывать и удалять", "macOS doesn't allow renaming or deleting it") : nil
    }

    /// Одна строка для сообщения внизу окна: «это стандартная папка мака».
    public static func brief(_ why: String) -> String { let s = why.split(separator: ",").first.map(String.init) ?? why; return s.prefix(1).lowercased() + s.dropFirst() }

    /// Переименовать мешает ещё и место: в чужой папке имена менять не дают.
    public static func whyName(_ path: String, home: String = Guarded.home) -> String? {
        if let w = why(path, home: home) { return w }
        if path.hasPrefix("/Volumes/") { return nil }
        return access((path as NSString).deletingLastPathComponent, W_OK) == 0 || errno == ENOENT ? nil : tr("Она лежит в системной папке, там имена менять не дают", "It's in a system folder, names can't be changed there")
    }

    /// Тот же путь без обходных имён: ссылки, «Macintosh HD» в /Volumes, другой регистр букв.
    static func settle(_ path: String) -> String {
        var p = path
        if p.hasPrefix("/Volumes/") {
            let parts = p.split(separator: "/", omittingEmptySubsequences: true), root = "/Volumes/" + parts[1]
            var st = stat()
            guard lstat(root, &st) == 0, st.st_mode & S_IFMT == S_IFLNK else { return "/" + parts.joined(separator: "/") }
            p = "/" + parts.dropFirst(2).joined(separator: "/")
        }
        let name = (p as NSString).lastPathComponent, dir = (p as NSString).deletingLastPathComponent
        if name == "/" || p.isEmpty { return "/" }
        // Последнее звено не раскрываем: ссылку на папку переименовать можно, это не сама папка.
        var out = dir
        if let r = realpath(dir, nil) { out = String(cString: r); free(r) }
        for cut in ["/System/Volumes/Data"] where out == cut || out.hasPrefix(cut + "/") { out = String(out.dropFirst(cut.count)) }
        return join(out.isEmpty ? "/" : out, name)
    }
    private static func same(_ a: String, _ b: String) -> Bool {
        if a.lowercased() == b.lowercased() { return true }
        guard let r = realpath(b, nil) else { return false }
        defer { free(r) }
        return String(cString: r).lowercased() == a.lowercased()
    }
    private static func sealed(_ p: String) -> Bool {
        guard let acl = acl_get_link_np(p, ACL_TYPE_EXTENDED) else { return false }
        defer { acl_free(UnsafeMutableRawPointer(acl)) }
        var e: acl_entry_t?, at = ACL_FIRST_ENTRY.rawValue
        while acl_get_entry(acl, Int32(at), &e) == 0, let x = e {
            at = ACL_NEXT_ENTRY.rawValue
            var tag = ACL_UNDEFINED_TAG, set: acl_permset_t?
            if acl_get_tag_type(x, &tag) == 0, tag == ACL_EXTENDED_DENY, acl_get_permset(x, &set) == 0, let s = set, acl_get_perm_np(s, ACL_DELETE) == 1 { return true }
        }
        return false
    }
}
