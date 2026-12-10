import Cocoa
import SwiftUI

// Tam disk taraması penceresi ve akışı (bkz. FullScanner / FullScanExecutor).
extension AppDelegate {

    func wireFullScan() {
        let m = fullScan
        m.onScan = { [weak self] in self?.startFullScan() }
        m.onCancel = { [weak self] in self?.fullScanCancel?.cancel() }
        m.onClean = { [weak self] in self?.cleanFullScanSelection() }
        m.onSave = { [weak self] in self?.saveFullScanReport() }
        m.onGrantFDA = { [weak self] in self?.requestFullDiskAccess() }
        panelModel.cleaner.onOpenFullScan = { [weak self] in self?.openFullScanWindow(start: false) }
        // Son rapor diskten geri yüklenir (yeniden açılışta sonuçlar kaybolmaz).
        if m.report == nil, let r = FullScanStore.loadReport() { m.report = r }
        m.fda = FullDiskAccess.probe()
        Log.info(FullDiskAccess.statusLine(m.fda))
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.refreshFullDiskAccess()
        }
        resumeAfterFullDiskAccessGrant()
    }

    static let fdaOneTimeFix = "Sistem Ayarları › Gizlilik ve Güvenlik › Tam Disk Erişimi'nde Workstation açık görünse de macOS eski (önceki sürümün imzasına ait) kaydı kullanıyor. Workstation'ı seçip '–' ile kaldırın, '+' ile /Applications/Workstation.app'i yeniden ekleyip açın. Bu bir kez gerekir; 1.9.20'den sonraki güncellemelerde izin korunur."

    func refreshFullDiskAccess() {
        let s = FullDiskAccess.probe()
        if s != fullScan.fda {
            Log.info("Tam Disk Erişimi değişti: \(FullDiskAccess.statusLine(s))")
            fullScan.fda = s
        }
        if s == .granted {
            fullScan.fdaHint = nil
            // macOS yeniden başlatmadan izin verildiyse de sürdür.
            if FDAResume.decide(pending: FullScanStore.loadPending(), status: s) == .rescan {
                FullScanStore.clearPending()
                Log.info("Tam Disk Erişimi verildi; tam tarama yeniden başlıyor (önceki sonuçlar korunuyor)")
                if !fullScan.busy { startFullScan() }
            }
        }
    }

    /// "Tam Disk Erişimi ver…": rapor zaten diskte; bekleyen isteği kaydet ve Sistem Ayarları'nı aç.
    /// macOS izin değişince "Çık ve Yeniden Aç" der; yeni süreç resumeAfterFullDiskAccessGrant ile sürdürür.
    func requestFullDiskAccess() {
        let prev = FullScanStore.loadPending()
        let attempts = (prev.map { FDAResume.decide(pending: $0, status: .denied) != .none } ?? false) ? (prev!.attempts + 1) : 1
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        FullScanStore.savePending(FDAResumeState(requestedAt: Date(), appVersion: v, attempts: attempts))
        if let r = fullScan.report { FullScanStore.saveReport(r) }
        if attempts >= 2 { fullScan.fdaHint = L(AppDelegate.fdaOneTimeFix) }
        Log.info("Tam Disk Erişimi istendi (deneme \(attempts)); Sistem Ayarları açılıyor")
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
    }

    /// Yeniden açılışta: izin geldiyse önceki sonuçları göstererek taramayı otomatik yeniden çalıştır;
    /// gelmediyse döngüye girmeden tek seferlik düzeltmeyi göster.
    func resumeAfterFullDiskAccessGrant() {
        let pending = FullScanStore.loadPending()
        switch FDAResume.decide(pending: pending, status: fullScan.fda) {
        case .none:
            if pending != nil { FullScanStore.clearPending() }
        case .rescan:
            FullScanStore.clearPending()
            Log.info("Tam Disk Erişimi verildi; tam tarama kendiliğinden yeniden başlıyor (önceki sonuçlar korunuyor)")
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                guard let self = self else { return }
                self.openFullScanWindow(start: true)
                self.fullScan.note = nil
            }
        case .stillMissing:
            FullScanStore.clearPending()
            Log.info("Tam Disk Erişimi istendi ama hâlâ yok (eski imza kaydı olabilir); otomatik tarama yapılmadı")
            fullScan.fdaHint = L(AppDelegate.fdaOneTimeFix)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.openFullScanWindow(start: false) }
        }
    }

    func openFullScanWindow(start: Bool) {
        popover?.performClose(nil)
        if fullScanWindow == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 780, height: 760),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.title = L("Tam disk taraması")
            w.titlebarAppearsTransparent = true
            w.isReleasedWhenClosed = false
            w.appearance = NSAppearance(named: .darkAqua)
            w.contentViewController = NSHostingController(rootView: FullScanWindowView(model: fullScan))
            w.setContentSize(NSSize(width: 780, height: 760))
            w.center()
            w.setFrameAutosaveName("WorkstationFullScan")
            fullScanWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        fullScanWindow?.makeKeyAndOrderFront(nil)
        if start && !fullScan.busy { startFullScan() }
    }

    func startFullScan() {
        let m = fullScan
        guard !m.busy else { return }
        let token = CancelToken()
        fullScanCancel = token
        m.scanning = true
        m.results = []
        m.note = nil
        m.stage = L("Hazırlanıyor…")
        m.fraction = 0
        Log.info("Tam disk taraması başladı")
        DispatchQueue.global(qos: .utility).async {
            let lock = CleanerLock()
            guard lock.acquire() else {
                DispatchQueue.main.async { m.scanning = false; m.note = L("Başka bir temizlik zaten çalışıyor.") }
                return
            }
            defer { lock.release() }
            let s = FullScanner(cancel: token)
            FullScanPlatform.configure(s)
            var last = Date.distantPast
            s.progress = { stage, f in
                guard Date().timeIntervalSince(last) > 0.25 || f >= 1 else { return }
                last = Date()
                DispatchQueue.main.async { m.stage = stage; m.fraction = f }
            }
            var r = s.scan()
            r.appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
            let split = r.deniedSplit
            Log.info("Tam disk taraması bitti: \(r.items.count) öğe, kaldırılabilir \(CleanerRules.formatBytes(r.reclaimable)), güvenli seçili \(CleanerRules.formatBytes(r.selectedBytes)), \(Int(r.duration)) sn, erişilemeyen \(r.denied.count) (izinle açılacak \(split.fixable.count), macOS korumalı \(split.normal.count)) · \(FullDiskAccess.statusLine(r.fullDiskAccess ?? .unknown))")
            if !r.cancelled { FullScanStore.saveReport(r) }
            DispatchQueue.main.async {
                if let f = r.fullDiskAccess { m.fda = f }
                if r.fullDiskAccess == .granted { m.fdaHint = nil }
                m.scanning = false
                m.report = r
                m.expanded = []
                m.note = r.cancelled ? L("Tarama durduruldu; sonuçlar eksik.") : nil
            }
        }
    }

    func cleanFullScanSelection() {
        let m = fullScan
        guard !m.busy, let r = m.report else { return }
        let sel = r.selectedItems
        guard !sel.isEmpty else { return }
        Log.info("Tam temizlik onaylandı: \(sel.count) öğe, \(CleanerRules.formatBytes(r.selectedBytes))")
        let token = CancelToken()
        fullScanCancel = token
        m.cleaning = true
        m.stage = L("Açık dosyalar kontrol ediliyor…")
        m.fraction = 0
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let lock = CleanerLock()
            guard lock.acquire() else {
                DispatchQueue.main.async { m.cleaning = false; m.note = L("Başka bir temizlik zaten çalışıyor.") }
                return
            }
            defer { lock.release() }
            let ex = FullScanExecutor(cancel: token)
            ex.progress = { stage, f in DispatchQueue.main.async { m.stage = stage; m.fraction = f } }
            let results = ex.run(sel)
            DispatchQueue.main.async {
                m.cleaning = false
                m.results = results
                // Temizlenen öğeleri listeden çıkar.
                if var rep = m.report {
                    let done = Set(results.filter { $0.status == .trashed || $0.status == .command }.map { $0.id })
                    rep.items.removeAll { done.contains($0.id) }
                    m.report = rep
                }
                let freed = results.filter { $0.status == .trashed || $0.status == .command }.reduce(Int64(0)) { $0 + $1.bytes }
                m.note = L("%@ temizlendi · %@ atlandı · %@ hata", CleanerRules.formatBytes(freed),
                           results.filter { $0.status == .skipped }.count, results.filter { $0.status == .failed }.count)
                self?.refreshCleanerDisk()
            }
        }
    }

    func saveFullScanReport() {
        guard let r = fullScan.report else { return }
        let saved = FullScanCLI.save(report: r, text: FullRules.render(r), json: FullRules.json(r))
        if let first = saved.first {
            fullScan.note = L("Rapor kaydedildi: %@", saved.map { PathGuard.display($0, home: r.home) }.joined(separator: ", "))
            NSWorkspace.shared.activateFileViewerSelecting(saved.map { URL(fileURLWithPath: $0) })
            Log.info("Tam tarama raporu kaydedildi: \(first)")
        } else {
            fullScan.note = L("Rapor kaydedilemedi.")
        }
    }
}
