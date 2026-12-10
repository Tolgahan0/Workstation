import Foundation

// "Büyük bilinmeyenler" için ek kurallar: cihaz desteği (DeviceSupport), Codex çalışma zamanları, bulut depolama,
// mesajlaşma uygulamalarının kapsayıcıları, kendi build çıktıları ve büyük üst klasörlerin uygulamalara bölünmesi.

extension FullScanner {
    /// Büyük üst klasörler: kendileri asla tek öğe olmaz; çocuklarına (uygulamalara) inilir.
    static let bigParentFolders: [String] = [
        "Library/Application Support", "Library/Containers", "Library/Group Containers", "Library/Caches",
        ".cache", ".local/share", "Library",
    ]

    /// Bulut depolama kökleri (asla silinmez).
    static let cloudRoots: [(rel: String, fixed: String?)] = [
        ("Library/CloudStorage", nil),
        ("Library/Mobile Documents", "iCloud Drive"),
    ]

    static func cloudProvider(_ folder: String) -> String {
        let f = folder.lowercased()
        if f.contains("googledrive") { return "Google Drive" }
        if f.contains("onedrive") { return "OneDrive" }
        if f.contains("dropbox") { return "Dropbox" }
        if f.hasPrefix("box-") || f == "box" { return "Box" }
        if f.contains("icloud") { return "iCloud Drive" }
        return folder
    }

    /// Mesajlaşma uygulamaları: kapsayıcıları silinmez; uygulamanın kendi depolama ayarına yönlendirilir.
    static let messengerApps: [(match: String, name: String, bundle: String, hint: String)] = [
        ("net.whatsapp.whatsapp", "WhatsApp", "net.whatsapp.WhatsApp", "WhatsApp › Ayarlar › Depolama ve veriler › Depolamayı yönet"),
        ("ru.keepcoder.telegram", "Telegram", "ru.keepcoder.Telegram", "Telegram › Ayarlar › Veri ve depolama › Depolama kullanımı"),
        ("com.tinyspeck.slackmacgap", "Slack", "com.tinyspeck.slackmacgap", "Slack › Tercihler › Gelişmiş › Önbellek"),
        ("com.hnc.discord", "Discord", "com.hnc.Discord", "Discord › Kullanıcı Ayarları › Gelişmiş"),
        ("com.microsoft.teams", "Microsoft Teams", "com.microsoft.teams2", "Teams › Ayarlar"),
    ]

    static func messenger(forContainer name: String) -> (match: String, name: String, bundle: String, hint: String)? {
        let n = name.lowercased()
        return messengerApps.first { n.contains($0.match) }
    }

    /// Kendi build çıktısı olabilecek klasör adları.
    static let buildOutputNames: Set<String> = ["release", "releases", "build", "dist", "out", "outputs", "DerivedData"]
    static let buildArtifactExtensions: Set<String> = ["xcarchive", "apk", "aab", "ipa", "dmg", "pkg"]
    static let projectMarkers = ["package.json", "project.pbxproj", "Cargo.toml", "pubspec.yaml", "go.mod", "*.xcodeproj", "*.xcworkspace",
                                 "build.gradle", "build.gradle.kts", "Package.swift", "pyproject.toml", "electron-builder.yml"]

    /// `p` bir proje kökünün içindeki build çıktısı mı? (ebeveynlerinden biri proje işaretçisi taşıyor)
    func isProjectBuildOutput(_ p: String) -> Bool {
        let name = (p as NSString).lastPathComponent
        let isBuild = Self.buildOutputNames.contains(name) || name.hasSuffix(".xcarchive") || Self.buildArtifactExtensions.contains((name as NSString).pathExtension.lowercased())
        guard isBuild else { return false }
        if ["release", "releases", "outputs"].contains(name), containsBuildProducts(p) { return true }
        var parent = (p as NSString).deletingLastPathComponent
        var depth = 0
        while parent.count > home.count && depth < 3 {
            if hasProjectMarker(parent) { return true }
            parent = (parent as NSString).deletingLastPathComponent
            depth += 1
        }
        return false
    }

    func hasProjectMarker(_ dir: String) -> Bool {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
        for m in Self.projectMarkers {
            if m.hasPrefix("*.") {
                let ext = String(m.dropFirst(2))
                if names.contains(where: { ($0 as NSString).pathExtension == ext }) { return true }
            } else if names.contains(m) { return true }
        }
        return false
    }

    /// İçinde build ürünü (xcarchive, ipa, apk, aab, dmg, .app) var mı?
    func containsBuildProducts(_ dir: String, depth: Int = 2) -> Bool {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
        for n in names {
            let ext = (n as NSString).pathExtension.lowercased()
            if Self.buildArtifactExtensions.contains(ext) || ext == "app" || n.hasSuffix(".xcarchive") { return true }
        }
        guard depth > 0 else { return false }
        for n in names where !n.hasPrefix(".") {
            let p = dir + "/" + n
            if isDir(p), !isSymlink(p), containsBuildProducts(p, depth: depth - 1) { return true }
        }
        return false
    }

    // MARK: - Ek kurallar

    func collectUnknownExtras() {
        collectDeviceSupport()
        collectCodexRuntimes()
        collectCloudStorage()
        collectMessengers()
    }

    /// Bulut kökleri yürüyüşte atlanır (File Provider); boyut `du -sk` ile (yalnızca diskteki bloklar, indirme başlatmaz).
    func cloudSize(_ p: String) -> (bytes: Int64, newest: Date?) {
        if let d = dirs[p], d.bytes > 0 { return (d.bytes, d.newest > 0 ? Date(timeIntervalSince1970: TimeInterval(d.newest)) : nil) }
        let newest = (try? FileManager.default.attributesOfItem(atPath: p)[.modificationDate]) as? Date
        if runTools, let r = run("/usr/bin/du", ["-sk", p], timeout: 60) {
            let kb = Int64(r.stdout.split(separator: "\t").first?.trimmingCharacters(in: .whitespaces) ?? "") ?? 0
            return (kb * 1024, newest)
        }
        let r = DiskUsage.measure(p, cancel: cancel, deadline: Date().addingTimeInterval(60))
        return (r.bytes, r.newest ?? newest)
    }

    // MARK: Cihaz desteği

    /// "iPhone17,2 27.2.1 (24B156)" → (model: iPhone17,2, version: 27.2.1, build: 24B156)
    static func parseDeviceSupport(_ name: String) -> (model: String, version: String, build: String)? {
        let parts = name.split(separator: " ", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return nil }
        var v = parts[1]
        var build = ""
        if let o = v.firstIndex(of: "("), let c = v.firstIndex(of: ")"), o < c {
            build = String(v[v.index(after: o)..<c])
            v = String(v[..<o]).trimmingCharacters(in: .whitespaces)
        }
        return (parts[0], v, build)
    }

    static func deviceMatches(_ d: KnownDevice, _ p: (model: String, version: String, build: String)) -> Bool {
        guard d.model == p.model else { return false }
        if !d.build.isEmpty && !p.build.isEmpty { return d.build == p.build }
        return d.version == p.version
    }

    static func versionLess(_ a: String, _ b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l < r }
        }
        return false
    }

    private func collectDeviceSupport() {
        let devices = connectedDevices()
        for kind in ["iOS", "watchOS", "tvOS", "visionOS", "xrOS", "macOS"] {
            let root = h("Library/Developer/Xcode/\(kind) DeviceSupport")
            let names = list(root).filter { isDir(root + "/" + $0) }
            guard !names.isEmpty else { continue }
            // Cihaz modeli başına: bağlı/eşleşmiş cihazın sürümü; bilinmiyorsa o modelin en yeni klasörü.
            var newestByModel: [String: String] = [:]
            for n in names {
                guard let p = Self.parseDeviceSupport(n) else { continue }
                if let cur = newestByModel[p.model], !Self.versionLess(cur, p.version) { continue }
                newestByModel[p.model] = p.version
            }
            for n in names.sorted() {
                let p = root + "/" + n
                if isInsideCovered(p) { continue }
                let st = size(p)
                guard st.bytes >= 1_000_000 else { continue }
                let parsed = Self.parseDeviceSupport(n)
                var keep = true
                var why = ""
                if let parsed = parsed {
                    let match = devices.first { d in Self.deviceMatches(d, parsed) }
                    if let m = match {
                        why = m.connected ? L("%@ şu an bağlı; bu sürümün sembolleri kullanılıyor.", m.name)
                                          : L("%@ eşleşmiş (%@ %@); bir sonraki bağlantıda kullanılır.", m.name, kind, m.version)
                    } else if devices.contains(where: { $0.model == parsed.model }) {
                        keep = false
                    } else if newestByModel[parsed.model] == parsed.version {
                        why = L("Bu cihaz modeli için en yeni sürüm.")
                    } else {
                        keep = false
                    }
                }
                let recent = CleanerRules.isRecent(st.newest, days: 14, now: now)
                let caution = keep || recent
                var note = why
                if keep { note += (note.isEmpty ? "" : " ") + L("Silinirse Xcode bir sonraki bağlantıda yeniden indirir (birkaç GB, uzun sürebilir).") }
                else if recent { note = L("son 14 günde değişmiş") }
                add(FullItem(section: .ide, group: "Xcode", title: L("%@ cihaz desteği %@", kind, n), path: p, bytes: st.bytes, lastUsed: st.newest,
                             explain: keep ? L("Bağladığın cihazın hata ayıklama sembolleri.")
                                           : L("Eski bir iOS sürümünün hata ayıklama sembolleri. O sürümde bir cihaz bağlarsan Xcode yeniden hazırlar."),
                             safety: caution ? .caution : .safe, removal: .trash, note: note, id: "ds:" + p))
            }
        }
    }

    // MARK: Codex çalışma zamanları

    /// Codex çalışma zamanları: güncel olan (codex-primary-runtime ya da en yeni) kalır, "dikkat" — seçili gelmez;
    /// yanındaki eski sürüm klasörleri "güvenli".
    private func collectCodexRuntimes() {
        let root = h(".cache/codex-runtimes")
        guard isDir(root), !isInsideCovered(root) else { return }
        let subs = list(root).filter { isDir(root + "/" + $0) && !isSymlink(root + "/" + $0) }
        guard !subs.isEmpty else { return }
        let current = subs.contains("codex-primary-runtime") ? "codex-primary-runtime"
            : subs.max { (size(root + "/" + $0).newest ?? .distantPast) < (size(root + "/" + $1).newest ?? .distantPast) }!
        let running = codexRunning()
        for n in subs {
            let p = root + "/" + n
            let st = size(p)
            guard st.bytes >= 1_000_000 else { continue }
            if n == current {
                add(FullItem(section: .ai, group: "Codex", title: L("Codex çalışma zamanı (güncel)"), path: p, bytes: st.bytes, lastUsed: st.newest,
                             explain: L("Codex'in kullandığı güncel çalışma zamanı ve bağımlılıkları; silinirse Codex bir sonraki açılışta yeniden indirir."),
                             safety: .caution, removal: .trash, note: running ? L("Codex şu an açık") : L("güncel sürüm — tutulması önerilir"), id: "ai:codexruntimes"))
            } else {
                add(FullItem(section: .ai, group: "Codex", title: L("Codex eski çalışma zamanı: %@", n), path: p, bytes: st.bytes, lastUsed: st.newest,
                             explain: L("Codex'in artık kullanmadığı önceki çalışma zamanı; güncel olan (%@) kalır.", current),
                             safety: .safe, removal: .trash, id: "ai:codexruntime:" + n))
            }
        }
        cover(root, size(root).bytes)
    }

    // MARK: Bulut depolama

    private func collectCloudStorage() {
        for (rel, fixed) in Self.cloudRoots {
            let root = h(rel)
            guard isDir(root) else { continue }
            var subs = list(root).filter { isDir(root + "/" + $0) }
            if fixed != nil { subs = [""] }
            if subs.isEmpty { subs = [""] }
            for s in subs {
                let p = s.isEmpty ? root : root + "/" + s
                if isInsideCovered(p) && covered[p] == nil { continue }
                let st = cloudSize(p)
                guard st.bytes >= 1_000_000 else { continue }
                let provider = fixed ?? Self.cloudProvider(s)
                var item = FullItem(section: .system, group: L("Bulut depolama"), title: provider, path: p, bytes: st.bytes, lastUsed: st.newest,
                                    explain: L("Bulut depolama; buradan silinmez (buluttan da silinebilir). Yer açmak için Finder'da klasöre sağ tık › \"Yalnızca çevrimiçi tut\" / \"İndirmeyi kaldır\"."),
                                    safety: .suggest, removal: .none, id: "cloud:" + p)
                item.action = .revealFinder
                add(item)
            }
        }
    }

    // MARK: Mesajlaşma uygulamaları

    private func collectMessengers() {
        for rel in ["Library/Group Containers", "Library/Containers"] {
            let root = h(rel)
            for n in list(root) {
                guard let m = Self.messenger(forContainer: n) else { continue }
                let p = root + "/" + n
                if isInsideCovered(p) { continue }
                let st = size(p)
                guard st.bytes >= 200_000_000 else { continue }
                var item = FullItem(section: .apps, group: L("Mesajlaşma uygulamaları"), title: m.name, path: p, bytes: st.bytes, lastUsed: st.newest,
                                    explain: L("%@ verisi (sohbetler, medya). Buradan silinmez; uygulamanın kendi ayarından temizle: %@.", m.name, L(m.hint)),
                                    safety: .suggest, removal: .none, id: "msg:" + p)
                item.action = .openApp(bundleID: m.bundle, name: m.name)
                add(item)
            }
        }
    }
}

/// Bağlı/eşleşmiş cihaz (devicectl).
struct KnownDevice: Equatable {
    var name: String
    var model: String
    var version: String
    var build: String
    var connected: Bool
}

enum DeviceListParser {
    /// `devicectl list devices --json-output` çıktısı; yalnızca fiziksel cihazlar.
    static func parse(_ data: Data) -> [KnownDevice] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let result = obj["result"] as? [String: Any], let devs = result["devices"] as? [[String: Any]] else { return [] }
        var out: [KnownDevice] = []
        for d in devs {
            let hp = d["hardwareProperties"] as? [String: Any] ?? [:]
            let dp = d["deviceProperties"] as? [String: Any] ?? [:]
            let cp = d["connectionProperties"] as? [String: Any] ?? [:]
            guard (hp["reality"] as? String ?? "physical") == "physical", let model = hp["productType"] as? String else { continue }
            let state = (cp["tunnelState"] as? String ?? "").lowercased()
            out.append(KnownDevice(name: dp["name"] as? String ?? model, model: model,
                                   version: dp["osVersionNumber"] as? String ?? "", build: dp["osBuildUpdate"] as? String ?? "",
                                   connected: state == "connected"))
        }
        return out
    }
}

extension FullScanner {
    /// Üst klasörün kapsanmayan çocukları (en az 200 MB), büyükten küçüğe.
    func splitParent(_ parent: String, covered: [String: Int64]) -> [(path: String, bytes: Int64)] {
        var out: [(path: String, bytes: Int64)] = []
        for n in list(parent, hidden: true) {
            let p = parent + "/" + n
            guard isDir(p), !isSymlink(p), !isInsideCovered(p) else { continue }
            var b = size(p).bytes
            for (c, cb) in covered where c != p && PathGuard.isPath(c, under: p) { b -= cb }
            if b >= 200_000_000 { out.append((p, b)) }
        }
        return out.sorted { $0.bytes > $1.bytes }
    }

    /// Application Support / Containers altındaki klasör adı → uygulama adı.
    func appLabel(forFolder name: String) -> String {
        var n = name
        if n.hasPrefix("group.") { n = String(n.dropFirst(6)) }
        if n.contains("."), let a = appName(n) { return a }
        // "243LU875E5.com.apple.podcasts" gibi ekip önekleri
        if let dot = n.firstIndex(of: "."), n[..<dot].count == 10, n[..<dot].allSatisfy({ $0.isUppercase || $0.isNumber }) {
            let rest = String(n[n.index(after: dot)...])
            if let a = appName(rest) { return a }
        }
        return name
    }

    /// Bilinmeyen adayı: build çıktısı, mesajlaşma kapsayıcısı ya da uygulama bazında bilinmeyen.
    @discardableResult
    func addUnknownCandidate(path p: String, bytes: Int64) -> Bool {
        let st = dirs[p]
        let last = st.flatMap { $0.newest > 0 ? Date(timeIntervalSince1970: TimeInterval($0.newest)) : nil }
        let rel = PathGuard.display(p, home: home)
        let name = (p as NSString).lastPathComponent
        // Kendi build çıktın
        if !rel.hasPrefix("~/Library/"), let bp = buildOutputAncestor(p) {
            let bst = size(bp)
            let blast = bst.newest
            let recent = CleanerRules.isRecent(blast, days: 14, now: now)
            return add(FullItem(section: .projects, group: display((bp as NSString).deletingLastPathComponent), title: (bp as NSString).lastPathComponent,
                                path: bp, bytes: max(bytes, bst.bytes), lastUsed: blast,
                                explain: L("Kendi build çıktın, eskiyse silinebilir."),
                                safety: recent ? .caution : .suggest, removal: .trash, note: recent ? L("son 14 günde değişmiş") : "", id: "build:" + bp))
        }
        if false {
            let recent = CleanerRules.isRecent(last, days: 14, now: now)
            return add(FullItem(section: .projects, group: display((p as NSString).deletingLastPathComponent), title: name, path: p, bytes: bytes, lastUsed: last,
                                explain: L("Kendi build çıktın, eskiyse silinebilir."),
                                safety: recent ? .caution : .suggest, removal: .trash, note: recent ? L("son 14 günde değişmiş") : "", id: "build:" + p))
        }
        // Mesajlaşma uygulaması kapsayıcısı (alt klasöre inilmişse kapsayıcı düzeyine çık)
        if let mc = messengerContainer(containing: p) {
            let m = mc.app
            let cp = mc.path
            let cst = size(cp)
            var item = FullItem(section: .apps, group: L("Mesajlaşma uygulamaları"), title: m.name, path: cp, bytes: max(bytes, cst.bytes), lastUsed: last,
                                explain: L("%@ verisi (sohbetler, medya). Buradan silinmez; uygulamanın kendi ayarından temizle: %@.", m.name, L(m.hint)),
                                safety: .suggest, removal: .none, id: "msg:" + cp)
            item.action = .openApp(bundleID: m.bundle, name: m.name)
            return add(item)
        }
        // Uygulama klasörü: uygulama adıyla
        let inAppRoot = ["~/Library/Application Support/", "~/Library/Containers/", "~/Library/Group Containers/", "~/Library/Caches/"]
            .contains { rel.hasPrefix($0) && !rel.dropFirst($0.count).contains("/") }
        if inAppRoot {
            let label = appLabel(forFolder: name)
            return add(FullItem(section: .unknown, group: L("Uygulama verisi"), title: label == name ? display(p) : L("%@ (%@)", label, display((p as NSString).deletingLastPathComponent)),
                                path: p, bytes: bytes, lastUsed: last,
                                explain: L("%@ uygulamasının verisi. Bilinen bir temizlik kuralı yok; uygulama artık yoksa Uygulama Kaldırıcı ile temizle.", label),
                                safety: .suggest, removal: .none, id: "unk:" + p))
        }
        return add(FullItem(section: .unknown, group: L("Klasör"), title: display(p), path: p, bytes: bytes, lastUsed: last,
                            explain: Self.unknownHint(p, home: home), safety: .suggest, removal: .none, id: "unk:" + p))
    }
}

extension FullScanner {
    /// `p` ya da üstlerinden biri (ev klasörüne kadar) mesajlaşma uygulaması kapsayıcısı mı?
    func messengerContainer(containing p: String) -> (path: String, app: (match: String, name: String, bundle: String, hint: String))? {
        var q = p
        while q.count > home.count {
            let parent = (q as NSString).deletingLastPathComponent
            let pn = (parent as NSString).lastPathComponent
            if pn == "Containers" || pn == "Group Containers", (parent as NSString).deletingLastPathComponent.hasSuffix("/Library"),
               let m = Self.messenger(forContainer: (q as NSString).lastPathComponent) {
                return (q, m)
            }
            q = parent
        }
        return nil
    }

    /// `p` ya da üstlerinden biri kendi build çıktısı mı? (en üstteki build çıktısı klasörü döner)
    func buildOutputAncestor(_ p: String) -> String? {
        var q = p
        var found: String?
        while q.count > home.count {
            if isProjectBuildOutput(q) { found = q }
            q = (q as NSString).deletingLastPathComponent
        }
        return found
    }
}
