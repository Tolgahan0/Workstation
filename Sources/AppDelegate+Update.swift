import Cocoa

// Güncelleyici bağlantısı: açılıştan kısa süre sonra, uyanınca ve panel açılınca ve 15 dakikada bir kontrol (tek zamanlayıcı).
extension AppDelegate {

    var currentAppVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
    }

    func wireUpdater() {
        let u = panelModel.updater
        u.hasToken = UpdateToken.read() != nil
        u.onCheck = { [weak self] in self?.checkForUpdates(manual: true) }
        u.onInstall = { [weak self] in self?.installUpdate(automatic: false) }
        u.onOpenSettings = { [weak self] in self?.panelModel.page = .settings }
        u.onUpdateHelpers = { [weak self] in self?.updateHelpers() }
        notifier.onClick = { [weak self] kind in
            if kind == "update" || kind == "helpers" || kind.hasPrefix("memory") || kind == "headlessSim" { self?.openPanel() }
        }
        refreshHelperState(afterLaunch: true)
        u.onOpenNotificationSettings = {
            let id = Bundle.main.bundleIdentifier ?? "com.tolgahanayaz.workstationmode"
            if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)") {
                NSWorkspace.shared.open(url)
            }
        }
        refreshNotificationState()
        u.onSettings = { [weak self] s in
            let betaChanged = s.beta != u.settings.beta
            s.save()
            u.settings = s
            if betaChanged { u.candidate = nil; u.phase = .idle; self?.checkForUpdates(manual: true) }
        }
        u.onSaveToken = { t in
            let ok = UpdateToken.save(t)
            u.hasToken = UpdateToken.read() != nil
            u.showToken = false
            u.tokenDraft = ""
            if !ok { u.phase = .failed(L("Anahtar kaydedilemedi")) }
        }
        scheduleUpdateCheck(after: 20)
    }

    /// Tek seferlik zamanlayıcı; her kontrolden sonra 15 dk sonrasına yeniden kurulur.
    func scheduleUpdateCheck(after delay: TimeInterval) {
        updateTimer?.invalidate()
        let t = Timer(timeInterval: max(5, delay), repeats: false) { [weak self] _ in
            self?.checkForUpdates(manual: false)
        }
        t.tolerance = min(600, delay * 0.1 + 5)
        RunLoop.main.add(t, forMode: .common)
        updateTimer = t
    }

    /// Uykudan uyanınca: son kontrol 15 dk'dan eskiyse kısa süre sonra kontrol et.
    func updateCheckAfterWake() {
        let last = panelModel.updater.lastChecked ?? .distantPast
        if Date().timeIntervalSince(last) > UpdatePolicy.checkInterval { scheduleUpdateCheck(after: 60) }
    }

    func refreshNotificationState() {
        notifier.checkDenied { [weak self] denied in
            guard let u = self?.panelModel.updater, u.notificationsDenied != denied else { return }
            u.notificationsDenied = denied
            if denied { Log.warn("Bildirimler kapalı: güncelleme bildirimi görünmez (Sistem Ayarları › Bildirimler › Workstation)") }
        }
    }

    func checkForUpdates(manual: Bool) {
        let u = panelModel.updater
        refreshNotificationState()
        guard !u.busy else { return }
        if u.phase != .available { u.phase = .checking }
        let engine = Updater(bundleID: Bundle.main.bundleIdentifier ?? "com.tolgahanayaz.workstationmode",
                             currentVersion: currentAppVersion, settings: u.settings)
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let result = Result { try engine.check() }
            DispatchQueue.main.async {
                guard let self = self else { return }
                let now = Date()
                u.lastChecked = now
                UserDefaults.standard.set(now, forKey: "updateLastChecked")
                if case .failure = result { self.updateCheckFailures += 1 } else { self.updateCheckFailures = 0 }
                self.scheduleUpdateCheck(after: UpdatePolicy.retryDelay(failures: self.updateCheckFailures))
                switch result {
                case .success(let c?):
                    u.candidate = c
                    u.phase = .available
                    u.progress = nil
                    self.setUpdateIcon(true)
                    Log.info("Güncelleme bulundu: \(c.version)")
                    let notifiedKey = "updateNotifiedVersion"
                    let firstTime = UpdatePolicy.shouldNotify(version: c.version,
                                                              lastNotified: UserDefaults.standard.string(forKey: notifiedKey))
                    if self.installAfterCheck {
                        self.installAfterCheck = false
                        self.installUpdate(automatic: false)
                    } else if u.settings.autoInstall && self.currentMode != .remote && !self.isTransitioning {
                        self.installUpdate(automatic: true)
                    } else if self.clientAutoInstallAllowed() {
                        Log.info("İstemci rolü: kullanıcı boşta, güncelleme kendiliğinden kuruluyor")
                        self.installUpdate(automatic: true)
                    } else if self.panelModel.client.isClient {
                        // Kullanıcı şu an Mac'in başında: 15 dk sonra yeniden dene (boştayken kurulur).
                        self.scheduleUpdateCheck(after: 900)
                        if firstTime {
                            UserDefaults.standard.set(c.version, forKey: notifiedKey)
                            self.notifier.notify(kind: "update", title: L("Workstation %@ hazır — güncellemek için tıkla", c.version),
                                                 body: L("Mac boştayken kendiliğinden kurulur."))
                        }
                    } else if firstTime {
                        UserDefaults.standard.set(c.version, forKey: notifiedKey)
                        self.notifier.notify(kind: "update", title: L("Workstation %@ hazır — güncellemek için tıkla", c.version),
                                             body: L("Tek tıkla indirir, doğrular, kurar ve yeniden açar."))
                    }
                case .success(nil):
                    self.installAfterCheck = false
                    Log.info("Güncelleme kontrolü: en son sürüm kurulu (\(self.currentAppVersion))")
                    u.candidate = nil
                    u.phase = manual ? .upToDate : .idle
                    self.setUpdateIcon(false)
                case .failure(let e):
                    Log.warn("Güncelleme kontrolü başarısız: \(e.localizedDescription) (yeniden deneme: \(Int(UpdatePolicy.retryDelay(failures: self.updateCheckFailures) / 60)) dk)")
                    // Aday biliniyorsa simge kırmızı kalır (geçici ağ hatası onu söndürmez).
                    if u.candidate != nil { self.setUpdateIcon(true) }
                    if manual || u.phase == .checking {
                        u.phase = manual ? .failed(L("Kontrol edilemedi: %@", e.localizedDescription)) : (u.candidate != nil ? .available : .idle)
                    }
                }
            }
        }
    }

    func installUpdate(automatic: Bool) {
        let u = panelModel.updater
        guard let c = u.candidate, !u.busy else { return }
        guard Bundle.main.bundlePath.hasSuffix(".app") else {
            u.phase = .failed(L("Uygulama paketinden çalışmıyor; güncelleme atlandı"))
            return
        }
        u.phase = .working(L("İndiriliyor…"))
        u.progress = nil
        let engine = Updater(bundleID: Bundle.main.bundleIdentifier ?? "com.tolgahanayaz.workstationmode",
                             currentVersion: currentAppVersion, settings: u.settings)
        let dest = Bundle.main.bundlePath
        Log.info("Güncelleme başlıyor: \(currentAppVersion) → \(c.version) (\(automatic ? "otomatik" : "elle"))")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                let app = try engine.prepare(c, progress: { s in DispatchQueue.main.async { u.phase = .working(s) } },
                                             fraction: { f in DispatchQueue.main.async { u.progress = f } })
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    // Kurulumdan hemen önce yeniden kontrol: bu arada Remote'a geçildiyse otomatik kurulum ertelenir.
                    if automatic && (self.currentMode == .remote || self.isTransitioning) {
                        u.phase = .available
                        return
                    }
                    do {
                        u.phase = .working(L("Yeniden başlatılıyor…"))
                        try engine.launchSwap(newApp: app, destination: dest)
                        Log.info("Güncelleme hazır, uygulama yeniden başlatılıyor")
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { NSApp.terminate(nil) }
                    } catch {
                        u.phase = .failed(L("Güncelleme başlatılamadı: %@", error.localizedDescription))
                    }
                }
            } catch {
                Log.warn("Güncelleme başarısız: \(error.localizedDescription)")
                DispatchQueue.main.async { u.phase = .failed(error.localizedDescription) }
            }
        }
    }

    // MARK: Yardımcılar (fan yardımcısı + workstation komutu)

    /// Eksik izin veya yardımcı varsa sürüm başına bir kez kurulum teklif eder.
    func refreshHelperState(afterLaunch: Bool) {
        let u = panelModel.updater
        let app = URL(fileURLWithPath: Bundle.main.bundlePath)
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let needsSetup = Bundle.main.bundlePath.hasSuffix(".app") && Updater.helpersNeedSetup(app: app)
            DispatchQueue.main.async {
                guard let self = self else { return }
                u.helpersNeedSetup = needsSetup
                guard afterLaunch, needsSetup else { return }
                let key = "lastHelperSetupPromptVersion"
                guard UserDefaults.standard.string(forKey: key) != self.currentAppVersion else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                    guard u.helpersNeedSetup, !u.helpersBusy else { return }
                    UserDefaults.standard.set(self.currentAppVersion, forKey: key)
                    self.askToUpdateHelpers()
                }
            }
        }
    }

    /// Kurulum için macOS'un standart yönetici parolası penceresini açar.
    func askToUpdateHelpers() {
        let a = NSAlert()
        a.messageText = L("Workstation kurulumunu tamamla")
        a.informativeText = L("Fan kontrolü, güç zamanlaması ve Terminal komutları için Workstation yardımcılarını kurar. macOS yönetici onayı ister.")
        a.addButton(withTitle: L("Kurulumu tamamla"))
        a.addButton(withTitle: L("Sonra"))
        // Modal DEĞİL: runModal ana iş parçacığını kilitler; kullanıcı uzaktayken (SSH/URL ile mod değişimi,
        // zamanlamalar, kapanış) pencere kapanana dek her şey beklerdi. Panelde aynı düğme zaten var.
        a.buttons[0].target = self
        a.buttons[0].action = #selector(helperAlertUpdate(_:))
        a.buttons[1].target = self
        a.buttons[1].action = #selector(helperAlertLater(_:))
        helperAlert?.window.orderOut(nil)
        helperAlert = a
        a.window.level = .floating
        a.window.center()
        NSApp.activate(ignoringOtherApps: true)
        a.window.makeKeyAndOrderFront(nil)
    }

    @objc func helperAlertUpdate(_ sender: Any?) {
        helperAlert?.window.orderOut(nil)
        helperAlert = nil
        updateHelpers()
    }

    @objc func helperAlertLater(_ sender: Any?) {
        helperAlert?.window.orderOut(nil)
        helperAlert = nil
    }

    func updateHelpers() {
        let u = panelModel.updater
        guard !u.helpersBusy else { return }
        helperAlert?.window.orderOut(nil)
        helperAlert = nil
        u.helpersBusy = true
        u.helpersNote = nil
        let script = Updater.helperInstallAppleScript(app: Bundle.main.bundlePath, user: NSUserName())
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let r = Shell.run("/usr/bin/osascript", ["-e", script], timeout: 300)
            DispatchQueue.main.async {
                u.helpersBusy = false
                if r.succeeded {
                    Log.info("Yardımcılar güncellendi")
                    u.helpersNote = L("Yardımcılar güncellendi")
                    self?.panelModel.fanHelperInstalled = FanController.helperInstalled
                    self?.refreshFanStatus()
                    self?.applyPowerSchedule()
                } else if r.stderr.contains("-128") {
                    u.helpersNote = L("İptal edildi")
                } else {
                    Log.warn("Yardımcılar güncellenemedi: \(r.stderr)")
                    u.helpersNote = L("Güncellenemedi: %@", r.stderr.trimmingCharacters(in: .whitespacesAndNewlines))
                }
                self?.refreshHelperState(afterLaunch: false)
            }
        }
    }
}
