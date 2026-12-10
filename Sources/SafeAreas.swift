import Foundation
#if canImport(Glibc)
import Glibc
#endif

// Tam taramada üç "Güvenli temizlik" alanı: Docker, simülatörler, yapay zekâ önbellekleri.
// Bu dosya yalnızca Foundation: komut çıktılarını ayrıştırır ve öğe kurallarını üretir (testlerde fikstürlerle).
// Hiçbir şey silmez; silme FullScanExecutor'da, onaydan sonra.

enum SafeArea: String, Codable, CaseIterable {
    case docker, simulators, ai

    var title: String {
        switch self {
        case .docker: return L("Güvenli temizlik: Docker")
        case .simulators: return L("Güvenli temizlik: Simülatörler")
        case .ai: return L("Güvenli temizlik: Yapay zekâ önbellekleri")
        }
    }

    var icon: String {
        switch self {
        case .docker: return "shippingbox.circle"
        case .simulators: return "iphone"
        case .ai: return "sparkles"
        }
    }

    var explain: String {
        switch self {
        case .docker:
            return L("Sarkan imajlar, eski durmuş kapsayıcılar, kullanılmayan ağlar ve derleme önbelleği Docker'ın kendi komutlarıyla silinir. Kullanılmayan etiketli imajlar \"dikkat\" (seçili gelmez); birimler (veritabanı verisi olabilir) yalnızca listelenir, asla silinmez.")
        case .simulators:
            return L("Kullanılamayan simülatörler, simülatör önbelleği ve eski cihaz desteği güvenli. Eski iOS sürümleri ve uzun süredir açılmamış cihazlar \"dikkat\"; her platformda en az bir cihaz (en son kullanılan) her zaman kalır, açık simülatörlere dokunulmaz.")
        case .ai:
            return L("Gereksiz olanlar: yarım indirmeler (.incomplete, .part, kilit dosyaları), aynı modelin eski revizyonları, yenisi olan eski çalışma zamanı sürümleri, geçici dosyalar ve eski günlükler — bunlar güvenli. Modellerin kendisi hiçbir zaman önceden seçilmez.")
        }
    }
}

// MARK: - Docker

enum DockerEngine: String, Codable, Equatable {
    case desktop, orbstack, colima, none

    var name: String {
        switch self {
        case .desktop: return "Docker Desktop"
        case .orbstack: return "OrbStack"
        case .colima: return "Colima"
        case .none: return "Docker"
        }
    }
}

/// Taramadaki Docker durumu (kart üstündeki satır ve "Docker'ı başlat ve tara" için).
struct DockerStatus: Codable, Equatable {
    var engine: DockerEngine
    var installed: Bool
    var running: Bool
    var diskImage: String?
    var diskBytes: Int64 = 0
}

struct DockerDF: Equatable {
    struct Image: Equatable { var id: String; var repository: String; var tag: String; var containers: Int; var size: Int64; var uniqueSize: Int64; var created: Date? }
    struct Container: Equatable { var id: String; var name: String; var state: String; var status: String; var created: Date?; var size: Int64 }
    struct Volume: Equatable { var name: String; var links: Int; var size: Int64 }
    struct Cache: Equatable { var id: String; var inUse: Bool; var shared: Bool = false; var size: Int64; var lastUsed: Date? }
    var images: [Image] = []
    var containers: [Container] = []
    var volumes: [Volume] = []
    var buildCache: [Cache] = []
}

enum DockerRules {
    static let stoppedDays = 7
    /// Yazılabilir katmanı bu boyuttan büyük durmuş kapsayıcı "dikkat" (içine yazılmış veri olabilir).
    static let bigContainerLayer: Int64 = 100_000_000

    /// Docker'ın insan okunur boyutları ("1.339GB", "13.5MB", "666kB", "95B"); ondalık (1 kB = 1000 B).
    static func parseSize(_ s: String) -> Int64 {
        let t = s.trimmingCharacters(in: .whitespaces).components(separatedBy: " ").first ?? ""
        var num = "", unit = ""
        for ch in t { if ch.isNumber || ch == "." { if unit.isEmpty { num.append(ch) } } else { unit.append(ch) } }
        guard let v = Double(num) else { return 0 }
        let mult: Double
        switch unit.lowercased() {
        case "b", "": mult = 1
        case "kb", "k": mult = 1e3
        case "mb", "m": mult = 1e6
        case "gb", "g": mult = 1e9
        case "tb", "t": mult = 1e12
        case "kib": mult = 1024
        case "mib": mult = 1_048_576
        case "gib": mult = 1_073_741_824
        default: mult = 1
        }
        return Int64(v * mult)
    }

    /// "2026-12-09 20:43:54 +0300 +03" ya da "2026-11-24 18:34:00.627492882 +0000 UTC".
    static func parseDate(_ s: String) -> Date? {
        let parts = s.split(separator: " ").map(String.init)
        guard parts.count >= 3 else { return nil }
        let time = parts[1].components(separatedBy: ".").first ?? parts[1]
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
        return f.date(from: "\(parts[0]) \(time) \(parts[2])")
    }

    private static func str(_ d: [String: Any], _ k: String) -> String {
        if let s = d[k] as? String { return s }
        if let n = d[k] as? NSNumber { return n.stringValue }
        return ""
    }

    /// `docker system df -v --format '{{json .}}'`
    static func parseDF(_ data: Data) -> DockerDF? {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        var df = DockerDF()
        for i in (o["Images"] as? [[String: Any]]) ?? [] {
            df.images.append(.init(id: str(i, "ID"), repository: str(i, "Repository"), tag: str(i, "Tag"), containers: Int(str(i, "Containers")) ?? 0,
                                   size: parseSize(str(i, "Size")), uniqueSize: parseSize(str(i, "UniqueSize")), created: parseDate(str(i, "CreatedAt"))))
        }
        for c in (o["Containers"] as? [[String: Any]]) ?? [] {
            df.containers.append(.init(id: str(c, "ID"), name: str(c, "Names"), state: str(c, "State").lowercased(), status: str(c, "Status"),
                                       created: parseDate(str(c, "CreatedAt")), size: parseSize(str(c, "Size"))))
        }
        for v in (o["Volumes"] as? [[String: Any]]) ?? [] {
            df.volumes.append(.init(name: str(v, "Name"), links: Int(str(v, "Links")) ?? 0, size: parseSize(str(v, "Size"))))
        }
        for b in (o["BuildCache"] as? [[String: Any]]) ?? [] {
            df.buildCache.append(.init(id: str(b, "ID"), inUse: str(b, "InUse").lowercased() == "true", shared: str(b, "Shared").lowercased() == "true", size: parseSize(str(b, "Size")),
                                       lastUsed: parseDate(str(b, "LastUsedAt"))))
        }
        return df
    }

    /// Prune çıktısından gerçekten açılan alan: "Total reclaimed space: 1.2GB" / builder: "Total:\t20.69GB".
    static func reclaimed(_ output: String) -> Int64? {
        for line in output.split(separator: "\n").reversed() {
            let l = line.trimmingCharacters(in: .whitespaces)
            for p in ["Total reclaimed space:", "Total:"] where l.hasPrefix(p) {
                return parseSize(String(l.dropFirst(p.count)).trimmingCharacters(in: .whitespaces))
            }
        }
        return nil
    }

    static func isAnonymousVolume(_ name: String) -> Bool { name.count == 64 && name.allSatisfy { $0.isHexDigit } }

    static func items(df: DockerDF, unusedNetworks: Int, now: Date = Date(), stoppedDays: Int = stoppedDays) -> [FullItem] {
        let A = FullSection.ai, G = "Docker"
        var out: [FullItem] = []
        func cmd(_ args: [String]) -> FullRemoval { .command(tool: "docker", args: args, fallbackTrash: false) }

        let dangling = df.images.filter { $0.repository == "<none>" && $0.containers == 0 }
        if !dangling.isEmpty {
            out.append(FullItem(section: A, group: G, title: L("Sarkan imajlar (%@)", dangling.count), path: nil, bytes: dangling.reduce(0) { $0 + $1.uniqueSize },
                                explain: L("Etiketi kalmamış, hiçbir kapsayıcının kullanmadığı eski imaj katmanları (yeniden derlemelerden kalan). `docker image prune`."),
                                safety: .safe, removal: cmd(["image", "prune", "-f"]), id: "docker:dangling"))
        }
        let cutoff = now.addingTimeInterval(-Double(stoppedDays) * 86400)
        let stopped = df.containers.filter { ["exited", "created", "dead"].contains($0.state) && ($0.created ?? now) < cutoff }
        let small = stopped.filter { $0.size < bigContainerLayer }
        let big = stopped.filter { $0.size >= bigContainerLayer }
        if !small.isEmpty {
            out.append(FullItem(section: A, group: G, title: L("%@ günden eski durmuş kapsayıcılar (%@)", stoppedDays, small.count), path: nil,
                                bytes: small.reduce(0) { $0 + $1.size },
                                explain: L("Çalışmayan kapsayıcılar: %@. Birimleri silinmez; compose projeleri `up` ile yeniden oluşturur.", small.map { $0.name }.joined(separator: ", ")),
                                safety: .safe, removal: cmd(["rm"] + small.map { $0.id }), id: "docker:stopped"))
        }
        for c in big {
            out.append(FullItem(section: A, group: G, title: L("Durmuş kapsayıcı: %@", c.name), path: nil, bytes: c.size, lastUsed: c.created,
                                explain: L("Kapsayıcının içine (birim dışında) %@ yazılmış; içinde ihtiyacın olan veri olabilir. %@", CleanerRules.formatBytes(c.size), c.status),
                                safety: .caution, removal: cmd(["rm", c.id]), id: "docker:ctr:" + c.id))
        }
        if unusedNetworks > 0 {
            out.append(FullItem(section: A, group: G, title: L("Kullanılmayan ağlar (%@)", unusedNetworks), path: nil, bytes: 0,
                                explain: L("Hiçbir kapsayıcıya bağlı olmayan ağlar; yer kaplamaz, listeyi sadeleştirir. Compose gerektiğinde yeniden oluşturur."),
                                safety: .safe, removal: cmd(["network", "prune", "-f"]), id: "docker:networks"))
        }
        let cache = df.buildCache.filter { !$0.inUse }
        // Paylaşılan kayıtlar başka kayıtlarla ortak katman: Docker'ın "Reclaimable" hesabı gibi sayılmaz.
        let cacheBytes = cache.filter { !$0.shared }.reduce(0) { $0 + $1.size }
        if cacheBytes > 0 {
            out.append(FullItem(section: A, group: G, title: L("Derleme önbelleği (%@ kayıt)", cache.count), path: nil, bytes: cacheBytes,
                                lastUsed: cache.compactMap { $0.lastUsed }.max(),
                                explain: L("`docker build` sırasında biriken katmanlar; kullanımda olanlar kalır. Bir sonraki derleme biraz yavaşlar. `docker builder prune`."),
                                safety: .safe, removal: cmd(["builder", "prune", "-af"]), id: "docker:buildcache"))
        }
        let unused = df.images.filter { $0.repository != "<none>" && $0.containers == 0 }
        if !unused.isEmpty {
            let names = unused.prefix(8).map { "\($0.repository):\($0.tag)" }.joined(separator: ", ")
            out.append(FullItem(section: A, group: G, title: L("Kullanılmayan imajlar (%@)", unused.count), path: nil, bytes: unused.reduce(0) { $0 + $1.uniqueSize },
                                explain: L("Hiçbir kapsayıcının kullanmadığı etiketli imajlar (%@). Gerekirse yeniden çekilir/derlenir; çevrimdışıysan sorun olabilir. `docker image prune -a`.", names),
                                safety: .caution, removal: cmd(["image", "prune", "-af"]), id: "docker:unusedimages"))
        }
        let vols = df.volumes.filter { $0.links == 0 }
        if !vols.isEmpty {
            let named = vols.filter { !isAnonymousVolume($0.name) }
            let list = (named.map { "\($0.name) (\(CleanerRules.formatBytes($0.size)))" } + (vols.count > named.count ? [L("%@ adsız", vols.count - named.count)] : [])).joined(separator: ", ")
            out.append(FullItem(section: A, group: G, title: L("Kullanılmayan birimler (%@)", vols.count), path: nil, bytes: vols.reduce(0) { $0 + $1.size },
                                explain: L("Şu an hiçbir kapsayıcıya bağlı değil: %@. Veritabanı/yükleme verisi olabilir — buradan silinmez; emin olduklarını `docker volume rm <ad>` ile sil.", list),
                                safety: .suggest, removal: .none, id: "docker:volumes"))
        }
        for i in out.indices { out[i].area = .docker }
        return out
    }

    /// Kurulu motor ve sanal disk dosyası.
    static func detect(home: String, fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> (DockerEngine, String?) {
        let desktopRaw = home + "/Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw"
        let orbImg = home + "/Library/Group Containers/HUAQ24HBR6.dev.orbstack/data/data.img"
        let colima = home + "/.colima/_lima/_disks/colima/datadisk"
        if fileExists("/Applications/Docker.app") || fileExists(desktopRaw) { return (.desktop, fileExists(desktopRaw) ? desktopRaw : nil) }
        if fileExists("/Applications/OrbStack.app") || fileExists(orbImg) { return (.orbstack, fileExists(orbImg) ? orbImg : nil) }
        if fileExists(home + "/.colima") { return (.colima, fileExists(colima) ? colima : nil) }
        return (.none, nil)
    }

    /// Diskte gerçekten kapladığı alan (seyrek dosya: ayrılmış bloklar).
    static func allocatedBytes(_ path: String) -> Int64 {
        var st = stat()
        guard stat(path, &st) == 0 else { return 0 }
        return Int64(st.st_blocks) * 512
    }

    static func startCommand(_ e: DockerEngine) -> (String, [String])? {
        switch e {
        case .desktop: return ("/usr/bin/open", ["-g", "-a", "Docker"])
        case .orbstack: return ("orb", ["start"])
        case .colima: return ("colima", ["start"])
        case .none: return nil
        }
    }

    static func stopCommand(_ e: DockerEngine) -> (String, [String])? {
        switch e {
        case .desktop: return ("/usr/bin/osascript", ["-e", "quit app \"Docker Desktop\""])
        case .orbstack: return ("orb", ["stop"])
        case .colima: return ("colima", ["stop"])
        case .none: return nil
        }
    }

    static let shrinkNote = L("Not: Docker'ın sanal diski (Docker.raw) seyrek bir dosyadır; silinen alan diske Docker'ın arka plandaki TRIM işlemiyle birkaç dakika içinde geri döner. Dönmezse Docker'ı kapatıp açmak yeter; tamamen sıfırlamak için Docker Desktop › Troubleshoot › Clean / Purge data (her şeyi siler).")
}

// MARK: - Simülatörler

struct SimDevice: Equatable {
    var udid: String
    var name: String
    var platform: String
    var version: String
    var state: String
    var isAvailable: Bool
    var lastUsed: Date?
    var dataBytes: Int64
    var booted: Bool { state.lowercased() == "booted" }
}

struct SimRuntime: Equatable {
    var identifier: String
    var platform: String
    var version: String
    var bytes: Int64
    var deletable: Bool
    var lastUsed: Date?
}

enum SimulatorRules {
    static let idleDays = 30

    static func iso(_ s: String?) -> Date? {
        guard let s = s else { return nil }
        let f = ISO8601DateFormatter()
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: s)
    }

    /// "com.apple.CoreSimulator.SimRuntime.iOS-27-2" → ("iOS", "27.2")
    static func runtimeKey(_ key: String) -> (platform: String, version: String) {
        let last = key.components(separatedBy: ".").last ?? key
        var parts = last.components(separatedBy: "-")
        let plat = parts.isEmpty ? last : parts.removeFirst()
        return (plat == "xrOS" ? "visionOS" : plat, parts.joined(separator: "."))
    }

    static func platformName(_ platformIdentifier: String) -> String {
        let p = platformIdentifier.lowercased()
        if p.contains("iphone") { return "iOS" }
        if p.contains("watch") { return "watchOS" }
        if p.contains("appletv") { return "tvOS" }
        if p.contains("xr") || p.contains("vision") { return "visionOS" }
        return platformIdentifier.components(separatedBy: ".").last ?? platformIdentifier
    }

    /// `xcrun simctl list devices -j`
    static func parseDevices(_ data: Data) -> [SimDevice] {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let devs = o["devices"] as? [String: Any] else { return [] }
        var out: [SimDevice] = []
        for (key, v) in devs {
            let rk = runtimeKey(key)
            for d in (v as? [[String: Any]]) ?? [] {
                guard let udid = d["udid"] as? String else { continue }
                out.append(SimDevice(udid: udid, name: d["name"] as? String ?? udid, platform: rk.platform, version: rk.version,
                                     state: d["state"] as? String ?? "", isAvailable: d["isAvailable"] as? Bool ?? true,
                                     lastUsed: iso(d["lastUsedAt"] as? String ?? d["lastBootedAt"] as? String),
                                     dataBytes: (d["dataPathSize"] as? NSNumber)?.int64Value ?? 0))
            }
        }
        return out.sorted { $0.udid < $1.udid }
    }

    /// `xcrun simctl runtime list -j`
    static func parseRuntimes(_ data: Data) -> [SimRuntime] {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        var out: [SimRuntime] = []
        for (_, v) in o {
            guard let d = v as? [String: Any], let ident = d["identifier"] as? String else { continue }
            out.append(SimRuntime(identifier: ident, platform: platformName(d["platformIdentifier"] as? String ?? ""), version: d["version"] as? String ?? "",
                                  bytes: (d["sizeBytes"] as? NSNumber)?.int64Value ?? 0, deletable: (d["deletable"] as? Bool) ?? true,
                                  lastUsed: iso(d["lastUsedAt"] as? String)))
        }
        return out.sorted { $0.identifier < $1.identifier }
    }

    /// Her platformda tutulacak cihaz: açık olanlar + en son kullanılan kullanılabilir cihaz.
    static func keepers(_ devices: [SimDevice]) -> Set<String> {
        var keep = Set(devices.filter { $0.booted }.map { $0.udid })
        let byPlat = Dictionary(grouping: devices.filter { $0.isAvailable }, by: { $0.platform })
        for (_, list) in byPlat {
            if let best = list.max(by: { ($0.lastUsed ?? .distantPast, $0.dataBytes) < ($1.lastUsed ?? .distantPast, $1.dataBytes) }) { keep.insert(best.udid) }
        }
        return keep
    }

    static func items(devices: [SimDevice], runtimes: [SimRuntime], now: Date = Date(), idleDays: Int = idleDays) -> [FullItem] {
        let S = FullSection.ide, G = L("Simülatörler")
        var out: [FullItem] = []
        let xcrun = "/usr/bin/xcrun"
        let unavailable = devices.filter { !$0.isAvailable }
        if !unavailable.isEmpty {
            out.append(FullItem(section: S, group: G, title: L("Kullanılamayan simülatörler (%@)", unavailable.count), path: nil,
                                bytes: unavailable.reduce(0) { $0 + $1.dataBytes },
                                explain: L("Artık kurulu olmayan sürümlere ait simülatörler; Xcode'un kendi komutuyla silinir (`simctl delete unavailable`)."),
                                safety: .safe, removal: .command(tool: xcrun, args: ["simctl", "delete", "unavailable"], fallbackTrash: false), id: "sim:unavailable"))
        }
        let keep = keepers(devices)
        let cutoff = now.addingTimeInterval(-Double(idleDays) * 86400)
        for d in devices where d.isAvailable && !keep.contains(d.udid) {
            if d.booted { continue }
            guard (d.lastUsed ?? .distantPast) < cutoff else { continue }
            let when = d.lastUsed.map { L("son kullanım %@", CleanerRules.ageText($0, now: now)) } ?? L("hiç açılmamış")
            out.append(FullItem(section: S, group: G, title: L("%@ (%@ %@)", d.name, d.platform, d.version), path: nil, bytes: d.dataBytes, lastUsed: d.lastUsed,
                                explain: L("%@ gündür açılmamış simülatör; içindeki uygulamalar ve verileri silinir. Gerekirse Xcode'dan yeniden eklenir.", idleDays),
                                safety: .caution, removal: .command(tool: xcrun, args: ["simctl", "delete", d.udid], fallbackTrash: false), note: when, id: "sim:dev:" + d.udid))
        }
        for d in devices where d.booted {
            out.append(FullItem(section: S, group: G, title: L("Açık: %@ (%@ %@)", d.name, d.platform, d.version), path: nil, bytes: d.dataBytes, lastUsed: d.lastUsed,
                                explain: L("Çalışan simülatör silinmez ve sıfırlanmaz; silmek istersen önce kapat (Simulator › Device › Shut Down)."),
                                safety: .suggest, removal: .none, id: "sim:booted:" + d.udid))
        }
        let bootedVersions = Set(devices.filter { $0.booted }.map { $0.platform + " " + $0.version })
        for (plat, list) in Dictionary(grouping: runtimes, by: { $0.platform }) {
            let sorted = list.sorted { FullRules.lessThan(FullRules.versionNumbers($1.version), FullRules.versionNumbers($0.version)) }
            for (i, rt) in sorted.enumerated() {
                let newest = i == 0
                let inUse = bootedVersions.contains(plat + " " + rt.version) || bootedVersions.contains(plat + " " + rt.version.components(separatedBy: ".").prefix(2).joined(separator: "."))
                let removable = !newest && !inUse && rt.deletable
                out.append(FullItem(section: S, group: G, title: L("%@ %@ simülatör sürümü", plat, rt.version), path: nil, bytes: rt.bytes, lastUsed: rt.lastUsed,
                                    explain: newest ? L("Bu platformun en yeni simülatör sürümü; tutulur.")
                                                    : (inUse ? L("Açık bir simülatör bu sürümü kullanıyor; önce kapat.")
                                                             : L("Eski simülatör sürümü (yenisi kurulu). O sürümde test etmiyorsan kaldır; Xcode › Settings › Components'tan yeniden indirilir.")),
                                    safety: removable ? .caution : .suggest,
                                    removal: removable ? .command(tool: xcrun, args: ["simctl", "runtime", "delete", rt.identifier], fallbackTrash: false) : .none,
                                    id: "sim:rt:" + rt.identifier))
            }
        }
        for i in out.indices { out[i].area = .simulators }
        return out
    }
}

// MARK: - Yapay zekâ önbellekleri

enum AICacheRules {
    /// Yarım/geçici indirme dosyası mı (HF *.incomplete, Ollama *-partial, LM Studio *.part, kilitler)?
    static func isPartialDownload(_ name: String) -> Bool {
        let n = name.lowercased()
        return n.hasSuffix(".incomplete") || n.hasSuffix(".part") || n.hasSuffix(".partial") || n.hasSuffix(".download")
            || n.contains("-partial") || n.hasSuffix(".crdownload") || n.hasSuffix(".lock") || n.hasSuffix(".tmp")
    }

    /// Sürüm klasörlerinden güncel olan dışındakiler (ör. Codex app-server sürümleri). `current` biliniyorsa o tutulur; yoksa en yeni.
    static func staleVersions(_ names: [String], current: String?) -> [String] {
        guard names.count > 1 else { return [] }
        let keep = current.flatMap { c in names.contains(c) ? c : nil }
            ?? names.max { FullRules.lessThan(FullRules.versionNumbers($0), FullRules.versionNumbers($1)) }
        return names.filter { $0 != keep }.sorted()
    }

    static let modelIdleDays = 60
    static let logDays = 7
}
