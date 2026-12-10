import Foundation

// Tam tarama — "Güvenli temizlik" alanlarının toplayıcıları (Docker, simülatörler, yapay zekâ önbellekleri).
// Kurallar SafeAreas.swift'te; burada yalnızca diskten/komutlardan veri toplanır. Hiçbir şey silinmez.

extension FullScanner {

    // MARK: Docker

    func collectDockerArea() {
        let (engine, disk) = DockerRules.detect(home: home, fileExists: dockerFileExists)
        let installed = engine != .none || tool("docker") != nil || commandOutput != nil
        guard installed else { dockerStatus = nil; return }
        var status = DockerStatus(engine: engine, installed: true, running: false, diskImage: disk,
                                  diskBytes: disk.map { DockerRules.allocatedBytes($0) } ?? 0)
        if let v = output("docker", ["info", "--format", "{{.ServerVersion}}"], timeout: 20),
           !v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            status.running = true
        }
        if status.running, let js = output("docker", ["system", "df", "-v", "--format", "{{json .}}"], timeout: 180),
           let df = DockerRules.parseDF(Data(js.utf8)) {
            let nets = (output("docker", ["network", "ls", "--filter", "dangling=true", "-q"], timeout: 30) ?? "")
                .split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count
            for it in DockerRules.items(df: df, unusedNetworks: nets, now: now) { add(it) }
        }
        if let d = disk {
            var it = FullItem(section: .ai, group: "Docker", title: L("%@ sanal diski", engine.name), path: d, bytes: status.diskBytes,
                              explain: L("Tüm imaj, kapsayıcı, birim ve önbellekleri tutan disk dosyası (diskte gerçekten kapladığı alan). Yukarıdaki temizlikler bunun içinden yer açar."),
                              safety: .suggest, removal: .none, id: "docker:disk")
            it.area = .docker
            it.nested = true
            items.append(it)
            cover(d, status.diskBytes)
        }
        dockerStatus = status
    }

    /// Yalnızca Docker alanı (Docker başlatıldıktan sonra önizlemeyi yenilemek için).
    func dockerAreaOnly() -> (items: [FullItem], status: DockerStatus?) {
        items = []
        collectDockerArea()
        return (items, dockerStatus)
    }

    // MARK: Simülatörler

    func collectSimulatorArea() {
        let core = h("Library/Developer/CoreSimulator")
        let devJSON = output("/usr/bin/xcrun", ["simctl", "list", "devices", "-j"], timeout: 60)
        let rtJSON = output("/usr/bin/xcrun", ["simctl", "runtime", "list", "-j"], timeout: 60)
        let devices = devJSON.map { SimulatorRules.parseDevices(Data($0.utf8)) } ?? []
        let runtimes = rtJSON.map { SimulatorRules.parseRuntimes(Data($0.utf8)) } ?? []
        guard isDir(core) || !devices.isEmpty || !runtimes.isEmpty else { return }
        for it in SimulatorRules.items(devices: devices, runtimes: runtimes, now: now) { add(it) }
        let anyBooted = devices.contains { $0.booted }
        let caches: [(String, String, String)] = [
            ("Library/Developer/CoreSimulator/Caches", L("Simülatör önbelleği"), L("Simülatörlerin dyld ve paylaşılan önbellekleri; ilk açılışta yeniden oluşturulur.")),
            ("Library/Developer/Xcode/UserData/Previews", L("SwiftUI önizleme simülatörleri"), L("Önizleme için oluşturulan geçici simülatörler; yeniden oluşturulur.")),
            ("Library/Developer/XCTestDevices", L("Test cihazları"), L("Paralel test için kopyalanan simülatörler; yeniden oluşturulur.")),
        ]
        for (rel, title, explain) in caches {
            let p = h(rel)
            guard isDir(p), !isSymlink(p), !isInsideCovered(p) else { continue }
            let st = size(p)
            guard st.bytes >= 1_000_000 else { continue }
            var it = FullItem(section: .ide, group: L("Simülatörler"), title: title, path: p, bytes: st.bytes, lastUsed: st.newest,
                              explain: explain, safety: .safe, removal: .trash,
                              note: anyBooted ? L("açık simülatör var: kullandığı dosyalar bırakılır") : "", id: "sim:cache:" + rel)
            it.area = .simulators
            add(it)
        }
        let devDir = h("Library/Developer/CoreSimulator/Devices")
        if isDir(devDir) { cover(devDir, size(devDir).bytes) }
    }

    // MARK: Yapay zekâ önbellekleri

    func collectAIArea() {
        let A = FullSection.ai
        // 1) Yarım kalmış indirmeler ve kilit dosyaları (model klasörlerinin içinde).
        let roots = [".cache/huggingface", ".ollama/models", ".lmstudio", ".cache/lm-studio", ".cache/torch", ".cache/whisper",
                     ".cache/mlx", ".cache/llama.cpp", ".cache/kagglehub"]
        var partial: [String] = []
        var partialBytes: Int64 = 0
        for rel in roots {
            let r = h(rel)
            guard isDir(r), !isSymlink(r) else { continue }
            guard let en = fm.enumerator(at: URL(fileURLWithPath: r), includingPropertiesForKeys: [.isRegularFileKey, .totalFileAllocatedSizeKey, .isSymbolicLinkKey],
                                         options: [], errorHandler: { _, _ in true }) else { continue }
            var seen = 0
            for case let u as URL in en {
                seen += 1
                if seen > 300_000 || cancel.isCancelled { break }
                guard AICacheRules.isPartialDownload(u.lastPathComponent) else { continue }
                let v = try? u.resourceValues(forKeys: [.isRegularFileKey, .totalFileAllocatedSizeKey, .isSymbolicLinkKey])
                guard v?.isRegularFile == true, v?.isSymbolicLink != true else { continue }
                partial.append(u.path)
                partialBytes += Int64(v?.totalFileAllocatedSize ?? 0)
            }
        }
        if !partial.isEmpty {
            var it = FullItem(section: A, group: L("Yarım indirmeler"), title: L("Yarım kalmış indirmeler ve kilit dosyaları (%@)", partial.count), path: nil,
                              bytes: partialBytes,
                              explain: L("Tamamlanmamış model indirmeleri (.incomplete, .part, -partial) ve kalmış kilit dosyaları. Araç indirmeyi gerekirse baştan yapar; açık (indirilmekte olan) dosyalar bırakılır."),
                              safety: .safe, removal: .trash, id: "aiarea:partial")
            it.paths = partial.sorted()
            it.nested = true
            it.area = .ai
            items.append(it)
        }
        // 2) Codex app-server eski sürümleri (güncel olan kalır).
        let pkg = h(".codex/packages/app-server-daemon")
        let releases = pkg + "/releases"
        if isDir(releases) {
            var current: String?
            if let d = try? fm.destinationOfSymbolicLink(atPath: pkg + "/current") { current = (d as NSString).lastPathComponent }
            else if let s = try? String(contentsOfFile: pkg + "/current", encoding: .utf8) {
                let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { current = (t as NSString).lastPathComponent }
            }
            let stale = AICacheRules.staleVersions(list(releases).filter { isDir(releases + "/" + $0) }, current: current)
            if !stale.isEmpty {
                let paths = stale.map { releases + "/" + $0 }
                var it = FullItem(section: A, group: "Codex", title: L("Codex eski sürümleri (%@)", stale.count), path: nil,
                                  bytes: paths.reduce(0) { $0 + size($1).bytes },
                                  explain: L("Codex app-server'ın önceki sürümleri; güncel sürüm (%@) kalır.", current ?? L("en yeni")),
                                  safety: .safe, removal: .trash, note: stale.joined(separator: ", "), id: "aiarea:codexreleases")
                it.paths = paths
                it.area = .ai
                add(it)
            }
        }
        // 3) Cursor eski günlükleri (7 günden eski oturum klasörleri).
        let cursorLogs = h("Library/Application Support/Cursor/logs")
        if isDir(cursorLogs), !isInsideCovered(cursorLogs) {
            var old: [String] = []
            var b: Int64 = 0
            for n in list(cursorLogs) {
                let p = cursorLogs + "/" + n
                let st = size(p)
                guard let d = st.newest, !CleanerRules.isRecent(d, days: AICacheRules.logDays, now: now) else { continue }
                old.append(p); b += st.bytes
            }
            if b >= 1_000_000 {
                var it = FullItem(section: A, group: "Cursor", title: L("Cursor eski günlükleri (%@ oturum)", old.count), path: nil, bytes: b,
                                  explain: L("%@ günden eski Cursor oturum günlükleri; sorun ayıklamıyorsan gereksiz.", AICacheRules.logDays),
                                  safety: .safe, removal: .trash, id: "aiarea:cursorlogs")
                it.paths = old
                it.area = .ai
                add(it)
            }
        }
    }

    // MARK: Alan ataması

    static let vmGroups: Set<String> = ["Docker", "Colima", "Lima", "OrbStack", "Podman", "UTM", "Parallels", "VirtualBox"]

    /// Mevcut kuralların öğelerini alanlara bağlar: cihaz desteği → simülatörler; yapay zekâ bölümü (sanal makineler hariç)
    /// ve pip → yapay zekâ önbellekleri.
    func assignAreas() {
        for i in items.indices where items[i].area == nil {
            let it = items[i]
            if it.id.hasPrefix("ds:") { items[i].area = .simulators }
            else if it.section == .ai && !Self.vmGroups.contains(it.group) { items[i].area = .ai }
            else if it.group == "pip" { items[i].area = .ai }
        }
    }
}
