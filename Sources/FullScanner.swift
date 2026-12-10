import Foundation
#if canImport(Glibc)
import Glibc
#endif

// Tam disk taraması — tarayıcı (yalnızca Foundation). Hiçbir şey silmez; FullScanReport üretir.
// 1) Ev klasörü tek geçişte (fts) yürünür: klasör boyutları, büyük dosyalar, proje çıktıları, sürüm dosyaları, erişilemeyenler.
// 2) Bilinen kurallar (IDE, paket yöneticileri, sürüm yöneticileri, yapay zekâ, uygulamalar, sistem) bu ağaçtan beslenir.
// 3) Kalan büyük klasörler "Büyük bilinmeyenler" olur.

final class FullScanner {
    struct DirStat { var bytes: Int64; var newest: Int }

    let home: String
    let cancel: CancelToken
    let now: Date
    let tools: ToolLocator
    var progress: (String, Double) -> Void = { _, _ in }
    /// Paket kimliği → uygulama adı (macOS'ta LaunchServices; testlerde sabit).
    var appName: (String) -> String? = { _ in nil }
    /// Finder türü ("Document", "Log File" …; macOS'ta) — uzantısı tanınmayan büyük dosyalar için.
    var kindOf: (String) -> String? = { _ in nil }
    /// Son açılma tarihi (macOS'ta Spotlight kMDItemLastUsedDate); yoksa erişim/değişiklik tarihi.
    var lastOpened: (String) -> Date? = { _ in nil }
    var runningBundleIDs: Set<String> = []
    /// Bağlı/eşleşmiş fiziksel cihazlar (devicectl); DeviceSupport kuralı için.
    var connectedDevices: () -> [KnownDevice] = { [] }
    /// Codex açık mı? (Codex çalışma zamanı "dikkat" olur)
    var codexRunning: () -> Bool = { false }
    /// Testler: dış araç (brew, docker, xcrun …) çalıştırma.
    var runTools = true
    /// Testler: ev klasörü dışındaki sistem yolları (/Applications, /usr/local/n, JVM'ler).
    var scanSystemPaths = true
    var projectIdleDays = 30
    var unknownMinBytes: Int64 = 1_000_000_000
    var maxRecordDepth = 9
    var tempDir: String = NSTemporaryDirectory()
    var usedBytesEstimate: Int64 = 0
    /// Tam Disk Erişimi yoklaması (testlerde sabitlenir).
    var fdaProbe: ((String) -> FDAStatus)? = nil

    private(set) var dirs: [String: DirStat] = [:]
    private var bigFiles: [(path: String, bytes: Int64, mtime: Int)] = []
    private var artifactDirs: [String] = []
    private var refFiles: [String] = []
    private var modelRoots: [String] = []
    private var denied: [String] = []
    private var scannedFiles = 0
    private var scannedBytes: Int64 = 0
    private var items: [FullItem] = []
    var covered: [String: Int64] = [:]
    private var notes: [String] = []
    private var snapshots: [String] = []
    private var logFiles: [(path: String, bytes: Int64, mtime: Int)] = []
    private var docFiles: [(path: String, bytes: Int64, mtime: Int, group: String)] = []
    private var kindCandidates: [(path: String, bytes: Int64, mtime: Int)] = []
    private var logicsDirs: [String] = []

    static let opaqueNames: Set<String> = ["node_modules", ".git", ".venv", "venv", "Pods", "target", ".gradle", ".next", ".nuxt",
                                           ".turbo", ".svelte-kit", ".parcel-cache", ".dart_tool", "__pycache__", ".build", "DerivedData",
                                           "blobs", "site-packages"]
    static let artifactNames: Set<String> = ["node_modules", ".next", ".nuxt", ".turbo", ".svelte-kit", ".parcel-cache", ".expo",
                                             "dist", "build", "out", "target", ".venv", "venv", "Pods", ".gradle", ".dart_tool", ".build"]
    static let modelExtensions: Set<String> = ["gguf", "safetensors", "ckpt", "pt", "pth", "onnx", "mlmodel", "bin", "ggml", "mlpackage"]
    static let bigFileThreshold: Int64 = 200_000_000

    init(home: String = FileManager.default.homeDirectoryForCurrentUser.path, cancel: CancelToken = CancelToken(), now: Date = Date()) {
        self.home = PathGuard.normalize(home)
        self.cancel = cancel
        self.now = now
        self.tools = ToolLocator(home: PathGuard.normalize(home))
    }

    // MARK: - Ana akış

    func scan() -> FullScanReport {
        let start = Date()
        var report = FullScanReport(date: now, host: ProcessInfo.processInfo.hostName.replacingOccurrences(of: ".local", with: ""),
                                    osVersion: ProcessInfo.processInfo.operatingSystemVersionString
                                        .replacingOccurrences(of: "Version ", with: ""),
                                    home: home)
        let disk = Self.diskInfo(home)
        report.diskFree = disk.free
        report.diskTotal = disk.total
        report.purgeable = disk.purgeable
        if usedBytesEstimate == 0, let f = disk.available, let t = disk.total { usedBytesEstimate = max(1, t - f) }

        progress(L("Ev klasörü taranıyor…"), 0)
        walk()
        let steps: [(String, () -> Void)] = [
            (L("IDE ve editörler"), collectIDEs),
            (L("Xcode ve Android"), collectXcodeAndroid),
            (L("Paket yöneticileri"), collectPackages),
            (L("Sürüm yöneticileri"), collectVersions),
            (L("Yapay zekâ araçları"), collectAI),
            (L("Docker ve sanal makineler"), collectContainersVMs),
            (L("Proje derleme çıktıları"), collectProjects),
            (L("Günlük ve belge dosyaları"), collectLogsAndDocuments),
            (L("Uygulama önbellekleri"), collectApps),
            (L("Sistem ve kişisel dosyalar"), collectSystem),
            (L("Bulut, cihaz desteği ve uygulamalar"), collectUnknownExtras),
            (L("Büyük bilinmeyenler"), collectUnknowns),
        ]
        for (i, step) in steps.enumerated() {
            if cancel.isCancelled { break }
            progress(step.0 + "…", 0.85 + 0.15 * Double(i) / Double(steps.count))
            step.1()
        }
        report.items = items.filter { $0.bytes > 0 || !$0.removable || $0.removal != .trash }
        report.denied = Array(denied.prefix(300))
        report.fullDiskAccess = (fdaProbe ?? { FullDiskAccess.probe(home: $0) })(home)
        report.scannedFiles = scannedFiles
        report.scannedBytes = scannedBytes
        report.snapshots = snapshots
        report.notes = notes
        report.cancelled = cancel.isCancelled
        report.duration = Date().timeIntervalSince(start)
        progress(L("Bitti"), 1)
        return report
    }

    static func diskInfo(_ path: String) -> (free: Int64?, available: Int64?, total: Int64?, purgeable: Int64?) {
        let url = URL(fileURLWithPath: path)
        #if os(macOS)
        let v = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey, .volumeTotalCapacityKey])
        let important = v?.volumeAvailableCapacityForImportantUsage
        let avail = v?.volumeAvailableCapacity.map { Int64($0) }
        let total = v?.volumeTotalCapacity.map { Int64($0) }
        var purge: Int64?
        if let i = important, let a = avail { purge = max(0, i - a) }
        return (important ?? avail, avail, total, purge)
        #else
        let v = try? url.resourceValues(forKeys: [.volumeAvailableCapacityKey, .volumeTotalCapacityKey])
        let a = v?.volumeAvailableCapacity.map { Int64($0) }
        return (a, a, v?.volumeTotalCapacity.map { Int64($0) }, nil)
        #endif
    }

    // MARK: - Yürüyüş (fts)

    private func walk() {
        let skip: Set<String> = [home + "/Library/CloudStorage", home + "/Library/Mobile Documents", home + "/.Trash/.Trashes"]
        guard let cHome = strdup(home) else { return }
        defer { free(cHome) }
        var argv: [UnsafeMutablePointer<CChar>?] = [cHome, nil]
        guard let fts = fts_open(&argv, FTS_PHYSICAL | FTS_XDEV | FTS_NOCHDIR, nil) else { return }
        defer { fts_close(fts) }
        var acc: [Int64] = []
        var newest: [Int] = []
        var opaqueLevel = -1
        var libraryLevel1 = false
        var hiddenTop = false
        var counter = 0
        let libPath = home + "/Library"
        while let ent = fts_read(fts) {
            counter += 1
            if counter & 0x1FFF == 0 {
                if cancel.isCancelled { break }
                let f = usedBytesEstimate > 0 ? min(0.84, 0.84 * Double(scannedBytes) / Double(usedBytesEstimate)) : 0
                progress(L("Taranıyor: %@ dosya · %@", scannedFiles, CleanerRules.formatBytes(scannedBytes)), f)
            }
            let info = Int32(ent.pointee.fts_info)
            let level = Int(ent.pointee.fts_level)
            switch info {
            case FTS_D:
                let path = String(cString: ent.pointee.fts_path)
                if acc.count <= level { acc.append(contentsOf: repeatElement(0, count: level - acc.count + 1)); newest.append(contentsOf: repeatElement(0, count: level - newest.count + 1)) }
                acc[level] = 0
                newest[level] = 0
                // Atlanan klasörde de sayaçlar sıfırlanır: yoksa önceki kardeş klasörün toplamı bu klasöre yazılıyordu
                // (ör. ~/Library/CloudStorage 48 GB görünüyordu).
                if skip.contains(path) { fts_set(fts, ent, FTS_SKIP); continue }
                if level == 1 {
                    libraryLevel1 = path == libPath
                    let n = (path as NSString).lastPathComponent
                    hiddenTop = n.hasPrefix(".") || n == "Applications"
                }
                guard level > 0 else { continue }
                let name = (path as NSString).lastPathComponent
                if opaqueLevel < 0 {
                    if !libraryLevel1 && !hiddenTop {
                        if Self.artifactNames.contains(name) { artifactDirs.append(path) }
                        if name == "ComfyUI" || name == "stable-diffusion-webui" || name == "stable-diffusion-webui-forge" { modelRoots.append(path) }
                    }
                    if Self.opaqueNames.contains(name) { opaqueLevel = level }
                    else if !libraryLevel1 && !hiddenTop && FullRules.mentionsLogics(name) && logicsDirs.count < 50
                                && !logicsDirs.contains(where: { path.hasPrefix($0 + "/") }) { logicsDirs.append(path) }
                }
            case FTS_DP, FTS_DNR:
                if info == FTS_DNR {
                    let p = String(cString: ent.pointee.fts_path)
                    let e = ent.pointee.fts_errno
                    if (e == EPERM || e == EACCES) && denied.count < 2000 { denied.append(p) }
                }
                guard level < acc.count else { continue }
                var total = acc[level]
                if let st = ent.pointee.fts_statp { total += Int64(st.pointee.st_blocks) * 512 }
                let nw = newest[level]
                if level > 0 {
                    acc[level - 1] += total
                    if nw > newest[level - 1] { newest[level - 1] = nw }
                }
                if level <= maxRecordDepth && (opaqueLevel < 0 || level <= opaqueLevel) {
                    dirs[String(cString: ent.pointee.fts_path)] = DirStat(bytes: total, newest: nw)
                }
                if level == opaqueLevel { opaqueLevel = -1 }
            case FTS_F, FTS_SL, FTS_SLNONE, FTS_DEFAULT:
                guard level > 0, level - 1 < acc.count, let st = ent.pointee.fts_statp else { continue }
                let size = Int64(st.pointee.st_blocks) * 512
                let mt = Int(st.pointee.st_mtimespec.tv_sec)
                acc[level - 1] += size
                if mt > newest[level - 1] { newest[level - 1] = mt }
                scannedFiles += 1
                scannedBytes += size
                if info == FTS_F && opaqueLevel < 0 {
                    // Günlük ve belge dosyaları (ad/uzantı); bilinmeyen büyük dosyaların Finder türüne sonra bakılır.
                    let name = withUnsafePointer(to: &ent.pointee.fts_name) { $0.withMemoryRebound(to: CChar.self, capacity: Int(ent.pointee.fts_namelen) + 1) { String(cString: $0) } }
                    switch FullRules.classify(name: name) {
                    case .log?:
                        if (size >= 64_000 || FullRules.mentionsLogics(name)) && logFiles.count < 20_000 {
                            logFiles.append((String(cString: ent.pointee.fts_path), size, mt))
                        }
                    case .document(let g)?:
                        if !libraryLevel1 && !hiddenTop && (size >= FullRules.documentMinBytes || FullRules.mentionsLogics(name)) && docFiles.count < 20_000 {
                            docFiles.append((String(cString: ent.pointee.fts_path), size, mt, g))
                        }
                    case nil:
                        if !libraryLevel1 && !hiddenTop && size >= FullRules.documentMinBytes && kindCandidates.count < 3000 {
                            kindCandidates.append((String(cString: ent.pointee.fts_path), size, mt))
                        }
                    }
                }
                if info == FTS_F {
                    if size >= Self.bigFileThreshold {
                        bigFiles.append((String(cString: ent.pointee.fts_path), size, mt))
                    } else if opaqueLevel < 0 && !libraryLevel1 && Int(ent.pointee.fts_namelen) <= 20 {
                        // Sürüm dosyaları (.nvmrc, .tool-versions …): yalnızca adı kısa olanlara bakılır.
                        let p = String(cString: ent.pointee.fts_path)
                        if FullRules.refFileNames.contains((p as NSString).lastPathComponent) { refFiles.append(p) }
                    }
                }
            case FTS_ERR, FTS_NS:
                let e = ent.pointee.fts_errno
                if (e == EPERM || e == EACCES) && denied.count < 2000 { denied.append(String(cString: ent.pointee.fts_path)) }
            default:
                continue
            }
        }
    }

    // MARK: - Yardımcılar

    func h(_ rel: String) -> String { home + "/" + rel }
    private let fm = FileManager.default

    private func exists(_ p: String) -> Bool { fm.fileExists(atPath: p) }
    func isDir(_ p: String) -> Bool { var d: ObjCBool = false; return fm.fileExists(atPath: p, isDirectory: &d) && d.boolValue }
    func isSymlink(_ p: String) -> Bool { (try? fm.attributesOfItem(atPath: p)[.type] as? FileAttributeType) == .typeSymbolicLink }

    /// Klasör adları (gizliler hariç isteğe bağlı), sıralı.
    func list(_ dir: String, hidden: Bool = false) -> [String] {
        ((try? fm.contentsOfDirectory(atPath: dir)) ?? []).filter { hidden || !$0.hasPrefix(".") }.filter { $0 != ".DS_Store" }.sorted()
    }

    /// Boyut ve en yeni değişiklik: ağaçtan, yoksa ölçerek.
    func size(_ p: String) -> (bytes: Int64, newest: Date?) {
        if let d = dirs[p] { return (d.bytes, d.newest > 0 ? Date(timeIntervalSince1970: TimeInterval(d.newest)) : nil) }
        if !PathGuard.isPath(p, under: home) && !scanSystemPaths { return (0, nil) }
        let r = DiskUsage.measure(p, cancel: cancel, deadline: Date().addingTimeInterval(120))
        return (r.bytes, r.newest)
    }

    private func accessDate(_ p: String) -> Date? {
        let u = URL(fileURLWithPath: p)
        let v = try? u.resourceValues(forKeys: [.contentAccessDateKey, .contentModificationDateKey])
        return [v?.contentAccessDate, v?.contentModificationDate].compactMap { $0 }.max()
    }

    /// `*` içeren göreli yol kalıbı → var olan mutlak yollar.
    func glob(_ rel: String) -> [String] {
        var cur = [home]
        for comp in rel.split(separator: "/").map(String.init) {
            var next: [String] = []
            for base in cur {
                if comp.contains("*") {
                    let parts = comp.components(separatedBy: "*")
                    for n in list(base, hidden: comp.hasPrefix(".")) where Self.matches(n, parts) { next.append(base + "/" + n) }
                } else {
                    let p = base + "/" + comp
                    if exists(p) { next.append(p) }
                }
            }
            cur = next
            if cur.isEmpty { break }
        }
        return cur
    }

    static func matches(_ name: String, _ parts: [String]) -> Bool {
        var rest = Substring(name)
        for (i, part) in parts.enumerated() {
            if part.isEmpty { continue }
            if i == 0 { guard rest.hasPrefix(part) else { return false }; rest = rest.dropFirst(part.count); continue }
            if i == parts.count - 1 { return rest.hasSuffix(part) }
            guard let r = rest.range(of: part) else { return false }
            rest = rest[r.upperBound...]
        }
        return true
    }

    func isInsideCovered(_ p: String) -> Bool {
        var q = p
        while q.count > home.count {
            if covered[q] != nil { return true }
            q = (q as NSString).deletingLastPathComponent
        }
        return false
    }

    func cover(_ p: String, _ b: Int64) { if covered[p] == nil { covered[p] = b } }

    @discardableResult
    func add(_ item: FullItem) -> Bool {
        let ps = item.allPaths
        if !item.nested, let p = ps.first, ps.count == 1, isInsideCovered(p) { return false }
        items.append(item)
        if !item.nested { for p in ps { cover(p, ps.count == 1 ? item.bytes : size(p).bytes) } }
        return true
    }

    private func tool(_ name: String) -> String? {
        if name.hasPrefix("/") { return fm.isExecutableFile(atPath: name) ? name : nil }
        if let p = tools.find(name) { return p }
        for d in [h(".pyenv/bin"), h(".rbenv/bin"), h(".asdf/bin"), h(".goenv/bin"), h(".rvm/bin"), h(".local/share/fnm"),
                  h(".fnm"), h(".local/share/mise/bin"), h(".ollama/bin"), "/Applications/Ollama.app/Contents/Resources",
                  h("miniconda3/bin"), h("anaconda3/bin"), h("miniforge3/bin"), h(".dotnet"), "/usr/local/share/dotnet"] {
            let p = d + "/" + name
            if fm.isExecutableFile(atPath: p) { return p }
        }
        return nil
    }

    func run(_ name: String, _ args: [String], timeout: TimeInterval = 30) -> CommandResult? {
        guard runTools, let exe = tool(name) else { return nil }
        return Shell.run(exe, args, timeout: timeout, environment: tools.environment)
    }

    /// Basit kural: kalıba uyan her yol bir öğe.
    private func rule(_ s: FullSection, _ group: String, _ rel: String, title: String? = nil, _ explain: String,
                      _ safety: FullSafety, _ removal: FullRemoval = .trash, minBytes: Int64 = 1_000_000, note: String = "") {
        for p in glob(rel) {
            if isSymlink(p) { continue }
            let st = size(p)
            guard st.bytes >= minBytes else { continue }
            let name = (p as NSString).lastPathComponent
            add(FullItem(section: s, group: group, title: title.map { $0.replacingOccurrences(of: "{name}", with: name) } ?? name,
                         path: p, bytes: st.bytes, lastUsed: st.newest, explain: explain, safety: safety, removal: removal, note: note))
        }
    }

    func display(_ p: String) -> String { PathGuard.display(p, home: home) }

    // MARK: - IDE ve editörler

    private func collectIDEs() {
        // JetBrains (ve aynı düzende Android Studio)
        let jbCacheRoots = [h("Library/Caches/JetBrains"), h("Library/Caches/Google")]
        for root in jbCacheRoots {
            let names = list(root).filter { FullRules.jetbrainsVersion($0) != nil }
            let old = FullRules.olderJetBrains(names)
            for n in names {
                let p = root + "/" + n
                let st = size(p)
                guard st.bytes >= 1_000_000 else { continue }
                let isOld = old.contains(n)
                add(FullItem(section: .ide, group: "JetBrains", title: L("%@ önbelleği", n), path: p, bytes: st.bytes, lastUsed: st.newest,
                             explain: isOld ? L("Daha yeni bir sürüm kurulu; bu eski sürümün önbelleği artık kullanılmıyor.")
                                            : L("İndeksler ve önbellek. Silinirse IDE açılışta yeniden indeksler (birkaç dakika sürebilir)."),
                             safety: isOld ? .safe : .caution, removal: .trash, note: isOld ? L("eski sürüm") : L("güncel sürüm")))
            }
        }
        rule(.ide, "JetBrains", "Library/Caches/JetBrains/Toolbox", title: L("Toolbox önbelleği"), L("JetBrains Toolbox indirme ve önbellek dosyaları."), .safe)
        rule(.ide, "JetBrains", "Library/Logs/JetBrains/*", title: L("{name} günlükleri"), L("IDE günlük dosyaları; sorun yoksa gereksiz."), .safe)
        rule(.ide, "Android Studio", "Library/Logs/Google/AndroidStudio*", title: L("{name} günlükleri"), L("Android Studio günlükleri."), .safe)
        for root in [h("Library/Application Support/JetBrains"), h("Library/Application Support/Google")] {
            let names = list(root).filter { FullRules.jetbrainsVersion($0) != nil }
            for n in FullRules.olderJetBrains(names).sorted() {
                let p = root + "/" + n
                let st = size(p)
                guard st.bytes >= 1_000_000 else { continue }
                add(FullItem(section: .ide, group: n.hasPrefix("AndroidStudio") ? "Android Studio" : "JetBrains", title: L("%@ (eski sürüm ayarları/eklentileri)", n),
                             path: p, bytes: st.bytes, lastUsed: st.newest,
                             explain: L("Daha yeni sürüm kurulu ve ayarları ilk açılışta taşıdı. Eski sürüme geri dönmeyeceksen silebilirsin."),
                             safety: .caution, removal: .trash))
            }
        }
        rule(.ide, "JetBrains", "Library/Application Support/JetBrains/Toolbox/download", title: L("Toolbox indirmeleri"), L("Yarım kalmış/eski IDE indirmeleri."), .safe)
        // Toolbox: aynı kanalda birden çok derleme (eski sürümler)
        for ch in glob("Library/Application Support/JetBrains/Toolbox/apps/*/ch-*") {
            let builds = list(ch).filter { $0.first?.isNumber == true && isDir(ch + "/" + $0) }
            for b in FullRules.olderThanNewest(builds, keep: 1).sorted() {
                rule(.ide, "JetBrains", String((ch + "/" + b).dropFirst(home.count + 1)), title: L("Toolbox eski derleme %@", b),
                     L("Toolbox'ın sakladığı eski IDE derlemesi (geri dönüş için)."), .caution)
            }
        }

        // VS Code ailesi
        let editors: [(dir: String, name: String, ext: String)] = [
            ("Code", "VS Code", ".vscode/extensions"), ("Code - Insiders", "VS Code Insiders", ".vscode-insiders/extensions"),
            ("Cursor", "Cursor", ".cursor/extensions"), ("Windsurf", "Windsurf", ".windsurf/extensions"),
            ("VSCodium", "VSCodium", ".vscode-oss/extensions"), ("Kiro", "Kiro", ".kiro/extensions"), ("Trae", "Trae", ".trae/extensions"),
        ]
        let cacheNames = ["Cache", "CachedData", "CachedExtensionVSIXs", "CachedProfilesData", "Code Cache", "GPUCache",
                          "DawnCache", "DawnGraphiteCache", "DawnWebGPUCache", "Service Worker/CacheStorage", "Service Worker/ScriptCache",
                          "logs", "Crashpad/completed", "WebStorage"]
        for e in editors {
            let base = h("Library/Application Support/" + e.dir)
            guard exists(base) else { continue }
            for c in cacheNames where c != "WebStorage" {
                let p = base + "/" + c
                guard exists(p) else { continue }
                let st = size(p)
                guard st.bytes >= 1_000_000 else { continue }
                add(FullItem(section: .ide, group: e.name, title: c, path: p, bytes: st.bytes, lastUsed: st.newest,
                             explain: c == "logs" ? L("Editör günlükleri.") : L("Editörün önbelleği; silinirse yeniden oluşturulur. Açıkken kullanılan dosyalar atlanır."),
                             safety: .safe, removal: .trash))
            }
            // Eski çalışma alanı verileri (90 gün)
            let ws = base + "/User/workspaceStorage"
            var old: [String] = []
            var oldBytes: Int64 = 0
            var newestOld: Date?
            for n in list(ws) {
                let p = ws + "/" + n
                let st = size(p)
                guard let d = st.newest, now.timeIntervalSince(d) > 90 * 86400 else { continue }
                old.append(p); oldBytes += st.bytes
                if newestOld == nil || d > newestOld! { newestOld = d }
            }
            if oldBytes >= 5_000_000 {
                var it = FullItem(section: .ide, group: e.name, title: L("90 günden eski çalışma alanı verisi (%@ klasör)", old.count), path: nil,
                                  bytes: oldBytes, lastUsed: newestOld,
                                  explain: L("Uzun süredir açmadığın projelerin editör durumu (açık sekmeler, geçmiş, eklenti verisi). O projeyi yeniden açınca sıfırdan başlar."),
                                  safety: .caution, removal: .trash, id: "ide:ws:" + e.dir)
                it.paths = old
                add(it)
            }
            // Eklentilerin eski sürümleri
            let extDir = h(e.ext)
            let names = list(extDir)
            let olds = FullRules.olderExtensions(names).sorted()
            if !olds.isEmpty {
                let ps = olds.map { extDir + "/" + $0 }
                let b = ps.reduce(Int64(0)) { $0 + size($1).bytes }
                if b > 0 {
                    var it = FullItem(section: .ide, group: e.name, title: L("Eklentilerin eski sürümleri (%@)", olds.count), path: nil, bytes: b,
                                      explain: L("Aynı eklentinin daha yeni sürümü kurulu; eskiler editör tarafından artık kullanılmıyor."),
                                      safety: .safe, removal: .trash, id: "ide:ext:" + e.ext)
                    it.paths = ps
                    add(it)
                }
            }
        }
        // Zed
        rule(.ide, "Zed", "Library/Caches/Zed", title: L("Zed önbelleği"), L("Zed'in önbelleği; yeniden oluşturulur."), .safe)
        rule(.ide, "Zed", "Library/Logs/Zed", title: L("Zed günlükleri"), L("Zed günlükleri."), .safe)
        rule(.ide, "Zed", "Library/Application Support/Zed/languages", title: L("Zed dil sunucuları"), L("İndirilmiş dil sunucuları; gerektiğinde yeniden indirilir."), .caution)
        rule(.ide, "Zed", "Library/Application Support/Zed/node", title: L("Zed'in Node.js kopyası"), L("Zed'in kendi indirdiği Node.js; gerektiğinde yeniden indirilir."), .caution)
        rule(.ide, "Sublime Text", "Library/Caches/com.sublimetext.*", title: L("Sublime önbelleği"), L("İndeks önbelleği."), .safe)
    }

    // MARK: - Xcode ve Android

    private func collectXcodeAndroid() {
        let dd = h("Library/Developer/Xcode/DerivedData")
        for n in list(dd) {
            let p = dd + "/" + n
            let st = size(p)
            guard st.bytes >= 1_000_000 else { continue }
            let recent = CleanerRules.isRecent(st.newest, days: 3, now: now)
            var title = n
            if let data = fm.contents(atPath: p + "/info.plist"), let ws = CleanerRules.workspacePath(infoPlist: data) { title = (ws as NSString).lastPathComponent + " — " + n.components(separatedBy: "-").first! }
            add(FullItem(section: .ide, group: "Xcode", title: L("DerivedData: %@", title), path: p, bytes: st.bytes, lastUsed: st.newest,
                         explain: L("Derleme ara dosyaları; Xcode bir sonraki derlemede yeniden oluşturur."),
                         safety: recent ? .caution : .safe, removal: .trash, note: recent ? L("son günlerde derlenmiş") : ""))
        }
        rule(.ide, "Xcode", "Library/Developer/Xcode/Archives/*", title: L("Arşivler {name}"),
             L("Yayınladığın uygulamaların arşivleri (sembol dosyaları dahil). Çökme raporlarını çözmek için gerekebilir; emin değilsen sakla."), .caution)
        // Cihaz desteği klasörleri: collectDeviceSupport (sürüm klasörü düzeyinde, bağlı cihazlara göre).
        rule(.ide, "Xcode", "Library/Developer/CoreSimulator/Caches", title: L("Simülatör önbelleği"), L("Simülatör ilk açılışta yeniden oluşturur."), .safe)
        rule(.ide, "Xcode", "Library/Developer/Xcode/UserData/Previews", title: L("SwiftUI önizleme simülatörleri"), L("Önizleme için oluşturulan geçici simülatörler; yeniden oluşturulur."), .safe)
        rule(.ide, "Xcode", "Library/Developer/Xcode/iOS Device Logs", title: L("Cihaz günlükleri"), L("Bağlı cihazlardan alınan eski günlükler."), .safe)
        rule(.ide, "Xcode", "Library/Developer/Xcode/DocumentationCache", title: L("Belge önbelleği"), L("Xcode belge önbelleği."), .safe)
        rule(.ide, "Xcode", "Library/Caches/com.apple.dt.Xcode", title: L("Xcode önbelleği"), L("Xcode'un genel önbelleği."), .safe)
        rule(.ide, "Xcode", "Library/Developer/XCTestDevices", title: L("Test cihazları"), L("Paralel test için kopyalanan simülatörler; yeniden oluşturulur."), .safe)

        if runTools, let r = run("/usr/bin/xcrun", ["simctl", "list", "devices", "unavailable", "-j"], timeout: 30), r.succeeded,
           let obj = try? JSONSerialization.jsonObject(with: Data(r.stdout.utf8)) as? [String: Any], let devs = obj["devices"] as? [String: Any] {
            var b: Int64 = 0
            var n = 0
            for (_, v) in devs { for d in (v as? [[String: Any]]) ?? [] { if let u = d["udid"] as? String { n += 1; b += size(h("Library/Developer/CoreSimulator/Devices/" + u)).bytes } } }
            if n > 0 {
                add(FullItem(section: .ide, group: "Xcode", title: L("Kullanılamayan simülatörler (%@)", n), path: nil, bytes: b,
                             explain: L("Artık kurulu olmayan iOS sürümlerine ait simülatörler; Xcode'un kendi komutuyla silinir."),
                             safety: .safe, removal: .command(tool: "/usr/bin/xcrun", args: ["simctl", "delete", "unavailable"], fallbackTrash: false), id: "ide:simunavail"))
            }
        }
        let devices = h("Library/Developer/CoreSimulator/Devices")
        if exists(devices) {
            let st = size(devices)
            if st.bytes > 1_000_000_000 {
                add(FullItem(section: .ide, group: "Xcode", title: L("Simülatör cihazları (toplam)"), path: devices, bytes: st.bytes, lastUsed: st.newest,
                             explain: L("Simülatörlerdeki uygulamalar ve verileri. Kullanmadığın simülatörleri Xcode › Window › Devices and Simulators'tan sil ya da `xcrun simctl erase all`."),
                             safety: .suggest, removal: .none))
            }
        }
        if runTools, let r = run("/usr/bin/xcrun", ["simctl", "runtime", "list", "-j"], timeout: 30), r.succeeded,
           let obj = try? JSONSerialization.jsonObject(with: Data(r.stdout.utf8)) as? [String: Any] {
            var byPlatform: [String: [(String, [Int], [String: Any])]] = [:]
            for (_, v) in obj {
                guard let d = v as? [String: Any], let ident = d["identifier"] as? String else { continue }
                let plat = (d["platformIdentifier"] as? String ?? "").components(separatedBy: ".").last ?? "?"
                let ver = FullRules.versionNumbers(d["version"] as? String ?? "")
                byPlatform[plat, default: []].append((ident, ver, d))
            }
            for (plat, list) in byPlatform {
                let sorted = list.sorted { FullRules.lessThan($1.1, $0.1) }
                for (i, rt) in sorted.enumerated() {
                    let bytes = (rt.2["sizeBytes"] as? NSNumber)?.int64Value ?? 0
                    let ver = rt.2["version"] as? String ?? ""
                    let deletable = (rt.2["deletable"] as? Bool) ?? true
                    var last: Date?
                    if let s = rt.2["lastUsedAt"] as? String { last = ISO8601DateFormatter().date(from: s) }
                    let newest = i == 0
                    add(FullItem(section: .ide, group: "Xcode", title: L("%@ %@ simülatör sürümü", plat.replacingOccurrences(of: "com.apple.platform.", with: ""), ver),
                                 path: nil, bytes: bytes, lastUsed: last,
                                 explain: newest ? L("Bu platformun en yeni simülatör sürümü.") : L("Eski simülatör sürümü; o iOS sürümünde test etmiyorsan kaldırabilirsin (Xcode'un kendi komutuyla)."),
                                 safety: newest ? .suggest : .caution,
                                 removal: (newest || !deletable) ? .none : .command(tool: "/usr/bin/xcrun", args: ["simctl", "runtime", "delete", rt.0], fallbackTrash: false),
                                 id: "ide:rt:" + rt.0))
                }
            }
        }

        // Android
        let sdk = h("Library/Android/sdk")
        rule(.ide, "Android", "Library/Android/sdk/system-images/*/*/*", title: L("Emülatör imajı {name}"),
             L("Emülatör sistem imajı. Bu Android sürümünde emülatör kullanmıyorsan sil; SDK Manager'dan yeniden indirilebilir."), .suggest)
        for (sub, keep, safety) in [("build-tools", 1, FullSafety.caution), ("ndk", 1, .caution), ("platforms", 2, .suggest), ("cmake", 1, .caution)] {
            let root = sdk + "/" + sub
            for n in FullRules.olderThanNewest(list(root), keep: keep).sorted() {
                rule(.ide, "Android", "Library/Android/sdk/\(sub)/\(n)", title: "\(sub) \(n)",
                     L("Eski SDK bileşeni; daha yenisi kurulu. Eski bir projeyi derlemen gerekirse SDK Manager'dan yeniden kurulur."), safety)
            }
        }
        rule(.ide, "Android", ".android/avd/*.avd", title: L("Emülatör {name}"),
             L("Android emülatörü (diski ve anlık görüntüleriyle). Kullanmıyorsan Android Studio › Device Manager'dan ya da buradan sil."), .suggest)
        rule(.ide, "Android", ".android/cache", title: L("Android önbelleği"), L("SDK araçlarının önbelleği."), .safe)
        rule(.ide, "Gradle", ".gradle/caches", title: L("Gradle önbelleği"),
             L("İndirilmiş bağımlılıklar ve derleme önbelleği. Silinirse bir sonraki derlemede yeniden indirilir (yavaş ilk derleme)."), .caution)
        let dists = h(".gradle/wrapper/dists")
        for n in FullRules.olderThanNewest(list(dists), keep: 2).sorted() {
            rule(.ide, "Gradle", ".gradle/wrapper/dists/" + n, title: L("Gradle sürümü %@", n),
                 L("Eski Gradle sürümü; bir proje bu sürümü isterse yeniden indirilir. En yeni 2 sürüm tutulur."), .safe)
        }
        rule(.ide, "Gradle", ".gradle/daemon", title: L("Gradle daemon günlükleri"), L("Gradle arka plan süreç günlükleri."), .safe)
        rule(.ide, "Gradle", ".gradle/jdks", title: L("Gradle'ın indirdiği JDK'lar"), L("Gradle toolchain'in indirdiği Java sürümleri; gerekirse yeniden indirilir."), .caution)
        rule(.ide, "Maven", ".m2/repository", title: L("Maven deposu"), L("İndirilmiş Java bağımlılıkları; silinirse yeniden indirilir."), .caution)
        rule(.ide, "CocoaPods", "Library/Caches/CocoaPods", title: L("CocoaPods önbelleği"), L("İndirilmiş pod'lar; gerektiğinde yeniden indirilir."), .safe)
        rule(.ide, "Carthage", "Library/Caches/org.carthage.CarthageKit", title: L("Carthage önbelleği"), L("Carthage indirme önbelleği."), .safe)
        rule(.ide, "SwiftPM", "Library/Caches/org.swift.swiftpm", title: L("SwiftPM önbelleği"), L("Swift paket önbelleği; yeniden indirilir."), .safe)
        rule(.ide, "Flutter", ".pub-cache", title: L("Dart/Flutter paket önbelleği"),
             L("İndirilmiş Dart paketleri. Silinirse `flutter pub get` yeniden indirir; global etkinleştirilmiş araçlar da gider."), .caution)
        rule(.ide, "Expo", ".expo/native-modules-cache", title: L("Expo modül önbelleği"), L("Expo'nun yerel modül önbelleği."), .safe)
        rule(.ide, "Expo", "Library/Caches/expo", title: L("Expo önbelleği"), L("Expo/EAS önbelleği."), .safe)
        rule(.ide, "Expo", ".eas-build-local", title: L("EAS yerel derlemeleri"), L("Yerel EAS derleme çalışma klasörü."), .safe)
        // Metro (geçici klasörde)
        for n in list(tempDir) where n.hasPrefix("metro-") || n.hasPrefix("haste-map-") || n.hasPrefix("react-native-packager-cache") {
            let p = (tempDir as NSString).appendingPathComponent(n)
            let st = DiskUsage.measure(p, cancel: cancel)
            guard st.bytes >= 1_000_000 else { continue }
            add(FullItem(section: .ide, group: "React Native", title: L("Metro önbelleği %@", n), path: p, bytes: st.bytes, lastUsed: st.newest,
                         explain: L("Metro paketleyicinin geçici önbelleği; yeniden oluşturulur."), safety: .safe, removal: .trash))
        }
    }

    // MARK: - Paket yöneticileri

    private func collectPackages() {
        let P = FullSection.packages
        rule(P, "npm", ".npm/_cacache", title: L("npm önbelleği"), L("İndirilmiş npm paketleri; gerektiğinde yeniden indirilir."), .safe)
        rule(P, "npm", ".npm/_npx", title: L("npx önbelleği"), L("npx ile bir kez çalıştırılan paketler."), .safe)
        rule(P, "npm", ".npm/_logs", title: L("npm günlükleri"), L("npm hata günlükleri."), .safe)
        for rel in ["Library/pnpm/store", ".local/share/pnpm/store", ".pnpm-store"] {
            for p in glob(rel) {
                let st = size(p)
                guard st.bytes >= 1_000_000 else { continue }
                add(FullItem(section: P, group: "pnpm", title: L("pnpm deposu"), path: p, bytes: st.bytes, lastUsed: st.newest,
                             explain: L("pnpm'in paylaşılan paket deposu. `pnpm store prune` yalnızca hiçbir projenin kullanmadığı paketleri siler; kazanç gösterilenden az olabilir."),
                             safety: .safe, removal: .command(tool: "pnpm", args: ["store", "prune"], fallbackTrash: false)))
            }
        }
        rule(P, "Yarn", "Library/Caches/Yarn", title: L("Yarn 1 önbelleği"), L("Yarn önbelleği; yeniden indirilir."), .safe)
        rule(P, "Yarn", ".yarn/berry/cache", title: L("Yarn Berry önbelleği"), L("Yarn 2+ global önbelleği."), .safe)
        rule(P, "Bun", ".bun/install/cache", title: L("Bun önbelleği"), L("Bun paket önbelleği."), .safe)
        rule(P, "Deno", "Library/Caches/deno", title: L("Deno önbelleği"), L("Deno modül önbelleği."), .safe)
        rule(P, "Node", "Library/Caches/node-gyp", title: L("node-gyp başlıkları"), L("Yerel modül derleme başlıkları; yeniden indirilir."), .safe)
        rule(P, "Node", "Library/Caches/electron", title: L("Electron indirmeleri"), L("Electron ikili önbelleği."), .safe)
        rule(P, "Node", "Library/Caches/electron-builder", title: L("electron-builder önbelleği"), L("Paketleme araçları önbelleği."), .safe)
        rule(P, "Node", "Library/Caches/typescript", title: L("TypeScript önbelleği"), L("Tür tanımı önbelleği."), .safe)
        rule(P, "Node", ".cache/node/corepack", title: L("Corepack önbelleği"), L("Corepack'in indirdiği paket yöneticisi sürümleri."), .safe)
        rule(P, "pip", "Library/Caches/pip", title: L("pip önbelleği"), L("İndirilmiş Python paketleri."), .safe)
        rule(P, "pip", ".cache/pip", title: L("pip önbelleği"), L("İndirilmiş Python paketleri."), .safe)
        rule(P, "uv", ".cache/uv", title: L("uv önbelleği"), L("uv paket önbelleği; `uv cache clean` ile temizlenir."), .safe,
             .command(tool: "uv", args: ["cache", "clean"], fallbackTrash: true))
        rule(P, "uv", "Library/Caches/uv", title: L("uv önbelleği"), L("uv paket önbelleği."), .safe, .command(tool: "uv", args: ["cache", "clean"], fallbackTrash: true))
        rule(P, "Poetry", "Library/Caches/pypoetry/cache", title: L("Poetry önbelleği"), L("Poetry indirme önbelleği."), .safe)
        rule(P, "Poetry", "Library/Caches/pypoetry/artifacts", title: L("Poetry paketleri"), L("Poetry paket önbelleği."), .safe)
        rule(P, "Poetry", "Library/Caches/pypoetry/virtualenvs/*", title: L("Poetry ortamı {name}"),
             L("Bir projenin sanal ortamı. Proje artık yoksa ya da kullanmıyorsan sil; `poetry install` yeniden kurar."), .suggest)
        rule(P, "Pipenv", "Library/Caches/pipenv", title: L("Pipenv önbelleği"), L("Pipenv önbelleği."), .safe)
        rule(P, "Pipenv", ".local/share/virtualenvs/*", title: L("Pipenv ortamı {name}"), L("Bir projenin sanal ortamı; kullanmıyorsan sil."), .suggest)
        rule(P, "pre-commit", ".cache/pre-commit", title: L("pre-commit ortamları"), L("pre-commit kancalarının ortamları; yeniden kurulur."), .safe)
        for base in ["miniconda3", "anaconda3", "miniforge3", "mambaforge", "opt/anaconda3", "opt/miniconda3", ".conda"] {
            let root = h(base)
            guard isDir(root) else { continue }
            let pk = root + "/pkgs"
            if exists(pk) {
                let st = size(pk)
                let conda = root + "/bin/conda"
                if st.bytes >= 1_000_000 {
                    add(FullItem(section: P, group: "Conda", title: L("Conda paket önbelleği (%@)", base), path: pk, bytes: st.bytes, lastUsed: st.newest,
                                 explain: L("`conda clean --all` kullanılmayan paketleri ve indirmeleri siler; ortamlar bozulmaz. Kazanç gösterilenden az olabilir."),
                                 safety: .safe, removal: fm.isExecutableFile(atPath: conda) ? .command(tool: conda, args: ["clean", "--all", "--yes"], fallbackTrash: false) : .none))
                }
            }
            for env in list(root + "/envs") {
                let p = root + "/envs/" + env
                let st = size(p)
                guard st.bytes >= 10_000_000 else { continue }
                add(FullItem(section: P, group: "Conda", title: L("Conda ortamı %@", env), path: p, bytes: st.bytes, lastUsed: accessDate(p + "/bin") ?? st.newest,
                             explain: L("Bir conda ortamı. Kullanmıyorsan `conda env remove -n %@` ile (ya da buradan) silebilirsin.", env),
                             safety: .suggest, removal: .trash))
            }
        }
        rule(P, "Cargo", ".cargo/registry/cache", title: L("Cargo indirme önbelleği"), L("İndirilmiş crate arşivleri; yeniden indirilir."), .safe)
        rule(P, "Cargo", ".cargo/registry/src", title: L("Cargo kaynak klasörleri"), L("Açılmış crate kaynakları; yeniden açılır."), .safe)
        rule(P, "Cargo", ".cargo/git/checkouts", title: L("Cargo git kopyaları"), L("Git bağımlılıklarının çalışma kopyaları."), .safe)
        rule(P, "Cargo", ".cargo/git/db", title: L("Cargo git veritabanı"), L("Git bağımlılıklarının çıplak depoları; yeniden klonlanır."), .caution)
        rule(P, "Go", "Library/Caches/go-build", title: L("Go derleme önbelleği"), L("Go derleme önbelleği; `go clean -cache`."), .safe,
             .command(tool: "go", args: ["clean", "-cache"], fallbackTrash: true))
        rule(P, "Go", "go/pkg/mod", title: L("Go modül önbelleği"), L("İndirilmiş Go modülleri; `go clean -modcache` ile silinir, yeniden indirilir."), .caution,
             .command(tool: "go", args: ["clean", "-modcache"], fallbackTrash: false))
        rule(P, "Composer", "Library/Caches/composer", title: L("Composer önbelleği"), L("PHP paket önbelleği."), .safe)
        rule(P, "Composer", ".composer/cache", title: L("Composer önbelleği"), L("PHP paket önbelleği."), .safe)
        rule(P, "Composer", ".cache/composer", title: L("Composer önbelleği"), L("PHP paket önbelleği."), .safe)
        rule(P, "RubyGems", ".gem", title: L("Kullanıcı gem'leri"), L("Ruby gem'leri. Eski sürümleri `gem cleanup` ile temizleyebilirsin."), .suggest, .none, minBytes: 50_000_000)
        rule(P, "Bundler", ".bundle/cache", title: L("Bundler önbelleği"), L("Bundler indirme önbelleği."), .safe)
        rule(P, "Homebrew", "Library/Caches/Homebrew", title: L("Homebrew indirme önbelleği"), L("Kurulumdan kalan indirmeler; gerekmez."), .safe)
        rule(P, "Homebrew", "Library/Logs/Homebrew", title: L("Homebrew günlükleri"), L("Homebrew kurulum günlükleri."), .safe)
        if let r = run("brew", ["cleanup", "-n", "--prune=all"], timeout: 120), r.succeeded, let b = CleanerRules.brewFreeBytes(r.stdout), b > 0 {
            add(FullItem(section: P, group: "Homebrew", title: L("Homebrew eski paket sürümleri"), path: nil, bytes: b,
                         explain: L("Güncellenmiş paketlerin eski sürümleri; `brew cleanup` ile silinir. (Tutar indirme önbelleğiyle kısmen çakışabilir.)"),
                         safety: .safe, removal: .command(tool: "brew", args: ["cleanup", "--prune=all"], fallbackTrash: false), id: "pkg:brewcleanup"))
        }
        rule(P, "NuGet", ".nuget/packages", title: L("NuGet paketleri"), L(".NET paket önbelleği; yeniden indirilir."), .caution,
             .command(tool: "dotnet", args: ["nuget", "locals", "all", "--clear"], fallbackTrash: true))
        rule(P, ".NET", ".dotnet/toolResolverCache", title: L(".NET araç önbelleği"), L(".NET araç önbelleği."), .safe)
        // Tarayıcı ikilileri (test araçları)
        for (rel, group) in [("Library/Caches/ms-playwright", "Playwright"), (".cache/ms-playwright", "Playwright")] {
            let root = h(rel)
            let names = list(root).filter { !$0.hasPrefix(".") }
            var byKind: [String: [String]] = [:]
            for n in names { byKind[n.components(separatedBy: "-").dropLast().joined(separator: "-").isEmpty ? n : n.components(separatedBy: "-").dropLast().joined(separator: "-"), default: []].append(n) }
            for (_, ns) in byKind {
                let old = FullRules.olderThanNewest(ns, keep: 1)
                for n in ns {
                    let p = root + "/" + n
                    let st = size(p)
                    guard st.bytes >= 1_000_000 else { continue }
                    add(FullItem(section: P, group: group, title: n, path: p, bytes: st.bytes, lastUsed: st.newest,
                                 explain: old.contains(n) ? L("Eski tarayıcı sürümü; güncel Playwright kullanmıyor.") : L("Güncel test tarayıcısı; silinirse `npx playwright install` yeniden indirir."),
                                 safety: old.contains(n) ? .safe : .caution, removal: .trash))
                }
            }
        }
        rule(P, "Puppeteer", ".cache/puppeteer", title: L("Puppeteer tarayıcıları"), L("Puppeteer'ın indirdiği Chrome; gerekirse yeniden indirilir."), .safe)
        let cy = h("Library/Caches/Cypress")
        // Mole (tw93/Mole, GPL-3.0) ile karşılaştırma sonucu eklenen geliştirici önbellekleri: hepsi yeniden indirilir/oluşur.
        let moleCaches: [(String, String, String)] = [
            (".cache/bazel", "Bazel", L("Bazel disk önbelleği; sonraki derlemede yeniden oluşur.")),
            (".cache/zig", "Zig", L("Zig derleme önbelleği; yeniden oluşur.")),
            (".cache/terraform", "Terraform", L("Terraform eklenti/sağlayıcı önbelleği; yeniden indirilir.")),
            (".cache/ruff", "Ruff", L("Ruff önbelleği; yeniden oluşur.")),
            (".cache/mypy", "MyPy", L("MyPy tür denetimi önbelleği; yeniden oluşur.")),
            (".cache/eslint", "ESLint", L("ESLint önbelleği; yeniden oluşur.")),
            (".cache/prisma", "Prisma", L("Prisma motor önbelleği; yeniden indirilir.")),
            (".cache/swift-package-manager", "SwiftPM", L("Swift paket yöneticisi önbelleği; yeniden indirilir.")),
            (".cache/curl", "curl", L("curl indirme önbelleği.")),
            (".cache/wget", "wget", L("wget indirme önbelleği.")),
            ("Library/Caches/curl", "curl", L("curl indirme önbelleği.")),
            ("Library/Caches/wget", "wget", L("wget indirme önbelleği.")),
            (".hex/cache", "Hex", L("Elixir Hex paket önbelleği; yeniden indirilir.")),
            (".opam/download-cache", "Opam", L("OCaml opam indirme önbelleği; yeniden indirilir.")),
            (".pyenv/cache", "pyenv", L("pyenv indirme önbelleği; yeniden indirilir.")),
            (".rbenv/cache", "rbenv", L("ruby-build indirme önbelleği; yeniden indirilir.")),
            (".tnpm/_cacache", "tnpm", L("tnpm paket önbelleği; yeniden indirilir.")),
            (".oh-my-zsh/cache", "Oh My Zsh", L("Oh My Zsh önbelleği; yeniden oluşur.")),
            (".kube/cache/discovery", "Kubernetes", L("kubectl keşif önbelleği; yeniden alınır. Kimlik belirteçleri bu klasörde değildir.")),
            (".kube/cache/http", "Kubernetes", L("kubectl HTTP önbelleği; yeniden alınır. Kimlik belirteçleri bu klasörde değildir.")),
            (".expo/expo-go", "Expo", L("Expo Go önbelleği; yeniden indirilir.")),
            (".expo/ios-simulator-app-cache", "Expo", L("Expo simülatör uygulaması önbelleği; yeniden indirilir.")),
            (".expo/template-cache", "Expo", L("Expo şablon önbelleği; yeniden indirilir.")),
            (".sonar/cache", "SonarQube", L("SonarScanner indirme önbelleği; yeniden indirilir.")),
            (".cache/vite", "Vite", L("Vite önbelleği; yeniden oluşur.")),
            (".cache/webpack", "webpack", L("webpack önbelleği; yeniden oluşur.")),
            (".bun/install/cache", "Bun", L("Bun paket önbelleği; yeniden indirilir.")),
        ]
        for (rel, group, explain) in moleCaches {
            rule(P, group, rel, title: L("%@ önbelleği", group), explain, .safe)
        }
        let cyNames = list(cy)
        let cyOld = FullRules.olderThanNewest(cyNames, keep: 1)
        for n in cyNames {
            rule(P, "Cypress", "Library/Caches/Cypress/" + n, title: L("Cypress %@", n),
                 cyOld.contains(n) ? L("Eski Cypress sürümü.") : L("Güncel Cypress ikilisi; silinirse yeniden indirilir."), cyOld.contains(n) ? .safe : .caution)
        }
    }

    // MARK: - Sürüm yöneticileri

    private struct Refs {
        var project: [String: [(version: String, project: String)]] = [:]
        var defaults: [String: [String]] = [:]
    }

    private func buildRefs() -> Refs {
        var r = Refs()
        for f in refFiles {
            let name = (f as NSString).lastPathComponent
            guard let content = try? String(contentsOfFile: f, encoding: .utf8), content.count < 20_000 else { continue }
            let dir = (f as NSString).deletingLastPathComponent
            for (tool, v) in FullRules.parseRefs(fileName: name, content: content) {
                if dir == home { r.defaults[tool, default: []].append(v) } else { r.project[tool, default: []].append((v, display(dir))) }
            }
        }
        func read(_ rel: String) -> String? { (try? String(contentsOfFile: h(rel), encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) }
        func addDef(_ t: String, _ v: String?) { if let v = v, !v.isEmpty { r.defaults[t, default: []].append(v) } }
        // nvm varsayılanı (takma adları çöz)
        if var a = read(".nvm/alias/default") {
            for _ in 0..<5 { if let next = read(".nvm/alias/" + a) { a = next } else { break } }
            if a == "node" || a == "stable" { a = list(h(".nvm/versions/node")).max { FullRules.lessThan(FullRules.versionNumbers($0), FullRules.versionNumbers($1)) } ?? a }
            addDef("node", a)
        }
        for d in [h(".local/share/fnm/aliases/default"), h("Library/Application Support/fnm/aliases/default"), h(".fnm/aliases/default")] {
            if let dest = try? fm.destinationOfSymbolicLink(atPath: d) { addDef("node", dest.components(separatedBy: "/").first { $0.hasPrefix("v") }) }
        }
        if let data = fm.contents(atPath: h(".volta/tools/user/platform.json")), let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let node = o["node"] as? [String: Any] { addDef("node", node["runtime"] as? String) }
        for l in (read(".pyenv/version") ?? "").components(separatedBy: .newlines) { addDef("python", l.trimmingCharacters(in: .whitespaces)) }
        addDef("ruby", read(".rbenv/version"))
        if let a = read(".rvm/config/alias") { for l in a.components(separatedBy: .newlines) where l.hasPrefix("default=") { addDef("ruby", String(l.dropFirst(8))) } }
        addDef("go", read(".goenv/version"))
        addDef("java", read(".jenv/version"))
        if let s = read(".rustup/settings.toml") {
            for l in s.components(separatedBy: .newlines) where l.hasPrefix("default_toolchain") {
                addDef("rust", l.split(separator: "=", maxSplits: 1).last.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\" ")) })
            }
        }
        if let s = read(".config/mise/config.toml") { for (t, v) in FullRules.parseRefs(fileName: "mise.toml", content: s) { addDef(t, v) } }
        return r
    }

    private func versionCollector(_ refs: Refs, manager: String, tool: String, root: String, filter: (String) -> Bool = { _ in true },
                                  extraDefaults: [String] = [], removal: (String, String) -> FullRemoval, explainName: String) {
        guard isDir(root) else { return }
        for n in list(root) where filter(n) {
            let p = root + "/" + n
            if isSymlink(p) || !isDir(p) { continue }
            let st = size(p)
            guard st.bytes >= 1_000_000 else { continue }
            let defs = (refs.defaults[tool] ?? []) + extraDefaults
            let isDefault = defs.contains { FullRules.versionMatches(installed: n, ref: $0) }
            let users = (refs.project[tool] ?? []).filter { FullRules.versionMatches(installed: n, ref: $0.version) }.map { $0.project }
            let last = [accessDate(p + "/bin"), accessDate(p)].compactMap { $0 }.max()
            let v = FullRules.versionVerdict(isDefault: isDefault, referencedBy: Array(Set(users)).sorted(), lastUsed: last, now: now)
            add(FullItem(section: .versions, group: manager, title: L("%@ %@", explainName, n), path: p, bytes: st.bytes, lastUsed: last,
                         explain: L("%@ ile kurulmuş %@ sürümü.", manager, explainName), safety: v.safety,
                         removal: v.removable ? removal(n, p) : .none, note: v.note))
        }
    }

    private func collectVersions() {
        let refs = buildRefs()
        let cmd: (String, [String]) -> FullRemoval = { t, a in .command(tool: t, args: a, fallbackTrash: true) }
        versionCollector(refs, manager: "nvm", tool: "node", root: h(".nvm/versions/node"), removal: { _, _ in .trash }, explainName: "Node.js")
        rule(.versions, "nvm", ".nvm/.cache", title: L("nvm indirme önbelleği"), L("nvm'in indirdiği Node arşivleri; gerekmez."), .safe)
        for root in [h(".local/share/fnm/node-versions"), h("Library/Application Support/fnm/node-versions"), h(".fnm/node-versions")] {
            versionCollector(refs, manager: "fnm", tool: "node", root: root, removal: { n, _ in cmd("fnm", ["uninstall", n]) }, explainName: "Node.js")
        }
        versionCollector(refs, manager: "Volta", tool: "node", root: h(".volta/tools/image/node"), removal: { _, _ in .trash }, explainName: "Node.js")
        if scanSystemPaths {
            versionCollector(refs, manager: "n", tool: "node", root: "/usr/local/n/versions/node", removal: { _, _ in .none }, explainName: "Node.js")
        }
        versionCollector(refs, manager: "pyenv", tool: "python", root: h(".pyenv/versions"), removal: { n, _ in cmd("pyenv", ["uninstall", "-f", n]) }, explainName: "Python")
        versionCollector(refs, manager: "rbenv", tool: "ruby", root: h(".rbenv/versions"), removal: { n, _ in cmd("rbenv", ["uninstall", "-f", n]) }, explainName: "Ruby")
        versionCollector(refs, manager: "RVM", tool: "ruby", root: h(".rvm/rubies"), filter: { $0 != "default" }, removal: { n, _ in cmd("rvm", ["remove", n]) }, explainName: "Ruby")
        versionCollector(refs, manager: "goenv", tool: "go", root: h(".goenv/versions"), removal: { n, _ in cmd("goenv", ["uninstall", "-f", n]) }, explainName: "Go")
        for plugin in list(h(".asdf/installs")) {
            let t = FullRules.canonicalTool(plugin)
            versionCollector(refs, manager: "asdf", tool: t, root: h(".asdf/installs/" + plugin), removal: { n, _ in cmd("asdf", ["uninstall", plugin, n]) }, explainName: plugin)
        }
        for t in list(h(".local/share/mise/installs")) {
            let canon = FullRules.canonicalTool(t)
            versionCollector(refs, manager: "mise", tool: canon, root: h(".local/share/mise/installs/" + t), filter: { $0 != "latest" },
                             removal: { n, _ in cmd("mise", ["uninstall", "\(t)@\(n)"]) }, explainName: t)
        }
        for c in list(h(".sdkman/candidates")) {
            let root = h(".sdkman/candidates/" + c)
            let cur = (try? fm.destinationOfSymbolicLink(atPath: root + "/current")).map { ($0 as NSString).lastPathComponent }
            versionCollector(refs, manager: "SDKMAN!", tool: FullRules.canonicalTool(c), root: root, filter: { $0 != "current" },
                             extraDefaults: cur.map { [$0] } ?? [], removal: { _, _ in .trash }, explainName: c)
        }
        var rustDefaults: [String] = []
        if let r = run("rustup", ["default"], timeout: 10), r.succeeded { rustDefaults.append(r.stdout.components(separatedBy: " ").first ?? "") }
        versionCollector(refs, manager: "rustup", tool: "rust", root: h(".rustup/toolchains"), extraDefaults: rustDefaults,
                         removal: { n, _ in cmd("rustup", ["toolchain", "uninstall", n]) }, explainName: L("Rust araç zinciri"))
        rule(.versions, "rustup", ".rustup/downloads", title: L("rustup indirmeleri"), L("Yarım kalmış rustup indirmeleri."), .safe)
        rule(.versions, "rustup", ".rustup/tmp", title: L("rustup geçici dosyaları"), L("rustup geçici dosyaları."), .safe)
        // Claude Code / benzeri araçların eski sürümleri
        let ccv = h(".local/share/claude/versions")
        let ccNames = list(ccv)
        for n in FullRules.olderThanNewest(ccNames, keep: 1).sorted() {
            rule(.versions, "Claude Code", ".local/share/claude/versions/" + n, title: L("Claude Code %@", n), L("Claude Code'un eski sürümü; yenisi kurulu."), .safe)
        }
        guard scanSystemPaths else { return }
        // Java (yönetici izni gerekir → yalnızca öneri)
        for n in list("/Library/Java/JavaVirtualMachines") {
            let p = "/Library/Java/JavaVirtualMachines/" + n
            let st = size(p)
            let users = (refs.project["java"] ?? []).filter { FullRules.versionMatches(installed: n, ref: $0.version) }.map { $0.project }
            add(FullItem(section: .versions, group: "Java", title: n, path: p, bytes: st.bytes, lastUsed: accessDate(p),
                         explain: L("Sistem genelinde kurulu JDK. Silmek için yönetici izni gerekir: sudo rm -rf \"%@\"", p),
                         safety: .suggest, removal: .none, note: users.first.map { L("projede kullanılıyor: %@", $0) } ?? ""))
        }
        // Xcode sürümleri
        let active = run("/usr/bin/xcode-select", ["-p"], timeout: 5)?.stdout.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let xcodes = list("/Applications").filter { $0.hasPrefix("Xcode") && $0.hasSuffix(".app") }
        if xcodes.count > 1 || runTools {
            for n in xcodes {
                let p = "/Applications/" + n
                let isActive = active.hasPrefix(p)
                let st = size(p)
                add(FullItem(section: .versions, group: "Xcode", title: n, path: p, bytes: st.bytes, lastUsed: accessDate(p),
                             explain: isActive ? L("Etkin Xcode (xcode-select).") : L("Etkin olmayan Xcode kopyası; kullanmıyorsan Uygulamalar'dan silebilirsin."),
                             safety: .suggest, removal: .none, note: isActive ? L("etkin") : (xcodes.count > 1 ? L("Bunu kullanmıyorsun, silebilirsin.") : "")))
            }
        }
    }

    // MARK: - Yapay zekâ

    private func collectAI() {
        let A = FullSection.ai
        // Hugging Face
        var hubs = [h(".cache/huggingface/hub")]
        if let e = ProcessInfo.processInfo.environment["HF_HUB_CACHE"] { hubs.append(e) }
        if let e = ProcessInfo.processInfo.environment["HF_HOME"] { hubs.append(e + "/hub") }
        for hub in Array(Set(hubs)) where isDir(hub) {
            for repo in list(hub) where repo.hasPrefix("models--") || repo.hasPrefix("datasets--") || repo.hasPrefix("spaces--") {
                let p = hub + "/" + repo
                let st = size(p)
                guard st.bytes >= 1_000_000 else { continue }
                let parts = repo.components(separatedBy: "--")
                let kind = parts.first == "datasets" ? L("veri kümesi") : (parts.first == "spaces" ? "space" : "model")
                let name = parts.dropFirst().joined(separator: "/")
                let snaps = list(p + "/snapshots")
                let refsDir = p + "/refs"
                let current = Set(list(refsDir, hidden: false).compactMap { try? String(contentsOfFile: refsDir + "/" + $0, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines) })
                let oldRevs = snaps.filter { !current.contains($0) }
                let last = accessDate(p + "/snapshots") ?? st.newest
                let old = current.isEmpty ? (0, 0) : hfOldBytes(repo: p, keep: Array(current))
                var note = snaps.count > 1 ? L("%@ revizyon", snaps.count) : ""
                if !oldRevs.isEmpty && !current.isEmpty { note += (note.isEmpty ? "" : " · ") + L("%@ eski revizyon", oldRevs.count) }
                add(FullItem(section: A, group: "Hugging Face", title: "\(kind): \(name)", path: p, bytes: st.bytes, lastUsed: last,
                             explain: L("Hugging Face'ten indirilmiş %@. Silinirse bir dahaki kullanımda yeniden indirilir.", kind),
                             safety: .caution, removal: .trash, note: note))
                if old.1 > 0 && old.0 > 0 {
                    var it = FullItem(section: A, group: "Hugging Face", title: L("%@: eski revizyonlar (%@)", name, old.1), path: p + "/snapshots", bytes: old.0, lastUsed: last,
                                      explain: L("Aynı modelin eski sürümleri; güncel revizyon kalır (hf cache delete ile aynı iş)."),
                                      safety: .safe, removal: .hfPrune(keep: Array(current)), id: "ai:hfold:" + p)
                    it.nested = true
                    items.append(it)
                }
            }
            cover(hub, size(hub).bytes)
        }
        for (rel, title) in [(".cache/huggingface/xet", L("HF Xet önbelleği")), (".cache/huggingface/datasets", L("HF datasets önbelleği")),
                             (".cache/huggingface/transformers", L("transformers eski önbelleği")), (".cache/huggingface/diffusers", L("diffusers eski önbelleği")),
                             (".cache/huggingface/assets", L("HF varlıkları"))] {
            rule(A, "Hugging Face", rel, title: title, L("Hugging Face önbelleği; gerekirse yeniden indirilir."), .caution)
        }
        // Ollama: manifest dosyalarından model boyutları (CLI gerekmez)
        let om = h(".ollama/models")
        if isDir(om + "/manifests") {
            let ollama = tool("ollama")
            let en = fm.enumerator(atPath: om + "/manifests")
            while let rel = en?.nextObject() as? String {
                let p = om + "/manifests/" + rel
                guard !isDir(p), let data = fm.contents(atPath: p),
                      let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                var b: Int64 = (((o["config"] as? [String: Any])?["size"]) as? NSNumber)?.int64Value ?? 0
                for l in (o["layers"] as? [[String: Any]]) ?? [] { b += (l["size"] as? NSNumber)?.int64Value ?? 0 }
                let comps = rel.components(separatedBy: "/")
                guard comps.count >= 4 else { continue }
                let name = (comps[0] == "registry.ollama.ai" && comps[1] == "library") ? "\(comps[2]):\(comps[3])" : comps.joined(separator: "/").replacingOccurrences(of: "/" + comps.last!, with: ":" + comps.last!)
                let mtime = (try? fm.attributesOfItem(atPath: p))?[.modificationDate] as? Date
                add(FullItem(section: A, group: "Ollama", title: name, path: nil, bytes: b, lastUsed: mtime,
                             explain: L("Ollama modeli. `ollama rm %@` ile silinir; ortak katmanlar başka modellerce kullanılıyorsa daha az yer açılır.", name),
                             safety: .caution, removal: ollama != nil ? .command(tool: ollama!, args: ["rm", name], fallbackTrash: false) : .none,
                             note: ollama == nil ? L("ollama komutu bulunamadı") : "", id: "ai:ollama:" + name))
            }
            cover(om, size(om).bytes)
        }
        for rel in [".lmstudio/models/*/*", ".cache/lm-studio/models/*/*"] {
            rule(A, "LM Studio", rel, title: L("LM Studio: {name}"), L("LM Studio'ya indirilmiş model; silinirse yeniden indirilmesi gerekir."), .caution)
        }
        rule(A, "GPT4All", "Library/Application Support/nomic.ai/GPT4All/*.gguf", title: L("GPT4All: {name}"), L("GPT4All modeli."), .caution)
        rule(A, "Jan", "jan/models/*", title: L("Jan: {name}"), L("Jan'a indirilmiş model."), .caution)
        rule(A, "Jan", "Library/Application Support/Jan/data/models/*/*", title: L("Jan: {name}"), L("Jan'a indirilmiş model."), .caution)
        rule(A, "Jan", "Library/Application Support/Jan/data/llamacpp/models/*", title: L("Jan: {name}"), L("Jan'a indirilmiş model."), .caution)
        rule(A, "Msty", "Library/Application Support/Msty/models", title: L("Msty modelleri"), L("Msty'nin indirdiği modeller."), .caution)
        rule(A, "DiffusionBee", ".diffusionbee", title: L("DiffusionBee modelleri"), L("DiffusionBee modelleri."), .caution)
        rule(A, "Draw Things", "Library/Containers/com.liuliu.draw-things/Data/Documents/Models", title: L("Draw Things modelleri"), L("Draw Things modelleri."), .caution)
        for root in modelRoots {
            let models = root + "/models"
            guard isDir(models) else { continue }
            let st = size(models)
            guard st.bytes >= 100_000_000 else { continue }
            add(FullItem(section: A, group: (root as NSString).lastPathComponent, title: L("%@ modelleri", (root as NSString).lastPathComponent), path: models,
                         bytes: st.bytes, lastUsed: st.newest,
                         explain: L("Stable Diffusion / ComfyUI model klasörü (checkpoint, LoRA, VAE). İçine bakıp kullanmadıklarını sil."), safety: .suggest, removal: .trash))
        }
        rule(A, "PyTorch", ".cache/torch", title: L("PyTorch hub önbelleği"), L("torch.hub ile indirilmiş modeller ve ağırlıklar."), .caution)
        rule(A, "Whisper", ".cache/whisper", title: L("Whisper modelleri"), L("OpenAI Whisper konuşma modelleri; gerekirse yeniden indirilir."), .caution)
        rule(A, "Keras", ".keras/models", title: L("Keras modelleri"), L("Keras uygulama ağırlıkları."), .caution)
        rule(A, "Keras", ".keras/datasets", title: L("Keras veri kümeleri"), L("Keras örnek veri kümeleri."), .caution)
        rule(A, "llama.cpp", ".cache/llama.cpp", title: L("llama.cpp önbelleği"), L("llama.cpp'nin indirdiği GGUF modeller."), .caution)
        rule(A, "CLIP", ".cache/clip", title: L("CLIP modelleri"), L("CLIP model ağırlıkları."), .caution)
        rule(A, "Ultralytics", ".config/Ultralytics", title: L("Ultralytics"), L("YOLO ayarları ve indirilen dosyalar."), .caution, minBytes: 50_000_000)
        rule(A, "MLX", ".cache/mlx", title: L("MLX önbelleği"), L("MLX modelleri/önbelleği."), .caution)
        rule(A, "Kaggle", ".cache/kagglehub", title: L("KaggleHub önbelleği"), L("KaggleHub'dan indirilmiş modeller ve veri kümeleri."), .caution)
        // Uygulama önbellekleri
        rule(A, "Claude", "Library/Application Support/Claude/vm_bundles", title: L("Claude sanal makine paketleri"),
             L("Claude masaüstünün kod çalıştırma ortamı; gerektiğinde yeniden indirilir."), .caution)
        rule(A, "Claude", ".claude/debug", title: L("Claude Code hata ayıklama günlükleri"), L("Claude Code'un hata ayıklama günlükleri."), .safe)
        rule(A, "Claude", ".claude/shell-snapshots", title: L("Claude Code kabuk anlık görüntüleri"), L("Geçici kabuk durumları."), .safe)
        rule(A, "Claude", ".claude/todos", title: L("Claude Code eski görev listeleri"), L("Biten oturumların görev listeleri."), .safe)
        rule(A, "Codex", ".codex/log", title: L("Codex günlükleri"), L("Codex CLI günlükleri."), .safe)
        rule(A, "Copilot", ".config/github-copilot", title: L("GitHub Copilot"), L("Copilot dil sunucusu dosyaları."), .caution, minBytes: 50_000_000)
        rule(A, "Cursor", ".cursor-server", title: L("Cursor uzak sunucu"), L("Uzak geliştirme sunucusu dosyaları; yeniden kurulur."), .caution)
        rule(A, "VS Code", ".vscode-server", title: L("VS Code uzak sunucu"), L("Uzak geliştirme sunucusu dosyaları; yeniden kurulur."), .caution)
        // Model dosyaları (bilinen yerler dışında)
        for f in bigFiles where !isInsideCovered(f.path) {
            let ext = (f.path as NSString).pathExtension.lowercased()
            guard Self.modelExtensions.contains(ext), ext != "bin" || f.bytes >= 1_000_000_000 else { continue }
            let rel = PathGuard.display(f.path, home: home)
            if rel.hasPrefix("~/Library/") && !rel.hasPrefix("~/Library/Application Support/") { continue }
            add(FullItem(section: A, group: L("Model dosyaları"), title: (f.path as NSString).lastPathComponent, path: f.path, bytes: f.bytes,
                         lastUsed: Date(timeIntervalSince1970: TimeInterval(f.mtime)),
                         explain: L("Büyük model dosyası (%@). Hâlâ kullanıyor musun?", ext.uppercased()), safety: .suggest, removal: .trash))
        }
    }

    /// HF deposunda yalnızca eski revizyonların kullandığı blobların boyutu ve eski revizyon sayısı.
    func hfOldBytes(repo: String, keep: [String]) -> (Int64, Int) {
        let snaps = list(repo + "/snapshots")
        var keepBlobs = Set<String>(), oldBlobs = Set<String>()
        var oldCount = 0
        for s in snaps {
            let isKeep = keep.contains(s)
            if !isKeep { oldCount += 1 }
            let en = fm.enumerator(atPath: repo + "/snapshots/" + s)
            while let rel = en?.nextObject() as? String {
                let p = repo + "/snapshots/" + s + "/" + rel
                guard let dest = try? fm.destinationOfSymbolicLink(atPath: p) else { continue }
                let blob = (dest as NSString).lastPathComponent
                if isKeep { keepBlobs.insert(blob) } else { oldBlobs.insert(blob) }
            }
        }
        var b: Int64 = 0
        for blob in oldBlobs.subtracting(keepBlobs) { b += DiskUsage.measure(repo + "/blobs/" + blob).bytes }
        return (b, oldCount)
    }

    // MARK: - Docker ve sanal makineler

    private func collectContainersVMs() {
        let A = FullSection.ai
        if let r = run("docker", ["system", "df", "--format", "{{.Type}}\t{{.Reclaimable}}"], timeout: 30), r.succeeded {
            let rec = CleanerRules.dockerReclaimable(r.stdout)
            let defs: [(String, String, String, FullSafety, [String])] = [
                ("Build Cache", L("Docker derleme önbelleği"), L("İmaj derlerken biriken katmanlar; bir sonraki derleme biraz yavaşlar."), .safe, ["builder", "prune", "-af"]),
                ("Images", L("Docker: kullanılmayan imajlar"), L("Hiçbir kapsayıcının kullanmadığı imajlar; gerekirse yeniden çekilir."), .caution, ["image", "prune", "-af"]),
                ("Containers", L("Docker: durmuş kapsayıcılar"), L("Çalışmayan kapsayıcılar ve içlerindeki değişiklikler silinir."), .caution, ["container", "prune", "-f"]),
                ("Local Volumes", L("Docker: kullanılmayan birimler"), L("Kapsayıcıya bağlı olmayan birimler — veritabanı verisi olabilir! Emin değilsen silme."), .suggest, ["volume", "prune", "-f"]),
            ]
            for d in defs {
                let b = rec[d.0] ?? 0
                guard b > 0 else { continue }
                add(FullItem(section: A, group: "Docker", title: d.1, path: nil, bytes: b, explain: d.2, safety: d.3,
                             removal: .command(tool: "docker", args: d.4, fallbackTrash: false), id: "ai:docker:" + d.0))
            }
        } else if tool("docker") != nil && runTools {
            notes.append(L("Docker kurulu ama çalışmıyor: imaj/önbellek boyutları okunamadı (Docker'ı açıp yeniden tara)."))
        }
        for rel in ["Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw", "Library/Containers/com.docker.docker/Data/vms/0/data/Docker.qcow2"] {
            let p = h(rel)
            guard exists(p) else { continue }
            let b = DiskUsage.measure(p).bytes
            add(FullItem(section: A, group: "Docker", title: L("Docker sanal diski"), path: p, bytes: b,
                         explain: L("Docker Desktop'ın tüm imaj/kapsayıcı/birimlerini tutan disk dosyası (gerçekte kapladığı alan). Küçültmek için yukarıdaki temizlikleri yap; tamamen sıfırlamak: Docker Desktop › Troubleshoot › Clean / Purge data."),
                         safety: .suggest, removal: .none))
        }
        rule(A, "Colima", ".colima", title: L("Colima sanal makineleri"), L("Colima VM diskleri. Kullanmıyorsan `colima delete` ile sil."), .suggest, .none)
        rule(A, "Lima", ".lima", title: L("Lima sanal makineleri"), L("Lima VM diskleri. Kullanmıyorsan `limactl delete <ad>` ile sil."), .suggest, .none)
        for p in glob("Library/Group Containers/*dev.orbstack*") {
            let st = size(p)
            guard st.bytes > 100_000_000 else { continue }
            add(FullItem(section: A, group: "OrbStack", title: L("OrbStack verisi"), path: p, bytes: st.bytes, lastUsed: st.newest,
                         explain: L("OrbStack'in Linux makineleri ve Docker verisi. OrbStack içinden temizle."), safety: .suggest, removal: .none))
        }
        rule(A, "Podman", ".local/share/containers", title: L("Podman verisi"), L("Podman imajları ve makineleri. `podman system prune` / `podman machine rm`."), .suggest, .none)
        rule(A, "UTM", "Library/Containers/com.utmapp.UTM/Data/Documents", title: L("UTM sanal makineleri"), L("UTM sanal makineleri."), .suggest, .none)
        rule(A, "Parallels", "Parallels", title: L("Parallels sanal makineleri"), L("Parallels Desktop sanal makineleri."), .suggest, .none)
        rule(A, "VirtualBox", "VirtualBox VMs", title: L("VirtualBox sanal makineleri"), L("VirtualBox sanal makineleri."), .suggest, .none)
    }

    // MARK: - Projeler

    private func marker(_ project: String, _ names: [String]) -> Bool { names.contains { exists(project + "/" + $0) } }

    private func collectProjects() {
        var activity: [String: Date?] = [:]
        for art in artifactDirs.sorted() {
            if cancel.isCancelled { return }
            if isInsideCovered(art) { continue }
            let name = (art as NSString).lastPathComponent
            let project = (art as NSString).deletingLastPathComponent
            let ok: Bool
            switch name {
            case "node_modules", ".next", ".nuxt", ".turbo", ".svelte-kit", ".parcel-cache", ".expo": ok = marker(project, ["package.json"])
            case "dist", "out": ok = marker(project, ["package.json"])
            case "build": ok = marker(project, ["package.json", "build.gradle", "build.gradle.kts", "CMakeLists.txt", "pubspec.yaml"])
            case "target": ok = marker(project, ["Cargo.toml", "pom.xml"])
            case ".venv", "venv": ok = marker(project, ["pyproject.toml", "requirements.txt", "setup.py", "Pipfile", "uv.lock"])
            case "Pods": ok = marker(project, ["Podfile"])
            case ".gradle": ok = marker(project, ["build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts"])
            case ".dart_tool": ok = marker(project, ["pubspec.yaml"])
            case ".build": ok = marker(project, ["Package.swift"])
            default: ok = false
            }
            guard ok else { continue }
            let st = size(art)
            guard st.bytes >= 20_000_000 else { continue }
            if activity[project] == nil { activity[project] = DiskUsage.newestActivity(project: project, excluding: Self.artifactNames) }
            let last = activity[project] ?? nil
            let idle = !CleanerRules.isRecent(last, days: projectIdleDays, now: now)
            var safety: FullSafety = .caution
            var removal: FullRemoval = .trash
            var note = idle ? L("proje %@ dokunulmamış", CleanerRules.ageText(last, now: now)) : L("aktif proje")
            if ["dist", "out", "build", "target"].contains(name), let why = GitGuard.check(target: art, home: home, requireIgnored: true) {
                removal = .none; safety = .suggest; note = why.text
            }
            if !idle { removal = .none; safety = .suggest }
            add(FullItem(section: .projects, group: display(project), title: name, path: art, bytes: st.bytes, lastUsed: last,
                         explain: Self.artifactExplain(name), safety: safety, removal: removal, note: note))
        }
    }

    static func artifactExplain(_ name: String) -> String {
        switch name {
        case "node_modules": return L("Bağımlılıklar; `npm install` / `pnpm install` yeniden kurar.")
        case ".venv", "venv": return L("Python sanal ortamı; bağımlılıklar yeniden kurulabilir.")
        case "Pods": return L("CocoaPods bağımlılıkları; `pod install` yeniden kurar.")
        case "target": return L("Rust/Maven derleme çıktısı; yeniden derlenir.")
        case ".gradle", "build": return L("Derleme çıktısı/önbelleği; yeniden derlenir.")
        default: return L("Derleme/önbellek klasörü; yeniden oluşturulur.")
        }
    }

    // MARK: - Uygulamalar

    private func owner(_ bundleish: String) -> String {
        if let n = appName(bundleish) { return n }
        let comps = bundleish.components(separatedBy: ".")
        if comps.count >= 3, let last = comps.last, !last.isEmpty { return last.prefix(1).uppercased() + last.dropFirst() }
        return bundleish
    }

    private func appCacheItem(_ p: String, bundle: String, group: String, minBytes: Int64 = 5_000_000) {
        if isInsideCovered(p) || isSymlink(p) { return }
        // İçinde zaten raporlanmış bir şey varsa (ör. Library/Caches/JetBrains) bütünü tekrar sayma.
        if covered.keys.contains(where: { PathGuard.isPath($0, under: p) && $0 != p }) { return }
        let st = size(p)
        guard st.bytes >= minBytes else { return }
        let o = owner(bundle)
        let apple = bundle.hasPrefix("com.apple.")
        let running = runningBundleIDs.contains(bundle)
        add(FullItem(section: .apps, group: group, title: o, path: p, bytes: st.bytes, lastUsed: st.newest,
                     explain: apple ? L("macOS bileşeni önbelleği (%@). Genellikle yeniden oluşur ama sistem bileşeni olduğu için dikkat.", bundle)
                                    : L("%@ önbelleği. Uygulama gerektiğinde yeniden oluşturur.", o),
                     safety: (apple || running) ? .caution : .safe, removal: .trash, note: running ? L("uygulama açık") : ""))
    }

    private func collectApps() {
        // Electron/Chromium uygulamaları: Application Support altındaki önbellek klasörleri
        let appSupport = h("Library/Application Support")
        let cacheLeaf: Set<String> = ["Cache", "Code Cache", "GPUCache", "CacheStorage", "ScriptCache", "DawnCache", "DawnGraphiteCache",
                                      "DawnWebGPUCache", "ShaderCache", "GrShaderCache", "PersistentCache", "component_crx_cache", "Crashpad"]
        for (p, st) in dirs where PathGuard.isPath(p, under: appSupport) && p != appSupport && st.bytes >= 5_000_000 {
            let leaf = (p as NSString).lastPathComponent
            guard cacheLeaf.contains(leaf) else { continue }
            if leaf == "Crashpad" && !exists(p + "/completed") { continue }
            let rel = String(p.dropFirst(appSupport.count + 1))
            let app = rel.components(separatedBy: "/").first ?? rel
            if app == "MobileSync" || app == "AddressBook" || app == "CallHistoryDB" { continue }
            if isInsideCovered(p) { continue }
            let running = runningBundleIDs.contains { $0.lowercased().hasSuffix("." + app.lowercased()) }
            add(FullItem(section: .apps, group: app, title: rel.components(separatedBy: "/").dropFirst().joined(separator: " › "), path: p, bytes: st.bytes,
                         lastUsed: st.newest > 0 ? Date(timeIntervalSince1970: TimeInterval(st.newest)) : nil,
                         explain: L("%@ uygulamasının tarayıcı önbelleği; yeniden oluşturulur.", app), safety: running ? .caution : .safe, removal: .trash,
                         note: running ? L("uygulama açık") : ""))
        }
        // ~/Library/Caches/*
        let caches = h("Library/Caches")
        for n in list(caches) {
            if n == "com.tolgahanayaz.workstationmode" { continue }
            appCacheItem(caches + "/" + n, bundle: n, group: L("Önbellekler"))
        }
        // Kapsayıcılar
        for bid in list(h("Library/Containers")) {
            appCacheItem(h("Library/Containers/\(bid)/Data/Library/Caches"), bundle: bid, group: L("Uygulama kapsayıcıları"))
        }
        for gid in list(h("Library/Group Containers")) {
            let parts = gid.components(separatedBy: ".")
            let bid = parts.first?.count == 10 ? parts.dropFirst().joined(separator: ".") : gid
            appCacheItem(h("Library/Group Containers/\(gid)/Library/Caches"), bundle: bid, group: L("Grup kapsayıcıları"))
        }
        // Günlükler ve çökme raporları: bkz. collectLogsAndDocuments (Günlük dosyaları bölümü).
    }

    // MARK: - Günlük ve belge dosyaları

    private func collectLogsAndDocuments() {
        let L_ = FullSection.logs
        let appGroup = L("Uygulama ve sistem günlükleri")
        // 1) ~/Library/Logs altındaki her uygulama klasörü (kendi günlüklerimiz hariç)
        let logs = h("Library/Logs")
        for n in list(logs) where !n.hasPrefix("Workstation") {
            let p = logs + "/" + n
            if isSymlink(p) || isInsideCovered(p) { continue }
            let st = size(p)
            guard st.bytes >= 1_000_000 else { continue }
            let safety = FullRules.logSafety(path: p, home: home, modified: st.newest, now: now)
            add(FullItem(section: L_, group: appGroup, title: n == "DiagnosticReports" ? L("Çökme raporları") : L("%@ günlükleri", n), path: p,
                         bytes: st.bytes, lastUsed: st.newest,
                         explain: n == "DiagnosticReports" ? L("Uygulama çökme ve takılma raporları; sorun ayıklamıyorsan gereksiz.")
                                                           : L("Uygulama günlükleri; sorun ayıklamıyorsan gereksiz. Uygulama gerekirse yenilerini yazar."),
                         safety: safety, removal: .trash, note: safety == .caution ? L("son 24 saatte yazıldı") : ""))
        }
        // 2) Uygulama kapsayıcılarının günlük klasörleri
        for bid in list(h("Library/Containers")) {
            let p = h("Library/Containers/\(bid)/Data/Library/Logs")
            guard exists(p), !isInsideCovered(p) else { continue }
            let st = size(p)
            guard st.bytes >= 5_000_000 else { continue }
            let safety = FullRules.logSafety(path: p, home: home, modified: st.newest, now: now)
            add(FullItem(section: L_, group: appGroup, title: L("%@ günlükleri", appName(bid) ?? bid), path: p, bytes: st.bytes, lastUsed: st.newest,
                         explain: L("Uygulamanın kendi günlük klasörü (kapsayıcı içinde)."), safety: safety, removal: .trash,
                         note: safety == .caution ? L("son 24 saatte yazıldı") : ""))
        }
        // 3) Diğer .log dosyaları (projeler, Belgeler, uygulama verisi …)
        var looseCount = 0
        for f in logFiles.sorted(by: { $0.bytes > $1.bytes }) where !FullRules.isDataStorePath(f.path) {
            let name = (f.path as NSString).lastPathComponent
            let logics = FullRules.mentionsLogics(name)
            guard f.bytes >= FullRules.looseLogMinBytes || logics, !isInsideCovered(f.path) else { continue }
            guard looseCount < 150 else { break }
            let modified = Date(timeIntervalSince1970: TimeInterval(f.mtime))
            let safety = FullRules.logSafety(path: f.path, home: home, modified: modified, now: now)
            let inApp = FullRules.isAppLogLocation(f.path, home: home)
            let group = logics ? "\"logics\"" : (inApp ? L("Uygulama günlükleri (diğer klasörler)") : L("Diğer .log dosyaları"))
            if add(FullItem(section: L_, group: group, title: display(f.path), path: f.path, bytes: f.bytes,
                            lastUsed: lastOpened(f.path) ?? modified,
                            explain: inApp ? L("Bir uygulamanın günlük klasöründeki dosya.") : L("Bir proje ya da aracın yazdığı günlük dosyası; içinde ihtiyacın olan bir kayıt olmadığından emin ol."),
                            safety: safety, removal: .trash, note: safety == .caution && inApp ? L("son 24 saatte yazıldı") : "", id: "log:" + f.path)) {
                looseCount += 1
            }
        }
        // 4) Belgeler: uzantı ya da Finder türü (Document, PDF …). Asla önceden seçilmez.
        var docs = docFiles
        for c in kindCandidates where FullRules.kindCheckAllowed(path: c.path, home: home) && !FullRules.isDataStorePath(c.path) {
            let name = (c.path as NSString).lastPathComponent
            if case .document(let g)? = FullRules.classify(name: name, kind: kindOf(c.path)) { docs.append((c.path, c.bytes, c.mtime, g)) }
            else if case .log? = FullRules.classify(name: name, kind: kindOf(c.path)), !isInsideCovered(c.path) {
                let m = Date(timeIntervalSince1970: TimeInterval(c.mtime))
                add(FullItem(section: L_, group: L("Diğer .log dosyaları"), title: display(c.path), path: c.path, bytes: c.bytes, lastUsed: m,
                             explain: L("Finder türü: günlük dosyası."), safety: FullRules.logSafety(path: c.path, home: home, modified: m, now: now),
                             removal: .trash, id: "log:" + c.path))
            }
        }
        var docCount = 0
        for d in docs.sorted(by: { $0.bytes > $1.bytes }) {
            guard docCount < 200 else { break }
            guard !isInsideCovered(d.path) else { continue }
            let modified = Date(timeIntervalSince1970: TimeInterval(d.mtime))
            let opened = lastOpened(d.path) ?? accessDate(d.path) ?? modified
            let safety = FullRules.documentSafety(lastOpened: opened, now: now)
            if add(FullItem(section: .documents, group: d.group, title: display(d.path), path: d.path, bytes: d.bytes, lastUsed: opened,
                            explain: L("Kişisel belge. Yalnızca öneri: artık gerekmediğinden eminsen seç; Çöp Sepeti'ne taşınır, oradan geri alınabilir."),
                            safety: safety, removal: .trash, note: safety == .caution ? L("son 6 ayda açıldı") : "", id: "doc:" + d.path)) {
                docCount += 1
            }
        }
        // 5) Adında "logics" geçen klasörler (yalnızca rapor; içindekiler tek tek listelenmiş olabilir)
        for p in logicsDirs where !isInsideCovered(p) {
            let st = size(p)
            guard st.bytes > 0 else { continue }
            var it = FullItem(section: .documents, group: "\"logics\"", title: display(p) + "/", path: p, bytes: st.bytes, lastUsed: st.newest,
                              explain: L("Adında \"logics\" geçen klasör (yalnızca bilgi; toplamlara eklenmez). Ne olduğuna bakmadan dokunma."),
                              safety: .suggest, removal: .none, id: "logicsdir:" + p)
            it.nested = true
            add(it)
        }
    }

    // MARK: - Sistem ve kişisel

    private func collectSystem() {
        let S = FullSection.system
        let backups = h("Library/Application Support/MobileSync/Backup")
        for n in list(backups) {
            let p = backups + "/" + n
            let st = size(p)
            guard st.bytes >= 10_000_000 else { continue }
            var title = n
            var last = st.newest
            if let data = fm.contents(atPath: p + "/Info.plist"),
               let o = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
                title = (o["Device Name"] as? String) ?? (o["Display Name"] as? String) ?? n
                last = (o["Last Backup Date"] as? Date) ?? last
            }
            add(FullItem(section: S, group: L("iPhone/iPad yedekleri"), title: L("%@ yedeği", title), path: p, bytes: st.bytes, lastUsed: last,
                         explain: L("Bu Mac'teki yerel cihaz yedeği. iCloud yedeğin varsa ya da cihaz artık yoksa silebilirsin; geri alınamaz bir yedekse sakla."),
                         safety: .caution, removal: .trash))
        }
        if list(backups).isEmpty && denied.contains(where: { $0.hasPrefix(h("Library/Application Support/MobileSync")) }) {
            notes.append(L("iPhone yedekleri okunamadı (Tam Disk Erişimi gerekli)."))
        }
        rule(S, "Mail", "Library/Containers/com.apple.mail/Data/Library/Mail Downloads", title: L("Mail indirmeleri"),
             L("Mail'de açtığın eklerin kopyaları; e-postalarda duruyor."), .safe)
        let att = h("Library/Messages/Attachments")
        if exists(att) {
            let st = size(att)
            if st.bytes > 0 {
                add(FullItem(section: S, group: L("Mesajlar"), title: L("Mesajlar ekleri"), path: att, bytes: st.bytes, lastUsed: st.newest,
                             explain: L("iMessage fotoğraf/videoları. Silmek için Mesajlar › Ayarlar › Mesajları sakla: 1 yıl, ya da Sistem Ayarları › Genel › Depolama › Mesajlar."),
                             safety: .suggest, removal: .none))
            } else { cover(att, 0) }
        }
        // Çöp Sepeti
        let trash = h(".Trash")
        let tst = size(trash)
        if tst.bytes > 1_000_000 {
            add(FullItem(section: S, group: L("Çöp Sepeti"), title: L("Çöp Sepeti"), path: trash, bytes: tst.bytes, lastUsed: tst.newest,
                         explain: L("Çöp Sepeti'ni boşaltır (kalıcı). İçinde geri almak istediğin bir şey olmadığından emin ol."),
                         safety: .caution, removal: .command(tool: "/usr/bin/osascript", args: ["-e", "tell application \"Finder\" to empty trash"], fallbackTrash: false),
                         id: "sys:trash"))
        }
        // İndirilenler: eski büyük dosyalar ve yükleyiciler (yalnızca rapor)
        let dl = h("Downloads")
        for n in list(dl) {
            let p = dl + "/" + n
            let st = size(p)
            let ext = (n as NSString).pathExtension.lowercased()
            let installer = ["dmg", "pkg", "iso", "zip", "xip", "mpkg"].contains(ext)
            let age = st.newest.map { now.timeIntervalSince($0) / 86400 } ?? 0
            guard (st.bytes >= 100_000_000 && age > 90) || (installer && st.bytes >= 50_000_000 && age > 14) else { continue }
            add(FullItem(section: S, group: L("İndirilenler"), title: n, path: p, bytes: st.bytes, lastUsed: st.newest,
                         explain: installer ? L("Kurulum dosyası; uygulama kuruluysa genellikle gereksiz.") : L("Uzun süredir dokunulmamış büyük dosya."),
                         safety: .suggest, removal: .none))
        }
        // APFS yerel anlık görüntüleri
        if runTools, let r = run("/usr/bin/tmutil", ["listlocalsnapshots", "/"], timeout: 20), r.succeeded {
            snapshots = r.stdout.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.contains("com.apple") }
            if !snapshots.isEmpty {
                add(FullItem(section: S, group: "Time Machine", title: L("Yerel anlık görüntüler (%@)", snapshots.count), path: nil, bytes: 0,
                             explain: L("Time Machine'in yerel anlık görüntüleri; macOS yer gerekince kendisi siler (\"temizlenebilir\" alanın bir kısmı). İstersen şimdi inceltilebilir."),
                             safety: .caution, removal: .command(tool: "/usr/bin/tmutil", args: ["thinlocalsnapshots", "/", "999999999999", "4"], fallbackTrash: false),
                             note: snapshots.prefix(3).joined(separator: ", "), id: "sys:snapshots"))
            }
        }
        // Kapsananlar (bilinmeyenlerde tekrar çıkmasın): kullanıcı klasörleri büyük dosyaları bilinmeyenlerde gösterilir.
    }

    // MARK: - Bilinmeyenler

    private func collectUnknowns() {
        let flat = dirs.mapValues { $0.bytes }
        // Büyük üst klasörler (Application Support, Containers, Caches, ~/.cache …) tek öğe olmaz: uygulamalara bölünür.
        let parents = Set(Self.bigParentFolders.map { h($0) })
        var queue = FullRules.bigUnknowns(dirs: flat, covered: covered, home: home, minBytes: unknownMinBytes, limit: 60, neverEmit: parents)
        var emitted = 0
        var guardCount = 0
        while !queue.isEmpty && emitted < 30 && guardCount < 400 {
            guardCount += 1
            let u = queue.removeFirst()
            if isInsideCovered(u.path) { continue }
            if parents.contains(u.path) {
                queue.append(contentsOf: splitParent(u.path, covered: covered))
                queue.sort { $0.bytes > $1.bytes }
                continue
            }
            if addUnknownCandidate(path: u.path, bytes: u.bytes) { emitted += 1 }
        }
        for f in bigFiles.sorted(by: { $0.bytes > $1.bytes }) where f.bytes >= unknownMinBytes && !isInsideCovered(f.path) {
            add(FullItem(section: .unknown, group: L("Büyük dosya"), title: display(f.path), path: f.path, bytes: f.bytes,
                         lastUsed: Date(timeIntervalSince1970: TimeInterval(f.mtime)),
                         explain: L("Tek başına büyük bir dosya; hâlâ gerekli mi?"), safety: .suggest, removal: .none, id: "unkf:" + f.path))
        }
    }

    static func unknownHint(_ p: String, home: String) -> String {
        let rel = PathGuard.display(p, home: home)
        if rel.hasPrefix("~/Library/Containers/") || rel.hasPrefix("~/Library/Group Containers/") {
            return L("Bir uygulamanın verisi (kapsayıcı). Hangi uygulamaysa onun ayarlarından temizle; elle silme.")
        }
        if rel.hasPrefix("~/Library/Application Support/") { return L("Bir uygulamanın verisi. Uygulama artık yoksa Uygulama Kaldırıcı ile temizle.") }
        if rel.hasPrefix("~/Library/") { return L("Sistem/uygulama verisi; bilinen bir temizlik kuralı yok. Ne olduğundan emin değilsen dokunma.") }
        return L("Bilinen bir kurala uymuyor; içine bak (Finder'da göster). Kendi dosyaların olabilir.")
    }
}
