import Cocoa

// Tools › Uygulamalar: tarama, kalıntı planı ve onaylı kaldırma (Çöp'e).
extension AppDelegate {

    func wireApps() {
        let a = panelModel.apps
        a.onOpenPage = { [weak self] in self?.panelModel.page = .apps }
        a.onScan = { [weak self] in self?.scanUnusedApps() }
        a.onPick = { [weak self] in self?.pickAppToUninstall() }
        a.onPlan = { [weak self] app in self?.planUninstall(app) }
        a.onUninstall = { [weak self] in self?.runUninstall() }
        a.onReveal = { p in NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p)]) }
    }

    func scanUnusedApps() {
        let a = panelModel.apps
        guard !a.busy else { return }
        a.scanning = true
        a.note = nil
        let days = a.days
        let running = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier })
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        DispatchQueue.global(qos: .utility).async {
            let list = AppInventory.unused(days: days, running: running, roots: AppInventory.defaultRoots(home: home))
            Log.info("Uygulamalar: \(days) günden uzun süredir açılmayan \(list.count) uygulama (\(CleanerRules.formatBytes(list.reduce(0) { $0 + $1.bytes })))")
            DispatchQueue.main.async { a.scanning = false; a.unused = list }
        }
    }

    func pickAppToUninstall() {
        let p = NSOpenPanel()
        p.title = L("Kaldırılacak uygulamayı seç")
        p.directoryURL = URL(fileURLWithPath: "/Applications")
        p.allowedContentTypes = [.applicationBundle]
        p.allowsMultipleSelection = false
        p.canChooseDirectories = false
        NSApp.activate(ignoringOtherApps: true)
        guard p.runModal() == .OK, let url = p.url else { return }
        guard let rec = AppInventory.record(url.path) else {
            panelModel.apps.note = L("Bu bir uygulama paketi değil.")
            return
        }
        panelModel.page = .apps
        planUninstall(rec)
    }

    func planUninstall(_ app: AppRecord) {
        let a = panelModel.apps
        guard !a.removing else { return }
        guard !UnusedAppRules.isProtected(bundleID: app.bundleID, path: app.path) else {
            a.note = L("%@ kaldırılamaz (Apple uygulaması ya da Workstation).", app.name)
            return
        }
        a.target = app
        a.plan = []
        a.confirming = false
        a.planning = true
        a.targetRunning = AppQuitter.isRunning(app.bundleID)
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        DispatchQueue.global(qos: .userInitiated).async {
            var others = AppInventory.installedBundleIDs(roots: AppInventory.defaultRoots(home: home))
            others.remove(app.bundleID)
            let plan = AppUninstaller.plan(for: app, home: home, others: others)
            Log.info("Kaldırıcı: \(app.name) için \(plan.count) öğe bulundu (\(CleanerRules.formatBytes(plan.reduce(0) { $0 + $1.bytes })))")
            DispatchQueue.main.async {
                guard a.target?.path == app.path else { return }
                a.planning = false
                a.plan = plan
            }
        }
    }

    func runUninstall() {
        let a = panelModel.apps
        guard let app = a.target, !a.busy, a.selectedCount > 0 else { return }
        let items = a.plan
        a.removing = true
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        Log.info("Kaldırıcı: \(app.name) kaldırma onaylandı (\(a.selectedCount) öğe)")
        DispatchQueue.global(qos: .userInitiated).async {
            if AppQuitter.isRunning(app.bundleID) {
                let ok = DispatchQueue.main.sync { AppQuitter.quit(app.bundleID) }
                if !ok {
                    DispatchQueue.main.async {
                        a.removing = false
                        a.note = L("%@ kapatılamadı. Kapatıp yeniden dene; hiçbir şey taşınmadı.", app.name)
                    }
                    return
                }
            }
            let r = AppUninstaller.trash(items, app: app, home: home, adminFallback: AppQuitter.adminTrash)
            DispatchQueue.main.async {
                a.removing = false
                if r.failed.isEmpty {
                    a.note = L("%@ kaldırıldı: %@ öğe (%@) Çöp Sepeti'ne taşındı.", app.name, r.trashed.count, CleanerRules.formatBytes(r.bytes))
                    a.clearTarget()
                } else {
                    a.note = L("%@ öğe Çöp'e taşındı, %@ öğe taşınamadı (ayrıntı günlükte).", r.trashed.count, r.failed.count)
                    a.plan = a.plan.filter { !r.trashed.contains($0.path) }
                }
                a.unused = a.unused?.filter { $0.path != app.path || FileManager.default.fileExists(atPath: app.path) }
            }
        }
    }
}
