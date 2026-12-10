import Foundation

// Tam tarama — silme. Her öğe silinmeden HEMEN önce yeniden denetlenir (var mı, bağlantı mı, korunan yol mu,
// açık dosya / çalışma klasörü var mı). Aracın kendi komutu varsa o, yoksa Çöp Sepeti. Kalıcı silme yok
// (Çöp Sepeti'ni boşaltma ve araç komutları hariç).

final class FullScanExecutor {
    let home: String
    let cancel: CancelToken
    let tools: ToolLocator
    let neverTouch: [String]
    var progress: (String, Double) -> Void = { _, _ in }
    var snapshotProvider: () -> SystemSnapshot
    var trashHandler: (URL) throws -> Void
    /// Ev klasörü dışında Çöp'e taşınabilecek kökler (Metro önbelleği gibi geçici klasör).
    var externalRoots: [String] = [PathGuard.normalize(NSTemporaryDirectory())]
    var runTools = true
    /// Araç komutlarının çalışma klasörü (yazılabilir olmalı).
    var workDirectory: String

    init(home: String = FileManager.default.homeDirectoryForCurrentUser.path, neverTouch: [String] = CleanerSettings.load().neverTouch,
         cancel: CancelToken = CancelToken()) {
        let h = PathGuard.normalize(home)
        self.home = h
        self.cancel = cancel
        self.neverTouch = neverTouch
        self.tools = ToolLocator(home: h)
        self.workDirectory = h
        self.snapshotProvider = { SystemSnapshot.capture(home: h) }
        self.trashHandler = { url in
            #if os(macOS)
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            #else
            let trash = URL(fileURLWithPath: h + "/.local/share/Trash/files", isDirectory: true)
            try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: url, to: trash.appendingPathComponent(url.lastPathComponent + "-" + UUID().uuidString.prefix(6)))
            #endif
        }
    }

    func run(_ items: [FullItem]) -> [FullItemResult] {
        let work = items.filter { $0.removable && $0.selected }
        guard !work.isEmpty else { return [] }
        let snap = snapshotProvider()
        Log.info("Tam temizlik başladı: \(work.count) öğe, açık dosya denetimi: \(snap.openFiles.reliable ? "tamam" : "YAPILAMADI")")
        var out: [FullItemResult] = []
        for (i, it) in work.enumerated() {
            if cancel.isCancelled { break }
            progress(it.title, Double(i) / Double(work.count))
            let r = execute(it, snap: snap)
            out.append(r)
            let label = it.path.map { PathGuard.display($0, home: home) } ?? "\(it.group): \(it.title)"
            let line = "Tam temizlik: \(label) → \(r.status.rawValue) \(CleanerRules.formatBytes(r.bytes))\(r.message.isEmpty ? "" : " (\(r.message))")"
            if r.status == .failed { Log.warn(line) } else { Log.info(line) }
        }
        progress(L("Bitti"), 1)
        let freed = out.filter { $0.status == .trashed || $0.status == .command }.reduce(Int64(0)) { $0 + $1.bytes }
        Log.info("Tam temizlik bitti: \(CleanerRules.formatBytes(freed)), \(out.filter { $0.status == .failed }.count) hata, \(out.filter { $0.status == .skipped }.count) atlandı")
        return out
    }

    /// Yalnızca yol denetimi (var mı, bağlantı mı, korunan yol mu); açık dosya denetimi yok.
    func pathCheck(_ path: String) -> String? {
        var st = stat()
        guard lstat(path, &st) == 0 else { return L("artık yok") }
        if (st.st_mode & S_IFMT) == S_IFLNK { return L("sembolik bağlantı") }
        let real = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        for p in Set([PathGuard.normalize(path), PathGuard.normalize(real)]) {
            if PathGuard.isPath(p, under: home) {
                if let r = PathGuard.check(p, home: home, neverTouch: neverTouch) { return r.text }
            } else if !externalRoots.contains(where: { PathGuard.isPath(p, under: $0) && p != $0 }) {
                return SkipReason.protectedPath.text
            }
        }
        return nil
    }

    /// Açık dosyası olmayan alt ağaçları Çöp'e taşır; açık dosyaları (ve onları içeren klasörleri) yerinde bırakır.
    /// Böylece çalışan bir uygulamanın ya da macOS hizmetinin tek bir açık dosyası tüm önbelleği atlatmaz.
    func trashFreeParts(_ path: String, snap: SystemSnapshot, depth: Int = 0) -> (moved: Int64, keptOpen: Int, failed: [String]) {
        if snap.openFiles.hasOpenFile(under: path) == nil && snap.openFiles.hasProcessCwd(under: path) == nil {
            let b = DiskUsage.measure(path, cancel: cancel).bytes
            do { try trashHandler(URL(fileURLWithPath: path)); return (b, 0, []) } catch { return (0, 0, [error.localizedDescription]) }
        }
        var st = stat()
        guard lstat(path, &st) == 0 else { return (0, 0, []) }
        guard (st.st_mode & S_IFMT) == S_IFDIR, depth < 16 else { return (0, 1, []) }
        var moved: Int64 = 0, kept = 0
        var failed: [String] = []
        for n in ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).sorted() {
            if cancel.isCancelled { break }
            let r = trashFreeParts(path + "/" + n, snap: snap, depth: depth + 1)
            moved += r.moved; kept += r.keptOpen; failed += r.failed
        }
        return (moved, kept, failed)
    }

    /// nil = silinebilir; aksi halde atlama nedeni.
    func recheck(_ path: String, snap: SystemSnapshot) -> String? {
        var st = stat()
        guard lstat(path, &st) == 0 else { return L("artık yok") }
        if (st.st_mode & S_IFMT) == S_IFLNK { return L("sembolik bağlantı") }
        let real = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        for p in Set([PathGuard.normalize(path), PathGuard.normalize(real)]) {
            if PathGuard.isPath(p, under: home) {
                if let r = PathGuard.check(p, home: home, neverTouch: neverTouch) { return r.text }
            } else if !externalRoots.contains(where: { PathGuard.isPath(p, under: $0) && p != $0 }) {
                return SkipReason.protectedPath.text
            }
        }
        guard snap.openFiles.reliable else { return SkipReason.unverified.text }
        if snap.openFiles.hasOpenFile(under: path) != nil { return SkipReason.openFiles.text }
        if snap.openFiles.hasProcessCwd(under: path) != nil { return SkipReason.runningProcess.text }
        return nil
    }

    private func trash(_ it: FullItem, snap: SystemSnapshot) -> FullItemResult {
        var moved: Int64 = 0
        var kept = 0
        var skipped: [String] = []
        var failed: [String] = []
        for p in it.allPaths {
            if cancel.isCancelled { break }
            if let why = pathCheck(p) { skipped.append(why); continue }
            guard snap.openFiles.reliable else { skipped.append(SkipReason.unverified.text); continue }
            let r = trashFreeParts(p, snap: snap)
            moved += r.moved; kept += r.keptOpen; failed += r.failed
        }
        var parts: [String] = []
        if kept > 0 { parts.append(L("%@ açık dosya bırakıldı (kullanımda)", kept)) }
        if !skipped.isEmpty || !failed.isEmpty { parts.append(L("%@ yol atlandı/hata", skipped.count + failed.count)) }
        let msg = parts.joined(separator: " · ")
        if moved > 0 { return .init(id: it.id, title: it.title, status: .trashed, bytes: moved, message: msg) }
        if let f = failed.first { return .init(id: it.id, title: it.title, status: .failed, bytes: 0, message: f) }
        if kept > 0 { return .init(id: it.id, title: it.title, status: .skipped, bytes: 0, message: L("tüm dosyalar kullanımda (%@ açık dosya); uygulamayı kapatıp yeniden dene", kept)) }
        return .init(id: it.id, title: it.title, status: .skipped, bytes: 0, message: skipped.first ?? L("yol yok"))
    }

    func execute(_ it: FullItem, snap: SystemSnapshot) -> FullItemResult {
        switch it.removal {
        case .none:
            return .init(id: it.id, title: it.title, status: .skipped, bytes: 0, message: L("yalnızca rapor"))
        case .trash:
            return trash(it, snap: snap)
        case .hfPrune(let keep):
            return hfPrune(it, keep: keep, snap: snap)
        case .command(let tool, let args, let fallback):
            let exe: String? = tool.hasPrefix("/") ? (FileManager.default.isExecutableFile(atPath: tool) ? tool : nil) : tools.find(tool)
            guard let exe = exe, runTools else {
                if fallback, it.path != nil { return trash(it, snap: snap) }
                return .init(id: it.id, title: it.title, status: .failed, bytes: 0, message: L("araç bulunamadı: %@", tool))
            }
            // Aracın kendi temizlik komutu (pnpm store prune, uv cache prune, docker …) kullanımdaki dosyalara kendisi dokunmaz:
            // burada açık dosya denetimi yapılmaz, yalnızca yol denetimi.
            if let p = it.path, let why = pathCheck(p), why != L("artık yok"), why != SkipReason.protectedPath.text {
                return .init(id: it.id, title: it.title, status: .skipped, bytes: 0, message: why)
            }
            let isDocker = (exe as NSString).lastPathComponent == "docker"
            if isDocker, !Shell.run(exe, ["info", "--format", "{{.ServerVersion}}"], timeout: 20, environment: tools.environment).succeeded {
                return .init(id: it.id, title: it.title, status: .failed, bytes: 0, message: L("Docker çalışmıyor; Docker kartındaki \"Docker'ı başlat ve tara\" ile aç"))
            }
            let before = it.path.map { DiskUsage.measure($0, cancel: cancel).bytes }
            // Uygulamanın çalışma klasörü "/" (salt okunur): araçlar oraya geçici dosya yazmaya çalışınca EROFS veriyordu.
            let r = Shell.run(exe, args, timeout: 1800, environment: tools.environment, currentDirectory: workDirectory)
            guard r.succeeded else {
                let msg = (r.stderr.isEmpty ? r.stdout : r.stderr).trimmingCharacters(in: .whitespacesAndNewlines)
                if fallback, it.path != nil { return trash(it, snap: snap) }
                return .init(id: it.id, title: it.title, status: .failed, bytes: 0, message: r.timedOut ? L("zaman aşımı") : String(msg.suffix(240)))
            }
            var freed = it.bytes
            if isDocker { freed = DockerRules.reclaimed(r.stdout) ?? (args.first == "rm" ? it.bytes : 0) }
            if let b = before, let p = it.path {
                let after = FileManager.default.fileExists(atPath: p) ? DiskUsage.measure(p, cancel: cancel).bytes : 0
                freed = max(0, b - after)
            }
            return .init(id: it.id, title: it.title, status: .command, bytes: freed, message: ([exe] + args).joined(separator: " "))
        }
    }

    /// HF deposunda yalnızca `keep` revizyonlarını bırak: diğer anlık görüntü klasörleri ve sahipsiz bloblar Çöp'e.
    private func hfPrune(_ it: FullItem, keep: [String], snap: SystemSnapshot) -> FullItemResult {
        guard let sp = it.path, (sp as NSString).lastPathComponent == "snapshots", !keep.isEmpty else {
            return .init(id: it.id, title: it.title, status: .skipped, bytes: 0, message: L("yol yok"))
        }
        let repo = (sp as NSString).deletingLastPathComponent
        let fm = FileManager.default
        let snaps = (try? fm.contentsOfDirectory(atPath: sp)) ?? []
        guard snaps.contains(where: { keep.contains($0) }) else {
            return .init(id: it.id, title: it.title, status: .skipped, bytes: 0, message: L("güncel revizyon bulunamadı — dokunulmadı"))
        }
        var keepBlobs = Set<String>()
        for s in snaps where keep.contains(s) {
            let en = fm.enumerator(atPath: sp + "/" + s)
            while let rel = en?.nextObject() as? String {
                if let d = try? fm.destinationOfSymbolicLink(atPath: sp + "/" + s + "/" + rel) { keepBlobs.insert((d as NSString).lastPathComponent) }
            }
        }
        var freed: Int64 = 0
        var problems = 0
        for s in snaps where !keep.contains(s) && !s.hasPrefix(".") {
            let p = sp + "/" + s
            if let why = recheck(p, snap: snap) { if why != L("artık yok") { problems += 1 }; continue }
            do { try trashHandler(URL(fileURLWithPath: p)) } catch { problems += 1 }
        }
        for b in (try? fm.contentsOfDirectory(atPath: repo + "/blobs")) ?? [] where !keepBlobs.contains(b) {
            let p = repo + "/blobs/" + b
            if recheck(p, snap: snap) != nil { problems += 1; continue }
            let size = DiskUsage.measure(p).bytes
            do { try trashHandler(URL(fileURLWithPath: p)); freed += size } catch { problems += 1 }
        }
        return .init(id: it.id, title: it.title, status: freed > 0 ? .trashed : (problems > 0 ? .failed : .skipped), bytes: freed,
                     message: problems > 0 ? L("%@ dosya atlandı", problems) : "")
    }
}
