import Foundation

// Linux/macOS'ta çalışan, bağımlılıksız test koşucusu: Tests/run-tests.sh

var failures = 0
var passed = 0
func check(_ cond: @autoclosure () -> Bool, _ msg: String, file: String = #file, line: Int = #line) {
    if cond() { passed += 1 } else { failures += 1; print("✖ \(msg)  (\((file as NSString).lastPathComponent):\(line))") }
}

let fm = FileManager.default
let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath().path + "/wm-cleaner-tests-" + UUID().uuidString.prefix(8)
let home = tmp + "/home"
try! fm.createDirectory(atPath: home, withIntermediateDirectories: true)
CleanHistory.directoryOverride = URL(fileURLWithPath: tmp + "/state")
let old = Date().addingTimeInterval(-40 * 86400)

func write(_ rel: String, _ text: String = "x", size: Int = 0) {
    let p = home + "/" + rel
    try! fm.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    let data = size > 0 ? Data(count: size) : text.data(using: .utf8)!
    _ = fm.createFile(atPath: p, contents: data)
}
func age(_ rel: String, _ date: Date = old) {
    let root = home + "/" + rel
    var paths = [root]
    if let en = fm.enumerator(atPath: root) { for case let s as String in en { paths.append(root + "/" + s) } }
    for p in paths.sorted(by: { $0.count > $1.count }) { try? fm.setAttributes([.modificationDate: date], ofItemAtPath: p) }
}
func git(_ dir: String, _ args: String...) {
    let r = Shell.run("/usr/bin/git", ["-C", home + "/" + dir] + args, timeout: 20)
    if !r.succeeded { print("git hata: \(args) \(r.stderr)") }
}

// MARK: PathGuard
do {
    let h = "/Users/a"
    check(PathGuard.check("/Users/a", home: h, neverTouch: []) == .protectedPath, "ev klasörü korunur")
    check(PathGuard.check("/Users/a/Library", home: h, neverTouch: []) == .protectedPath, "Library korunur")
    check(PathGuard.check("/Users/a/Library/Caches", home: h, neverTouch: []) == .protectedPath, "Library/Caches korunur")
    check(PathGuard.check("/Users/a/Library/Caches/foo", home: h, neverTouch: []) == nil, "Library/Caches/foo silinebilir")
    check(PathGuard.check("/Users/a/Desktop", home: h, neverTouch: []) == .protectedPath, "Desktop korunur")
    check(PathGuard.check("/Users/a/Desktop/app/node_modules", home: h, neverTouch: []) == nil, "proje içi hedef")
    check(PathGuard.check("/Users/a/.ssh/id", home: h, neverTouch: []) == .protectedPath, ".ssh korunur")
    check(PathGuard.check("/Users/a/.claude/projects/x", home: h, neverTouch: []) == .protectedPath, "claude projects korunur")
    check(PathGuard.check("/Users/a/.claude/todos/x.json", home: h, neverTouch: []) == nil, "claude todos silinebilir")
    check(PathGuard.check("/Users/a/p/.git/objects", home: h, neverTouch: []) == .protectedPath, ".git korunur")
    check(PathGuard.check("/opt/x", home: h, neverTouch: []) == .protectedPath, "ev dışı korunur")
    check(PathGuard.check("/Users/ab/x/y", home: h, neverTouch: []) == .protectedPath, "benzer önekli başka kullanıcı")
    check(PathGuard.check("/Users/a/work/app/node_modules", home: h, neverTouch: ["~/work/app"]) == .denyList, "dokunma listesi")
    check(PathGuard.check("/Users/a/work/app", home: h, neverTouch: ["~/work/app/keep"]) == .denyList, "dokunma listesini kapsayan üst klasör")
    check(PathGuard.check("/Users/a/../a/x/y", home: h, neverTouch: []) == nil, "normalize")
}

// MARK: OpenFileIndex
do {
    let out = "p1\nfcwd\nn/Users/a/proj\nf3\nn/Users/a/cache/x/file\np2\nftxt\nn/Users/a/cache-b/y\nf4\nn/private/tmp/z\n"
    let idx = OpenFileIndex.parse(lsofOutput: out, keepUnder: ["/Users/a"])
    check(idx.hasOpenFile(under: "/Users/a/cache") == "/Users/a/cache/x/file", "önek eşleşmesi")
    check(idx.hasOpenFile(under: "/Users/a/cache/x/file") != nil, "tam eşleşme")
    check(idx.hasOpenFile(under: "/Users/a/cach") == nil, "kısmi ad eşleşmez")
    check(idx.hasOpenFile(under: "/Users/a/other") == nil, "ilgisiz")
    check(idx.hasOpenFile(under: "/private/tmp") == nil, "ev dışı süzülür")
    check(idx.hasProcessCwd(under: "/Users/a/proj") != nil, "cwd")
    check(idx.hasProcessCwd(under: "/Users/a/proj2") == nil, "cwd benzer ad")
    let ps = ProcessList.parse("  12 /Applications/Xcode.app/Contents/MacOS/Xcode\n 99 java -cp gradle-launcher.jar org.gradle.launcher.daemon.bootstrap.GradleDaemon 8.7\n")
    check(ps.xcodeRunning && ps.gradleRunning && !ps.emulatorRunning, "süreç algılama")
}

// MARK: Kurallar
do {
    check(CleanerRules.version(in: "iPhone15,2 17.4.1 (21E236)") == [17, 4, 1], "DeviceSupport sürümü")
    check(CleanerRules.version(in: "16.0 (20A362)") == [16, 0], "DeviceSupport sürümü 2")
    check(CleanerRules.gradleWrapperDist(fromProperties: "distributionBase=GRADLE_USER_HOME\ndistributionUrl=https\\://services.gradle.org/distributions/gradle-8.7-bin.zip\n") == "gradle-8.7-bin", "wrapper")
    check(CleanerRules.gradleVersion("gradle-8.10.2-all") == [8, 10, 2], "gradle sürümü")
    check(CleanerRules.compareVersions([8, 9], [8, 10]), "sürüm karşılaştırma")
    let split = CleanerRules.olderThanNewest([("a", 1), ("a", 3), ("a", 2), ("b", 5)], keep: 2, group: { $0.0 }, isNewer: { $0.1 > $1.1 })
    check(split.old.map { $0.1 } == [1] && split.kept.count == 3, "en yeni N")
    check(CleanerRules.brewFreeBytes("This operation would free approximately 1.2GB of disk space.") == 1_200_000_000, "brew")
    check(CleanerRules.parseSize("512MB") == 512_000_000 && CleanerRules.parseSize("12.5kB") == 12_500, "boyut")
    let d = CleanerRules.dockerReclaimable("Images\t2.1GB (40%)\nBuild Cache\t800MB\nLocal Volumes\t0B (0%)\n")
    check(d["Images"] == 2_100_000_000 && d["Build Cache"] == 800_000_000 && d["Local Volumes"] == 0, "docker df")
    let b = CleanerRules.battery("Now drawing from 'Battery Power'\n -InternalBattery-0 (id=123)\t25%; discharging; 2:00 remaining")
    check(b?.percent == 25 && b?.onBattery == true, "pil")
    check(CleanerRules.battery("Now drawing from 'AC Power'\n") == nil, "pil yok (Mac mini)")
}

// MARK: URL yolları
do {
    check(URLRoute.parse("workstation://clean/scan") == .clean(.scan), "clean/scan")
    check(URLRoute.parse("workstation://clean/auto") == .clean(.auto), "clean/auto")
    check(URLRoute.parse("workstation://clean") == .clean(.scan), "clean varsayılan")
    check(URLRoute.parse("workstation://clean/sil") == nil, "bilinmeyen clean")
    check(CleanerCLI.mode(from: ["x", "--clean"]) == .dryRun && CleanerCLI.mode(from: ["x", "--clean", "--yes"]) == .yes, "CLI modu")
}

// MARK: Ağ bilgisi (Wake-on-LAN)
do {
    check(!NetworkInfo.isUsableMAC("02:00:00:00:00:00"), "gizlilik yer tutucusu reddedilir")
    check(!NetworkInfo.isUsableMAC("00:00:00:00:00:00") && !NetworkInfo.isUsableMAC("3a:11:22:33:44:55"), "sıfır/yerel yönetimli reddedilir")
    check(NetworkInfo.isUsableMAC("F0:18:98:AA:BB:CC"), "gerçek adres")
    let n = NetworkInfo.parse("INTERFACE=en0\nPORT=Ethernet\nMAC=02:00:00:00:00:00\nIP=192.168.1.5\n")
    check(n.mac.isEmpty && n.friendlyInterface == "Kablolu (Ethernet)" && !n.configText.contains("MAC="), "netinfo ayrıştırma")
    check(NetworkInfo.parse("PORT=Wi-Fi\nMAC=f0:18:98:aa:bb:cc").friendlyInterface == "Wi-Fi", "Wi-Fi adı")
}

// MARK: Otomatik mod
do {
    var s = CleanerSettings()
    check(CleanerAutoPolicy.nextDaily(after: Date(), settings: s) == nil, "kapalıyken zamanlama yok")
    s.autoEnabled = true; s.autoHour = 4; s.autoMinute = 0
    var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Europe/Istanbul")!
    let base = cal.date(from: DateComponents(year: 2026, month: 11, day: 23, hour: 14))!
    let next = CleanerAutoPolicy.nextDaily(after: base, settings: s, calendar: cal)!
    check(cal.component(.day, from: next) == 24 && cal.component(.hour, from: next) == 4, "sonraki gün 04:00")
    let total: Int64 = 500_000_000_000
    check(CleanerAutoPolicy.shouldRunLowSpace(free: 15_000_000_000, total: total, settings: s, lastRun: nil, now: base), "20 GB altı")
    check(!CleanerAutoPolicy.shouldRunLowSpace(free: 15_000_000_000, total: total, settings: s, lastRun: base.addingTimeInterval(-3600), now: base), "6 sa aralık")
    check(!CleanerAutoPolicy.shouldRunLowSpace(free: 100_000_000_000, total: total, settings: s, lastRun: nil, now: base), "yeterli alan")
    check(CleanerAutoPolicy.blocker(battery: (20, true), cpuPercent: 10, settings: s) != nil, "düşük pil engeller")
    check(CleanerAutoPolicy.blocker(battery: nil, cpuPercent: 90, settings: s) != nil, "yoğun işlemci engeller")
    check(CleanerAutoPolicy.blocker(battery: nil, cpuPercent: 20, settings: s) == nil, "uygun")
    check(s.isAuto(.derivedData) && !s.isAuto(.trash) && !s.isAuto(.dockerVolumes) && !s.isAuto(.nodeModules), "varsayılan otomatik küme")
    let enc = try! JSONEncoder().encode(s)
    check((try? JSONDecoder().decode(CleanerSettings.self, from: enc)) == s, "ayar kodlama")
}

// MARK: Tarayıcı + uygulayıcı (sahte ev klasörü)
do {
    // p1: pasif, git'te node_modules/.next/dist yok sayılıyor → silinebilir
    write("Projects/p1/package.json", "{}"); write("Projects/p1/package-lock.json", "{}")
    write("Projects/p1/node_modules/a/index.js", size: 40_000)
    write("Projects/p1/.next/cache/x", size: 10_000)
    write("Projects/p1/dist/main.js", size: 5_000)
    write("Projects/p1/.gitignore", "node_modules\n.next\ndist\n")
    git("Projects/p1", "init", "-q"); git("Projects/p1", "add", "."); git("Projects/p1", "-c", "user.email=t@t", "-c", "user.name=t", "commit", "-qm", "i")
    age("Projects/p1")
    // p2: aktif proje
    write("Projects/p2/package.json", "{}"); write("Projects/p2/yarn.lock", "")
    write("Projects/p2/node_modules/b/index.js", size: 1000)
    write("Projects/p2/src/app.ts", "new")
    age("Projects/p2/node_modules")
    // p3: node_modules git'te kayıtlı
    write("Projects/p3/package.json", "{}"); write("Projects/p3/package-lock.json", "{}")
    write("Projects/p3/node_modules/c/index.js", "c")
    git("Projects/p3", "init", "-q"); git("Projects/p3", "add", "."); git("Projects/p3", "-c", "user.email=t@t", "-c", "user.name=t", "commit", "-qm", "i")
    age("Projects/p3")
    // p4: kilit dosyası yok
    write("Projects/p4/package.json", "{}"); write("Projects/p4/node_modules/d/i.js", "d"); age("Projects/p4")
    // p5: dist yok sayılmıyor
    write("Projects/p5/package.json", "{}"); write("Projects/p5/package-lock.json", "{}"); write("Projects/p5/dist/x.js", "x")
    git("Projects/p5", "init", "-q"); age("Projects/p5")
    // p6: açık dosya, p7: çalışan süreç
    write("Projects/p6/package.json", "{}"); write("Projects/p6/package-lock.json", "{}"); write("Projects/p6/node_modules/e/i.js", "e"); age("Projects/p6")
    write("Projects/p7/package.json", "{}"); write("Projects/p7/package-lock.json", "{}"); write("Projects/p7/node_modules/f/i.js", "f"); age("Projects/p7")
    // Android projesi + Gradle sürümleri
    write("Dev/rn/package.json", "{}"); write("Dev/rn/package-lock.json", "{}")
    write("Dev/rn/android/app/build.gradle", "x"); write("Dev/rn/android/app/build/out.apk", size: 30_000)
    write("Dev/rn/android/gradle/wrapper/gradle-wrapper.properties", "distributionUrl=https\\://services.gradle.org/distributions/gradle-8.7-bin.zip\n")
    age("Dev/rn")
    for d in ["gradle-8.7-bin", "gradle-7.5-bin", "gradle-8.9-all"] { write(".gradle/wrapper/dists/\(d)/x/gradle.zip", size: 2000) }
    age(".gradle")
    // DerivedData: proje yok → silinebilir; aktif p2 → atlanır
    let plist1 = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><plist version=\"1.0\"><dict><key>WorkspacePath</key><string>\(home)/Gone/App.xcodeproj</string></dict></plist>"
    let plist2 = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><plist version=\"1.0\"><dict><key>WorkspacePath</key><string>\(home)/Projects/p2/App.xcworkspace</string></dict></plist>"
    write("Library/Developer/Xcode/DerivedData/Gone-abc/info.plist", plist1); write("Library/Developer/Xcode/DerivedData/Gone-abc/Build/x", size: 8000)
    write("Library/Developer/Xcode/DerivedData/App-def/info.plist", plist2)
    write("Projects/p2/App.xcworkspace/contents.xcworkspacedata", "x")
    age("Library/Developer/Xcode/DerivedData")
    // Claude günlükleri
    write(".claude/todos/old.json", size: 3000); write(".claude/todos/new.json", "n"); age(".claude/todos/old.json")
    write(".claude/projects/mem.jsonl", "keep"); age(".claude/projects")
    write(".claude/settings.json", "{}"); age(".claude/settings.json")

    let openIdx = OpenFileIndex(open: [home + "/Projects/p6/node_modules/e/i.js"], cwds: [home + "/Projects/p7"])
    let snap = SystemSnapshot(openFiles: openIdx, processes: ProcessList(procs: []))
    var settings = CleanerSettings()
    settings.permanentForCaches = true
    let scanner = CleanerScanner(settings: settings, home: home, snapshot: snap)
    scanner.runTools = false
    scanner.rootsOverride = [home]
    let cats: [CleanCategory] = [.nodeModules, .jsBuildOutputs, .androidBuilds, .gradleWrapperDists, .derivedData, .agentLogs]
    let report = scanner.scan(cats)
    func find(_ c: CleanCategory, _ suffix: String) -> CleanItem? {
        report.results.first { $0.category == c }?.items.first { ($0.path ?? "").hasSuffix(suffix) }
    }
    check(find(.nodeModules, "p1/node_modules")?.skip == nil, "p1 node_modules silinebilir")
    check((find(.nodeModules, "p1/node_modules")?.bytes ?? 0) >= 40_000, "boyut ölçüldü")
    check(find(.nodeModules, "p2/node_modules")?.skip == .activeProject, "aktif proje atlanır")
    check(find(.nodeModules, "p3/node_modules")?.skip == .gitTracked, "git'te kayıtlı atlanır")
    check(find(.nodeModules, "p4/node_modules")?.skip == .noLockfile, "kilit dosyası yok")
    check(find(.nodeModules, "p6/node_modules")?.skip == .openFiles, "açık dosya")
    check(find(.nodeModules, "p7/node_modules")?.skip == .runningProcess, "çalışan süreç")
    check(find(.jsBuildOutputs, "p1/dist")?.skip == nil, "yok sayılan dist")
    check(find(.jsBuildOutputs, "p5/dist")?.skip == .notIgnored, "yok sayılmayan dist")
    check(find(.jsBuildOutputs, "p1/.next")?.skip == nil, ".next")
    check(find(.androidBuilds, "android/app/build")?.skip == nil, "android build")
    check(find(.gradleWrapperDists, "gradle-8.7-bin")?.skip == .referenced, "kullanılan gradle")
    check(find(.gradleWrapperDists, "gradle-8.9-all")?.skip == .keptNewest, "en yeni gradle")
    check(find(.gradleWrapperDists, "gradle-7.5-bin")?.skip == nil, "eski gradle silinebilir")
    check(find(.derivedData, "Gone-abc")?.skip == nil, "sahipsiz DerivedData")
    check(find(.derivedData, "App-def")?.skip == .activeProject, "aktif projenin DerivedData'sı")
    check(find(.agentLogs, ".claude/todos")?.isActionable == true, "claude todos ayıklanır")
    check(report.results.flatMap { $0.items }.allSatisfy { !($0.path ?? "").contains(".claude/projects") }, "claude projects listelenmez")

    // Güvenilmez açık dosya denetimi → hiçbir proje öğesi silinemez
    let blind = CleanerScanner(settings: settings, home: home, snapshot: SystemSnapshot(openFiles: .unavailable, processes: ProcessList(procs: [])))
    blind.runTools = false; blind.rootsOverride = [home]
    let br = blind.scan([.nodeModules, .derivedData])
    check(br.selectedItems.isEmpty && !br.inUseCheckOK, "denetim yapılamazsa silme yok")

    // Uygulama: tarama ile silme arasında p1 yeniden aktif olursa atlanmalı
    let exec = CleanerExecutor(settings: settings, home: home)
    exec.snapshotProvider = { snap }
    var trashed: [String] = []
    exec.trashHandler = { url in trashed.append(url.path); try FileManager.default.removeItem(at: url) }
    write("Projects/p1/src/touched.ts", "now")
    let rec = exec.run(report.selectedItems, trigger: .manual)
    check(fm.fileExists(atPath: home + "/Projects/p1/node_modules"), "yeniden aktif proje korunur")
    check(rec.entries.contains { $0.title.hasSuffix("p1/node_modules") && $0.result.contains("aktif") }, "yeniden denetim kaydı")
    check(!fm.fileExists(atPath: home + "/Library/Developer/Xcode/DerivedData/Gone-abc"), "DerivedData kalıcı silindi (önbellek)")
    check(!fm.fileExists(atPath: home + "/.gradle/wrapper/dists/gradle-7.5-bin"), "eski gradle silindi")
    check(fm.fileExists(atPath: home + "/.gradle/wrapper/dists/gradle-8.7-bin"), "kullanılan gradle duruyor")
    check(trashed.contains { $0.hasSuffix("android/app/build") }, "proje çıktısı Çöp'e")
    check(!fm.fileExists(atPath: home + "/.claude/todos/old.json") && fm.fileExists(atPath: home + "/.claude/todos/new.json"), "yalnızca eski günlük")
    check(fm.fileExists(atPath: home + "/.claude/projects/mem.jsonl") && fm.fileExists(atPath: home + "/.claude/settings.json"), "claude ayar/hafıza duruyor")
    check(fm.fileExists(atPath: home + "/Projects/p1/src/touched.ts") && fm.fileExists(atPath: home + "/Projects/p1/package.json"), "kaynak dosyalar duruyor")
    check(CleanHistory.load().count == 1, "geçmiş yazıldı")

    // Sembolik bağlantı hedefi asla izlenmez
    write("Secret/important.txt", "keep")
    try? fm.createSymbolicLink(atPath: home + "/Projects/p8", withDestinationPath: home + "/Secret")
    let fake = CleanItem(id: "x", category: .nodeModules, path: home + "/Projects/p8", title: "p8")
    check(exec.execute(fake, snapshot: snap) == .skipped("sembolik bağlantı"), "bağlantı silinmez")
    check(fm.fileExists(atPath: home + "/Secret/important.txt"), "bağlantı hedefi duruyor")

    // Kilit
    let l1 = CleanerLock(), l2 = CleanerLock()
    check(l1.acquire() && !l2.acquire(), "tek temizlik kilidi")
    l1.release()
    check(l2.acquire(), "kilit bırakıldı"); l2.release()

    let text = CleanerCLI.render(report, home: home, verbose: true)
    check(text.contains("Toplam temizlenebilir"), "CLI çıktısı")
}

// MARK: Güncelleyici
do {
    func v(_ s: String) -> SemVer { SemVer(s)! }
    check(v("1.8.0") > v("1.7.9"), "sürüm sıralaması")
    check(v("v1.10.0") > v("1.9.3"), "çok haneli sürüm")
    check(v("1.8.0") > v("1.8.0-beta.2"), "kararlı > ön sürüm")
    check(v("1.8.0-beta.10") > v("1.8.0-beta.2"), "sayısal ön sürüm")
    check(v("1.8.0-rc.1") > v("1.8.0-beta.9"), "rc > beta")
    check(v("1.8") == v("1.8.0"), "eksik yama = 0")
    check(SemVer("abc") == nil && SemVer("1.x") == nil && SemVer("") == nil, "geçersiz sürüm")
    check(v("1.8.0+45") == v("1.8.0"), "derleme üst verisi yok sayılır")

    let json = """
    [{"tag_name":"v1.9.0-beta.1","prerelease":true,"draft":false,"assets":[]},
     {"tag_name":"v2.0.0","prerelease":false,"draft":true,"assets":[]},
     {"tag_name":"v1.8.0","name":"Workstation 1.8.0","body":"## Workstation 1.8.0\\n- Temizleyici\\n**Kurulum:** x","prerelease":false,
      "html_url":"https://github.com/x/y/releases/tag/v1.8.0",
      "assets":[{"name":"latest.json","url":"https://api.github.com/a/1","browser_download_url":"https://github.com/d/latest.json","size":10},
                {"name":"Workstation-1.8.0.zip","url":"https://api.github.com/a/2","browser_download_url":"https://github.com/d/W.zip"}]},
     {"tag_name":"v1.7.0","prerelease":false,"assets":[]}]
    """
    let rels = try! JSONDecoder().decode([GitHubRelease].self, from: json.data(using: .utf8)!)
    check(UpdatePolicy.pick(rels, current: v("1.7.0"), beta: false)?.tag_name == "v1.8.0", "kararlı sürüm seçilir, taslak atlanır")
    check(UpdatePolicy.pick(rels, current: v("1.7.0"), beta: true)?.tag_name == "v1.9.0-beta.1", "beta açıkken ön sürüm")
    check(UpdatePolicy.pick(rels, current: v("1.8.0"), beta: false) == nil, "güncel → yok")
    check(UpdatePolicy.pick(rels, current: v("1.9.0"), beta: true) == nil, "eski sürüme inilmez")
    let r18 = rels[2]
    check(r18.zipAsset?.name == "Workstation-1.8.0.zip" && r18.asset(named: "latest.json")?.url == "https://api.github.com/a/1", "dosyalar bulunur")
    check(UpdatePolicy.shortNotes(r18.body) == "Workstation 1.8.0\n• Temizleyici", "notlar sadeleşir")

    let m = try! JSONDecoder().decode(UpdateManifest.self, from: """
    {"version":"1.8.0","build":"120","zip_name":"Workstation-1.8.0.zip","sha256":"\(String(repeating: "a", count: 64))","helper_version":"3","notes":""}
    """.data(using: .utf8)!)
    check(m.version == "1.8.0" && UpdatePolicy.isValidSHA256(m.sha256), "latest.json okunur")
    check(!UpdatePolicy.isValidSHA256("abc") && !UpdatePolicy.isValidSHA256(String(repeating: "z", count: 64)), "geçersiz SHA")

    let ud = UserDefaults(suiteName: "wm-test-\(UUID().uuidString)")!
    check(UpdateSettings.load(ud) == UpdateSettings() && !UpdateSettings().autoInstall, "varsayılan: sadece haber ver")
    var us = UpdateSettings(); us.beta = true; us.save(ud)
    check(UpdateSettings.load(ud).beta, "ayar kaydı")

    // Değiştirme betiği sözdizimi
    let sp = tmp + "/swap.sh"
    try! Updater.swapScript.write(toFile: sp, atomically: true, encoding: .utf8)
    check(Shell.run("/bin/bash", ["-n", sp], timeout: 10).succeeded, "güncelleme betiği geçerli bash")
    check(Updater.swapScript.contains("xattr -dr com.apple.quarantine") && Updater.swapScript.contains("WorkstationMode.app"), "betik karantina + eski uygulama")

    let app = URL(fileURLWithPath: tmp + "/HelperSetup.app")
    let resources = app.appendingPathComponent("Contents/Resources")
    let installedBin = URL(fileURLWithPath: tmp + "/helper-setup-bin")
    try! FileManager.default.createDirectory(at: resources.appendingPathComponent("bin"), withIntermediateDirectories: true)
    try! FileManager.default.createDirectory(at: installedBin, withIntermediateDirectories: true)
    let installedCLI = installedBin.appendingPathComponent("workstation").path
    let installedFan = installedBin.appendingPathComponent("wm-fanhelper").path
    func executable(_ url: URL) {
        try! "fixture".write(to: url, atomically: true, encoding: .utf8)
        try! FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }
    func needsSetup(canRun: ([String]) -> Bool = { _ in true }) -> Bool {
        Updater.helpersNeedSetup(app: app, installedCLIPath: installedCLI, installedHelperPath: installedFan, canRunAsRoot: canRun)
    }
    executable(resources.appendingPathComponent("install-helper.sh"))
    check(needsSetup(), "yeni Mac'te yardımcı kurulumu teklif edilir")
    for name in ["workstation", "workstation-connect"] {
        executable(resources.appendingPathComponent("bin/\(name)"))
        executable(installedBin.appendingPathComponent(name))
    }
    executable(resources.appendingPathComponent("wm-fanhelper"))
    check(needsSetup(), "yalnızca fan yardımcısı eksikse de kurulum gerekir")
    executable(URL(fileURLWithPath: installedFan))
    check(needsSetup { $0.first != installedFan }, "eksik fan yönetici izni algılanır")
    check(needsSetup { $0.first != "/usr/bin/pmset" }, "eksik güç yönetici izni algılanır")
    check(!needsSetup(), "yardımcılar ve izinler hazırsa kurulum sorulmaz")
}

// MARK: Zamanlanmış modlar: kapalı kural hiçbir şey tetiklememeli
do {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "Europe/Istanbul")!
    let now = cal.date(from: DateComponents(year: 2026, month: 11, day: 23, hour: 12))!   // Pazartesi
    var sleepRule = ScheduleRule(); sleepRule.hour = 23; sleepRule.minute = 30; sleepRule.mode = .sleep
    var desk = ScheduleRule(); desk.hour = 8; desk.minute = 0; desk.mode = .desktop; desk.weekdays = [2, 3, 4, 5, 6]
    check(ScheduleEngine.nextFire(after: now, rules: [sleepRule], calendar: cal)?.rule.id == sleepRule.id, "etkin kural tetiklenir")
    sleepRule.enabled = false
    check(ScheduleEngine.nextFire(after: now, rules: [sleepRule], calendar: cal) == nil, "kapalı kural tetiklenmez")
    let week = cal.date(byAdding: .day, value: 7, to: now)!
    check(ScheduleEngine.due(from: now, to: week, rules: [sleepRule], calendar: cal).isEmpty, "kapalı kural kaçırılmış sayılmaz")
    check(ScheduleEngine.pmsetRepeatArgs(rules: [sleepRule]) == nil, "uyku kuralı pmset yazmaz")
    check(ScheduleEngine.pmsetRepeatArgs(rules: [desk]) == ["repeat", "wakeorpoweron", "MTWRF", "07:58:00"], "masaüstü kuralı 2 dk önce uyandırır")
    desk.enabled = false
    check(ScheduleEngine.pmsetRepeatArgs(rules: [desk, sleepRule]) == nil, "hiç etkin kural yoksa planlı uyanma temizlenir")
    check(ScheduleEngine.nextFire(after: now, rules: [desk, sleepRule], calendar: cal) == nil, "tüm kurallar kapalı → zamanlayıcı yok")
    let ud = UserDefaults(suiteName: "wm-sched-\(UUID().uuidString)")!
    var ss = ScheduleSettings(); ss.rules = [desk, sleepRule]; ss.wakeEnabled = true; ss.save(ud)
    let back = ScheduleSettings.load(ud)
    check(back.rules.count == 2 && back.rules.allSatisfy { !$0.enabled } && back.wakeEnabled, "kapalı durum kalıcı")
    check(back.shutdown == nil, "eski zamanlama ayarları kapanış eklenince korunur")

    desk.enabled = true
    ss.rules = [desk]
    ss.shutdown = ScheduledPowerEvent(enabled: true, hour: 3, minute: 45, weekdays: [2, 4, 4, 8])
    let wake = ["repeat", "wakeorpoweron", "MTWRF", "07:58:00"]
    let shutdown = ["shutdown", "MW", "03:45:00"]
    check(ss.powerScheduleArguments == wake + shutdown, "açılış ve kapanış tek pmset planında")
    ss.save(ud)
    check(ScheduleSettings.load(ud) == ss, "planlı kapanış ayarları kalıcı")
    ss.wakeEnabled = false
    check(ss.powerScheduleArguments == ["repeat"] + shutdown, "kapanış tek başına planlanabilir")
    ss.wakeEnabled = true
    ss.shutdown?.weekdays = []
    check(ss.powerScheduleArguments == wake, "kapanış günleri silinince açılış korunur")
    ss.shutdown?.enabled = false
    ss.shutdown?.weekdays = [2, 4]
    check(ss.powerScheduleArguments == wake, "kapanışı kapatmak açılışı iptal etmez")
    ss.startup = ScheduledPowerEvent(enabled: true, hour: 8, minute: 15, weekdays: [7, 1])
    let startup = ["repeat", "wakeorpoweron", "SU", "08:15:00"]
    check(ss.powerScheduleArguments == startup, "açılış saati mod kuralından bağımsızdır")
    ss.shutdown?.enabled = true
    check(ss.powerScheduleArguments == startup + shutdown, "açılış ve kapanış farklı günlerde çalışabilir")
    ss.startup?.enabled = false
    check(ss.powerScheduleArguments == wake + shutdown, "açılış kapatılınca önceki mod kuralı tekrar kullanılır")
    ss.startup?.enabled = true
    ss.startup?.weekdays = []
    check(ss.powerScheduleArguments == ["repeat"] + shutdown, "açılış günü seçilmediyse yalnızca kapanış yazılır")
    let midnight = ScheduledPowerEvent.parseTime(hour: "00", minute: "30")
    check(midnight?.hour == 0 && midnight?.minute == 30, "gece yarısı saat olarak korunur")
    let morning = ScheduledPowerEvent.parseTime(hour: "8", minute: "05")
    check(morning?.hour == 8 && morning?.minute == 5, "tek haneli saat ve baştaki dakika sıfırı")
    for (hour, minute) in [("", "30"), ("23", ""), ("23", "60"), ("24", "00"), ("-1", "30"), ("08", "000")] {
        check(ScheduledPowerEvent.parseTime(hour: hour, minute: minute) == nil,
              "eksik veya geçersiz saat kaydedilmez: \(hour):\(minute)")
    }
    let nextDay = ScheduledPowerEvent.shiftedTime(hour: 23, minute: 59, by: 1)
    check(nextDay.hour == 0 && nextDay.minute == 0, "dakika artışı gece yarısını geçer")
    let previousDay = ScheduledPowerEvent.shiftedTime(hour: 0, minute: 30, by: -60)
    check(previousDay.hour == 23 && previousDay.minute == 30, "saat azaltılırken dakika korunur")
}

// MARK: Güncelleme bildirimi, depo adı, test beslemesi
do {
    check(UpdatePolicy.checkInterval == 900, "15 dakikada bir kontrol")
    func v(_ s: String) -> SemVer { SemVer(s)! }
    // Regresyon (simge kırmızı olmuyor): iki basamaklı yamalar sayısal karşılaştırılır, metin olarak değil.
    check(v("1.9.10") > v("1.9.9") && v("1.9.12") > v("1.9.11") && v("1.10.0") > v("1.9.99"), "1.9.10 > 1.9.9 (sayısal)")
    let multi = try! JSONDecoder().decode([GitHubRelease].self, from: """
    [{"tag_name":"v1.9.9","prerelease":false,"assets":[]},{"tag_name":"v1.9.12","prerelease":false,"assets":[]},
     {"tag_name":"v1.9.11","prerelease":false,"assets":[]},{"tag_name":"v1.9.10","prerelease":false,"assets":[]}]
    """.data(using: .utf8)!)
    check(UpdatePolicy.pick(multi, current: v("1.9.11"), beta: false)?.tag_name == "v1.9.12", "1.9.11 kuruluyken 1.9.12 bulunur")
    check(UpdatePolicy.pick(multi, current: v("1.9.9"), beta: true)?.tag_name == "v1.9.12", "1.9.9 kuruluyken en yeni 1.9.12")
    check(UpdatePolicy.pick(multi, current: v("1.9.12"), beta: true) == nil, "en yenisi kuruluyken yok")
    // Panel açılınca kontrol: 2 dk'dan eskiyse.
    let t0 = Date()
    check(UpdatePolicy.shouldCheckOnPanelOpen(lastChecked: nil, now: t0), "hiç bakılmadıysa panelde kontrol")
    check(!UpdatePolicy.shouldCheckOnPanelOpen(lastChecked: t0.addingTimeInterval(-30), now: t0), "az önce bakıldıysa kontrol yok")
    check(UpdatePolicy.shouldCheckOnPanelOpen(lastChecked: t0.addingTimeInterval(-600), now: t0), "10 dk önce bakıldıysa kontrol")
    check(UpdatePolicy.shouldNotify(version: "1.9.1", lastNotified: nil), "ilk kez bildir")
    check(!UpdatePolicy.shouldNotify(version: "1.9.1", lastNotified: "1.9.1"), "aynı sürüm için bir kez")
    check(UpdatePolicy.shouldNotify(version: "1.9.2", lastNotified: "1.9.1"), "yeni sürüm yeniden bildirilir")
    check(UpdateSettings().repo == "Tolgahan0/Workstation", "asıl depo adı")
    let ud = UserDefaults(suiteName: "wm-upd-\(UUID().uuidString)")!
    var old = UpdateSettings(); old.repo = "Tolgahan0/workstation"; old.save(ud)
    check(UpdateSettings.load(ud).repo == "Tolgahan0/Workstation", "eski depo adı taşınır")
    check(UpdatePolicy.feedOverride(ud, env: [:]) == nil, "besleme yoksa nil")
    ud.set("/tmp/x/latest.json", forKey: "updateFeedURL")
    check(UpdatePolicy.feedOverride(ud, env: [:])?.isFileURL == true, "yerel besleme")
    check(UpdatePolicy.feedOverride(ud, env: ["WORKSTATION_UPDATE_FEED": "https://e.com/l.json"])?.host == "e.com", "ortam değişkeni önceliklidir")
    let asx = Updater.helperInstallAppleScript(app: "/Applications/Work \"x\".app", user: "ayaz")
    check(asx.hasSuffix("with administrator privileges") && asx.contains("quoted form of \"/Applications/Work \\\"x\\\".app/Contents/Resources/install-helper.sh\""), "AppleScript tırnaklama")
    check(!Updater.swapScript.contains("with administrator privileges\" >/dev/null"), "betik yardımcı için parola penceresi açmaz")
}

// MARK: Remote ön ayarları (çentik altı)
do {
    check(RemotePreset.preset(matching: "1512x945")?.id == "mbp14n", "14 inç çentik altı ön ayarı")
    check(RemotePreset.preset(matching: "1728x1080")?.id == "mbp16n", "16 inç çentik altı ön ayarı")
    check(RemotePreset.aspect(of: "1512x945").map { $0 == (8, 5) } == true, "1512x945 → 8:5")
    check(RemotePreset.fallback.resolution == "1512x945", "varsayılan 14 inç tam ekran (çentik altı)")
}

// MARK: Yer tutucu ekran (macOS'un "Generic Display"i) fiziksel monitör sayılmaz
do {
    let generic = PhysicalDisplayRecord(id: 34, vendor: 1970170734, model: 1986622068, serial: 0, name: "")
    let hp = PhysicalDisplayRecord(id: 1, vendor: 8718, model: 14387, serial: 16843009, name: "HP P27h G5")
    let odyssey = PhysicalDisplayRecord(id: 2, vendor: 19501, model: 1, serial: 0, name: "Odyssey G50F")
    let gone = PhysicalDisplayRecord(id: 9, vendor: UInt32.max, model: UInt32.max, serial: 0, name: "")
    check(generic.isPlaceholder, "Generic Display yer tutucu sayılır")
    check(gone.isPlaceholder, "var olmayan displayID (0xFFFFFFFF) yer tutucu sayılır")
    check(!hp.isPlaceholder && !odyssey.isPlaceholder, "gerçek monitörler yer tutucu değil")
}

// MARK: Kaynaklar: uygulamaya göre gruplama
do {
    let G = ProcessGrouping.classify
    let chrome = "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Versions/131/Helpers/Google Chrome Helper (Renderer).app/Contents/MacOS/Google Chrome Helper (Renderer)"
    check(G("Google Chrome Helper (Renderer)", chrome, []).title == "Google Chrome", "Chrome yardımcıları Google Chrome'a toplanır")
    check(G("Google Chrome", "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome", []).key == G("x", chrome, []).key, "Chrome ana süreç ile aynı grup")
    check(G("launchd_sim", "/Library/Developer/CoreSimulator/Volumes/iOS_22A/Library/Developer/CoreSimulator/Profiles/Runtimes/iOS 18.0.simruntime/Contents/Resources/RuntimeRoot/sbin/launchd_sim", []).kind == .simulator, "launchd_sim simülatör")
    check(G("SpringBoard", "/Library/Developer/CoreSimulator/Volumes/iOS/RuntimeRoot/System/Library/CoreServices/SpringBoard.app/SpringBoard", []).title == ProcessGrouping.simulatorTitle, "simülatör içi süreçler iOS Simülatörü")
    check(G("Simulator", "/Applications/Xcode.app/Contents/Developer/Applications/Simulator.app/Contents/MacOS/Simulator", []).kind == .simulator, "Simulator.app simülatör (Xcode değil)")
    check(G("claude", "/Users/a/.local/share/claude/versions/2.0.1", []).title == "Claude Code", "claude ikilisi")
    check(G("claude.exe", "/claude", []).title == "Claude Code", "claude.exe (yerel kurulum)")
    check(G("SimMetalHost", "/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/Resources/SimRenderingServices.simdeviceio/Contents/XPCServices/SimMetalHost.xpc/Contents/MacOS/SimMetalHost", []).kind == .simulator, "SimMetalHost simülatör")
    check(G("node", "/opt/homebrew/bin/node", ["node", "/opt/homebrew/lib/node_modules/@anthropic-ai/claude-code/cli.js"]).title == "Claude Code", "node üzerinde claude-code")
    check(G("node", "/Users/a/.local/bin/node", ["node", "/Users/a/.local/share/cursor-agent/versions/x/index.js"]).title == "Cursor Agent", "cursor-agent")
    check(G("node", "/opt/homebrew/bin/node", ["node", "server.js"]).title == "Node.js", "sıradan node → Node.js")
    check(G("node", "/opt/homebrew/bin/node", ["node", "server.js"]).kind == .agent, "node aday sayılır")
    check(G("Cursor Helper (Plugin)", "/Applications/Cursor.app/Contents/Frameworks/Cursor Helper (Plugin).app/Contents/MacOS/Cursor Helper (Plugin)", ["node", "cursor-agent"]).title == "Cursor", "Cursor.app yardımcıları uygulamaya (ajan değil)")
    check(G("WindowServer", "/System/Library/PrivateFrameworks/SkyLight.framework/Resources/WindowServer", []).kind == .system, "WindowServer sistem")
    check(G("Finder", "/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder", []).kind == .system, "/System içindeki uygulama sistem")
    check(G("mds_stores", "/System/Library/Frameworks/CoreServices.framework/mds_stores", []).kind == .system, "mds sistem")
    check(G("zsh", "/bin/zsh", []).kind == .system, "/bin sistem")
    check(G("com.docker.backend", "/Applications/Docker.app/Contents/MacOS/com.docker.backend", []).key == "app.Docker", "Docker arka ucu Docker'a")
    check(G("python3", "/opt/homebrew/bin/python3", []).kind == .other, "python ajan değil")
    check(ProcessGrouping.outermostApp("/usr/local/bin/x") == nil, "uygulama paketi yok")
}

// MARK: Kaynaklar: boşta kararı ve bildirim
do {
    let now = Date()
    func h(_ pts: [(Double, Double)]) -> [(Date, Double)] { pts.map { (now.addingTimeInterval(-$0.0 * 60), $0.1) } }
    check(IdlePolicy.isIdle(history: h([(20, 10), (10, 10.5), (0, 10.6)]), now: now, minutes: 15), "15 dk'da 0.6 sn CPU → boşta")
    check(!IdlePolicy.isIdle(history: h([(20, 10), (0, 40)]), now: now, minutes: 15), "15 dk'da 30 sn CPU → meşgul")
    check(!IdlePolicy.isIdle(history: h([(5, 10), (0, 10)]), now: now, minutes: 15), "yeterli geçmiş yok → boşta sayılmaz")
    check(!IdlePolicy.isIdle(history: [], now: now, minutes: 15), "geçmiş yok")
    check(IdlePolicy.shouldNotify(level: 2, previous: 1) && IdlePolicy.shouldNotify(level: 4, previous: 2), "baskı yükselince bildirim")
    check(!IdlePolicy.shouldNotify(level: 2, previous: 2) && !IdlePolicy.shouldNotify(level: 2, previous: 4) && !IdlePolicy.shouldNotify(level: 1, previous: 1), "aynı/düşen seviyede bildirim yok")
    check(NotificationPolicy.minInterval("memoryPressure") == 30 * 60, "bellek bildirimi 30 dk sınırlı")
    let old = try! JSONDecoder().decode(NotificationSettings.self, from: #"{"overheat":false,"lowDisk":true,"unexpectedExit":true}"#.data(using: .utf8)!)
    check(!old.overheat && old.memoryPressure, "eski bildirim ayarları korunur, yeni alan varsayılan açık")
    let mb = MemoryBreakdown(total: 16, app: 5, wired: 2, compressed: 1, cached: 6, swapUsed: 0)
    check(mb.used == 8, "kullanılan = uygulama + sabit + sıkıştırılmış (önbellek hariç)")
}

// MARK: Remote'tan yerel çıkış (takılı klavye/fare)
do {
    let P = LocalInputPolicy.isPhysical
    check(P("USB", "AJAZZ 2.4G", false) && P("USB", "2.4G Wireless Receiver", false), "USB alıcılar fiziksel")
    check(P("Bluetooth", "Magic Mouse", false) && P("Bluetooth Low Energy", "MX Keys", false), "Bluetooth fiziksel")
    check(!P("Virtual", "Screen Sharing Keyboard", false) && !P(nil, "x", false) && !P("", "x", false), "sanal/taşıyıcısız aygıt fiziksel değil")
    check(!P("USB", "Karabiner DriverKit VirtualHIDKeyboard", false), "Karabiner sanal klavye fiziksel değil")
    check(!P("USB", "Mouse", true), "VirtualDevice işaretli aygıt fiziksel değil")
    let t0 = Date()
    var d = LocalInputDetector(armedAt: t0.addingTimeInterval(20))
    check(!d.feed(.press, at: t0.addingTimeInterval(5), remoteViewerActive: false), "bekleme süresinde tık yok sayılır")
    check(d.feed(.press, at: t0.addingTimeInterval(21), remoteViewerActive: false), "izleyici yokken tek tık yeter")
    var m = LocalInputDetector(armedAt: t0)
    check(!m.feed(.move(40), at: t0.addingTimeInterval(1), remoteViewerActive: false), "küçük titreme yetmez")
    check(!m.feed(.move(100), at: t0.addingTimeInterval(1.3), remoteViewerActive: false), "henüz eşik altında")
    check(m.feed(.move(-200), at: t0.addingTimeInterval(1.6), remoteViewerActive: false), "1 sn içinde belirgin hareket tetikler")
    var slow = LocalInputDetector(armedAt: t0)
    var fired = false
    for i in 0..<20 { fired = fired || slow.feed(.move(50), at: t0.addingTimeInterval(Double(i) * 2), remoteViewerActive: false) }
    check(!fired, "seyrek küçük hareketler (titreşim) tetiklemez")
    var v = LocalInputDetector(armedAt: t0)
    check(!v.feed(.move(5000), at: t0.addingTimeInterval(1), remoteViewerActive: true), "izleyici bağlıyken hareket yok sayılır")
    check(!v.feed(.press, at: t0.addingTimeInterval(2), remoteViewerActive: true), "izleyici bağlıyken tek tık yetmez")
    check(v.feed(.press, at: t0.addingTimeInterval(3.5), remoteViewerActive: true), "izleyici bağlıyken 3 sn içinde 2 tık tetikler")
    var w = LocalInputDetector(armedAt: t0)
    check(w.feed(.scroll(6), at: t0.addingTimeInterval(1), remoteViewerActive: false), "belirgin kaydırma tetikler")
}

// MARK: Uzaktan erişim teşhisi
do {
    check(RemoteAccessDiagnostics.screenSharingEnabled(launchctlOutput: "disabled services = {\n\t\t\"com.apple.screensharing\" => enabled\n}"), "Ekran Paylaşımı açık")
    check(!RemoteAccessDiagnostics.screenSharingEnabled(launchctlOutput: "\t\t\"com.apple.screensharing\" => disabled"), "Ekran Paylaşımı kapalı")
    check(!RemoteAccessDiagnostics.screenSharingEnabled(launchctlOutput: "\"com.openssh.sshd\" => enabled"), "anahtar yoksa kapalı")
    check(NetworkInfo.isTailscale("100.98.61.110") && !NetworkInfo.isTailscale("100.200.1.1") && !NetworkInfo.isTailscale("192.168.1.34"), "Tailscale CGNAT aralığı")
    let n = NetworkInfo.parse("IP=192.168.1.34\nHOSTNAME=studio.local\nTAILSCALE_IP=100.98.61.110\nTAILSCALE_NAME=studio.tail9cb433.ts.net\n")
    check(n.remoteAddress == "studio.tail9cb433.ts.net", "dışarıdan adres MagicDNS adı")
    check(NetworkInfo.parse("TAILSCALE_IP=100.98.61.110").remoteAddress == "100.98.61.110", "ad yoksa Tailscale IP")
    check(NetworkInfo.parse("HOSTNAME=studio.local").remoteAddress.isEmpty, "Tailscale yoksa dışarıdan adres yok")
}

// MARK: İstemci: sanal ekranı Ekran Paylaşımı alanına uydurma
do {
    check(ClientGeometry.fullscreenTarget(screenWidth: 1512, screenHeight: 982, safeTop: 37) == "1512x945", "14\" tam ekran = çentik altı 1512x945")
    check(ClientGeometry.fullscreenTarget(screenWidth: 1728, screenHeight: 1117, safeTop: 37) == "1728x1080", "16\" tam ekran = 1728x1080")
    check(ClientGeometry.fullscreenTarget(screenWidth: 2560, screenHeight: 1440, safeTop: 0) == "2560x1440", "çentiksiz ekran tam boy")
    let scr = (w: 1512.0, h: 982.0)
    check(ClientGeometry.target(window: (0, 37, 1512, 945), screen: scr, safeTop: 37, toolbar: 52) == "1512x945", "tam ekran pencere (çentik altı): araç çubuğu yok")
    check(ClientGeometry.target(window: (0, 0, 1512, 982), screen: scr, safeTop: 37, toolbar: 52) == "1512x945", "tüm ekranı kaplayan pencere: çentik payı düşülür")
    check(ClientGeometry.target(window: (0, 37, 1512, 945 - 0), screen: scr, safeTop: 37, toolbar: 52) != "1512x893", "tam ekranda araç çubuğu düşülmez")
    check(ClientGeometry.target(window: (0, 37, 1512, 900), screen: scr, safeTop: 37, toolbar: 52) == "1512x848", "büyütülmüş pencere: araç çubuğu düşülür")
    check(ClientGeometry.target(window: (0, 0, 200, 100), screen: scr, safeTop: 37) == nil, "çok küçük pencere yok sayılır")
    check(ClientGeometry.resolution(1511.4, 944.6) == "1511x945", "tam sayıya yuvarlanır")
    check(!ClientGeometry.differsEnough("1512x945", "1512x948") && ClientGeometry.differsEnough("1512x945", "1512x893"), "küçük oynamada yeniden uydurma yok")
    check(URLRoute.parse("workstation://fit?res=1512x945") == .fit("1512x945"), "fit URL'si")
    check(URLRoute.parse("workstation://fit/1512x893") == .fit("1512x893"), "fit yol biçimi")
    check(URLRoute.parse("workstation://fit?res=abc") == nil, "geçersiz fit")
}

// MARK: İstemci: Mac mini duyurusu → yapılandırma
do {
    var info = NetworkInfo()
    info.hostname = "studio.local"; info.tailscaleName = "studio.tail9cb433.ts.net"; info.tailscaleIP = "100.98.61.110"
    info.mac = "c8:80:6d:38:80:c0"; info.broadcast = "192.168.1.255"
    let txt = StudioBeacon.txt(info: info, user: "ayaz", version: "1.9.7")
    let cfg = StudioBeacon.config(fromTXT: txt)
    check(cfg?["HOST"] == "studio.local" && cfg?["ALT_HOST"] == "studio.tail9cb433.ts.net", "duyurudan ev + Tailscale adresi")
    check(cfg?["SSH_USER"] == "ayaz" && cfg?["MAC"] == "c8:80:6d:38:80:c0" && cfg?["BROADCAST"] == "192.168.1.255", "kullanıcı, MAC, yayın")
    check(StudioBeacon.config(fromTXT: ["host": "x.local"]) == nil, "studio olmayan duyuru yok sayılır")
    var user = ClientConfig.parse("# elle\nHOST=studio\nVNC_HOST=\"studio.local\"\nWAKE_TIMEOUT=60\n")
    check(user.values["HOST"] == "studio" && user.values["VNC_HOST"] == "studio.local", "yapılandırma okunur (tırnaklar atılır)")
    let changed = user.merge(cfg!, overwrite: ["ALT_HOST", "MAC", "BROADCAST", "SSH_USER"])
    check(changed && user.values["HOST"] == "studio" && user.values["ALT_HOST"] == "studio.tail9cb433.ts.net", "kullanıcının HOST'u korunur, Tailscale eklenir")
    check(user.values["WAKE_TIMEOUT"] == "60", "diğer ayarlar korunur")
    check(!user.merge(cfg!, overwrite: ["ALT_HOST"]), "aynı duyuru ikinci kez değişiklik yapmaz")
    let out = user.serialized(header: "test")
    check(ClientConfig.parse(out) == ClientConfig.parse(out) && ClientConfig.parse(out).values == user.values, "yaz-oku tutarlı")
}

// MARK: Pencere kipinde uydurma (ızgara) + izinsiz yerel girdi
do {
    let base = ["1512x945", "1728x1080"] + FitGrid.entries
    check(FitGrid.entries.count >= 30 && FitGrid.entries.allSatisfy { $0.hasPrefix("1512x") }, "oran ızgarası")
    check(FitGrid.snap("1512x945", list: base) == "1512x945", "listedeki çözünürlük aynen")
    let w = FitGrid.snap("1180x700", list: base)   // pencere: oran 1.686
    let ra = FitGrid.aspect(w)!, want = 1180.0 / 700.0
    check(abs(ra - want) / want < 0.012 && w.hasPrefix("1512x"), "pencere oranı ızgaraya yuvarlanır (\(w))")
    check(FitGrid.snap("3000x700", list: base) == "3000x700", "uzak oran: istenen aynen")
    check(URLRoute.parse("workstation://input/test?sec=20") == .inputTest(seconds: 20), "girdi testi URL")
    check(URLRoute.parse("workstation://input/access") == .inputAccess, "Giriş İzleme URL")
    check(URLRoute.parse("workstation://monitors") == .monitors, "monitör listesi URL")
    check(RemotePreset.preset(id: "mbp14w")?.resolution == "1512x893" && RemotePreset.preset(id: "mbp16w")?.resolution == "1728x1028", "pencere ön ayarları")
    check(ClientGeometry.differsEnough("1512x945", "1500x938") == false, "aynı oran, küçük fark: yeniden uydurma yok")
    check(ClientGeometry.differsEnough("1512x945", "1200x800"), "pencere oranı değişti: uydur")

    let t0 = Date(timeIntervalSince1970: 1000)
    var r = IdleResetRule(armedAt: t0)
    _ = r.sample(idle: 50, at: t0.addingTimeInterval(30), viewerActive: false)
    check(r.sample(idle: 0.1, at: t0.addingTimeInterval(30.25), viewerActive: false), "izleyici yokken tuş → yerel")
    var r2 = IdleResetRule(armedAt: t0)
    _ = r2.sample(idle: 2, at: t0.addingTimeInterval(30), viewerActive: false)
    r2.mouse(at: t0.addingTimeInterval(30.2))
    check(!r2.sample(idle: 0.1, at: t0.addingTimeInterval(30.25), viewerActive: false), "kısa boşta fare kaynaklı sıfırlama fare katmanına kalır")
    var rLong = IdleResetRule(armedAt: t0)
    _ = rLong.sample(idle: 80, at: t0.addingTimeInterval(30), viewerActive: false)
    rLong.mouse(at: t0.addingTimeInterval(30.2))
    check(rLong.sample(idle: 0.1, at: t0.addingTimeInterval(30.25), viewerActive: false), "uzun boşta sonra uyandırma tıklaması sayılır")
    var rLongV = IdleResetRule(armedAt: t0)
    _ = rLongV.sample(idle: 80, at: t0.addingTimeInterval(30), viewerActive: true)
    rLongV.mouse(at: t0.addingTimeInterval(30.2))
    check(!rLongV.sample(idle: 0.1, at: t0.addingTimeInterval(30.25), viewerActive: true), "izleyici varken uzun boşta uyandırma sayılmaz")
    var r3 = IdleResetRule(armedAt: t0)
    _ = r3.sample(idle: 50, at: t0.addingTimeInterval(30), viewerActive: true)
    check(!r3.sample(idle: 0.1, at: t0.addingTimeInterval(31), viewerActive: true), "Ekran Paylaşımı bağlıyken sayılmaz")
    _ = r3.sample(idle: 5, at: t0.addingTimeInterval(40), viewerActive: false)
    check(!r3.sample(idle: 0.1, at: t0.addingTimeInterval(45), viewerActive: false), "izleyici ayrıldıktan hemen sonra sayılmaz")
    _ = r3.sample(idle: 9, at: t0.addingTimeInterval(60), viewerActive: false)
    check(r3.sample(idle: 0.1, at: t0.addingTimeInterval(61), viewerActive: false), "20 sn sessizlikten sonra sayılır")
    var r4 = IdleResetRule(armedAt: t0.addingTimeInterval(100))
    _ = r4.sample(idle: 9, at: t0.addingTimeInterval(50), viewerActive: false)
    check(!r4.sample(idle: 0.1, at: t0.addingTimeInterval(51), viewerActive: false), "bekleme süresinde sayılmaz")
}


// MARK: Remote ekran uyanması + izleyici tespiti + performans kipi
do {
    check(RemoteWakePolicy.shouldExitOnScreenWake(viewerActive: false, idleSeconds: 0.2), "izleyici yok, yeni girdi → çık")
    check(!RemoteWakePolicy.shouldExitOnScreenWake(viewerActive: true, idleSeconds: 0.1), "VNC bağlıyken ekran uyanması çıkış değil")
    check(!RemoteWakePolicy.shouldExitOnScreenWake(viewerActive: false, idleSeconds: 30), "eski boşta, girdi yok → çıkış değil")
    check(!RemoteWakePolicy.shouldExitOnScreenWake(viewerActive: false, idleSeconds: 2.0), "eşik üstü boşta çıkış değil")
    check(RemoteWakePolicy.shouldExitOnScreenWake(viewerActive: false, idleSeconds: 1.99), "eşik altı boşta çıkış")

    let lingering = RemoteSessionProbe.classify(processNames: ["screensharingd", "Safari"], hasViewer: false)
    check(!lingering.screenSharing, "screensharingd kalmış ama izleyici yok → bağlı sayılmaz")
    let live = RemoteSessionProbe.classify(processNames: ["screensharingd"], hasViewer: true)
    check(live.screenSharing, "kurulu izleyici var → bağlı")
    let fallback = RemoteSessionProbe.classify(processNames: ["screensharingd"], hasViewer: nil)
    check(fallback.screenSharing, "soket bakılamazsa süreç adı yeter")
    check(!RemoteSessionProbe.classify(processNames: ["Safari"], hasViewer: nil).screenSharing, "süreç yoksa bağlı değil")
    check(RemoteSessionProbe.classify(processNames: ["sshd-session"], hasViewer: false).ssh &&
          !RemoteSessionProbe.classify(processNames: ["sshd-session"], hasViewer: false).screenSharing, "SSH ayrı sayılır")

    let lsofLive = """
COMMAND     PID USER   FD   TYPE  DEVICE SIZE/OFF NODE NAME
screenshar 8439 ayaz    7u  IPv4 0xabc      0t0  TCP 100.98.61.110:5900->100.83.178.65:51234 (ESTABLISHED)
"""
    check(RemoteSessionProbe.lsofIndicatesViewer(lsofLive), "ESTABLISHED izleyici")
    let lsofListen = """
COMMAND     PID USER   FD   TYPE  DEVICE SIZE/OFF NODE NAME
screenshar 8439 ayaz    4u  IPv4 0xabc      0t0  TCP *:5900 (LISTEN)
"""
    check(!RemoteSessionProbe.lsofIndicatesViewer(lsofListen), "yalnızca LISTEN izleyici değil")
    let lsofUDP = """
COMMAND     PID USER   FD   TYPE NAME
screenshar 8439 ayaz   10u  IPv4 UDP 100.98.61.110:5900->100.83.178.65:443
"""
    check(RemoteSessionProbe.lsofIndicatesViewer(lsofUDP), "UDP -> izleyici (Yüksek Performans)")
    check(!RemoteSessionProbe.lsofIndicatesViewer("COMMAND PID\n"), "başlık satırı izleyici değil")

    // 1.9.15: root'a ait screensharingd kullanıcıya görünmez (süreç adı yok, lsof boş) → Remote'ta uzak girdi "yerel klavye" sanılıyordu.
    let nettopLive = """
time,,interface,state,bytes_in,bytes_out,rx_dupe,rx_ooo,re-tx,rtt_avg,rcvsize,tx_win,tc_class,tc_mgt,cc_algo,P,C,R,W,arch,
22:24:09.438653,tcp4 *:5900<->*:*,,Listen,,,,,,,,,,-,cubic,-,-,-,-,so,
22:24:09.446631,tcp4 100.98.61.110:5900<->100.83.178.65:52257,utun6,Established,325342,585734294,550,0,2886504,52.72 ms,131072,1176128,RV,-,cubic,-,-,-,-,so,
"""
    check(RemoteSessionProbe.nettopIndicatesViewer(nettopLive), "nettop: kurulu 5900 bağlantısı → izleyici")
    check(!RemoteSessionProbe.nettopIndicatesViewer("""
22:24:09.438653,tcp4 *:5900<->*:*,,Listen,,,,,,,,,,-,cubic,-,-,-,-,so,
22:24:09.438507,tcp6 *.5900<->*.*,,Listen,,,,,,,,,,-,cubic,-,-,-,-,so,
"""), "nettop: yalnızca LISTEN izleyici değil")
    check(!RemoteSessionProbe.nettopIndicatesViewer("22:24:09.4,tcp4 192.168.1.34:49372<->140.82.121.6:443,en0,Established,1,2,0,0,0,5 ms,1,1,RV,-,cubic,-,-,-,-,so,"),
          "nettop: başka kurulu bağlantı izleyici değil")
    check(!RemoteSessionProbe.nettopIndicatesViewer("22:24:09.4,tcp4 192.168.1.34:49372<->100.1.1.1:5900,en0,Established,1,2,0,0,0,5 ms,1,1,RV,-,cubic,-,-,-,-,so,"),
          "nettop: yerel kapı 5900 değil (biz istemciyiz) → izleyici değil")
    check(RemoteSessionProbe.nettopIndicatesViewer("22:24:09.4,tcp6 fe80::1%utun6.5900<->fe80::2%utun6.52000,utun6,Established,1,2,0,0,0,5 ms,1,1,RV,-,cubic,-,-,-,-,so,"),
          "nettop: IPv6 kurulu 5900")
    check(RemoteSessionProbe.netstatIndicatesViewer("tcp4       0      0  100.98.61.110.5900     100.83.178.65.52257    ESTABLISHED"), "netstat: kurulu 5900")
    check(!RemoteSessionProbe.netstatIndicatesViewer("tcp4       0      0  *.5900                 *.*                    LISTEN"), "netstat: LISTEN değil")
    check(RemoteSessionProbe.netstatIndicatesViewer("udp4       0      0  100.98.61.110.5901     100.83.178.65.50000"), "netstat: bağlı UDP 5901 (Yüksek Performans)")
    check(RemoteSessionProbe.classify(processNames: ["Safari"], hasViewer: true).screenSharing, "süreç adı görünmese de kurulu izleyici → bağlı")
    // Uzak girdi boşta sayacını sıfırlar ama izleyici bağlıyken yerel çıkış sayılmaz.
    var rule = IdleResetRule(armedAt: Date(timeIntervalSince1970: 100))
    check(!rule.sample(idle: 3, at: Date(timeIntervalSince1970: 130), viewerActive: true), "izleyici var: ilk örnek")
    check(!rule.sample(idle: 0.1, at: Date(timeIntervalSince1970: 131), viewerActive: true), "izleyici varken uzak girdi (sayaç sıfırlandı) Remote'tan çıkarmaz")
    check(!rule.sample(idle: 0.1, at: Date(timeIntervalSince1970: 140), viewerActive: false), "izleyici az önce görüldü → 20 sn bekleme")

    // 1.9.16: Bağlantı durumu kartı
    let nt2 = """
time,,interface,state,bytes_in,bytes_out,rx_dupe,rx_ooo,re-tx,rtt_avg,rcvsize,tx_win,tc_class,tc_mgt,cc_algo,P,C,R,W,arch,
22:24:09.438653,tcp4 *:5900<->*:*,,Listen,,,,,,,,,,-,cubic,-,-,-,-,so,
22:24:09.446631,tcp4 100.98.61.110:5900<->100.83.178.65:52257,utun6,Established,325342,585734294,550,0,2886504,52.72 ms,131072,1176128,RV,-,cubic,-,-,-,-,so,
22:24:09.446700,tcp4 100.98.61.110:5900<->100.83.178.65:52258,utun6,Established,1,2,0,0,0,52 ms,1,1,RV,-,cubic,-,-,-,-,so,
22:24:09.446800,tcp4 192.168.1.34:49372<->140.82.121.6:443,en0,Established,1,2,0,0,0,5 ms,1,1,RV,-,cubic,-,-,-,-,so,
22:24:09.446900,tcp6 fd7a:115c:a1e0::829:3d6f.5900<->fd7a:115c:a1e0::9a29:b242.50000,utun6,Established,1,2,0,0,0,5 ms,1,1,RV,-,cubic,-,-,-,-,so,
"""
    let eps = ConnectionStatus.viewerEndpoints(fromNettop: nt2)
    check(eps.count == 3 && eps[0] == ViewerEndpoint(address: "100.83.178.65", port: 52257), "nettop: izleyici uç noktaları")
    check(eps[2] == ViewerEndpoint(address: "fd7a:115c:a1e0::9a29:b242", port: 50000), "nettop: IPv6 izleyici")
    check(ConnectionStatus.viewerEndpoints(fromNettop: "22:24:09.4,tcp4 *:5900<->*:*,,Listen,,,,,,,,,,-,cubic,-,-,-,-,so,").isEmpty, "yalnızca LISTEN → izleyici yok")
    check(ConnectionStatus.kind(of: "100.83.178.65") == .tailscale && ConnectionStatus.kind(of: "100.128.0.1") == .internet, "Tailscale 100.64/10 sınırı")
    check(ConnectionStatus.kind(of: "192.168.1.20") == .lan && ConnectionStatus.kind(of: "10.0.0.5") == .lan && ConnectionStatus.kind(of: "172.20.1.1") == .lan, "özel ağ adresleri ev ağı")
    check(ConnectionStatus.kind(of: "172.32.1.1") == .internet && ConnectionStatus.kind(of: "8.8.8.8") == .internet, "genel adres internet")
    check(ConnectionStatus.kind(of: "127.0.0.1") == .local && ConnectionStatus.kind(of: "::1") == .local, "loopback bu Mac")
    check(ConnectionStatus.kind(of: "fd7a:115c:a1e0::1") == .tailscale, "Tailscale IPv6")

    let tsJSON = """
{"TailscaleIPs":["100.98.61.110"],"Self":{"HostName":"studio","TailscaleIPs":["100.98.61.110"]},
 "Peer":{"nodekey:aa":{"HostName":"ayaz","OS":"macOS","TailscaleIPs":["100.83.178.65","fd7a:115c:a1e0::9a29:b242"],"Relay":"fra","CurAddr":"","Active":true},
         "nodekey:bb":{"HostName":"iphone172","OS":"iOS","TailscaleIPs":["100.118.12.92"],"Relay":"fra","CurAddr":"192.168.1.40:41641","Active":true}}}
"""
    let ts = ConnectionStatus.parseTailscaleStatus(Data(tsJSON.utf8))
    check(ts?.selfName == "studio" && ts?.peers.count == 2, "Tailscale durumu ayrıştırılır")
    let ayaz = ts?.peer(for: "100.83.178.65")
    check(ayaz?.name == "ayaz" && ayaz?.os == "macOS", "IP → düğüm adı")
    check(ayaz.map(ConnectionStatus.path(of:)) == .relay("fra"), "CurAddr boş + röle → röle")
    check(ts?.peer(for: "100.118.12.92").map(ConnectionStatus.path(of:)) == .direct("192.168.1.40:41641"), "CurAddr dolu → doğrudan")
    check(ts?.peer(for: "fd7a:115c:a1e0::9a29:b242")?.name == "ayaz", "IPv6 ile de eşleşir")
    check(ConnectionStatus.parseTailscaleStatus(Data("not json".utf8)) == nil, "bozuk JSON → nil")

    let pong1 = ConnectionStatus.parsePing("pong from ayaz (100.83.178.65) via DERP(fra) in 45ms\n")
    check(pong1?.path == .relay("fra") && pong1?.latencyMs == 45, "ping: DERP rölesi")
    let pong2 = ConnectionStatus.parsePing("pong from ayaz (100.83.178.65) via 192.168.1.5:41641 in 3ms")
    check(pong2?.path == .direct("192.168.1.5:41641") && pong2?.latencyMs == 3, "ping: doğrudan")
    check(ConnectionStatus.parsePing("ping \"100.83.178.65\" timed out\nno reply") == nil, "ping: yanıt yok → nil")
    check(ConnectionStatus.parsePing("pong from x (1.2.3.4) via DERP(fra) in 12.6ms")?.latencyMs == 13, "ping: ondalık ms yuvarlanır")

    check(ConnectionStatus.parseElapsed("04:53") == 293 && ConnectionStatus.parseElapsed("1:02:03") == 3723 &&
          ConnectionStatus.parseElapsed("2-00:00:10") == 172_810, "ps etime çözülür")
    check(ConnectionStatus.agentUptime(fromPS: " 05:32:45 /usr/libexec/foo\n   04:53 /System/.../ScreensharingAgent\n") == 293, "ScreensharingAgent çalışma süresi")
    check(ConnectionStatus.agentUptime(fromPS: "05:32 /usr/bin/foo") == nil, "ajan yok → nil")

    check(ConnectionStatus.durationText(40) == "40 sn" && ConnectionStatus.durationText(125) == "2 dk" &&
          ConnectionStatus.durationText(3600) == "1 sa" && ConnectionStatus.durationText(3900) == "1 sa 5 dk", "süre metni")

    var trk = ConnectionSessionTracker()
    let t0 = Date(timeIntervalSince1970: 1000)
    let hintDate = t0.addingTimeInterval(-300)
    let s1 = trk.update(addresses: ["1.1.1.1"], now: t0, hint: { hintDate })
    check(s1["1.1.1.1"] == hintDate, "açılışta zaten bağlı oturum: ajan başlangıcı kullanılır")
    let s2 = trk.update(addresses: ["1.1.1.1", "2.2.2.2"], now: t0.addingTimeInterval(10), hint: { hintDate })
    check(s2["1.1.1.1"] == hintDate && s2["2.2.2.2"] == t0.addingTimeInterval(10), "yeni izleyici kendi anını alır, ipucu yalnızca ilk örneklemede")
    let s3 = trk.update(addresses: [], now: t0.addingTimeInterval(20))
    check(s3.isEmpty, "kopunca unutulur")
    let s4 = trk.update(addresses: ["1.1.1.1"], now: t0.addingTimeInterval(30), hint: { hintDate })
    check(s4["1.1.1.1"] == t0.addingTimeInterval(30), "yeniden bağlanma yeni oturum")

    let nowC = Date(timeIntervalSince1970: 5000)
    let relayViewer = ConnectionViewer(address: "100.83.178.65", kind: .tailscale, name: "ayaz", os: "macOS", path: .relay("fra"), latencyMs: 45, since: nowC.addingTimeInterval(-720))
    let directViewer = ConnectionViewer(address: "100.83.178.65", kind: .tailscale, name: "ayaz", os: "macOS", path: .direct("1.2.3.4:41641"), latencyMs: 12, since: nowC.addingTimeInterval(-60))
    check(ConnectionStatus.pathText(relayViewer) == "Röle (fra) · 45 ms" && ConnectionStatus.pathText(directViewer) == "Doğrudan · 12 ms", "yol metni")
    check(ConnectionStatus.isRelay(relayViewer) && !ConnectionStatus.isRelay(directViewer), "röle uyarısı koşulu")
    let cliRelay = ConnectionStatus.cliText(ConnectionSnapshot(viewers: [relayViewer], tailscale: .ok, checkedAt: nowC), now: nowC)
    check(cliRelay.contains("ayaz (macOS)") && cliRelay.contains("12 dk") && cliRelay.contains("Röle (fra)") && cliRelay.contains("studio.local"), "CLI: röle ayrıntısı ve ev ağı önerisi")
    let cliDirect = ConnectionStatus.cliText(ConnectionSnapshot(viewers: [directViewer], tailscale: .ok, checkedAt: nowC), now: nowC)
    check(!cliDirect.contains("⚠") && cliDirect.contains("Doğrudan"), "CLI: doğrudan yolda uyarı yok")
    check(ConnectionStatus.cliText(.empty, now: nowC) == "Ekran Paylaşımı: bağlı değil", "CLI: bağlı değil")
    check(ConnectionStatus.cliText(ConnectionSnapshot(viewers: [relayViewer], tailscale: .missing, checkedAt: nowC), now: nowC).contains("Tailscale komutu bulunamadı"), "CLI: Tailscale yoksa nazikçe söyler")
    check(ConnectionStatus.tooltip(ConnectionSnapshot(viewers: [directViewer], tailscale: .ok, checkedAt: nowC), now: nowC)?.contains("ayaz") == true, "ipucu bağlanan adı içerir")
    check(ConnectionStatus.tooltip(.empty, now: nowC) == nil, "bağlı değilken ipucu yok")
    let lanViewer = ConnectionViewer(address: "192.168.1.50", kind: .lan, name: nil, os: nil, path: .direct(nil), latencyMs: nil, since: nowC)
    check(ConnectionStatus.pathText(lanViewer) == "Ev ağı (doğrudan)" && ConnectionStatus.title(lanViewer) == "Ev ağı", "ev ağı bağlantısı")

    check(ConnectionPolicy.interval(panelOpen: true) == 5 && ConnectionPolicy.interval(panelOpen: false) == 20, "yoklama: panel açık 5 sn, kapalı 20 sn")
    let snapA = ConnectionSnapshot(viewers: [directViewer], tailscale: .ok, checkedAt: nowC)
    let snapB = ConnectionSnapshot(viewers: [directViewer], tailscale: .ok, checkedAt: nowC.addingTimeInterval(20))
    check(!ConnectionPolicy.shouldPublish(old: snapA, new: snapB, panelOpen: false), "kapalıyken değişmeyen durum yeniden yayınlanmaz")
    check(ConnectionPolicy.shouldPublish(old: snapA, new: snapB, panelOpen: true), "açıkken süre güncellensin")
    check(ConnectionPolicy.shouldPublish(old: snapA, new: .empty, panelOpen: false), "kapalıyken kopma yayınlanır")
    check(ConnectionPolicy.shouldPublish(old: .empty, new: snapA, panelOpen: false), "kapalıyken bağlanma yayınlanır")
    check(!ConnectionSnapshot.empty.connected && snapA.connected, "bağlı bayrağı")
    check(L10n.en["Röle (%@)"] == "Relay (%@)" && L10n.en[ConnectionStatus.relayWarning] != nil && L10n.en[ConnectionStatus.lanHint] != nil, "İngilizce karşılıklar var")
    check(RemotePreset.framebufferPixels(width: 1728, height: 1117, hiDPI: true) == 3456 * 2234, "16 inç HiDPI 7,7 MP")
    check(RemotePreset.framebufferPixels(width: 1728, height: 1117, hiDPI: false) == 1728 * 1117, "aynı boyut 1x dörtte bir")
    check(RemotePreset.framebufferPixels(width: 1280, height: 800, hiDPI: false) == 1_024_000, "Performans ön ayarı 1,0 MP")
    check(RemotePreset.preset(id: "perf")?.hiDPI == false && RemotePreset.preset(id: "perf")?.refreshHz == 60, "Performans ön ayarı 1x 60 Hz")
    check(RemotePreset.preset(id: "mbp16")?.hiDPI == true, "16 inç varsayılanı HiDPI")
    check(RemotePreset.preset(id: "perf")?.resolution == "1280x800", "Performans çözünürlüğü")
}


// MARK: Ekran Paylaşımı Yüksek Performans bağlantı adresi
do {
    let u = ScreenSharingLink.highPerformanceURL(host: "studio.tail9cb433.ts.net", user: "ayaz")
    check(u == "vnc://ayaz@studio.tail9cb433.ts.net?quality=high&numVirtualDisplays=1", "HP URL: quality=high ve 1 sanal ekran")
    check(ScreenSharingLink.highPerformanceURL(host: "studio.local") == "vnc://studio.local?quality=high&numVirtualDisplays=1", "HP URL kullanıcısız")
    check(ScreenSharingLink.url(host: "studio.local", quality: "adaptive", virtualDisplays: 0).contains("numVirtualDisplays=0"), "0 = Standart")
    check(ScreenSharingLink.highPerformanceURL(host: "studio.local", displays: 2).hasSuffix("numVirtualDisplays=2"), "2 sanal ekran")
    check(!ScreenSharingLink.highPerformanceURL(host: "studio.local", displays: 0).contains("numVirtualDisplays=0"), "HP en az 1 ekran")
    let plist = ScreenSharingLink.vnclocPlist(url: u)
    check(plist.contains("<key>URL</key>") && plist.contains("quality=high&amp;numVirtualDisplays=1"), "vncloc XML, & kaçışlı")
    check(!plist.lowercased().contains("password"), "vncloc parola yazmaz")
    check(RemoteHPPolicy.shouldReleaseWorkstationVirtual(hpDisplayPresent: true), "HP varken kendi sanal ekran kapanır")
    check(!RemoteHPPolicy.shouldReleaseWorkstationVirtual(hpDisplayPresent: false), "HP yokken kapatılmaz")
    check(RemoteHPPolicy.shouldRestoreWorkstationVirtual(hpDisplayPresent: false, modeIsRemote: true), "HP bitince Remote'ta geri bağlanır")
    check(!RemoteHPPolicy.shouldRestoreWorkstationVirtual(hpDisplayPresent: true, modeIsRemote: true), "HP sürerken geri bağlanmaz")
    check(!RemoteHPPolicy.shouldRestoreWorkstationVirtual(hpDisplayPresent: false, modeIsRemote: false), "Masaüstü'nde sanal ekran geri bağlanmaz")
}


// MARK: Uzun süredir açılmayan .txt
do {
    let h = tmp + "/home-txt"
    func w(_ rel: String, _ date: Date? = nil) {
        let p = h + "/" + rel
        try! fm.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        _ = fm.createFile(atPath: p, contents: "not".data(using: .utf8))
        if let d = date { try? fm.setAttributes([.modificationDate: d], ofItemAtPath: p) }
    }
    let ancient = Date().addingTimeInterval(-400 * 86400)
    w("notlar.txt", ancient)                       // ev kökünde: listelenir
    w("Documents/eski/liste.txt", ancient)         // listelenir
    w("Documents/yeni.txt")                        // yeni: listelenmez
    w("Documents/eski/README.txt", ancient)        // korunan ad
    w("Documents/rapor.md", ancient)               // .txt değil
    w("Projects/app/package.json"); w("Projects/app/notes.txt", ancient)   // proje içinde: taranmaz
    w("Projects/py/requirements.txt", ancient)
    w("Library/Application Support/x/a.txt", ancient)   // Library taranmaz
    w(".hidden/b.txt", ancient)                     // gizli klasör
    w("Projects/r/node_modules/c.txt", ancient)
    let snap = SystemSnapshot(openFiles: OpenFileIndex(open: [], cwds: []), processes: ProcessList(procs: []))
    let sc = CleanerScanner(settings: CleanerSettings(), home: h, snapshot: snap)
    sc.runTools = false
    let r = sc.scan([.oldTextFiles])
    let items = r.results.first?.items ?? []
    let names = Set(items.compactMap { $0.path.map { String($0.dropFirst(h.count + 1)) } })
    check(names == ["notlar.txt", "Documents/eski/liste.txt"], "txt: yalnızca eski, proje dışı .txt'ler: \(names)")
    check(items.allSatisfy { !$0.selected }, "txt: hiçbiri seçili gelmez")
    check(r.selectedItems.isEmpty && r.selectedBytes == 0, "txt: --yes/otomatik temizlikte silinmez")
    check(!CleanCategory.oldTextFiles.autoEligible, "txt: otomatik modda yok")
    check(CleanCategory.oldTextFiles.deleteStyle == .trash, "txt: Çöp'e gider")
    check(CleanCategory.oldTextFiles.defaultAgeDays == 180, "txt: varsayılan 180 gün")
    check(PathGuard.check(h + "/notlar.txt", home: h, neverTouch: []) == nil, "txt: ev kökündeki .txt silinebilir")
    check(PathGuard.check(h + "/.zshrc", home: h, neverTouch: []) != nil, "ev kökündeki diğer dosyalar korunur")
    check(PathGuard.check(h + "/Documents", home: h, neverTouch: []) != nil, "ev kökü klasörleri korunur")
    check(CleanerRules.isProtectedTextName("requirements-dev.txt") && CleanerRules.isProtectedTextName("CMakeLists.txt")
          && !CleanerRules.isProtectedTextName("alisveris.txt"), "txt: korunan adlar")
    let a = Date(timeIntervalSince1970: 100), b = Date(timeIntervalSince1970: 200)
    check(CleanerRules.textLastActivity(lastUsed: a, modified: b) == b && CleanerRules.textLastActivity(lastUsed: b, modified: a) == b
          && CleanerRules.textLastActivity(lastUsed: nil, modified: a) == a, "txt: son etkinlik = yenisi")
    // Seçince Çöp'e taşınır.
    var item = items.first { $0.path?.hasSuffix("liste.txt") == true }!
    item.selected = true
    let ex = CleanerExecutor(settings: CleanerSettings(), home: h)
    ex.snapshotProvider = { snap }
    ex.trashHandler = { url in try fm.removeItem(at: url) }
    let rec = ex.run([item], trigger: .manual)
    check(!fm.fileExists(atPath: h + "/Documents/eski/liste.txt") && rec.trashed > 0 && rec.errors == 0, "txt: seçilen Çöp'e taşındı (\(rec.entries.map { $0.result }))")
}

// MARK: Docker ölçümü
do {
    check(CleanerRules.dockerDFType(["builder", "prune", "-a", "-f"]) == "Build Cache", "docker: builder → Build Cache")
    check(CleanerRules.dockerDFType(["image", "prune", "-f"]) == "Images", "docker: image → Images")
    check(CleanerRules.dockerDFType(["ps"]) == nil, "docker: diğerleri ölçülmez")
}

// MARK: Uygulamalar ve kaldırıcı
do {
    let now = Date()
    var a = AppRecord(path: "/Applications/X.app", name: "X", bundleID: "com.x.X")
    a.lastUsed = now.addingTimeInterval(-200 * 86400)
    check(UnusedAppRules.isUnused(a, days: 120, now: now), "uygulama: 200 gün > 120")
    check(!UnusedAppRules.isUnused(a, days: 240, now: now), "uygulama: 200 gün < 240")
    var never = AppRecord(path: "/Applications/Y.app", name: "Y", bundleID: "com.y.Y")
    never.added = now.addingTimeInterval(-5 * 86400)
    check(!UnusedAppRules.isUnused(never, days: 120, now: now) && never.neverOpened, "uygulama: yeni eklenip hiç açılmamış listelenmez")
    never.added = now.addingTimeInterval(-300 * 86400)
    check(UnusedAppRules.isUnused(never, days: 120, now: now), "uygulama: uzun süre önce eklenip hiç açılmamış listelenir")
    check(UnusedAppRules.isApple(bundleID: "com.apple.Safari", path: "/Applications/Safari.app"), "Apple uygulaması")
    check(UnusedAppRules.isProtected(bundleID: "com.tolgahanayaz.workstationmode", path: "/Applications/Workstation.app"), "Workstation korunur")
    check(UnusedAppRules.clampDays(5) == 30 && UnusedAppRules.clampDays(5000) == 730, "eşik sınırları")

    // Eşleştirme kuralları
    let bid = "com.acme.Widget", names = ["Widget Pro", "Widget"]
    func m(_ e: String, _ l: LeftoverLocation, others: Set<String> = []) -> Bool {
        LeftoverMatcher.matches(e, at: l, bundleID: bid, names: names, others: others)
    }
    check(m("com.acme.Widget", .applicationSupport) && m("Widget", .applicationSupport) && m("Widget Pro", .caches), "tam kimlik / tam ad")
    check(m("com.acme.Widget.plist", .preferences) && m("com.acme.Widget.helper.plist", .preferences), "tercih plist'i")
    check(!m("com.acme.Widget", .preferences), "tercihlerde yalnızca .plist")
    check(!m("com.acme.WidgetMaker.plist", .preferences) && !m("com.acme.Widgets", .applicationSupport), "önek ama farklı kimlik eşleşmez")
    check(!m("com.acme.widget.for.testing.plist", .preferences), "harf farkıyla başka kimlik (for.testing) eşleşmez")
    check(m("com.ACME.widget", .containers), "tam kimlik harf duyarsız")
    check(!m("com.acme.Widget.Pro.plist", .preferences, others: ["com.acme.Widget.Pro"]), "daha özel başka kurulu uygulamanın dosyası eşleşmez")
    check(!m("Acme", .applicationSupport) && !m("Google", .applicationSupport), "üretici klasörü eşleşmez")
    check(m("ABCDE12345.com.acme.Widget", .groupContainers) && m("group.com.acme.Widget", .groupContainers), "grup kapsayıcıları")
    check(!m("x.y.com.acme.Widget", .groupContainers), "grup kapsayıcısında yalnızca TEAMID öneki")
    check(m("com.acme.Widget.savedState", .savedState) && !m("com.acme.Widget", .savedState), "kayıtlı durum")
    check(m("com.acme.Widget.ABCD-1234.plist", .preferencesByHost), "ByHost")
    check(!m("Widget", .preferences) && !m("Widget", .containers), "ad eşleşmesi yalnızca Application Support/Caches/Logs")
    check(!LeftoverMatcher.matches("App", at: .applicationSupport, bundleID: "com.z.App", names: ["App"]), "çok kısa/genel ad eşleşmez")
    check(!LeftoverMatcher.matches("Code", at: .applicationSupport, bundleID: "com.z.code", names: ["Code"]), "genel ad (Code) eşleşmez")
    check(!LeftoverMatcher.matches("com.z.App", at: .applicationSupport, bundleID: "", names: []), "kimliksiz uygulama hiçbir şeyle eşleşmez")
    check(LeftoverMatcher.vendorSubpaths(names: ["Google Chrome"]).first.map { $0.vendor == "Google" && $0.product == "Chrome" } == true,
          "üretici/ürün alt klasörü")
    check(LeftoverMatcher.vendorSubpaths(names: ["Acme Updater"]).isEmpty, "genel ürün alt klasörü seçilmez")

    // Sahte uygulama + kalıntılar → plan → Çöp
    let h = tmp + "/home-apps", sys = tmp + "/syslib", apps = tmp + "/Apps"
    func mk(_ p: String, _ body: String = "x") {
        try! fm.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        _ = fm.createFile(atPath: p, contents: body.data(using: .utf8))
    }
    let appPath = apps + "/Widget Pro.app"
    let plist = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><plist version=\"1.0\"><dict><key>CFBundleIdentifier</key><string>\(bid)</string><key>CFBundleName</key><string>Widget</string><key>CFBundleShortVersionString</key><string>2.1</string></dict></plist>"
    mk(appPath + "/Contents/Info.plist", plist)
    mk(appPath + "/Contents/MacOS/Widget", String(repeating: "a", count: 5000))
    let keep = [h + "/Library/Application Support/Acme/other.db", h + "/Library/Preferences/com.acme.WidgetMaker.plist",
                h + "/Library/Caches/com.other.App/c", h + "/Library/Application Support/Widgets/x"]
    let gone = [h + "/Library/Application Support/Widget Pro/data.db", h + "/Library/Application Support/com.acme.Widget/s",
                h + "/Library/Caches/com.acme.Widget/c", h + "/Library/Preferences/com.acme.Widget.plist",
                h + "/Library/Containers/com.acme.Widget/Data/x", h + "/Library/Group Containers/TEAM123.com.acme.Widget/g",
                h + "/Library/Saved Application State/com.acme.Widget.savedState/s", h + "/Library/Logs/Widget/l.log",
                h + "/Library/HTTPStorages/com.acme.Widget/h", h + "/Library/WebKit/com.acme.Widget/w",
                h + "/Library/LaunchAgents/com.acme.Widget.agent.plist"]
    for p in keep + gone { mk(p) }
    mk(sys + "/LaunchDaemons/com.acme.Widget.daemon.plist")
    guard let rec = AppInventory.record(appPath) else { check(false, "sahte uygulama okunamadı"); exit(1) }
    check(rec.bundleID == bid && rec.version == "2.1" && rec.altNames.contains("Widget Pro") && rec.altNames.contains("Widget"), "Info.plist okundu")
    check(AppInventory.appPaths(roots: [apps]) == [appPath], "uygulama klasörü taranır")
    let plan = AppUninstaller.plan(for: rec, home: h, systemLibrary: sys)
    let planned = Set(plan.map { $0.path })
    let expected = Set([appPath, sys + "/LaunchDaemons/com.acme.Widget.daemon.plist"] + gone.map { p -> String in
        // Klasör içindeki dosya değil, eşleşen üst öğe planlanır.
        let lib = h + "/Library/"
        let rel = String(p.dropFirst(lib.count))
        let comps = rel.split(separator: "/").map(String.init)
        let depth = comps.first == "Application Support" || comps.first == "Saved Application State" || comps.first == "Group Containers" ? 2 : 2
        return lib + comps.prefix(depth).joined(separator: "/")
    })
    check(planned == expected, "plan: tam kalıntı kümesi\n  fazla: \(planned.subtracting(expected))\n  eksik: \(expected.subtracting(planned))")
    check(plan.first?.kind == "app" && plan.allSatisfy { $0.selected }, "plan: uygulama ilk sırada, hepsi seçili")
    check(plan.first { $0.path.hasPrefix(sys) }?.system == true, "plan: sistem Library öğesi işaretli")
    check(!AppUninstaller.isAllowedTarget(h + "/Documents/x", app: rec, home: h, systemLibrary: sys)
          && !AppUninstaller.isAllowedTarget(h + "/Library/Caches", app: rec, home: h, systemLibrary: sys), "izin verilmeyen hedefler")
    // Kullanıcı bir öğenin işaretini kaldırır; sistem öğesi "yönetici" ile taşınır (sahte geri çağırma).
    var items = plan
    let keepIdx = items.firstIndex { $0.path.hasSuffix("/Logs/Widget") }!
    items[keepIdx].selected = false
    var adminAsked: [String] = []
    try? fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: sys + "/LaunchDaemons")
    let res = AppUninstaller.trash(items, app: rec, home: h, systemLibrary: sys, adminFallback: { paths in
        adminAsked = paths
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: sys + "/LaunchDaemons")
        for p in paths { try? fm.removeItem(atPath: p) }
        return [:]
    }, mover: { url in try fm.removeItem(at: url) })
    check(res.failed.isEmpty, "kaldırma: hata yok \(res.failed)")
    check(!fm.fileExists(atPath: appPath) && gone.filter { !$0.contains("/Logs/") }.allSatisfy { !fm.fileExists(atPath: $0) }, "kaldırma: seçilenler taşındı")
    check(fm.fileExists(atPath: h + "/Library/Logs/Widget/l.log"), "kaldırma: işareti kaldırılan kaldı")
    check(keep.allSatisfy { fm.fileExists(atPath: $0) }, "kaldırma: başka uygulamaların dosyalarına dokunulmadı")
    check(adminAsked == [sys + "/LaunchDaemons/com.acme.Widget.daemon.plist"], "kaldırma: yalnızca izin hatası verenler yönetici ile: \(adminAsked)")
    let script = AppUninstaller.adminTrashScript(["/Library/a b's.plist"], trashDir: "/Users/u/.Trash")
    check(script.hasPrefix("/bin/mv '/Library/a b'\\''s.plist' '/Users/u/.Trash/a b'\\''s.plist "), "yönetici betiği tırnaklama: \(script)")
    let two = AppUninstaller.adminTrashScript(["/a", "/b"], trashDir: "/T")
    check(two.components(separatedBy: "; ").count == 3 && !two.contains("&&") && two.hasSuffix("exit 0"),
          "yönetici betiği: her öğe bağımsız (biri başarısızsa diğerleri yine taşınır)")
    check(AppUninstaller.finderTrashScript(["/x/a\"b"]) == "tell application \"Finder\" to delete {POSIX file \"/x/a\\\"b\"}", "Finder betiği tırnaklama")
    check(m("TC3Q7MAJXF.com.acme.Widget.Helper", .groupContainers), "grup kapsayıcısı: TEAMID.kimlik.Helper")
    check(!m("TC3Q7MAJXF.com.acme.WidgetX", .groupContainers), "grup kapsayıcısı: başka kimlik eşleşmez")
    // Paketi zaten silinmiş uygulama: yalnızca kalıntılar.
    mk(h + "/Library/Caches/com.acme.Widget/again")
    let ghost = AppUninstaller.ghost(bundleID: bid, name: "Widget Pro")
    let gplan = AppUninstaller.plan(for: ghost, home: h, systemLibrary: sys)
    check(gplan.map { $0.path } == [h + "/Library/Caches/com.acme.Widget"], "kalıntı-only plan: \(gplan.map { $0.path })")
    check(!AppUninstaller.isAllowedTarget("/", app: ghost, home: h, systemLibrary: sys), "boş yollu uygulama kök izni vermez")
}

// MARK: Kaldırıcı/panel adresleri ve disk halkası
do {
    check(URLRoute.parse("workstation://apps") == .apps(app: nil, scan: false), "apps adresi")
    check(URLRoute.parse("workstation://apps?app=/Users/u/Applications/X.app&scan=1") == .apps(app: "/Users/u/Applications/X.app", scan: true), "apps?app=…&scan=1")
    check(URLRoute.parse("workstation://panel/tools") == .panel(tab: "tools"), "panel/tools")
    let f = DiskRingFractions(free: 262, total: 494, cleanable: 19)
    check(f.known && abs(f.used + f.cleanable + f.free - 1) < 1e-9, "halka dilimleri toplamı 1")
    check(abs(f.free - 262.0 / 494) < 1e-9 && abs(f.cleanable - 19.0 / 494) < 1e-9, "halka: boş ve temizlenebilir oranı")
    let over = DiskRingFractions(free: 90, total: 100, cleanable: 50)
    check(abs(over.cleanable - 0.1) < 1e-9 && over.used == 0, "temizlenebilir doludan büyük olamaz")
    check(!DiskRingFractions(free: nil, total: 100, cleanable: 0).known, "ölçülmemiş disk")
    // Regresyon (halka her açılışta yeniden oynuyordu): birkaç KB'lık değişim animasyon anahtarını değiştirmez.
    let t: Int64 = 494_000_000_000
    let a1 = DiskRingFractions(free: 262_000_000_000, total: t, cleanable: 19_200_000_000)
    let a2 = DiskRingFractions(free: 262_000_040_960, total: t, cleanable: 19_200_000_000)
    check(a1.animationKey == a2.animationKey, "halka: küçük değişim animasyonu tetiklemez")
    let a3 = DiskRingFractions(free: 262_000_000_000, total: t, cleanable: 0)
    check(a1.animationKey != a3.animationKey, "halka: temizlik sonrası değişim canlandırılır")
}

// MARK: Pano köprüsü
do {
    func req(_ raw: String) -> HTTPParse { MiniHTTP.parse(Data(raw.utf8)) }
    let base = "PUT /v1/clip?x=a%20b&y=1 HTTP/1.1\r\nHost: studio.ts.net:47831\r\nX-WS-Clip: 1\r\nX-Kind: text\r\nContent-Length: 5\r\n\r\nhello"
    if case .request(let r) = req(base) {
        check(r.method == "PUT" && r.path == "/v1/clip", "HTTP: yöntem ve yol")
        check(r.query["x"] == "a b" && r.query["y"] == "1", "HTTP: sorgu çözülür")
        check(r.contentLength == 5 && r.header("X-Kind") == "text" && r.header("host") == "studio.ts.net:47831", "HTTP: başlıklar")
        check(base.utf8.count - r.headerBytes == 5, "HTTP: başlık uzunluğu gövdeyi ayırır")
    } else { check(false, "HTTP: geçerli istek ayrıştırılmalı") }
    check(req("GET /v1/ping HTTP/1.1\r\nHost: a") == .needMore, "HTTP: eksik başlık beklenir")
    check(req("GARBAGE\r\n\r\n") == .bad, "HTTP: bozuk istek satırı")
    check(req("GET / HTTP/1.1\r\nContent-Length: -1\r\n\r\n") == .bad, "HTTP: negatif uzunluk")
    check(req("PUT / HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n") == .bad, "HTTP: chunked reddedilir")
    check(MiniHTTP.parse(Data(repeating: 65, count: 20_000)) == .bad, "HTTP: çok büyük başlık reddedilir")
    let head = String(data: MiniHTTP.responseHead(status: 204, headers: ["X-Seq": "3\r\nEvil: 1"], contentLength: 0), encoding: .utf8) ?? ""
    check(head.hasPrefix("HTTP/1.1 204 No Content") && !head.contains("Evil"), "HTTP: yanıt başlığında satır enjeksiyonu yok")

    let me = TailscalePeer(name: "macbook", os: "macOS", ips: ["100.1.1.2"], relay: "", curAddr: "", active: true, userID: 7)
    let other = TailscalePeer(name: "friend", os: "linux", ips: ["100.1.1.3"], relay: "", curAddr: "", active: true, userID: 9)
    var st = TailscaleStatus(selfName: "studio", selfIPs: ["100.1.1.1"], peers: [me, other])
    st.selfUserID = 7; st.selfDNSName = "studio.tail9.ts.net"
    check(ClipboardAuth.allows(remoteIP: "100.1.1.2", status: st), "yetki: aynı kullanıcının cihazı")
    check(!ClipboardAuth.allows(remoteIP: "100.1.1.3", status: st), "yetki: başka kullanıcının cihazı reddedilir")
    check(!ClipboardAuth.allows(remoteIP: "100.1.1.9", status: st), "yetki: bilinmeyen adres reddedilir")
    check(!ClipboardAuth.allows(remoteIP: "100.1.1.2", status: nil), "yetki: Tailscale durumu yoksa reddedilir")
    var st0 = st; st0.selfUserID = 0
    check(!ClipboardAuth.allows(remoteIP: "100.1.1.2", status: st0), "yetki: kullanıcı kimliği bilinmiyorsa reddedilir")
    check(ClipboardAuth.hostAllowed("studio.tail9.ts.net:47831", status: st, ip: "100.1.1.1", port: 47831), "Host: DNS adı")
    check(ClipboardAuth.hostAllowed("100.1.1.1:47831", status: st, ip: "100.1.1.1", port: 47831), "Host: IP")
    check(!ClipboardAuth.hostAllowed("evil.example.com:47831", status: st, ip: "100.1.1.1", port: 47831), "Host: yabancı ad reddedilir")
    check(!ClipboardAuth.hostAllowed(nil, status: st, ip: "100.1.1.1", port: 47831), "Host: başlık yoksa reddedilir")
    func gate(_ hdr: String, ip: String = "100.1.1.2", viewer: Bool = true) -> Int {
        guard case .request(let r) = req("GET /v1/clip HTTP/1.1\r\n\(hdr)\r\n\r\n") else { return -1 }
        return ClipboardAuth.requestAllowed(r, remoteIP: ip, status: st, localIP: "100.1.1.1", port: 47831, viewerConnected: viewer).code
    }
    check(gate("Host: studio.tail9.ts.net:47831\r\nX-WS-Clip: 1") == 200, "kapı: her şey doğruysa 200")
    check(gate("Host: studio.tail9.ts.net:47831") == 403, "kapı: özel başlık yoksa 403")
    check(gate("Host: studio.tail9.ts.net:47831\r\nX-WS-Clip: 1", ip: "100.1.1.3") == 403, "kapı: yabancı kullanıcı 403")
    check(gate("Host: studio.tail9.ts.net:47831\r\nX-WS-Clip: 1", viewer: false) == 503, "kapı: izleyici yokken 503")
    check(gate("Host: x.com:47831\r\nX-WS-Clip: 1") == 403, "kapı: yanlış Host 403")

    check(ClipboardPolicy.shouldSkip(types: ["public.utf8-plain-text", "org.nspasteboard.ConcealedType"]), "gizli pano atlanır")
    check(!ClipboardPolicy.shouldSkip(types: ["public.utf8-plain-text"]), "normal pano atlanmaz")
    check(ClipboardPolicy.chooseKind(hasFileURLs: true, hasText: true, hasImage: true) == .files, "tür: dosya önce")
    check(ClipboardPolicy.chooseKind(hasFileURLs: false, hasText: true, hasImage: true) == .text, "tür: metin görselden önce")
    check(ClipboardPolicy.chooseKind(hasFileURLs: false, hasText: false, hasImage: true) == .image, "tür: görsel")
    check(ClipboardPolicy.chooseKind(hasFileURLs: false, hasText: false, hasImage: false) == nil, "tür: boş pano")
    check(ClipboardPolicy.sanitizeFileName("../../etc/passwd") == "passwd", "dosya adı: yol kaçışı")
    check(ClipboardPolicy.sanitizeFileName("..") == "dosya" && ClipboardPolicy.sanitizeFileName("") == "dosya", "dosya adı: boş/..")
    check(ClipboardPolicy.sanitizeFileName(".bashrc") == "bashrc", "dosya adı: gizli başlangıç")
    check(ClipboardPolicy.sanitizeFileName("a\u{0}b\n.txt") == "ab.txt", "dosya adı: denetim karakterleri")
    check(ClipboardPolicy.uniqueName("a.txt", taken: ["a.txt", "a 2.txt"]) == "a 3.txt", "benzersiz ad")
    check(ClipboardPolicy.uniqueName("a", taken: []) == "a", "benzersiz ad: çakışma yok")

    var cs = ClipboardBridgeStatus()
    let now = Date()
    cs.enabled = false
    check(ClipboardBridgeStatus.line(cs, viewerConnected: true, now: now) == "Pano köprüsü kapalı.", "durum: kapalı")
    cs.enabled = true
    check(ClipboardBridgeStatus.line(cs, viewerConnected: true, now: now).contains("Tailscale bulunamadı"), "durum: Tailscale yok")
    cs.listening = true
    check(ClipboardBridgeStatus.line(cs, viewerConnected: false, now: now).contains("hazır"), "durum: hazır")
    check(ClipboardBridgeStatus.line(cs, viewerConnected: true, now: now).contains("yardımcı görünmüyor"), "durum: yardımcı yok")
    cs.helperLastSeen = now.addingTimeInterval(-2)
    check(ClipboardBridgeStatus.line(cs, viewerConnected: true, now: now).contains("bağlı"), "durum: yardımcı bağlı")
    cs.lastSyncAt = now.addingTimeInterval(-30); cs.lastKind = .text; cs.lastDirection = "→ mini"
    check(ClipboardBridgeStatus.line(cs, viewerConnected: true, now: now).contains("metin → mini"), "durum: son eşitleme")
    cs.helperLastSeen = now.addingTimeInterval(-60)
    check(!cs.helperActive(now: now), "yardımcı 15 sn sessizse canlı değil")
}

// MARK: Ekran sağlığı, güncelleme yeniden denemesi
do {
    check(BetterDisplayLicense.indicatesProMissing("Failed. Pro required.\n"), "BetterDisplay: Pro gerekli algılanır")
    check(!BetterDisplayLicense.indicatesProMissing("Failed."), "BetterDisplay: düz Failed Pro sayılmaz")
    check(!BetterDisplayLicense.indicatesProMissing("on"), "BetterDisplay: normal yanıt")
    var b = DisableBackoff()
    let t0 = Date()
    check(!b.shouldSkip("hp", now: t0), "geri çekilme: başta yok")
    b.record("hp", failed: true, now: t0)
    check(b.shouldSkip("hp", now: t0.addingTimeInterval(60)), "geri çekilme: başarısızlıktan 1 dk sonra atlanır")
    check(!b.shouldSkip("hp", now: t0.addingTimeInterval(601)), "geri çekilme: 10 dk sonra yeniden denenir")
    check(!b.shouldSkip("ody", now: t0.addingTimeInterval(60)), "geri çekilme: başka monitörü etkilemez")
    b.record("hp", failed: false, now: t0.addingTimeInterval(70))
    check(!b.shouldSkip("hp", now: t0.addingTimeInterval(80)), "geri çekilme: başarı temizler")
    check(UpdatePolicy.retryDelay(failures: 0) == 900, "güncelleme: başarıdan sonra 15 dk")
    check(UpdatePolicy.retryDelay(failures: 1) == 120 && UpdatePolicy.retryDelay(failures: 2) == 240 && UpdatePolicy.retryDelay(failures: 3) == 480, "güncelleme: hata sonrası 2/4/8 dk")
    check(UpdatePolicy.retryDelay(failures: 4) == 900 && UpdatePolicy.retryDelay(failures: 50) == 900, "güncelleme: en çok 15 dk")
    check(SemVer("1.9.18")! > SemVer("1.9.17")! && SemVer("1.9.10")! > SemVer("1.9.9")! && SemVer("1.10.0")! > SemVer("1.9.99")!, "sürüm karşılaştırma: sayısal")
    check(!(SemVer("1.9.17")! > SemVer("1.9.17")!), "sürüm karşılaştırma: eşit yeni değil")
    let relJSON = #"[{"tag_name":"v1.9.18","draft":false,"prerelease":false,"assets":[]},{"tag_name":"v1.9.17","draft":false,"prerelease":false,"assets":[]}]"#
    let rels = (try? JSONDecoder().decode([GitHubRelease].self, from: Data(relJSON.utf8))) ?? []
    check(UpdatePolicy.pick(rels, current: SemVer("1.9.17")!, beta: true)?.tag_name == "v1.9.18", "güncelleme: 1.9.17 kuruluyken 1.9.18 bulunur")
    check(UpdatePolicy.pick(rels, current: SemVer("1.9.18")!, beta: true) == nil, "güncelleme: 1.9.18 kuruluyken aday yok")
}

// MARK: Tam tarama: günlük ve belge dosyaları
do {
    check(FullRules.isLogName("server.log") && FullRules.isLogName("app.log.1") && FullRules.isLogName("x.log.gz") && FullRules.isLogName("a.log.2024-01-02"), "günlük adları")
    check(!FullRules.isLogName("catalog") && !FullRules.isLogName("log.txt") && !FullRules.isLogName("blog.md"), "günlük olmayan adlar")
    check(FullRules.classify(name: "Rapor.PDF") == .document("PDF") && FullRules.classify(name: "cv.docx") == .document("Word")
          && FullRules.classify(name: "a.pages") == .document("Pages") && FullRules.classify(name: "n.rtf") == .document("RTF"), "belge uzantıları")
    check(FullRules.classify(name: "veri.bin", kind: "Document") == .document("Diğer belgeler"), "Finder türü: Document")
    check(FullRules.classify(name: "x.out", kind: "Log File") == .log, "Finder türü: Log File")
    check(FullRules.classify(name: "film.mov", kind: "QuickTime movie") == nil, "film belge değil")
    check(FullRules.classify(name: "Logics-plan.key") == .document("\"logics\"") && FullRules.classify(name: "logics.log") == .log, "logics adı")
    let hm = "/Users/u"
    check(FullRules.isAppLogLocation(hm + "/Library/Logs/Foo/a.log", home: hm), "uygulama günlük klasörü")
    check(FullRules.isAppLogLocation(hm + "/Library/Application Support/Foo/logs/a.log", home: hm), "Application Support/…/logs")
    check(!FullRules.isAppLogLocation(hm + "/Projects/p/logs/a.log", home: hm), "proje günlükleri uygulama günlüğü değil")
    let now0 = Date()
    check(FullRules.logSafety(path: hm + "/Library/Logs/Foo", home: hm, modified: now0.addingTimeInterval(-3 * 86400), now: now0) == .safe, "eski uygulama günlüğü güvenli")
    check(FullRules.logSafety(path: hm + "/Library/Logs/Foo", home: hm, modified: now0.addingTimeInterval(-600), now: now0) == .caution, "etkin günlük dikkat")
    check(FullRules.logSafety(path: hm + "/Library/Logs/Workstation.log", home: hm, modified: nil, now: now0) == .caution, "kendi günlüğümüz güvenli değil")
    check(FullRules.logSafety(path: hm + "/Projects/p/server.log", home: hm, modified: nil, now: now0) == .caution, "proje günlüğü dikkat")
    check(FullRules.documentSafety(lastOpened: now0.addingTimeInterval(-10 * 86400), now: now0) == .caution, "yakında açılan belge dikkat")
    check(FullRules.documentSafety(lastOpened: now0.addingTimeInterval(-400 * 86400), now: now0) == .suggest, "eski belge sadece öneri")
    check(FullRules.kindCheckAllowed(path: hm + "/Documents/scan", home: hm), "Finder türü: Belgeler klasöründe bakılır")
    check(!FullRules.kindCheckAllowed(path: hm + "/proj/.code-review-graph/graph.db", home: hm), "Finder türü: proje verisi sayılmaz")
    check(!FullRules.kindCheckAllowed(path: hm + "/Documents/x/.cache/blob", home: hm) && !FullRules.kindCheckAllowed(path: hm + "/Desktop/a.db", home: hm), "Finder türü: gizli klasör ve .db sayılmaz")
    check(FullRules.isDataStorePath("/u/Library/Application Support/x/IndexedDB/a.indexeddb.leveldb/000007.log") && FullRules.isDataStorePath("/u/Documents/w/GPUCache/data_3") && !FullRules.isDataStorePath("/u/Documents/rapor.pdf"), "veritabanı/önbellek dosyaları ayıklanır")
    check(!FullRules.preselect(safety: .caution, removal: .trash) && !FullRules.preselect(safety: .suggest, removal: .trash), "belgeler asla önceden seçilmez")

    // Sahte ev klasöründe uçtan uca (hiçbir şey silinmez)
    let h2 = tmp + "/fullhome"
    func w2(_ rel: String, size: Int, mtime: Date? = nil) {
        let p = h2 + "/" + rel
        try! fm.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        _ = fm.createFile(atPath: p, contents: Data(repeating: 7, count: size))
        if let m = mtime { try? fm.setAttributes([.modificationDate: m], ofItemAtPath: p) }
    }
    let oldD = Date().addingTimeInterval(-30 * 86400)
    w2("Library/Logs/FooApp/foo.log", size: 2_000_000, mtime: oldD)
    try? fm.setAttributes([.modificationDate: oldD], ofItemAtPath: h2 + "/Library/Logs/FooApp")
    w2("Library/Logs/Workstation.log", size: 2_000_000, mtime: oldD)
    w2("Projects/p/server.log", size: 1_500_000, mtime: oldD)
    w2("Projects/p/node_modules/x/debug.log", size: 3_000_000, mtime: oldD)
    w2("Documents/rapor.pdf", size: 11_000_000, mtime: oldD)
    w2("Documents/kucuk.pdf", size: 50_000, mtime: oldD)
    w2("Documents/logics-notlar.txt", size: 10, mtime: oldD)
    w2("Documents/Logics Studio/plan.md", size: 100, mtime: oldD)
    let sc = FullScanner(home: h2)
    sc.runTools = false; sc.scanSystemPaths = false
    let rep = sc.scan()
    let logsItems = rep.items(in: .logs), docItems = rep.items(in: .documents)
    let foo = logsItems.first { $0.path?.hasSuffix("/Library/Logs/FooApp") == true }
    check(foo?.safety == .safe && foo?.selected == true, "tam tarama: uygulama günlük klasörü güvenli ve seçili")
    check(!rep.items.contains { $0.path?.hasSuffix("Workstation.log") == true && $0.selected }, "tam tarama: Workstation günlüğü seçilmez")
    let srv = logsItems.first { $0.path?.hasSuffix("Projects/p/server.log") == true }
    check(srv?.safety == .caution && srv?.selected == false, "tam tarama: proje .log dikkat, seçili değil")
    check(!rep.items.contains { $0.path?.contains("node_modules/x/debug.log") == true && $0.section == .logs }, "tam tarama: node_modules içi ayrı listelenmez")
    let pdf = docItems.first { $0.path?.hasSuffix("Documents/rapor.pdf") == true }
    check(pdf != nil && pdf?.group == "PDF" && pdf?.selected == false && pdf?.removal == .trash, "tam tarama: büyük PDF belge olarak, seçili değil, Çöp'e")
    check(!docItems.contains { $0.path?.hasSuffix("kucuk.pdf") == true }, "tam tarama: küçük belge listelenmez")
    check(docItems.contains { $0.path?.hasSuffix("logics-notlar.txt") == true && $0.group == "\"logics\"" && !$0.selected }, "tam tarama: logics adlı küçük dosya da listelenir")
    check(docItems.contains { $0.path?.hasSuffix("Logics Studio") == true && $0.nested && $0.removal == .none }, "tam tarama: logics klasörü yalnızca bilgi")
    check(rep.items.filter { $0.section == .documents }.allSatisfy { !$0.selected }, "tam tarama: hiçbir belge seçili değil")
    check(fm.fileExists(atPath: h2 + "/Documents/rapor.pdf") && fm.fileExists(atPath: h2 + "/Library/Logs/FooApp/foo.log"), "tam tarama: tarama hiçbir şey silmez")
}

// MARK: Büyük bilinmeyenler ek kuralları, gizli simülatörler, bellek tekilleştirme
do {
    let h3 = tmp + "/unkhome"
    func w3(_ rel: String, size: Int, mtime: Date? = nil) {
        let p = h3 + "/" + rel
        try! fm.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        _ = fm.createFile(atPath: p, contents: Data(repeating: 3, count: size))
        if let m = mtime { try? fm.setAttributes([.modificationDate: m], ofItemAtPath: p) }
    }
    let old = Date().addingTimeInterval(-40 * 86400)
    let recent = Date().addingTimeInterval(-2 * 86400)
    // DeviceSupport: iki sürüm, aynı model
    w3("Library/Developer/Xcode/iOS DeviceSupport/iPhone17,2 27.2.1 (24B156)/arm64e/Symbols/System/Library/big", size: 3_000_000)
    w3("Library/Developer/Xcode/iOS DeviceSupport/iPhone16,1 17.4 (21E219)/arm64e/Symbols/big", size: 2_000_000, mtime: old)
    // Codex çalışma zamanı
    w3(".cache/codex-runtimes/codex-primary-runtime/dependencies/x", size: 3_000_000)
    // Bulut
    w3("Library/CloudStorage/GoogleDrive-a@b.c/My Drive/file", size: 3_000_000)
    w3("Library/Mobile Documents/com~apple~CloudDocs/doc", size: 3_000_000)
    // Mesajlaşma
    w3("Library/Group Containers/group.net.whatsapp.WhatsApp.shared/Message/media", size: 3_000_000)
    // Application Support: iki büyük uygulama
    w3("Library/Application Support/Cursor/big", size: 3_000_000)
    w3("Library/Application Support/Codex/big", size: 2_500_000)
    // Kendi build çıktısı
    w3("Proj/package.json", size: 10)
    w3("Proj/release/mac-arm64/App.app/Contents/MacOS/App", size: 3_000_000)
    w3("Docs/outputs/ArkeLab-iOS/A.xcarchive/Info.plist", size: 3_000_000)
    let sc = FullScanner(home: h3)
    sc.runTools = false; sc.scanSystemPaths = false
    sc.unknownMinBytes = 1_000_000
    sc.connectedDevices = { [KnownDevice(name: "Ayaz’s iPhone", model: "iPhone17,2", version: "27.2.1", build: "24B156", connected: false)] }
    sc.codexRunning = { true }
    let rep = sc.scan()
    let ds = rep.items.filter { $0.id.hasPrefix("ds:") }
    let cur = ds.first { $0.path?.contains("iPhone17,2 27.2.1") == true }
    let oldDS = ds.first { $0.path?.contains("iPhone16,1 17.4") == true }
    check(ds.count == 2, "DeviceSupport: sürüm klasörü düzeyinde 2 öğe (\(ds.count))")
    check(cur?.safety == .caution && cur?.path?.hasSuffix("iPhone17,2 27.2.1 (24B156)") == true, "DeviceSupport: eşleşmiş cihazın sürümü dikkat, sürüm klasörü")
    check(oldDS?.safety == .caution, "DeviceSupport: modelin tek/en yeni sürümü dikkat")
    w3("Library/Developer/Xcode/iOS DeviceSupport/iPhone16,1 16.0 (20A362)/arm64e/big", size: 2_000_000, mtime: old)
    let sc2 = FullScanner(home: h3)
    sc2.runTools = false; sc2.scanSystemPaths = false
    sc2.connectedDevices = { [KnownDevice(name: "Ayaz’s iPhone", model: "iPhone17,2", version: "27.2.1", build: "24B156", connected: false)] }
    let rep2 = sc2.scan()
    let older = rep2.items.first { $0.id.hasPrefix("ds:") && ($0.path?.contains("iPhone16,1 16.0") ?? false) }
    check(older?.safety == .safe && older?.selected == true, "DeviceSupport: aynı modelin eski sürümü güvenli")
    check(!rep.items.contains { $0.section == .unknown && ($0.path?.contains("DeviceSupport") ?? false) }, "DeviceSupport: bilinmeyenlerde derin alt yol yok")
    let cx = rep.items.first { $0.id == "ai:codexruntimes" }
    check(cx?.safety == .caution && cx?.selected == false, "Codex güncel çalışma zamanı: dikkat, seçili değil")
    let clouds = rep.items.filter { $0.id.hasPrefix("cloud:") }
    check(clouds.count == 2 && clouds.allSatisfy { $0.removal == .none && !$0.selected }, "Bulut: 2 sağlayıcı, silinemez")
    check(clouds.contains { $0.title == "Google Drive" } && clouds.contains { $0.title == "iCloud Drive" }, "Bulut: sağlayıcı adı")
    check(clouds.allSatisfy { $0.action == .revealFinder }, "Bulut: Finder'da göster düğmesi")
    let wa = rep.items.first { $0.id.hasPrefix("msg:") }
    check(wa?.removal == FullRemoval.none && wa?.title == "WhatsApp", "WhatsApp kapsayıcısı silinmez")
    if case .openApp(_, let n)? = wa?.action { check(n == "WhatsApp", "WhatsApp: uygulamayı aç düğmesi") } else { check(false, "WhatsApp: uygulamayı aç düğmesi") }
    check(!rep.items.contains { $0.section == .unknown && ($0.path == h3 + "/Library/Application Support") }, "Application Support tek öğe olarak çıkmaz")
    let builds = rep.items.filter { $0.id.hasPrefix("build:") }
    check(builds.contains { $0.path == h3 + "/Proj/release" && !$0.selected }, "Kendi build çıktın: Proj/release, seçili değil")
    check(builds.contains { $0.path == h3 + "/Docs/outputs" }, "Kendi build çıktın: xcarchive içeren outputs")
    check(builds.allSatisfy { $0.explain.contains("Kendi build çıktın") }, "Kendi build çıktın etiketi")
    check(FullScanner.cloudProvider("OneDrive-Personal") == "OneDrive" && FullScanner.cloudProvider("Dropbox") == "Dropbox", "bulut sağlayıcı eşlemesi")
    check(FullScanner.parseDeviceSupport("iPhone17,2 27.2.1 (24B156)")?.build == "24B156", "DeviceSupport adı ayrıştırma")

    // Gizli simülatörler
    let bootedJSON = """
    {"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-27-2":[
      {"udid":"A1","name":"iPhone 18 Pro","state":"Booted"},
      {"udid":"A2","name":"iPad","state":"Shutdown"}]}}
    """
    let booted = HeadlessSimulatorRules.parseBooted(Data(bootedJSON.utf8))
    check(booted.count == 1 && booted[0].udid == "A1", "açık simülatörler ayrıştırılır")
    check(HeadlessSimulatorRules.shutdownArguments(["A1", "B2"]) == ["simctl", "shutdown", "A1", "B2"], "yalnızca shutdown, erase yok")
    let now = Date()
    check(HeadlessSimulatorRules.shouldSuggest(booted: booted, simulatorWindowVisible: false, bootedForMinutes: 60, minMinutes: 30, ignoredUntil: nil, now: now), "gizli + uzun süre → öneri")
    check(!HeadlessSimulatorRules.shouldSuggest(booted: booted, simulatorWindowVisible: true, bootedForMinutes: 60, minMinutes: 30, ignoredUntil: nil, now: now), "Simulator penceresi varken öneri yok")
    check(!HeadlessSimulatorRules.shouldSuggest(booted: booted, simulatorWindowVisible: false, bootedForMinutes: 5, minMinutes: 30, ignoredUntil: nil, now: now), "kısa süredir açıksa öneri yok")
    check(!HeadlessSimulatorRules.shouldSuggest(booted: booted, simulatorWindowVisible: false, bootedForMinutes: 60, minMinutes: 30, ignoredUntil: now.addingTimeInterval(3600), now: now), "yoksay süresi içinde öneri yok")

    // Bellek tekilleştirme
    let shared = SharedMemoryDedup.RegionSample(objectID: 7, shareMode: 4, dirtyPlusSwapped: 100)
    let priv = SharedMemoryDedup.RegionSample(objectID: 9, shareMode: 2, dirtyPlusSwapped: 10)
    let acc = SharedMemoryDedup.account([[shared, priv], [shared, priv], [shared]])
    check(acc.privateBytes == 20 && acc.sharedUnion == 100, "paylaşılan bölge grupta bir kez sayılır")
}

// MARK: Tam Disk Erişimi
do {
    let fh = tmp + "/fda-home"
    let tccDir = fh + "/Library/Application Support/com.apple.TCC"
    try! fm.createDirectory(atPath: tccDir, withIntermediateDirectories: true)
    // Yoklama: TCC.db yoksa bilinmiyor; okunabiliyorsa var; okunamıyorsa (EACCES/EPERM) yok.
    check(FullDiskAccess.probe(home: fh) == .unknown, "TCC.db yoksa: bilinmiyor")
    _ = fm.createFile(atPath: tccDir + "/TCC.db", contents: Data("SQLite".utf8))
    check(FullDiskAccess.probe(home: fh) == .granted, "TCC.db okunuyor: var")
    chmod(tccDir + "/TCC.db", 0)
    let rootUser = getuid() == 0
    if !rootUser { check(FullDiskAccess.probe(home: fh) == .denied, "TCC.db okunamıyor: yok") }
    chmod(tccDir + "/TCC.db", 0o644)
    check(FullDiskAccess.evaluate([("a", ENOENT), ("b", EPERM), ("c", 0)]) == .denied, "ilk kesin sonuç: EPERM → yok")
    check(FullDiskAccess.evaluate([("a", ENOENT), ("b", 0)]) == .granted, "yoksa sonrakine geç")
    check(FullDiskAccess.evaluate([("a", ENOENT)]) == .unknown, "hiçbiri yok: bilinmiyor")

    // Sınıflandırma: izin varken hiçbir zaman sorulmaz; macOS korumalı yollar asla soru sebebi değildir.
    let h = "/Users/u"
    let denied = [h + "/Library/Mail/V10", h + "/Library/Application Support/CallHistoryTransactions", h + "/Library/Containers/com.x.y/Data", h + "/opt/root-owned"]
    check(!FullDiskAccess.promptNeeded(status: .granted, denied: denied, home: h), "izin varken asla sorulmaz")
    check(FullDiskAccess.classify(denied, status: .granted, home: h).normal.count == 4, "izin varken hepsi 'macOS korumalı, normal'")
    check(FullDiskAccess.promptNeeded(status: .denied, denied: denied, home: h), "izin yok + Mail okunamıyor → sorulur")
    let sp = FullDiskAccess.classify(denied, status: .denied, home: h)
    check(sp.fixable.count == 3 && sp.normal == [h + "/opt/root-owned"], "izin yok: ~/Library altı izinle açılır, diğerleri normal")
    check(!FullDiskAccess.promptNeeded(status: .denied, denied: [h + "/opt/root-owned"], home: h), "yalnızca izinle açılmayacak yollar → sorulmaz")
    check(!FullDiskAccess.promptNeeded(status: .granted, denied: [h + "/Library/Mail"], home: h), "izin varken Mail okunamasa da sorulmaz (macOS korumalı)")
    var rep = FullScanReport(date: Date(), host: "h", osVersion: "x", home: h)
    rep.denied = denied
    check(rep.needsFullDiskAccess, "eski rapor (yoklamasız): TCC yolları → sorulabilir")
    rep.fullDiskAccess = .granted
    check(!rep.needsFullDiskAccess, "rapor izinli → sorulmaz")
    check(FullRules.render(rep).contains("Tam Disk Erişimi: var") && FullRules.render(rep).contains("macOS korumalı"), "rapor durum satırı")
    check(FullDiskAccess.statusLine(.denied) == "Tam Disk Erişimi: yok", "durum satırı: yok")

    // Tarayıcı raporu yoklamayı taşır
    let sc = FullScanner(home: fh)
    sc.runTools = false; sc.scanSystemPaths = false
    sc.fdaProbe = { _ in .denied }
    check(sc.scan().fullDiskAccess == .denied, "taramada yoklama sonucu rapora yazılır")

    // Sürdürme kararı
    let t0 = Date()
    let pend = FDAResumeState(requestedAt: t0, appVersion: "1.9.20")
    check(FDAResume.decide(pending: nil, status: .granted, now: t0) == .none, "bekleyen istek yok → hiçbir şey")
    check(FDAResume.decide(pending: pend, status: .granted, now: t0.addingTimeInterval(30)) == .rescan, "izin geldi → otomatik yeniden tara")
    check(FDAResume.decide(pending: pend, status: .denied, now: t0.addingTimeInterval(30)) == .stillMissing, "izin gelmedi → döngü yok, talimat")
    check(FDAResume.decide(pending: pend, status: .granted, now: t0.addingTimeInterval(3 * 3600)) == .none, "eski istek yok sayılır")

    // Kalıcılık: rapor ve bekleyen istek diske yazılıp geri okunur (eski raporlar da çözülür).
    FullScanStore.directoryOverride = URL(fileURLWithPath: tmp + "/fs-store")
    var r2 = FullScanReport(date: Date(timeIntervalSince1970: 1_800_000_000), host: "h", osVersion: "x", home: h)
    r2.denied = [h + "/Library/Mail"]; r2.fullDiskAccess = .denied
    r2.items = [FullItem(section: .unknown, group: "g", title: "A", path: h + "/A", bytes: 5, explain: "", safety: .suggest, removal: FullRemoval.none)]
    check(FullScanStore.saveReport(r2), "rapor kaydedilir")
    check(FullScanStore.loadReport() == r2, "rapor aynen geri yüklenir")
    FullScanStore.savePending(pend)
    check(FullScanStore.loadPending()?.appVersion == "1.9.20", "bekleyen istek okunur")
    FullScanStore.clearPending()
    check(FullScanStore.loadPending() == nil, "bekleyen istek temizlenir")
    let legacy = #"{"format":1,"appVersion":"1.9.19","date":"2026-12-10T00:00:00Z","host":"h","osVersion":"x","home":"/Users/u","duration":1,"cancelled":false,"items":[],"denied":[],"snapshots":[],"scannedFiles":0,"scannedBytes":0,"notes":[]}"#
    check((try? FullScanStore.decoder().decode(FullScanReport.self, from: Data(legacy.utf8)))?.fullDiskAccess == nil, "1.9.19 raporu çözülür")
    FullScanStore.directoryOverride = nil
}

// MARK: Güvenli temizlik alanları
do {
    let now = Date(timeIntervalSince1970: 1_800_000_000)   // 2027-01-15
    // --- Docker (fikstür: `docker system df -v --format '{{json .}}'`)
    check(DockerRules.parseSize("1.339GB") == 1_339_000_000 && DockerRules.parseSize("666kB") == 666_000 && DockerRules.parseSize("95B") == 95
          && DockerRules.parseSize("0B") == 0 && DockerRules.parseSize("13.5MB") == 13_500_000, "Docker boyutları (ondalık)")
    check(DockerRules.parseDate("2026-12-09 20:43:54 +0300 +03") == Date(timeIntervalSince1970: 1_796_838_234), "Docker tarihi (+0300)")
    check(DockerRules.parseDate("2026-11-24 18:34:00.627492882 +0000 UTC") != nil, "Docker tarihi (UTC, kesirli)")
    check(DockerRules.reclaimed("Deleted Images:\nx\n\nTotal reclaimed space: 1.2GB\n") == 1_200_000_000, "prune çıktısı: açılan alan")
    check(DockerRules.reclaimed("ID\tRECLAIMABLE\nabc\ttrue\nTotal:\t20.69GB\n") == 20_690_000_000, "builder prune çıktısı: açılan alan")
    let dfJSON = """
    {"Images":[
      {"Containers":"2","CreatedAt":"2027-01-10 10:00:00 +0000 UTC","ID":"sha256:aaa","Repository":"web","Tag":"dev","Size":"351MB","SharedSize":"13.5MB","UniqueSize":"337.7MB"},
      {"Containers":"0","CreatedAt":"2026-12-01 10:00:00 +0000 UTC","ID":"sha256:bbb","Repository":"<none>","Tag":"<none>","Size":"200MB","SharedSize":"0B","UniqueSize":"200MB"},
      {"Containers":"0","CreatedAt":"2026-11-01 10:00:00 +0000 UTC","ID":"sha256:ccc","Repository":"node","Tag":"22","Size":"1.63GB","SharedSize":"1.339GB","UniqueSize":"291.7MB"}],
     "Containers":[
      {"ID":"c1","Names":"web-1","State":"running","Status":"Up 2 hours","CreatedAt":"2026-12-01 10:00:00 +0300 +03","Size":"41kB"},
      {"ID":"c2","Names":"migrate-1","State":"exited","Status":"Exited (0) 3 weeks ago","CreatedAt":"2026-12-01 10:00:00 +0300 +03","Size":"8.19kB"},
      {"ID":"c3","Names":"vault-1","State":"exited","Status":"Exited (0) 2 weeks ago","CreatedAt":"2026-11-24 21:52:39 +0300 +03","Size":"465MB"},
      {"ID":"c4","Names":"fresh-1","State":"exited","Status":"Exited (0) 1 hour ago","CreatedAt":"2027-01-15 07:00:00 +0300 +03","Size":"1MB"}],
     "Volumes":[
      {"Name":"pgdata","Links":"1","Size":"172.3MB"},
      {"Name":"old_pgdata","Links":"0","Size":"121MB"},
      {"Name":"0278f803c8a0aa0278f803c8a0aa0278f803c8a0aa0278f803c8a0aa0278f803","Links":"0","Size":"0B"}],
     "BuildCache":[
      {"ID":"b1","InUse":"false","Shared":"false","Size":"2GB","LastUsedAt":"2026-11-24 18:34:00.6 +0000 UTC"},
      {"ID":"b3","InUse":"false","Shared":"true","Size":"5GB","LastUsedAt":"2026-11-24 18:34:00.6 +0000 UTC"},
      {"ID":"b2","InUse":"true","Size":"1GB","LastUsedAt":"2027-01-14 18:34:00 +0000 UTC"}]}
    """
    let df = DockerRules.parseDF(Data(dfJSON.utf8))!
    check(df.images.count == 3 && df.containers.count == 4 && df.volumes.count == 3 && df.buildCache.count == 3, "df -v ayrıştırma")
    let dItems = DockerRules.items(df: df, unusedNetworks: 2, now: now)
    func d(_ id: String) -> FullItem? { dItems.first { $0.id == id } }
    check(d("docker:dangling")?.bytes == 200_000_000 && d("docker:dangling")?.safety == .safe && d("docker:dangling")?.selected == true, "sarkan imajlar: güvenli, seçili")
    check(d("docker:stopped")?.removal == .command(tool: "docker", args: ["rm", "c2"], fallbackTrash: false), "eski durmuş küçük kapsayıcı: yalnızca o silinir (yeni durmuş ve çalışan dokunulmaz)")
    check(d("docker:ctr:c3")?.safety == .caution && d("docker:ctr:c3")?.selected == false, "içine 465 MB yazılmış durmuş kapsayıcı: dikkat")
    check(d("docker:networks")?.safety == .safe && d("docker:networks")?.title.contains("2") == true, "kullanılmayan ağlar")
    check(d("docker:buildcache")?.bytes == 2_000_000_000 && d("docker:buildcache")?.safety == .safe, "derleme önbelleği: yalnızca kullanılmayan, paylaşılanlar sayılmaz (Docker Reclaimable)")
    check(d("docker:unusedimages")?.safety == .caution && d("docker:unusedimages")?.selected == false && d("docker:unusedimages")?.bytes == 291_700_000, "kullanılmayan etiketli imajlar: dikkat, seçili değil")
    check(d("docker:volumes")?.removal == FullRemoval.none && d("docker:volumes")?.safety == .suggest && d("docker:volumes")?.explain.contains("old_pgdata") == true
          && d("docker:volumes")?.explain.contains("pgdata (") == false || d("docker:volumes")?.explain.contains("old_pgdata (") == true, "birimler: yalnızca öneri, asla silinmez, adlarıyla")
    check(dItems.allSatisfy { $0.area == .docker }, "Docker öğeleri Docker alanında")
    check(DockerRules.detect(home: "/h", fileExists: { $0 == "/Applications/Docker.app" }).0 == .desktop
          && DockerRules.detect(home: "/h", fileExists: { $0 == "/h/.colima" }).0 == .colima
          && DockerRules.detect(home: "/h", fileExists: { _ in false }).0 == .none, "Docker motoru algılama")

    // Tarayıcıda: Docker çalışmıyorsa durum + sanal disk; çalışıyorsa önizleme.
    let dh = tmp + "/docker-home"
    let raw = dh + "/Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw"
    try! fm.createDirectory(atPath: (raw as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    _ = fm.createFile(atPath: raw, contents: Data(count: 2_000_000))
    let ds = FullScanner(home: dh, now: now)
    ds.scanSystemPaths = false
    ds.fdaProbe = { _ in .granted }
    var dockerUp = false
    ds.commandOutput = { tool, args in
        if tool == "docker" && args.first == "info" { return dockerUp ? "29.0.0" : nil }
        if tool == "docker" && args.starts(with: ["system", "df"]) { return dfJSON }
        if tool == "docker" && args.first == "network" { return "n1\nn2\n" }
        return nil
    }
    let r0 = ds.scan()
    check(r0.docker?.engine == .desktop && r0.docker?.running == false && (r0.docker?.diskBytes ?? 0) > 0, "Docker kurulu, çalışmıyor: durum ve sanal disk boyutu")
    check(r0.items(area: .docker).map { $0.id } == ["docker:disk"], "Docker kapalıyken yalnızca sanal disk satırı")
    dockerUp = true
    let up = FullScanner(home: dh, now: now)
    up.commandOutput = ds.commandOutput; up.scanSystemPaths = false
    let area = up.dockerAreaOnly()
    check(area.status?.running == true && area.items.contains { $0.id == "docker:buildcache" } && area.items.contains { $0.id == "docker:disk" }, "Docker açılınca önizleme yenilenir")

    // --- Simülatörler
    let devJSON = """
    {"devices":{
     "com.apple.CoreSimulator.SimRuntime.iOS-27-2":[
       {"udid":"P18","name":"iPhone 18 Pro","state":"Booted","isAvailable":true,"lastUsedAt":"2027-01-15T07:00:00Z","dataPathSize":4162527232},
       {"udid":"P15","name":"iPhone 15","state":"Shutdown","isAvailable":true,"lastUsedAt":"2026-10-01T10:00:00Z","dataPathSize":1000000000},
       {"udid":"PAD","name":"iPad Air","state":"Shutdown","isAvailable":true,"dataPathSize":300000}],
     "com.apple.CoreSimulator.SimRuntime.iOS-17-0":[
       {"udid":"OLD","name":"iPhone 14","state":"Shutdown","isAvailable":false,"dataPathSize":500000000}],
     "com.apple.CoreSimulator.SimRuntime.watchOS-11-0":[
       {"udid":"W1","name":"Apple Watch","state":"Shutdown","isAvailable":true,"lastUsedAt":"2025-01-01T10:00:00Z","dataPathSize":200000000}]}}
    """
    let rtJSON = """
    {"A":{"identifier":"A","platformIdentifier":"com.apple.platform.iphonesimulator","version":"27.2","sizeBytes":8315434484,"deletable":true,"lastUsedAt":"2027-01-15T07:00:00Z"},
     "B":{"identifier":"B","platformIdentifier":"com.apple.platform.iphonesimulator","version":"26.0","sizeBytes":7000000000,"deletable":true},
     "C":{"identifier":"C","platformIdentifier":"com.apple.platform.watchsimulator","version":"11.0","sizeBytes":3000000000,"deletable":true}}
    """
    let devs = SimulatorRules.parseDevices(Data(devJSON.utf8))
    let rts = SimulatorRules.parseRuntimes(Data(rtJSON.utf8))
    check(devs.count == 5 && devs.first { $0.udid == "P18" }?.booted == true && devs.first { $0.udid == "W1" }?.platform == "watchOS", "simctl cihazları ayrıştırma")
    check(rts.count == 3 && rts.first { $0.identifier == "C" }?.platform == "watchOS", "simctl sürümleri ayrıştırma")
    let sItems = SimulatorRules.items(devices: devs, runtimes: rts, now: now)
    func si(_ id: String) -> FullItem? { sItems.first { $0.id == id } }
    check(si("sim:unavailable")?.safety == .safe && si("sim:unavailable")?.bytes == 500_000_000, "kullanılamayan simülatörler: güvenli")
    check(si("sim:dev:P15")?.safety == .caution && si("sim:dev:P15")?.selected == false
          && si("sim:dev:P15")?.removal == .command(tool: "/usr/bin/xcrun", args: ["simctl", "delete", "P15"], fallbackTrash: false), "uzun süredir açılmamış cihaz: dikkat, simctl delete")
    check(si("sim:dev:PAD") != nil, "hiç açılmamış cihaz da listelenir")
    check(si("sim:dev:P18") == nil && si("sim:booted:P18")?.removal == FullRemoval.none, "açık iPhone 18 Pro silinmez/sıfırlanmaz")
    check(si("sim:dev:W1") == nil, "platformun tek cihazı (Apple Watch) her zaman kalır")
    check(!sItems.contains { if case .command(_, let a, _) = $0.removal { return a.contains("erase") } else { return false } }, "asla erase yok")
    check(si("sim:rt:A")?.removal == FullRemoval.none && si("sim:rt:B")?.safety == .caution
          && si("sim:rt:B")?.removal == .command(tool: "/usr/bin/xcrun", args: ["simctl", "runtime", "delete", "B"], fallbackTrash: false), "en yeni iOS sürümü kalır, eskisi dikkat")
    check(si("sim:rt:C")?.removal == FullRemoval.none, "watchOS'un tek sürümü kalır")
    check(sItems.allSatisfy { $0.area == .simulators }, "simülatör öğeleri alanında")

    // Tarayıcıda: simülatör önbelleği + cihaz desteği alana bağlanır.
    let shh = tmp + "/sim-home"
    func ws(_ rel: String, _ n: Int) { let p = shh + "/" + rel; try! fm.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true); _ = fm.createFile(atPath: p, contents: Data(count: n)) }
    ws("Library/Developer/CoreSimulator/Caches/dyld/x", 2_000_000)
    ws("Library/Developer/Xcode/iOS DeviceSupport/iPhone17,2 26.0 (23A1)/Symbols/x", 2_000_000)
    ws("Library/Developer/Xcode/iOS DeviceSupport/iPhone17,2 27.2.1 (24B156)/Symbols/x", 2_000_000)
    let ss = FullScanner(home: shh, now: now)
    ss.scanSystemPaths = false; ss.fdaProbe = { _ in .granted }
    ss.commandOutput = { tool, args in
        guard tool == "/usr/bin/xcrun" else { return nil }
        return args.contains("runtime") ? rtJSON : devJSON
    }
    let sr = ss.scan()
    let simArea = sr.items(area: .simulators)
    check(simArea.contains { $0.id == "sim:cache:Library/Developer/CoreSimulator/Caches" && $0.safety == .safe }, "simülatör önbelleği alanda, güvenli")
    check(simArea.contains { $0.id.hasPrefix("ds:") && $0.title.contains("26.0") && $0.safety == .safe }, "eski cihaz desteği simülatör alanına bağlı")
    check(sr.items(in: .ide).allSatisfy { $0.area == nil }, "alan öğeleri bölüm listesinde tekrar edilmez")

    // --- Yapay zekâ önbellekleri
    check(AICacheRules.isPartialDownload("abc.incomplete") && AICacheRules.isPartialDownload("sha256-1-partial-0") && AICacheRules.isPartialDownload("model.gguf.part")
          && !AICacheRules.isPartialDownload("model.safetensors"), "yarım indirme adları")
    check(AICacheRules.staleVersions(["0.170.0", "0.175.0", "0.160.1"], current: nil) == ["0.160.1", "0.170.0"], "eski sürümler: en yenisi kalır")
    check(AICacheRules.staleVersions(["0.170.0", "0.175.0"], current: "0.170.0") == ["0.175.0"], "eski sürümler: güncel (current) kalır")
    check(AICacheRules.staleVersions(["1.0"], current: nil).isEmpty, "tek sürüm: hiçbiri")
    let ah = tmp + "/ai-home"
    func wa(_ rel: String, _ n: Int) { let p = ah + "/" + rel; try! fm.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true); _ = fm.createFile(atPath: p, contents: Data(count: n)) }
    wa(".cache/huggingface/hub/models--org--m/blobs/aaa", 3_000_000)
    wa(".cache/huggingface/hub/models--org--m/blobs/bbb.incomplete", 1_500_000)
    wa(".cache/huggingface/hub/.locks/models--org--m/aaa.lock", 10)
    wa(".cache/huggingface/hub/models--org--m/refs/main", 0)
    try! "rev2".write(toFile: ah + "/.cache/huggingface/hub/models--org--m/refs/main", atomically: true, encoding: .utf8)
    try! fm.createDirectory(atPath: ah + "/.cache/huggingface/hub/models--org--m/snapshots/rev2", withIntermediateDirectories: true)
    try! fm.createSymbolicLink(atPath: ah + "/.cache/huggingface/hub/models--org--m/snapshots/rev2/model.bin", withDestinationPath: "../../blobs/aaa")
    wa(".codex/packages/app-server-daemon/releases/0.170.0/bin", 2_000_000)
    wa(".codex/packages/app-server-daemon/releases/0.175.0/bin", 2_000_000)
    try! fm.createSymbolicLink(atPath: ah + "/.codex/packages/app-server-daemon/current", withDestinationPath: "releases/0.175.0")
    wa(".cache/codex-runtimes/codex-primary-runtime/dependencies/x", 2_000_000)
    wa(".cache/codex-runtimes/codex-runtime-0.9/dependencies/x", 2_000_000)
    wa(".ollama/models/manifests/registry.ollama.ai/library/llama3/latest", 0)
    try! #"{"config":{"size":10},"layers":[{"size":4000000000}]}"#.write(toFile: ah + "/.ollama/models/manifests/registry.ollama.ai/library/llama3/latest", atomically: true, encoding: .utf8)
    try! fm.setAttributes([.modificationDate: now.addingTimeInterval(-90 * 86400)], ofItemAtPath: ah + "/.ollama/models/manifests/registry.ollama.ai/library/llama3/latest")
    let asx = FullScanner(home: ah, now: now)
    asx.runTools = false; asx.scanSystemPaths = false; asx.fdaProbe = { _ in .granted }
    let ar = asx.scan()
    let aiArea = ar.items(area: .ai)
    func ai(_ id: String) -> FullItem? { aiArea.first { $0.id == id } }
    check(ai("aiarea:partial")?.safety == .safe && ai("aiarea:partial")?.selected == true && ai("aiarea:partial")?.paths.count == 2, "yarım indirme + kilit: güvenli, seçili (\(ai("aiarea:partial")?.paths ?? []))")
    check(ai("aiarea:codexreleases")?.paths == [ah + "/.codex/packages/app-server-daemon/releases/0.170.0"] && ai("aiarea:codexreleases")?.safety == .safe, "Codex eski sürümü güvenli, güncel (current) kalır")
    check(ai("ai:codexruntime:codex-runtime-0.9")?.safety == .safe && ai("ai:codexruntimes")?.selected == false, "Codex eski çalışma zamanı güvenli; güncel olan seçili değil")
    let model = aiArea.first { $0.group == "Hugging Face" && $0.title.hasPrefix("model:") }
    check(model != nil && model?.selected == false, "HF modelinin kendisi asla önceden seçilmez")
    let oll = aiArea.first { $0.group == "Ollama" }
    check(oll?.safety == .suggest && oll?.selected == false && oll?.note.contains("gündür kullanılmadı") == true, "Ollama modeli: yalnızca öneri, kullanılmama süresiyle")
    check(aiArea.filter { $0.selected }.allSatisfy { $0.safety == .safe }, "AI alanında yalnızca güvenliler seçili")

    // --- Uygulama önbellekleri: açık uygulama eşleşmesi ve macOS hizmetleri
    let ch = tmp + "/caches-home"
    func wc(_ rel: String) { let p = ch + "/" + rel; try! fm.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true); _ = fm.createFile(atPath: p, contents: Data(count: 6_000_000)) }
    wc("Library/Caches/CloudKit/x"); wc("Library/Caches/GeoServices/x"); wc("Library/Caches/com.apple.mediaanalysisd/x"); wc("Library/Caches/Google/Chrome/x")
    wc("Library/Caches/com.example.tool/x")
    let cs = FullScanner(home: ch, now: now)
    cs.runTools = false; cs.scanSystemPaths = false; cs.fdaProbe = { _ in .granted }
    cs.runningBundleIDs = ["com.google.Chrome"]
    check(cs.isAppRunning("Google") && cs.isAppRunning("com.google.Chrome") && !cs.isAppRunning("com.example.tool"), "açık uygulama: klasör adı paket kimliğinin parçası")
    let cr = cs.scan()
    func cache(_ suffix: String) -> FullItem? { cr.items.first { $0.path?.hasSuffix(suffix) == true } }
    for n in ["CloudKit", "GeoServices", "com.apple.mediaanalysisd"] {
        check(cache("Caches/" + n)?.removal == FullRemoval.none && cache("Caches/" + n)?.selected == false, "macOS hizmeti önbelleği silinmez, seçili gelmez: \(n)")
    }
    check(cache("Caches/Google")?.safety == .caution && cache("Caches/Google")?.selected == false, "Chrome açıkken Google önbelleği: dikkat")
    check(cache("Caches/com.example.tool")?.safety == .safe, "kapalı uygulamanın önbelleği güvenli")

    // --- Silme: açık dosyalar bırakılır, gerisi Çöp'e; araç komutları ev klasöründe çalışır.
    let eh = tmp + "/exec-home"
    func we(_ rel: String) { let p = eh + "/" + rel; try! fm.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true); _ = fm.createFile(atPath: p, contents: Data(count: 1_000_000)) }
    we("Library/Caches/Google/Chrome/Default/GPUCache/index"); we("Library/Caches/Google/Chrome/Default/GPUCache/data_1")
    we("Library/Caches/Google/Chrome/Default/Cache/f_0001"); we("Library/Caches/Google/Chrome/Default/Cache/f_0002")
    let openIdx = OpenFileIndex(open: [eh + "/Library/Caches/Google/Chrome/Default/GPUCache/index"], cwds: [])
    let ex = FullScanExecutor(home: eh, neverTouch: [])
    ex.snapshotProvider = { SystemSnapshot(openFiles: openIdx, processes: ProcessList(procs: [])) }
    var trashed: [String] = []
    ex.trashHandler = { url in trashed.append(url.path); try fm.removeItem(at: url) }
    var gItem = FullItem(section: .apps, group: "Google", title: "Chrome", path: eh + "/Library/Caches/Google", bytes: 4_000_000, explain: "", safety: .safe, removal: .trash)
    gItem.selected = true
    let res = ex.run([gItem])
    check(res.first?.status == .trashed && (res.first?.bytes ?? 0) >= 3_000_000, "açık bir dosya varken gerisi Çöp'e taşınır (\(res.first?.message ?? ""))")
    check(fm.fileExists(atPath: eh + "/Library/Caches/Google/Chrome/Default/GPUCache/index") && !fm.fileExists(atPath: eh + "/Library/Caches/Google/Chrome/Default/GPUCache/data_1")
          && !fm.fileExists(atPath: eh + "/Library/Caches/Google/Chrome/Default/Cache"), "yalnızca açık dosya kaldı")
    check(res.first?.message.contains("1 açık dosya") == true, "bırakılan açık dosya sayısı bildirilir")
    var cmdItem = FullItem(section: .packages, group: "pnpm", title: "pnpm", path: nil, bytes: 0, explain: "", safety: .safe,
                           removal: .command(tool: "/bin/sh", args: ["-c", "pwd > cwd.txt"], fallbackTrash: false))
    cmdItem.selected = true
    let cres = ex.run([cmdItem])
    let cwd = (try? String(contentsOfFile: eh + "/cwd.txt", encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
    check(cres.first?.status == .command && cwd.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path } == URL(fileURLWithPath: eh).resolvingSymlinksInPath().path,
          "araç komutu ev klasöründe çalışır, '/' değil (EROFS düzeltmesi): \(cwd ?? "-")")
    var uvLike = FullItem(section: .packages, group: "uv", title: "uv", path: eh + "/Library/Caches/Google/Chrome/Default/GPUCache", bytes: 0, explain: "", safety: .safe,
                          removal: .command(tool: "/usr/bin/true", args: [], fallbackTrash: false))
    uvLike.selected = true
    check(ex.run([uvLike]).first?.status == .command, "araç komutu açık dosya yüzünden atlanmaz (araç kendisi yönetir)")
}

// MARK: Dil
do {
    check(L10n.isTurkish, "test ortamı Türkçe")
    check(L("%@ dk", 5) == "5 dk", "yer tutucu")
    var bad: [String] = []
    for (k, v) in L10n.en where k.components(separatedBy: "%@").count != v.components(separatedBy: "%@").count { bad.append(k) }
    check(bad.isEmpty, "İngilizce çeviriler aynı sayıda %@ içerir: \(bad)")
    check(L10n.en.values.allSatisfy { !$0.isEmpty }, "boş çeviri yok")
}

try? fm.removeItem(atPath: tmp)
print(failures == 0 ? "✔ \(passed) test geçti" : "✖ \(failures) başarısız, \(passed) geçti")
exit(failures == 0 ? 0 : 1)
