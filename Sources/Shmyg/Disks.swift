import AppKit
import DiskArbitration
import ShmygCore
import SystemConfiguration

/// Что это за диск на самом деле. Имя вроде USBDISK само об этом не говорит.
enum DiskKind: Equatable {
    case inner, outer, image, router, network(String)

    var isRemote: Bool { switch self { case .router, .network: return true; default: return false } }
    var symbol: String {
        switch self {
        case .inner: return "internaldrive.fill"
        case .outer: return "externaldrive.fill"
        case .image: return "shippingbox.fill"
        case .router: return "wifi.router.fill"
        case .network: return "network"
        }
    }
    var color: NSColor {
        switch self {
        case .inner, .outer: return Theme.hex(0x74869A)
        case .image: return Theme.hex(0xB8894A)
        case .router, .network: return Theme.hex(0x2BB3A6)
        }
    }
    /// Приписка в списке слева.
    var short: String {
        switch self {
        case .inner: return ""
        case .outer: return tr("внешний", "external")
        case .image: return tr("открытый .dmg", "open .dmg")
        case .router: return tr("на роутере", "on the router")
        case .network(let host): return tr("по сети, ", "on the network, ") + host
        }
    }
    var title: String {
        switch self {
        case .inner: return tr("Диск внутри мака", "Disk inside the Mac")
        case .outer: return tr("Внешний диск, подключён к маку", "External disk connected to the Mac")
        case .image: return tr("Образ .dmg, не настоящий диск", "A .dmg image, not a real disk")
        case .router: return tr("Диск на роутере", "Disk on the router")
        case .network(let host): return tr("Сетевой диск на \(host)", "Network disk on \(host)")
        }
    }
    var about: String {
        switch self {
        case .inner: return tr("Встроенный диск. Здесь система, программы и твои файлы.", "Built-in disk. The system, apps and your files are here.")
        case .outer: return tr("Воткнут прямо в мак. Перед тем как вынуть, отключи его правой кнопкой.", "Plugged right into the Mac. Before unplugging, right-click it and eject.")
        case .image: return tr("Это открытый файл .dmg, обычно установщик программы. Если программа уже стоит, его можно закрыть правой кнопкой.", "This is an open .dmg file, usually an app installer. If the app is already installed, right-click to close it.")
        case .router: return tr("Воткнут в роутер, мак открывает его по домашней сети. Это не облако: файлы лежат у тебя дома, а не в интернете. Вне этой сети диск не виден.", "Plugged into the router; the Mac opens it over your home network. It isn't a cloud: the files are at your home, not on the internet. Outside this network the disk isn't visible.")
        case .network: return tr("Лежит на другом устройстве, мак открывает его по сети. Виден, только пока это устройство включено и ты в той же сети.", "It is in another device; the Mac opens it over the network. Visible only while that device is on and you are on the same network.")
        }
    }

    static func remote(_ address: String, routers: Set<String>) -> DiskKind {
        let host = URL(string: address)?.host ?? tr("другом устройстве", "another device")
        return routers.contains(host) ? .router : .network(host)
    }
}

enum Disks {
    /// По пути корня диска. Меняется только в главном потоке.
    private static var kinds = [String: DiskKind]()

    static func root(_ path: String) -> String { path.hasPrefix("/Volumes/") ? "/Volumes/" + volumeKey(path) : "/" }
    static func of(_ path: String) -> DiskKind { let r = root(path); return r == "/" ? .inner : kinds[r] ?? .outer }
    static func isRoot(_ path: String) -> Bool { path == "/" || (path.hasPrefix("/Volumes/") && root(path) == path) }

    static func routers() -> Set<String> {
        guard let s = SCDynamicStoreCreate(nil, "shmyg" as CFString, nil, nil),
              let all = SCDynamicStoreCopyMultiple(s, nil, ["State:/Network/Service/.*/IPv4"] as CFArray) as? [String: [String: Any]] else { return [] }
        return Set(all.values.compactMap { $0["Router"] as? String })
    }

    /// Сетевые узнаём по адресу сразу; про остальные спрашиваем систему в стороне.
    static func learn(_ list: [Volume], offline: [String: String], _ ready: @escaping () -> Void) {
        let gates = routers()
        for v in list { if let a = v.address { kinds[v.path] = .remote(a, routers: gates) } else if v.isNetwork { kinds[v.path] = .network(tr("другом устройстве", "another device")) } }
        for (name, a) in offline where kinds["/Volumes/" + name] == nil { kinds["/Volumes/" + name] = .remote(a, routers: gates) }
        let local = list.filter { !$0.isNetwork && $0.path != "/" }.map(\.path)
        guard !local.isEmpty else { return }
        diskQueue.async {
            guard let s = DASessionCreate(nil) else { return }
            var found = [String: DiskKind]()
            for p in local {
                guard let d = DADiskCreateFromVolumePath(nil, s, URL(fileURLWithPath: p) as CFURL), let i = DADiskCopyDescription(d) as? [String: Any] else { continue }
                found[p] = i[kDADiskDescriptionDeviceModelKey as String] as? String == "Disk Image" ? .image : i[kDADiskDescriptionDeviceInternalKey as String] as? Bool == true ? .inner : .outer
            }
            onMain { if found.contains(where: { kinds[$0.key] != $0.value }) { kinds.merge(found) { _, b in b }; ready() } }
        }
    }
}
