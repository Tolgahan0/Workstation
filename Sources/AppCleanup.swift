import Foundation
#if canImport(CoreServices)
import CoreServices
#endif

// Uzun süredir açılmayan uygulamalar + Uygulama Kaldırıcı (çekirdek; AppKit yok, testlerde de derlenir).
// Kurallar: hiçbir şey kendiliğinden silinmez; kaldırma yalnızca açık onaydan sonra ve Çöp Sepeti'ne taşıyarak yapılır.

// MARK: - Spotlight yardımcıları

enum SpotlightDates {
    /// Spotlight'ın "son açılma" tarihi (kMDItemLastUsedDate). Yoksa nil.
    static func lastUsed(_ path: String) -> Date? { attribute(path, "kMDItemLastUsedDate") }
    /// Dosyanın bu Mac'e eklendiği tarih (kMDItemDateAdded).
    static func dateAdded(_ path: String) -> Date? { attribute(path, "kMDItemDateAdded") }

    private static func attribute(_ path: String, _ name: String) -> Date? {
        #if canImport(CoreServices) && os(macOS)
        guard let item = MDItemCreate(kCFAllocatorDefault, path as CFString) else { return nil }
        return MDItemCopyAttribute(item, name as CFString) as? Date
        #else
        return nil
        #endif
    }
}

// MARK: - Uygulama kaydı

struct AppRecord: Codable, Identifiable, Equatable {
    var path: String
    var name: String
    var bundleID: String
    var version: String = ""
    var lastUsed: Date?
    var added: Date?
    var modified: Date?
    var bytes: Int64 = 0
    var id: String { path }

    /// Hiç açılmadıysa eklenme/değişiklik tarihi kullanılır.
    var referenceDate: Date? { lastUsed ?? added ?? modified }
    var neverOpened: Bool { lastUsed == nil }

    /// Bundle'dan okunan adlar (dosya adı, CFBundleName, CFBundleDisplayName) — eşleştirmede kullanılır.
    var altNames: [String] = []
}

enum UnusedAppRules {
    /// Önerilen eşik aralığı (gün).
    static let minDays = 30
    static let maxDays = 730
    static let defaultDays = 120
    static let defaultsKey = "unusedAppsDays"

    static func clampDays(_ d: Int) -> Int { min(maxDays, max(minDays, d)) }

    /// Apple'ın kendi uygulamaları (listelenmez, kaldırılamaz).
    static func isApple(bundleID: String, path: String) -> Bool {
        bundleID.hasPrefix("com.apple.") || path.hasPrefix("/System/")
    }

    /// Kaldırılması asla önerilmeyen/izin verilmeyen uygulamalar.
    static func isProtected(bundleID: String, path: String) -> Bool {
        isApple(bundleID: bundleID, path: path) || bundleID == "com.tolgahanayaz.workstationmode" || bundleID.isEmpty
    }

    static func isUnused(_ a: AppRecord, days: Int, now: Date = Date()) -> Bool {
        guard let ref = a.referenceDate else { return false }
        return now.timeIntervalSince(ref) > Double(days) * 86400
    }
}

enum AppInventory {
    static func defaultRoots(home: String) -> [String] { ["/Applications", home + "/Applications"] }

    /// `.app` paketlerini bulur (kök + bir alt klasör: /Applications/Setapp/… gibi). Apple uygulamaları dahil değil.
    static func appPaths(roots: [String]) -> [String] {
        let fm = FileManager.default
        var out: [String] = []
        for root in roots {
            guard let kids = try? fm.contentsOfDirectory(atPath: root) else { continue }
            for k in kids.sorted() where !k.hasPrefix(".") {
                let p = root + "/" + k
                if k.hasSuffix(".app") { out.append(p); continue }
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: p, isDirectory: &isDir), isDir.boolValue else { continue }
                if let sub = try? fm.contentsOfDirectory(atPath: p) {
                    for s in sub.sorted() where s.hasSuffix(".app") { out.append(p + "/" + s) }
                }
            }
        }
        return out
    }

    /// Info.plist'ten kayıt oluşturur (boyut ölçülmez).
    static func record(_ path: String) -> AppRecord? {
        let plist = path + "/Contents/Info.plist"
        guard let d = NSDictionary(contentsOfFile: plist) as? [String: Any] else { return nil }
        let bid = (d["CFBundleIdentifier"] as? String) ?? ""
        let file = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        let display = (d["CFBundleDisplayName"] as? String) ?? ""
        let bname = (d["CFBundleName"] as? String) ?? ""
        var names: [String] = []
        for n in [file, display, bname] where !n.isEmpty && !names.contains(where: { $0.caseInsensitiveCompare(n) == .orderedSame }) {
            names.append(n)
        }
        let attrs = try? FileManager.default.attributesOfItem(atPath: path)
        return AppRecord(path: path, name: file, bundleID: bid,
                         version: (d["CFBundleShortVersionString"] as? String) ?? "",
                         lastUsed: SpotlightDates.lastUsed(path), added: SpotlightDates.dateAdded(path),
                         modified: attrs?[.modificationDate] as? Date, altNames: names)
    }

    /// Uzun süredir açılmayan, Apple'a ait olmayan ve şu an çalışmayan uygulamalar (büyükten küçüğe).
    static func unused(days: Int, running: Set<String>, roots: [String], now: Date = Date(),
                       cancel: CancelToken? = nil) -> [AppRecord] {
        var out: [AppRecord] = []
        for p in appPaths(roots: roots) {
            if cancel?.isCancelled == true { break }
            guard var r = record(p) else { continue }
            if UnusedAppRules.isProtected(bundleID: r.bundleID, path: p) { continue }
            if running.contains(r.bundleID) { continue }
            guard UnusedAppRules.isUnused(r, days: days, now: now) else { continue }
            r.bytes = DiskUsage.measure(p, cancel: cancel).bytes
            out.append(r)
        }
        return out.sorted { $0.bytes > $1.bytes }
    }

    /// Kurulu tüm (Apple dışı) uygulamaların paket kimlikleri — kalıntı eşleştirmede "başka uygulamanın" ayrımı için.
    static func installedBundleIDs(roots: [String]) -> Set<String> {
        Set(appPaths(roots: roots).compactMap { p in
            (NSDictionary(contentsOfFile: p + "/Contents/Info.plist")?["CFBundleIdentifier"] as? String)
        })
    }
}

// MARK: - Kalıntı eşleştirme

/// Bir uygulamanın kalıntılarının arandığı yerler (Library köküne göre).
enum LeftoverLocation: String, CaseIterable, Codable {
    case applicationSupport = "Application Support"
    case caches = "Caches"
    case preferences = "Preferences"
    case preferencesByHost = "Preferences/ByHost"
    case containers = "Containers"
    case groupContainers = "Group Containers"
    case savedState = "Saved Application State"
    case logs = "Logs"
    case httpStorages = "HTTPStorages"
    case webKit = "WebKit"
    case cookies = "Cookies"
    case launchAgents = "LaunchAgents"
    case launchDaemons = "LaunchDaemons"
    case privilegedHelpers = "PrivilegedHelperTools"
    case applicationScripts = "Application Scripts"

    /// Klasör adı uygulama adıyla da eşleşebilir mi (yalnızca tam ad)?
    var allowsNameMatch: Bool {
        switch self {
        case .applicationSupport, .caches, .logs: return true
        default: return false
        }
    }

    /// Bu yer kullanıcı Library'sinde mi, sistem Library'sinde mi var?
    var inUserLibrary: Bool { self != .launchDaemons && self != .privilegedHelpers }
    var inSystemLibrary: Bool {
        switch self {
        case .applicationSupport, .caches, .preferences, .logs, .launchAgents, .launchDaemons, .privilegedHelpers: return true
        default: return false
        }
    }
}

enum LeftoverMatcher {
    /// Birden çok uygulamanın paylaştığı üretici/genel klasör adları: ad eşleşmesi asla yapılmaz.
    static let sharedNames: Set<String> = [
        "google", "microsoft", "adobe", "jetbrains", "apple", "mozilla", "oracle", "steam", "valve", "electron",
        "crashpad", "sentry", "squirrel", "sparkle", "com.crashlytics", "logs", "cache", "caches", "tmp", "temp",
        "data", "default", "updater", "helper", "plugins", "app", "application", "utilities", "setapp", "code",
        "chrome", "chromium", "zoom", "node", "python", "java", "unity", "epic", "autodesk", "github", "cloudkit",
    ]

    /// Üretici klasörü içinde bile ürüne özel sayılmayan ortak alt klasörler.
    static let genericProducts: Set<String> = ["updater", "update", "helper", "crashpad", "crash reports", "data", "cache",
                                               "caches", "logs", "shared", "common", "plugins", "settings"]

    /// Ad eşleşmesi için uygun mu (çok kısa veya genel adlar dışarıda)?
    static func usableName(_ n: String) -> Bool {
        let t = n.trimmingCharacters(in: .whitespaces)
        return t.count >= 4 && !sharedNames.contains(t.lowercased())
    }

    /// `stem`, bizim kimliğimizden daha özel başka bir kurulu uygulamanın kimliğine mi ait?
    /// (ör. com.foo.App kaldırılırken com.foo.App.Pro'nun dosyaları eşleşmesin.)
    static func belongsToOther(_ stem: String, bundleID: String, others: Set<String>) -> Bool {
        for o in others where o != bundleID && o.count > bundleID.count && o.hasPrefix(bundleID + ".") {
            if stem == o || stem.hasPrefix(o + ".") { return true }
        }
        return false
    }

    /// `entry` (klasördeki öğenin adı) bu uygulamaya mı ait? Muhafazakâr: tam kimlik ya da tam ad.
    /// Tam eşleşme büyük/küçük harf duyarsız; kimliğin uzantıları (com.foo.App.helper gibi) yalnızca harfi harfine
    /// aynı önekle kabul edilir (com.google.Chrome kaldırılırken com.google.chrome.for.testing eşleşmez).
    static func matches(_ entry: String, at loc: LeftoverLocation, bundleID: String, names: [String],
                        others: Set<String> = []) -> Bool {
        guard !bundleID.isEmpty, !entry.hasPrefix(".") else { return false }
        let bid = bundleID.lowercased()
        let e = entry.lowercased()
        // Uzantıyı ayıkla (.plist, .savedState, .binarycookies).
        var stem = entry
        for ext in [".plist", ".savedState", ".binarycookies"] where stem.lowercased().hasSuffix(ext.lowercased()) {
            stem = String(stem.dropLast(ext.count))
            break
        }
        if belongsToOther(stem, bundleID: bundleID, others: others) { return false }
        let exact = stem.lowercased() == bid
        let extended = stem.hasPrefix(bundleID + ".") // harf duyarlı
        switch loc {
        case .preferences, .launchAgents, .launchDaemons:
            guard e.hasSuffix(".plist") else { return false }
            return exact || extended
        case .preferencesByHost:
            // com.foo.App.<donanım kimliği>.plist
            guard e.hasSuffix(".plist") else { return false }
            return extended
        case .savedState:
            return e == bid + ".savedstate"
        case .cookies:
            return e == bid + ".binarycookies"
        case .httpStorages:
            return e == bid || e == bid + ".binarycookies"
        case .webKit, .applicationScripts:
            return e == bid
        case .containers, .privilegedHelpers:
            return exact || extended
        case .groupContainers:
            // TEAMID.com.foo.App, group.com.foo.App
            if e == bid || e == "group." + bid { return true }
            // TEAMID.com.foo.App ya da TEAMID.com.foo.App.Helper (TEAMID noktasız tek parça)
            guard let dot = entry.firstIndex(of: ".") else { return false }
            let rest = String(entry[entry.index(after: dot)...])
            return rest.lowercased() == bid || rest.hasPrefix(bundleID + ".")
        case .applicationSupport, .caches, .logs:
            if exact || extended { return true }
            guard loc.allowsNameMatch else { return false }
            return names.contains { usableName($0) && $0.lowercased() == e }
        }
    }

    /// "Üretici Ürün" biçimli adlar için üretici klasörünün içindeki ürüne özel alt klasör (ör. Google Chrome →
    /// Application Support/Google/Chrome). Üretici klasörünün kendisi asla seçilmez.
    static func vendorSubpaths(names: [String]) -> [(vendor: String, product: String)] {
        var out: [(String, String)] = []
        for n in names {
            let parts = n.split(separator: " ", maxSplits: 1).map(String.init)
            guard parts.count == 2, parts[0].count >= 3, parts[1].count >= 3, !genericProducts.contains(parts[1].lowercased()) else { continue }
            if !out.contains(where: { $0.0 == parts[0] && $0.1 == parts[1] }) { out.append((parts[0], parts[1])) }
        }
        return out
    }
}

struct LeftoverItem: Codable, Identifiable, Equatable {
    var path: String
    var kind: String          // "app" ya da LeftoverLocation.rawValue
    var bytes: Int64 = 0
    var system: Bool = false  // /Library altında (yönetici izni gerekebilir)
    var selected: Bool = true
    /// Klasör okunamadı (macOS uygulama verisi koruması); boyut bilinmiyor.
    var unreadable: Bool = false
    var id: String { path }

    static func make(_ p: String, kind: String, system: Bool, cancel: CancelToken?) -> LeftoverItem {
        var isDir: ObjCBool = false
        let fm = FileManager.default
        let dir = fm.fileExists(atPath: p, isDirectory: &isDir) && isDir.boolValue
        let unreadable = dir && (try? fm.contentsOfDirectory(atPath: p)) == nil
        return LeftoverItem(path: p, kind: kind, bytes: DiskUsage.measure(p, cancel: cancel).bytes, system: system, unreadable: unreadable)
    }
}

enum AppUninstaller {
    /// Uygulama paketi + kalıntılar. Paket ilk sırada.
    static func plan(for app: AppRecord, home: String, systemLibrary: String = "/Library",
                     others: Set<String> = [], cancel: CancelToken? = nil) -> [LeftoverItem] {
        let fm = FileManager.default
        // Paketi zaten silinmiş uygulama (yalnızca kalıntılar): yol boş.
        var out: [LeftoverItem] = app.path.isEmpty ? [] : [LeftoverItem(path: app.path, kind: "app", bytes: DiskUsage.measure(app.path, cancel: cancel).bytes)]
        let names = app.altNames.isEmpty ? [app.name] : app.altNames
        var seen = Set([app.path])
        for (lib, system) in [(home + "/Library", false), (systemLibrary, true)] {
            for loc in LeftoverLocation.allCases where system ? loc.inSystemLibrary : loc.inUserLibrary {
                let dir = lib + "/" + loc.rawValue
                guard let kids = try? fm.contentsOfDirectory(atPath: dir) else { continue }
                for k in kids.sorted() where LeftoverMatcher.matches(k, at: loc, bundleID: app.bundleID, names: names, others: others) {
                    let p = dir + "/" + k
                    guard !seen.contains(p) else { continue }
                    seen.insert(p)
                    out.append(LeftoverItem.make(p, kind: loc.rawValue, system: system, cancel: cancel))
                }
                if loc.allowsNameMatch {
                    for (v, prod) in LeftoverMatcher.vendorSubpaths(names: names) {
                        guard let vdir = kids.first(where: { $0.caseInsensitiveCompare(v) == .orderedSame }),
                              let sub = (try? fm.contentsOfDirectory(atPath: dir + "/" + vdir))?.first(where: { $0.caseInsensitiveCompare(prod) == .orderedSame })
                        else { continue }
                        let p = dir + "/" + vdir + "/" + sub
                        guard !seen.contains(p) else { continue }
                        seen.insert(p)
                        out.append(LeftoverItem.make(p, kind: loc.rawValue, system: system, cancel: cancel))
                    }
                }
            }
        }
        return out
    }

    /// Güvenlik: yalnızca uygulama paketi ya da bilinen Library alt klasörlerindeki öğeler taşınabilir.
    static func isAllowedTarget(_ path: String, app: AppRecord, home: String, systemLibrary: String = "/Library") -> Bool {
        let p = PathGuard.normalize(path)
        if !app.path.isEmpty, p == PathGuard.normalize(app.path) { return p.hasSuffix(".app") }
        for lib in [home + "/Library", systemLibrary] {
            for loc in LeftoverLocation.allCases {
                let dir = PathGuard.normalize(lib + "/" + loc.rawValue)
                if (p as NSString).deletingLastPathComponent == dir { return true }
                if loc.allowsNameMatch, ((p as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent == dir { return true }
            }
        }
        return false
    }

    struct Result: Equatable {
        var trashed: [String] = []
        var failed: [String: String] = [:]
        var bytes: Int64 = 0
    }

    /// Seçili öğeleri Çöp Sepeti'ne taşır. `adminFallback`: izin hatası verenleri yönetici yetkisiyle taşır
    /// (başarısızlar için yol → hata döndürür).
    static func trash(_ items: [LeftoverItem], app: AppRecord, home: String, systemLibrary: String = "/Library",
                      adminFallback: (([String]) -> [String: String])? = nil,
                      mover: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) -> Result {
        var res = Result()
        var needAdmin: [LeftoverItem] = []
        for i in items where i.selected {
            guard isAllowedTarget(i.path, app: app, home: home, systemLibrary: systemLibrary) else {
                res.failed[i.path] = L("izin verilmeyen yol"); continue
            }
            guard FileManager.default.fileExists(atPath: i.path) || isSymlink(i.path) else { continue }
            do {
                try mover(URL(fileURLWithPath: i.path))
                res.trashed.append(i.path); res.bytes += i.bytes
            } catch {
                let ns = error as NSError
                let perm = ns.code == NSFileWriteNoPermissionError || ns.code == NSFileReadNoPermissionError
                    || (ns.userInfo[NSUnderlyingErrorKey] as? NSError)?.code == Int(EACCES)
                    || (ns.userInfo[NSUnderlyingErrorKey] as? NSError)?.code == Int(EPERM)
                if perm, adminFallback != nil { needAdmin.append(i) } else { res.failed[i.path] = ns.localizedDescription }
            }
        }
        if !needAdmin.isEmpty, let fb = adminFallback {
            let errs = fb(needAdmin.map { $0.path })
            for i in needAdmin {
                if let e = errs[i.path] { res.failed[i.path] = e } else { res.trashed.append(i.path); res.bytes += i.bytes }
            }
        }
        Log.info("Kaldırıcı: \(app.name) (\(app.bundleID)) → \(res.trashed.count) öğe Çöp'e (\(CleanerRules.formatBytes(res.bytes))), \(res.failed.count) hata")
        for (p, e) in res.failed { Log.warn("Kaldırıcı: \(p) taşınamadı: \(e)") }
        return res
    }

    private static func isSymlink(_ p: String) -> Bool {
        ((try? FileManager.default.attributesOfItem(atPath: p))?[.type] as? FileAttributeType) == .typeSymbolicLink
    }

    /// Yönetici yetkisiyle Çöp'e taşıma betiği (osascript "with administrator privileges" için).
    /// Her öğe bağımsız taşınır (biri başarısız olursa diğerleri yine denenir; eskiden `&&` zinciri ilk hatada
    /// hepsini durduruyor ve hepsine aynı hatayı yazıyordu). Sonuç, sonradan dosya var mı diye bakılarak belirlenir.
    static func adminTrashScript(_ paths: [String], trashDir: String) -> String {
        func q(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        return paths.map { p in
            let base = (p as NSString).lastPathComponent
            let dest = trashDir + "/" + base + " " + String(UUID().uuidString.prefix(6))
            return "/bin/mv \(q(p)) \(q(dest)) 2>/dev/null"
        }.joined(separator: "; ") + "; exit 0"
    }

    /// Finder ile Çöp'e taşıma betiği (Finder, korunan uygulama kapsayıcılarını da taşıyabilir; gerekirse parola sorar).
    static func finderTrashScript(_ paths: [String]) -> String {
        func q(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\"" }
        let items = paths.map { "POSIX file \(q($0))" }.joined(separator: ", ")
        return "tell application \"Finder\" to delete {\(items)}"
    }

    /// Paketi zaten silinmiş uygulama için yalnızca kalıntı kaydı.
    static func ghost(bundleID: String, name: String) -> AppRecord {
        AppRecord(path: "", name: name.isEmpty ? bundleID : name, bundleID: bundleID, altNames: name.isEmpty ? [] : [name])
    }
}

// MARK: - Komut satırı: `workstation apps unused [--days N]` · `workstation apps leftovers <Uygulama>` · `… uninstall <Uygulama> --yes`

enum AppsCLI {
    /// Ad ya da yol → .app yolu.
    static func resolve(_ arg: String, roots: [String]) -> String? {
        if arg.hasSuffix(".app"), FileManager.default.fileExists(atPath: arg) { return PathGuard.normalize(arg) }
        let want = arg.lowercased().replacingOccurrences(of: ".app", with: "")
        return AppInventory.appPaths(roots: roots).first {
            (($0 as NSString).lastPathComponent as NSString).deletingPathExtension.lowercased() == want
        }
    }

    static func run(_ args: [String], running: Set<String>, quit: (String) -> Bool,
                    adminFallback: (([String]) -> [String: String])?) -> Int32 {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let roots = AppInventory.defaultRoots(home: home)
        let rest = Array(args.drop { $0 != "--apps" }.dropFirst())
        let sub = rest.first ?? "unused"
        switch sub {
        case "unused":
            var days = UserDefaults.standard.integer(forKey: UnusedAppRules.defaultsKey)
            if let i = rest.firstIndex(of: "--days"), i + 1 < rest.count, let d = Int(rest[i + 1]) { days = d }
            days = UnusedAppRules.clampDays(days == 0 ? UnusedAppRules.defaultDays : days)
            let apps = AppInventory.unused(days: days, running: running, roots: roots)
            print(L("%@ günden uzun süredir açılmayan uygulamalar (Apple ve açık olanlar hariç) — yalnızca liste:", days))
            for a in apps {
                let when = a.lastUsed.map { L("son açılma %@", CleanerRules.ageText($0)) } ?? L("hiç açılmamış")
                print("  \(a.name)  \(CleanerRules.formatBytes(a.bytes))  \(when)  \(PathGuard.display(a.path, home: home))")
            }
            print(L("Toplam: %@ uygulama · %@", apps.count, CleanerRules.formatBytes(apps.reduce(0) { $0 + $1.bytes })))
            return 0
        case "leftovers", "uninstall":
            guard rest.count >= 2, let path = resolve(rest[1], roots: roots), let app = AppInventory.record(path) else {
                FileHandle.standardError.write(L("Uygulama bulunamadı.\n").data(using: .utf8)!); return 1
            }
            guard !UnusedAppRules.isProtected(bundleID: app.bundleID, path: app.path) else {
                FileHandle.standardError.write(L("Bu uygulama kaldırılamaz (Apple ya da korumalı).\n").data(using: .utf8)!); return 1
            }
            var others = AppInventory.installedBundleIDs(roots: roots); others.remove(app.bundleID)
            let plan = AppUninstaller.plan(for: app, home: home, others: others)
            print("\(app.name) (\(app.bundleID))")
            for i in plan { print("  ✓ \(PathGuard.display(i.path, home: home))  \(i.unreadable ? L("boyut okunamadı") : CleanerRules.formatBytes(i.bytes))\(i.system ? L("  [yönetici]") : "")") }
            print(L("Toplam: %@", CleanerRules.formatBytes(plan.reduce(0) { $0 + $1.bytes })))
            guard sub == "uninstall", rest.contains("--yes") else {
                if sub == "uninstall" { print(L("Deneme: hiçbir şey taşınmadı. Çöp'e taşımak için --yes ekle.")) }
                return 0
            }
            if running.contains(app.bundleID) && !quit(app.bundleID) {
                FileHandle.standardError.write(L("Uygulama kapatılamadı; kapatıp yeniden dene.\n").data(using: .utf8)!); return 1
            }
            let r = AppUninstaller.trash(plan, app: app, home: home, adminFallback: adminFallback)
            print(L("Çöp'e taşındı: %@ öğe (%@) · hata: %@", r.trashed.count, CleanerRules.formatBytes(r.bytes), r.failed.count))
            for (p, e) in r.failed { print("  ✖ \(PathGuard.display(p, home: home)): \(e)") }
            return r.failed.isEmpty ? 0 : 1
        default:
            print(L("Kullanım: workstation apps unused [--days N] | leftovers <Uygulama> | uninstall <Uygulama> [--yes]"))
            return 2
        }
    }
}
