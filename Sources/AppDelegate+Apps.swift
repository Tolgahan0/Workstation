import Cocoa
import SwiftUI

// Tools › Uygulamalar: tarama, kalıntı planı ve onaylı kaldırma (Çöp'e).
extension AppDelegate {

    func wireApps() {
        let a = panelModel.apps
        a.onOpenPage = { [weak self] in self?.openAppsWindow() }
        a.onDropApp = { [weak self] url in
            guard let self = self else { return }
            guard url.pathExtension == "app", let rec = AppInventory.record(url.path) else {
                a.note = L("Bu bir uygulama paketi değil."); a.noteIsError = true; return
            }
            self.planUninstall(rec)
        }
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

    /// Kaldırıcıyı kendi penceresinde açar (popover geçici: dosya seçici açılınca kapanıyor, seçim kayboluyordu).
    func openAppsWindow() {
        popover?.performClose(nil)
        if appsWindow == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 640),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.title = L("Uygulama Kaldırıcı")
            w.titlebarAppearsTransparent = true
            w.isReleasedWhenClosed = false
            w.appearance = NSAppearance(named: .darkAqua)
            w.contentViewController = NSHostingController(rootView: UninstallerWindowView(apps: panelModel.apps))
            w.setContentSize(NSSize(width: 480, height: 640))
            w.center()
            w.setFrameAutosaveName("WorkstationUninstaller")
            appsWindow = w
        }
        let a = panelModel.apps
        if a.target == nil, !a.busy, let p = AppsModel.loadPending() {
            a.target = p.app
            a.plan = p.items
            a.note = L("Önceki kaldırmadan kalan %@ öğe listelendi.", p.items.count)
        }
        NSApp.activate(ignoringOtherApps: true)
        appsWindow?.makeKeyAndOrderFront(nil)
    }

    func pickAppToUninstall() {
        openAppsWindow()
        let p = NSOpenPanel()
        p.title = L("Kaldırılacak uygulamayı seç")
        p.directoryURL = URL(fileURLWithPath: "/Applications")
        p.allowedContentTypes = [.applicationBundle]
        p.allowsMultipleSelection = false
        p.canChooseDirectories = false
        p.prompt = L("Seç")
        let handle: (NSApplication.ModalResponse) -> Void = { [weak self] resp in
            guard let self = self, resp == .OK, let url = p.url else { return }
            guard let rec = AppInventory.record(url.path) else {
                self.panelModel.apps.note = L("Bu bir uygulama paketi değil.")
            self.panelModel.apps.noteIsError = true
                return
            }
            Log.info("Kaldırıcı: seçildi → \(url.path)")
            self.planUninstall(rec)
        }
        // Kaldırıcı penceresine bağlı sayfa: pencere ve seçim kaybolmaz.
        if let w = appsWindow { p.beginSheetModal(for: w, completionHandler: handle) } else { handle(p.runModal()) }
    }

    func planUninstall(_ app: AppRecord) {
        let a = panelModel.apps
        guard !a.removing else { return }
        guard !UnusedAppRules.isProtected(bundleID: app.bundleID, path: app.path) else {
            a.note = L("%@ kaldırılamaz (Apple uygulaması ya da Workstation).", app.name)
            a.noteIsError = true
            return
        }
        a.target = app
        a.plan = []
        a.confirming = false
        a.planning = true
        a.targetRunning = !app.path.isEmpty && AppQuitter.isRunning(app.bundleID)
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
                        a.noteIsError = true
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
                    a.noteIsError = true
                    a.plan = a.plan.filter { !r.trashed.contains($0.path) }
                    AppsModel.savePending(app, a.plan)
                }
                a.unused = a.unused?.filter { $0.path != app.path || FileManager.default.fileExists(atPath: app.path) }
            }
        }
    }
}
