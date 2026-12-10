import Foundation

// Tam disk taraması ("her şeyi bul") — saf modeller ve kurallar (yalnızca Foundation; testlerde derlenir).
// Tarama: FullScanner.swift · silme: FullScanExecutor.swift · arayüz: FullScanView.swift · CLI: `workstation clean --full`.

enum FullSafety: String, Codable, CaseIterable {
    case safe, caution, suggest

    var label: String {
        switch self {
        case .safe: return L("güvenli")
        case .caution: return L("dikkat")
        case .suggest: return L("sadece öneri")
        }
    }
    var rank: Int { self == .safe ? 0 : (self == .caution ? 1 : 2) }
}

enum FullSection: String, Codable, CaseIterable {
    case ide, packages, projects, versions, ai, apps, logs, documents, system, unknown

    var title: String {
        switch self {
        case .ide: return L("IDE ve editörler")
        case .packages: return L("Paket yöneticileri")
        case .projects: return L("Proje derleme çıktıları")
        case .versions: return L("Sürüm yöneticileri")
        case .ai: return L("Yapay zekâ araçları ve sanal makineler")
        case .apps: return L("Uygulama önbellekleri")
        case .logs: return L("Günlük dosyaları")
        case .documents: return L("Belgeler (PDF, Word, Pages…)")
        case .system: return L("Sistem ve kişisel dosyalar")
        case .unknown: return L("Büyük bilinmeyenler")
        }
    }

    var icon: String {
        switch self {
        case .ide: return "hammer"
        case .packages: return "shippingbox"
        case .projects: return "folder.badge.gearshape"
        case .versions: return "square.stack.3d.up"
        case .ai: return "sparkles"
        case .apps: return "app.dashed"
        case .logs: return "doc.text.magnifyingglass"
        case .documents: return "doc.richtext"
        case .system: return "internaldrive"
        case .unknown: return "questionmark.folder"
        }
    }
}

/// Nasıl kaldırılır.
enum FullRemoval: Codable, Equatable {
    /// Çöp Sepeti'ne taşı (geri alınabilir).
    case trash
    /// Aracın kendi komutu (araç adı ya da mutlak yol). `fallbackTrash`: araç yoksa yolu Çöp'e taşı.
    case command(tool: String, args: [String], fallbackTrash: Bool)
    /// Hugging Face deposu: yalnızca `keep` revizyonları kalır; diğer anlık görüntüler ve sahipsiz bloblar Çöp'e.
    case hfPrune(keep: [String])
    /// Yalnızca rapor (kaldırma yok).
    case none

    var isRemovable: Bool { self != .none }
}

enum FullItemAction: Codable, Equatable {
    case revealFinder
    case openApp(bundleID: String, name: String)
}

struct FullItem: Codable, Identifiable, Equatable {
    var id: String
    var section: FullSection
    var group: String
    var title: String
    var path: String?
    var bytes: Int64 = 0
    var lastUsed: Date?
    var explain: String
    var safety: FullSafety
    var removal: FullRemoval
    var note: String = ""
    var selected: Bool = false
    /// Birden çok yol (ör. eski eklenti sürümleri); boşsa `path`.
    var paths: [String] = []
    /// Başka bir öğenin parçası (ör. HF eski revizyonları ⊂ depo): toplamlara eklenmez.
    var nested = false
    /// Satırdaki ek düğme (Finder'da göster / uygulamayı aç).
    var action: FullItemAction? = nil
    /// "Güvenli temizlik" alanı (Docker / simülatörler / yapay zekâ); varsa öğe o kartta gösterilir.
    var area: SafeArea? = nil

    var removable: Bool { removal.isRemovable }
    var allPaths: [String] { paths.isEmpty ? (path.map { [$0] } ?? []) : paths }

    init(section: FullSection, group: String, title: String, path: String?, bytes: Int64, lastUsed: Date? = nil,
         explain: String, safety: FullSafety, removal: FullRemoval, note: String = "", id: String? = nil) {
        self.section = section
        self.group = group
        self.title = title
        self.path = path
        self.bytes = bytes
        self.lastUsed = lastUsed
        self.explain = explain
        self.safety = safety
        self.removal = removal
        self.note = note
        self.id = id ?? (section.rawValue + ":" + (path ?? group + "/" + title))
        self.selected = FullRules.preselect(safety: safety, removal: removal)
    }
}

struct FullItemResult: Codable, Equatable, Identifiable {
    enum Status: String, Codable { case trashed, command, skipped, failed }
    var id: String
    var title: String
    var status: Status
    var bytes: Int64
    var message: String
}

struct FullScanReport: Codable, Equatable {
    var format = 1
    var appVersion: String = ""
    var date: Date
    var host: String
    var osVersion: String
    var home: String
    var duration: TimeInterval = 0
    var cancelled = false
    var items: [FullItem] = []
    var denied: [String] = []
    var diskFree: Int64?
    var diskTotal: Int64?
    var purgeable: Int64?
    var snapshots: [String] = []
    var scannedFiles: Int = 0
    var scannedBytes: Int64 = 0
    var notes: [String] = []
    /// Tarama anındaki Tam Disk Erişimi yoklaması (eski raporlarda yok).
    var fullDiskAccess: FDAStatus?
    /// Docker motoru ve sanal disk durumu (Docker kartı için).
    var docker: DockerStatus?

    var reclaimable: Int64 { items.filter { $0.removable && !$0.nested }.reduce(0) { $0 + $1.bytes } }
    var selectedBytes: Int64 { FullRules.selectedBytes(items) }
    var selectedItems: [FullItem] { items.filter { $0.removable && $0.selected } }

    func items(in s: FullSection) -> [FullItem] { items.filter { $0.section == s && $0.area == nil }.sorted { $0.bytes > $1.bytes } }
    /// Güvenli temizlik alanının öğeleri: önce güvenliler, sonra büyükten küçüğe.
    func items(area a: SafeArea) -> [FullItem] {
        items.filter { $0.area == a }.sorted { ($0.safety.rank, -$0.bytes) < ($1.safety.rank, -$1.bytes) }
    }
    /// Alanda kaldırılabilir toplam (güvenli / dikkat) ve seçili toplam.
    func areaTotals(_ a: SafeArea) -> (safe: Int64, caution: Int64, suggest: Int64, selected: Int64) {
        let list = items.filter { $0.area == a && !$0.nested }
        func sum(_ f: (FullItem) -> Bool) -> Int64 { list.filter(f).reduce(0) { $0 + $1.bytes } }
        return (sum { $0.removable && $0.safety == .safe }, sum { $0.removable && $0.safety == .caution }, sum { $0.safety == .suggest },
                FullRules.selectedBytes(items.filter { $0.area == a }))
    }
    /// Bölümde kaldırılabilir toplam (rapor-only öğeler sayılmaz).
    func total(_ s: FullSection) -> Int64 { items.filter { $0.section == s && $0.area == nil && $0.removable && !$0.nested }.reduce(0) { $0 + $1.bytes } }
    /// Bölümde görülen toplam (rapor-only dahil).
    func seen(_ s: FullSection) -> Int64 { items.filter { $0.section == s && $0.area == nil && !$0.nested }.reduce(0) { $0 + $1.bytes } }
    /// En büyük kazançlar: kaldırılabilir öğeler, büyükten küçüğe.
    func topGains(_ n: Int) -> [FullItem] { Array(items.filter { $0.removable && $0.bytes > 0 }.sorted { $0.bytes > $1.bytes }.prefix(n)) }
    /// Tam Disk Erişimi gerekebilir mi (korunan bir klasöre erişilemedi)?
    var needsFullDiskAccess: Bool { FullDiskAccess.promptNeeded(status: fullDiskAccess ?? .unknown, denied: denied, home: home) }
    /// Erişilemeyenler: izinle açılacaklar / macOS korumalı (normal).
    var deniedSplit: (fixable: [String], normal: [String]) { FullDiskAccess.classify(denied, status: fullDiskAccess ?? .unknown, home: home) }
}

// MARK: - Kurallar (saf)

enum FullRules {
    /// Yalnızca "güvenli" ve kaldırılabilir öğeler önceden seçilir.
    static func preselect(safety: FullSafety, removal: FullRemoval) -> Bool { safety == .safe && removal.isRemovable }

    /// Seçili toplam: iç içe öğe, ebeveyni de seçiliyse iki kez sayılmaz.
    static func selectedBytes(_ items: [FullItem]) -> Int64 {
        let sel = items.filter { $0.removable && $0.selected }
        let parents = sel.filter { !$0.nested }.compactMap { $0.path }
        return sel.reduce(0) { acc, it in
            if it.nested, let p = it.path, parents.contains(where: { PathGuard.isPath(p, under: $0) && p != $0 }) { return acc }
            return acc + it.bytes
        }
    }

    static func pad(_ s: String, _ n: Int, right: Bool = false) -> String {
        let c = s.count
        guard c < n else { return s }
        let sp = String(repeating: " ", count: n - c)
        return right ? sp + s : s + sp
    }

    /// "IntelliJIdea2024.2" → ("IntelliJIdea", [2024, 2]); "AndroidStudio2024.1" → ("AndroidStudio", [2024, 1]).
    static func jetbrainsVersion(_ name: String) -> (product: String, version: [Int])? {
        let scalars = Array(name)
        guard let firstDigit = scalars.firstIndex(where: { $0.isNumber }), firstDigit > 0 else { return nil }
        let product = String(scalars[..<firstDigit])
        guard product.allSatisfy({ $0.isLetter }) else { return nil }
        let rest = String(scalars[firstDigit...])
        let parts = rest.split(separator: ".").map(String.init)
        guard parts.count >= 2, parts.count <= 3, parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isNumber } }),
              let year = Int(parts[0]), year >= 2015, year <= 2100 else { return nil }
        return (product, parts.compactMap { Int($0) })
    }

    /// Ürün başına en yeni sürüm dışındaki JetBrains klasörleri.
    static func olderJetBrains(_ names: [String]) -> Set<String> {
        var best: [String: [Int]] = [:]
        for n in names { if let v = jetbrainsVersion(n) { if best[v.product].map({ !lessThan($0, v.version) }) ?? false { continue }; best[v.product] = v.version } }
        var out = Set<String>()
        for n in names { if let v = jetbrainsVersion(n), let b = best[v.product], lessThan(v.version, b) { out.insert(n) } }
        return out
    }

    /// Sürüm metnindeki sayılar: "v18.20.4" → [18, 20, 4]; "temurin-21.0.2" → [21, 0, 2]; "3.11.9" → [3, 11, 9].
    static func versionNumbers(_ s: String) -> [Int] {
        var out: [Int] = []
        var cur = ""
        for ch in s {
            if ch.isNumber { cur.append(ch) } else { if !cur.isEmpty { out.append(Int(cur) ?? 0); cur = "" } }
        }
        if !cur.isEmpty { out.append(Int(cur) ?? 0) }
        return out
    }

    static func lessThan(_ a: [Int], _ b: [Int]) -> Bool {
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x < y }
        }
        return false
    }

    /// Eklenti klasörü "ms-python.python-2024.2.1-darwin-arm64" → ("ms-python.python", [2024, 2, 1]).
    static func extensionKey(_ name: String) -> (id: String, version: [Int])? {
        let parts = name.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        guard let vi = parts.indices.first(where: { $0 > 0 && (parts[$0].first?.isNumber ?? false) && parts[$0].contains(".") }) else { return nil }
        let id = parts[..<vi].joined(separator: "-")
        guard id.contains(".") else { return nil }
        return (id.lowercased(), versionNumbers(parts[vi]))
    }

    /// Aynı eklentinin en yeni sürümü dışındakiler.
    static func olderExtensions(_ names: [String]) -> Set<String> {
        var best: [String: [Int]] = [:]
        for n in names { if let k = extensionKey(n) { if let b = best[k.id], !lessThan(b, k.version) { continue }; best[k.id] = k.version } }
        var out = Set<String>()
        for n in names { if let k = extensionKey(n), let b = best[k.id], lessThan(k.version, b) { out.insert(n) } }
        return out
    }

    /// En yeni `keep` sürüm dışındakiler (ör. iOS DeviceSupport "17.4 (21E219)").
    static func olderThanNewest(_ names: [String], keep: Int) -> Set<String> {
        let sorted = names.sorted { lessThan(versionNumbers($1), versionNumbers($0)) }
        return Set(sorted.dropFirst(max(0, keep)))
    }

    // MARK: Sürüm başvuruları (.nvmrc, .python-version, .tool-versions …)

    /// Dosya adı → hangi araç(lar)ın sürümü.
    static func refTool(forFile name: String) -> String? {
        switch name {
        case ".nvmrc", ".node-version": return "node"
        case ".python-version": return "python"
        case ".ruby-version": return "ruby"
        case ".java-version": return "java"
        case ".go-version": return "go"
        case "rust-toolchain", "rust-toolchain.toml": return "rust"
        case ".tool-versions", ".sdkmanrc", ".mise.toml", "mise.toml": return "*"
        default: return nil
        }
    }

    static let refFileNames: Set<String> = [".nvmrc", ".node-version", ".python-version", ".ruby-version", ".java-version", ".go-version",
                                            "rust-toolchain", "rust-toolchain.toml", ".tool-versions", ".sdkmanrc", ".mise.toml", "mise.toml"]

    /// asdf/mise eklenti adı → araç.
    static func canonicalTool(_ s: String) -> String {
        switch s.lowercased() {
        case "nodejs", "node": return "node"
        case "golang", "go": return "go"
        case "python": return "python"
        case "ruby": return "ruby"
        case "java": return "java"
        case "rust": return "rust"
        default: return s.lowercased()
        }
    }

    /// Dosya içeriğinden (araç, sürüm) çiftleri.
    static func parseRefs(fileName: String, content: String) -> [(tool: String, version: String)] {
        guard let tool = refTool(forFile: fileName) else { return [] }
        var out: [(String, String)] = []
        let lines = content.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !$0.hasPrefix("#") }
        switch fileName {
        case ".tool-versions":
            for l in lines {
                let p = l.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
                guard p.count >= 2 else { continue }
                for v in p.dropFirst() { out.append((canonicalTool(p[0]), v)) }
            }
        case ".sdkmanrc":
            for l in lines { let p = l.split(separator: "=", maxSplits: 1).map { String($0).trimmingCharacters(in: .whitespaces) }; if p.count == 2 { out.append((canonicalTool(p[0]), p[1])) } }
        case ".mise.toml", "mise.toml":
            var inTools = false
            for l in lines {
                if l.hasPrefix("[") { inTools = l == "[tools]"; continue }
                guard inTools else { continue }
                let p = l.split(separator: "=", maxSplits: 1).map { String($0).trimmingCharacters(in: .whitespaces) }
                guard p.count == 2 else { continue }
                let v = p[1].trimmingCharacters(in: CharacterSet(charactersIn: "\"'[] "))
                for one in v.split(separator: ",") { out.append((canonicalTool(p[0].trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))), one.trimmingCharacters(in: CharacterSet(charactersIn: "\"' ")))) }
            }
        case "rust-toolchain.toml":
            for l in lines where l.hasPrefix("channel") {
                if let v = l.split(separator: "=", maxSplits: 1).last { out.append(("rust", v.trimmingCharacters(in: CharacterSet(charactersIn: "\"' ")))) }
            }
        default:
            if let first = lines.first { out.append((tool, first)) }
        }
        return out
    }

    /// Kurulu sürüm, başvuruyla eşleşiyor mu? Sayısal önek eşleşmesi ("18" ↔ 18.20.4; "3.11" ↔ 3.11.9);
    /// rust kanalları ("stable" ↔ "stable-aarch64-apple-darwin"). "system", "lts/*" gibi takma adlar eşleşmez.
    static func versionMatches(installed: String, ref: String) -> Bool {
        let r = ref.trimmingCharacters(in: .whitespaces).lowercased()
        let i = installed.lowercased()
        if r.isEmpty { return false }
        if i == r || i.hasPrefix(r + "-") { return true }
        let rn = versionNumbers(r), inn = versionNumbers(i)
        guard !rn.isEmpty, !inn.isEmpty, r.first?.isNumber == true || r.hasPrefix("v") || r.contains("-") else { return false }
        // "temurin-21" gibi dağıtım öneklerinde dağıtım adı da tutmalı.
        let rLetters = r.filter { $0.isLetter && $0 != "v" }
        if !rLetters.isEmpty && !i.contains(rLetters) { return false }
        guard rn.count <= inn.count else { return false }
        return Array(inn.prefix(rn.count)) == rn
    }

    struct VersionVerdict: Equatable {
        var safety: FullSafety
        var removable: Bool
        var note: String
    }

    /// Bir sürüm için karar: varsayılan/başvurulan → kaldırma önerilmez; kullanılmayan ve eski → "Bunu kullanmıyorsun, silebilirsin".
    static func versionVerdict(isDefault: Bool, referencedBy: [String], lastUsed: Date?, now: Date, idleDays: Int = 60) -> VersionVerdict {
        if isDefault { return VersionVerdict(safety: .suggest, removable: false, note: L("varsayılan / etkin sürüm")) }
        if let p = referencedBy.first {
            let more = referencedBy.count > 1 ? L(" (+%@ proje)", referencedBy.count - 1) : ""
            return VersionVerdict(safety: .suggest, removable: false, note: L("projede kullanılıyor: %@", p) + more)
        }
        if let d = lastUsed, now.timeIntervalSince(d) < Double(idleDays) * 86400 {
            return VersionVerdict(safety: .suggest, removable: true, note: L("Hiçbir projede görülmedi ama yakın zamanda kullanılmış (%@).", CleanerRules.ageText(d, now: now)))
        }
        return VersionVerdict(safety: .suggest, removable: true, note: L("Bunu kullanmıyorsun, silebilirsin."))
    }

    // MARK: Büyük bilinmeyenler

    /// Bilinen kuralların kapsamadığı en büyük klasörler. `dirs`: klasör → bayt (ev klasörü altında),
    /// `covered`: kurallarca raporlanan yollar → bayt. Ebeveynin baytlarının ≥ %60'ını tek bir çocuk taşıyorsa çocuk gösterilir.
    static func bigUnknowns(dirs: [String: Int64], covered: [String: Int64], home: String, minBytes: Int64, limit: Int = 25, neverEmit: Set<String> = []) -> [(path: String, bytes: Int64)] {
        let h = PathGuard.normalize(home)
        // İç içe kapsananlardan yalnızca en üsttekiler sayılır.
        let coveredTop = covered.keys.sorted().reduce(into: [String]()) { acc, p in
            if let last = acc.last, PathGuard.isPath(p, under: last) { return }
            acc.append(p)
        }
        let coveredSet = Set(coveredTop)
        func coveredBytes(under dir: String) -> Int64 {
            // coveredTop sıralı: dir ile başlayanları topla.
            var sum: Int64 = 0
            var lo = 0, hi = coveredTop.count
            while lo < hi { let m = (lo + hi) / 2; if coveredTop[m] < dir { lo = m + 1 } else { hi = m } }
            var i = lo
            while i < coveredTop.count, coveredTop[i].hasPrefix(dir) {
                if PathGuard.isPath(coveredTop[i], under: dir) { sum += covered[coveredTop[i]] ?? 0 }
                i += 1
            }
            return sum
        }
        func isInsideCovered(_ dir: String) -> Bool {
            var p = dir
            while p.count > h.count {
                if coveredSet.contains(p) { return true }
                p = (p as NSString).deletingLastPathComponent
            }
            return false
        }
        var uncovered: [String: Int64] = [:]
        var children: [String: [String]] = [:]
        for (d, b) in dirs where d != h && PathGuard.isPath(d, under: h) {
            if isInsideCovered(d) { continue }
            let u = b - coveredBytes(under: d)
            guard u >= minBytes else { continue }
            uncovered[d] = u
        }
        for d in uncovered.keys {
            let parent = (d as NSString).deletingLastPathComponent
            if uncovered[parent] != nil { children[parent, default: []].append(d) }
        }
        var out: [(String, Int64)] = []
        func emit(_ d: String) {
            let u = uncovered[d] ?? 0
            if let kids = children[d], let big = kids.max(by: { (uncovered[$0] ?? 0) < (uncovered[$1] ?? 0) }),
               Double(uncovered[big] ?? 0) >= 0.6 * Double(u) {
                for k in kids.sorted(by: { (uncovered[$0] ?? 0) > (uncovered[$1] ?? 0) }) { emit(k) }
            } else if neverEmit.contains(d) {
                for k in (children[d] ?? []).sorted(by: { (uncovered[$0] ?? 0) > (uncovered[$1] ?? 0) }) { emit(k) }
            } else {
                out.append((d, u))
            }
        }
        let roots = uncovered.keys.filter { uncovered[($0 as NSString).deletingLastPathComponent] == nil }
        for r in roots { emit(r) }
        return Array(out.sorted { $0.1 > $1.1 }.prefix(limit)).map { (path: $0.0, bytes: $0.1) }
    }

    /// macOS gizlilik (TCC) korumalı klasörler: erişilemezse Tam Disk Erişimi önerilir.
    /// macOS hizmetlerinin kendi yönettiği önbellekler (~/Library/Caches altında): buradan silinmez.
    static let systemDaemonCacheNames: Set<String> = ["CloudKit", "GeoServices", "FamilyCircle", "PassKit", "Metadata", "MobileAsset",
                                                      "AMSDataMigratorTool", "SpeechModelCache", "TemporaryItems"]
    static func isSystemDaemonCache(_ bundle: String) -> Bool {
        bundle.hasPrefix("com.apple.") || systemDaemonCacheNames.contains(bundle)
    }

    static func isTCCProtected(_ path: String, home: String) -> Bool {
        let rel = PathGuard.display(path, home: home)
        let prefixes = ["~/Library/Mail", "~/Library/Messages", "~/Library/Safari", "~/Library/Containers", "~/Library/Group Containers",
                        "~/Library/Application Support/MobileSync", "~/Library/Application Support/com.apple.TCC", "~/Library/Cookies",
                        "~/Library/Metadata", "~/Library/Suggestions", "~/Library/HomeKit", "~/Library/IdentityServices",
                        "~/Library/Calendars", "~/Library/Reminders", "~/Library/Photos", "~/Library/Biome", "~/Library/Daemon Containers",
                        "~/Desktop", "~/Documents", "~/Downloads", "~/Pictures", "~/Movies", "~/Music"]
        return prefixes.contains { rel == $0 || rel.hasPrefix($0 + "/") }
    }

    // MARK: Rapor

    static func render(_ r: FullScanReport, verbose: Bool = false, now: Date = Date()) -> String {
        var out: [String] = []
        let fb = CleanerRules.formatBytes
        out.append(L("Workstation tam disk taraması — %@ (%@, macOS %@)", r.host, r.date.formatted(date: .abbreviated, time: .shortened), r.osVersion))
        if let f = r.diskFree, let t = r.diskTotal { out.append(L("Disk: %@ boş / %@", fb(f), fb(t)) + (r.purgeable.map { $0 > 0 ? L(" · temizlenebilir (purgeable) ≈ %@", fb($0)) : "" } ?? "")) }
        out.append(L("Taranan: %@ dosya, %@ · %@ sn", r.scannedFiles, fb(r.scannedBytes), Int(r.duration)) + (r.cancelled ? L(" (durduruldu)") : ""))
        out.append(L("Kaldırılabilir toplam: %@ · önceden seçili (güvenli): %@", fb(r.reclaimable), fb(r.selectedBytes)))
        if let fda = r.fullDiskAccess { out.append(FullDiskAccess.statusLine(fda)) }
        if !r.denied.isEmpty {
            let sp = r.deniedSplit
            if !sp.fixable.isEmpty { out.append(L("⚠ %@ klasöre erişilemedi.", sp.fixable.count) + (r.needsFullDiskAccess ? L(" Tam Disk Erişimi ver: Sistem Ayarları › Gizlilik ve Güvenlik › Tam Disk Erişimi (Terminal ya da Workstation).") : "")) }
            if !sp.normal.isEmpty { out.append(L("%@ klasör macOS korumalı (normal; Tam Disk Erişimi ile de açılmaz).", sp.normal.count)) }
        }
        for n in r.notes { out.append("• " + n) }
        out.append("")
        out.append(L("Bölüm toplamları (kaldırılabilir / görülen):"))
        for s in FullSection.allCases where r.seen(s) > 0 {
            out.append("  " + pad(s.title, 42) + pad(fb(r.total(s)), 10, right: true) + "  / " + fb(r.seen(s)))
        }
        out.append("")
        out.append(L("En büyük kazanç:"))
        for (i, it) in r.topGains(20).enumerated() {
            out.append("  " + pad("\(i + 1).", 4, right: true) + " " + pad(fb(it.bytes), 9, right: true) + "  [" + it.safety.label + "]  " + it.group + ": " + (it.path.map { PathGuard.display($0, home: r.home) } ?? it.title))
        }
        for s in FullSection.allCases {
            let list = r.items(in: s)
            guard !list.isEmpty else { continue }
            out.append("")
            out.append("▸ \(s.title) — \(fb(r.total(s)))")
            let shown = verbose ? list : list.filter { $0.bytes >= 1_000_000 || !$0.removable }
            for it in shown.prefix(verbose ? 10_000 : 60) {
                var line = "  \(it.removable ? (it.selected ? "✓" : "○") : "·") \(fb(it.bytes))  [\(it.safety.label)]  \(it.group): \(it.title)"
                if let d = it.lastUsed { line += "  · " + L("son: %@", CleanerRules.ageText(d, now: now)) }
                out.append(line)
                if let p = it.path { out.append("      \(PathGuard.display(p, home: r.home))") }
                out.append("      \(it.explain)" + (it.note.isEmpty ? "" : " — \(it.note)"))
            }
            if shown.count > 60 && !verbose { out.append(L("  … ve %@ öğe daha (--verbose)", shown.count - 60)) }
        }
        out.append("")
        out.append(L("İşaretler: ✓ önceden seçili (güvenli) · ○ elle seçilebilir · · yalnızca rapor"))
        return out.joined(separator: "\n")
    }

    static func json(_ r: FullScanReport) -> Data {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return (try? enc.encode(r)) ?? Data("{}".utf8)
    }
}

// MARK: - Günlük ve belge dosyaları

/// Tek bir dosyanın sınıfı (ad/uzantı ya da Finder türüne göre).
enum FileClass: Equatable {
    case log
    case document(String)   // grup adı: PDF, Word, Pages …
}

extension FullRules {
    static let logNameKey = "logics"
    /// Belgeler bu boyuttan küçükse listelenmez ("logics" adı taşıyanlar hariç).
    static let documentMinBytes: Int64 = 2_000_000
    /// Uygulama günlük klasörü dışındaki tek günlük dosyaları bu boyuttan küçükse listelenmez.
    static let looseLogMinBytes: Int64 = 1_000_000
    /// Son 24 saatte yazılan günlük "etkin" sayılır (güvenli değil, dikkat).
    static let activeLogSeconds: TimeInterval = 86_400
    /// Son 180 günde açılan belge "dikkat"; daha eskiyse "sadece öneri". Belgeler asla önceden seçilmez.
    static let recentDocumentDays: Double = 180

    static func documentGroup(ext: String) -> String? {
        switch ext {
        case "pdf": return "PDF"
        case "doc", "docx", "dot", "dotx", "docm": return "Word"
        case "pages": return "Pages"
        case "key": return "Keynote"
        case "numbers": return "Numbers"
        case "rtf", "rtfd": return "RTF"
        case "xls", "xlsx", "xlsm": return "Excel"
        case "ppt", "pptx": return "PowerPoint"
        case "odt", "ods", "odp": return "OpenDocument"
        case "epub": return "EPUB"
        default: return nil
        }
    }

    /// `.log`, `.log.1`, `.log.gz`, `x.log.2024-01-01` …
    static func isLogName(_ name: String) -> Bool {
        let n = name.lowercased()
        if n.hasSuffix(".log") { return true }
        guard let r = n.range(of: ".log.") else { return false }
        let tail = n[r.upperBound...]
        return !tail.isEmpty && tail.count <= 12 && tail.allSatisfy { $0.isNumber || $0 == "." || $0 == "-" || "gzbxz".contains($0) }
    }

    /// Ad/uzantıdan sınıf; `kind` (Finder türü, macOS'ta) bilinmeyen uzantılar için kullanılır.
    static func classify(name: String, kind: String? = nil) -> FileClass? {
        if isLogName(name) { return .log }
        if mentionsLogics(name) { return .document("\"logics\"") }
        let ext = (name as NSString).pathExtension.lowercased()
        if let g = documentGroup(ext: ext) { return .document(g) }
        if let k = kind?.lowercased() {
            if k == "log file" || k == "günlük dosyası" || k == "log dosyası" { return .log }
            if k.contains("pdf") { return .document("PDF") }
            if k == "document" || k == "belge" || k.hasSuffix(" document") || k.hasSuffix(" belgesi") { return .document(L("Diğer belgeler")) }
        }
        return nil
    }

    static func mentionsLogics(_ name: String) -> Bool { name.lowercased().contains(logNameKey) }

    /// Finder türü yalnızca "Document" olan (uzantısı bilinmeyen) dosyalar çok gürültülü: geliştirici verisi (graph.db,
    /// dSYM, .bundle …) da "Document" görünür. Bunlar yalnızca kişisel klasörlerde ve gizli klasör dışında sayılır.
    static let personalFolders = ["Documents", "Desktop", "Downloads"]
    static let developerDataExtensions: Set<String> = ["db", "sqlite", "sqlite3", "json", "bundle", "pack", "idx", "lock", "bin", "dat",
                                                       "cache", "map", "wasm", "o", "a", "dylib", "so", "jar", "class", "pyc"]
    static func kindCheckAllowed(path: String, home: String) -> Bool {
        guard personalFolders.contains(where: { path.hasPrefix(home + "/" + $0 + "/") }) else { return false }
        let rel = path.dropFirst(home.count + 1)
        if rel.split(separator: "/").contains(where: { $0.hasPrefix(".") || $0.hasSuffix(".dSYM") || $0.hasSuffix(".xcarchive") || $0.hasSuffix(".app") }) { return false }
        return !developerDataExtensions.contains((path as NSString).pathExtension.lowercased())
    }

    /// Veritabanı/önbellek içi dosyalar (LevelDB .log, GPUCache data_N…) belge ya da günlük sayılmaz.
    static func isDataStorePath(_ path: String) -> Bool {
        let comps = path.lowercased().split(separator: "/").dropLast()
        return comps.contains { c in
            c.hasSuffix(".leveldb") || c.hasSuffix(".indexeddb") || c == "leveldb" || c == "indexeddb" || c.contains("cache")
                || c == "local storage" || c == "session storage" || c == "databases" || c == "node_modules"
        }
    }

    /// Günlük bir uygulama/sistem günlük klasöründe mi? (~/Library/Logs, kapsayıcı Logs, ~/Library/… altında logs klasörü)
    static func isAppLogLocation(_ path: String, home: String) -> Bool {
        let lib = home + "/Library/"
        guard path.hasPrefix(lib) else { return false }
        let rel = path.dropFirst(lib.count)
        if rel.hasPrefix("Logs/") { return true }
        let comps = rel.split(separator: "/").dropLast().map { $0.lowercased() }
        return comps.contains("logs") || comps.contains("log")
    }

    /// Kendi günlüklerimiz ve kilitli/etkin olanlar asla "güvenli" sayılmaz.
    static func logSafety(path: String, home: String, modified: Date?, now: Date) -> FullSafety {
        let name = (path as NSString).lastPathComponent
        if name.hasPrefix("Workstation") || path.contains("/Logs/Workstation") { return .caution }
        if let m = modified, now.timeIntervalSince(m) < activeLogSeconds { return .caution }
        return isAppLogLocation(path, home: home) ? .safe : .caution
    }

    static func documentSafety(lastOpened: Date?, now: Date) -> FullSafety {
        guard let d = lastOpened else { return .suggest }
        return now.timeIntervalSince(d) / 86_400 < recentDocumentDays ? .caution : .suggest
    }
}
