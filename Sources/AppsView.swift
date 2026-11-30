import SwiftUI
import AppKit

// Tools › Uygulamalar: uzun süredir açılmayan uygulamalar (yalnızca liste) + Uygulama Kaldırıcı (onaylı, Çöp'e).

enum AppQuitter {
    /// Uygulamayı nazikçe kapatır; 10 sn içinde kapanmazsa false.
    static func quit(_ bundleID: String) -> Bool {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        guard !apps.isEmpty else { return true }
        apps.forEach { _ = $0.terminate() }
        let until = Date().addingTimeInterval(10)
        while Date() < until {
            if apps.allSatisfy({ $0.isTerminated }) { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        return apps.allSatisfy { $0.isTerminated }
    }

    static func isRunning(_ bundleID: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    /// İzin hatası veren öğeler için sırayla: NSWorkspace.recycle → Finder ("delete", gerekirse parola sorar) →
    /// yönetici parolasıyla mv. Her yol ayrı denenir; sonuç dosyanın hâlâ var olup olmadığına bakılarak verilir.
    static func adminTrash(_ paths: [String]) -> [String: String] {
        let fm = FileManager.default
        func remaining(_ ps: [String]) -> [String] { ps.filter { fm.fileExists(atPath: $0) } }
        var left = paths
        // 1) NSWorkspace (Finder ile aynı dosya işlemi).
        let done = DispatchSemaphore(value: 0)
        var finished = false
        NSWorkspace.shared.recycle(left.map { URL(fileURLWithPath: $0) }) { _, _ in finished = true; done.signal() }
        if Thread.isMainThread {
            let until = Date().addingTimeInterval(30)
            while !finished && Date() < until { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
        } else {
            _ = done.wait(timeout: .now() + 30)
        }
        left = remaining(left)
        if !left.isEmpty {
            // 2) Finder: korunan kapsayıcıları (~/Library/Containers) taşıyabilen tek yol; yönetici gerekirse kendisi sorar.
            let r = Shell.run("/usr/bin/osascript", ["-e", AppUninstaller.finderTrashScript(left)], timeout: 300)
            if !r.succeeded { Log.warn("Kaldırıcı: Finder ile taşıma: \(r.stderr.trimmingCharacters(in: .whitespacesAndNewlines).suffix(200))") }
            left = remaining(left)
        }
        let containers = left.filter { $0.contains("/Library/Containers/") || $0.contains("/Library/Group Containers/") }
        let others = left.filter { !containers.contains($0) }
        var cancelled = false
        if !others.isEmpty {
            // 3) Yönetici parolası (macOS penceresi) — /Library altındaki root dosyaları için.
            let trash = fm.homeDirectoryForCurrentUser.appendingPathComponent(".Trash").path
            let script = AppUninstaller.adminTrashScript(others, trashDir: trash)
            let esc = script.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            let r = Shell.run("/usr/bin/osascript", ["-e", "do shell script \"\(esc)\" with administrator privileges"], timeout: 300)
            cancelled = r.stderr.contains("-128")
            left = remaining(left)
        }
        var out: [String: String] = [:]
        for p in left {
            if containers.contains(p) {
                out[p] = L("macOS uygulama verisini koruyor: Finder'da göster ile açıp Çöp'e sürükle ya da Workstation'a Tam Disk Erişimi ver")
            } else {
                out[p] = cancelled ? L("parola girilmedi") : L("taşınamadı")
            }
        }
        return out
    }
}

final class AppsModel: ObservableObject {
    @Published var days: Int = {
        let d = UserDefaults.standard.integer(forKey: UnusedAppRules.defaultsKey)
        return UnusedAppRules.clampDays(d == 0 ? UnusedAppRules.defaultDays : d)
    }() {
        didSet { UserDefaults.standard.set(days, forKey: UnusedAppRules.defaultsKey) }
    }
    @Published var unused: [AppRecord]?
    @Published var scanning = false
    @Published var target: AppRecord?
    @Published var plan: [LeftoverItem] = []
    @Published var planning = false
    @Published var removing = false
    @Published var confirming = false
    @Published var targetRunning = false
    @Published var note: String? { didSet { noteIsError = false } }
    @Published var noteIsError = false
    @Published var dropTargeted = false

    var onScan: () -> Void = {}
    var onPick: () -> Void = {}
    var onPlan: (AppRecord) -> Void = { _ in }
    var onUninstall: () -> Void = {}
    var onReveal: (String) -> Void = { _ in }
    var onOpenPage: () -> Void = {}
    var onDropApp: (URL) -> Void = { _ in }

    var busy: Bool { scanning || planning || removing }
    var selectedBytes: Int64 { plan.filter { $0.selected }.reduce(0) { $0 + $1.bytes } }
    var selectedCount: Int { plan.filter { $0.selected }.count }

    func toggle(_ id: String, _ on: Bool) {
        guard let i = plan.firstIndex(where: { $0.id == id }) else { return }
        plan[i].selected = on
        confirming = false
    }

    func clearTarget() { target = nil; plan = []; confirming = false; Self.savePending(nil, []) }

    // Yarım kalan kaldırma (ör. korunan kapsayıcılar taşınamadı): pencere yeniden açılınca kalanlar geri gelir.
    struct Pending: Codable { var app: AppRecord; var items: [LeftoverItem] }
    static let pendingKey = "uninstallPending"
    static func savePending(_ app: AppRecord?, _ items: [LeftoverItem]) {
        if let a = app, !items.isEmpty, let d = try? JSONEncoder().encode(Pending(app: a, items: items)) {
            UserDefaults.standard.set(d, forKey: pendingKey)
        } else {
            UserDefaults.standard.removeObject(forKey: pendingKey)
        }
    }
    static func loadPending() -> Pending? {
        guard let d = UserDefaults.standard.data(forKey: pendingKey), var p = try? JSONDecoder().decode(Pending.self, from: d) else { return nil }
        p.items = p.items.filter { FileManager.default.fileExists(atPath: $0.path) }
        return p.items.isEmpty ? nil : p
    }
}

// MARK: - Tools kartı

struct AppsToolCard: View {
    @ObservedObject var apps: AppsModel
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("Uygulamalar")).font(.system(size: 12, weight: .semibold))
            Text(L("Uzun süredir açmadığın uygulamaları gör; istediğini tüm kalıntılarıyla Çöp'e taşı."))
                .font(.system(size: 10)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                SmallButton(title: L("Kullanılmayanları bul"), icon: "clock.arrow.circlepath", prominent: true) { apps.onOpenPage(); apps.onScan() }
                SmallButton(title: L("Kaldırıcı"), icon: "trash", prominent: false) { apps.onOpenPage() }
                Spacer()
            }
        }
        .cardStyle()
    }
}

// MARK: - Pencere (popover değil: dosya seçici ve onay penceresi paneli kapatmasın)

struct UninstallerWindowView: View {
    @ObservedObject var apps: AppsModel

    var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 12) {
                AppDropZone(apps: apps)
                if apps.target != nil { UninstallCard(apps: apps) }
                UnusedAppsCard(apps: apps)
            }
            .padding(16)
        }
        .frame(minWidth: 460, idealWidth: 480, minHeight: 520, idealHeight: 640)
        .background(VisualEffectBackground().ignoresSafeArea())
        .preferredColorScheme(.dark)
        .onDrop(of: [.fileURL], isTargeted: Binding(get: { apps.dropTargeted }, set: { apps.dropTargeted = $0 })) { providers in
            guard let p = providers.first else { return false }
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                guard let u = url else { return }
                DispatchQueue.main.async { apps.onDropApp(u) }
            }
            return true
        }
    }
}

private struct AppDropZone: View {
    @ObservedObject var apps: AppsModel
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "square.and.arrow.down.on.square").font(.system(size: 22)).foregroundColor(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(L("Kaldırmak istediğin uygulamayı buraya sürükle")).font(.system(size: 12, weight: .semibold))
                Text(L("ya da seç; önce tüm kalıntılar listelenir, sen onaylamadan hiçbir şey taşınmaz."))
                    .font(.system(size: 10)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            SmallButton(title: L("Uygulama seç…"), icon: "plus.app", prominent: true) { apps.onPick() }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10)
            .strokeBorder(apps.dropTargeted ? Color.accentColor : Color.white.opacity(0.2), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
    }
}

struct UnusedAppsCard: View {
    @ObservedObject var apps: AppsModel
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(L("Uzun süredir açılmayan uygulamalar")).font(.system(size: 12, weight: .semibold))
                Spacer()
                if apps.scanning { ProgressView().controlSize(.small) }
            }
            HStack(spacing: 6) {
                Text(L("Eşik:")).font(.system(size: 10)).foregroundColor(.secondary)
                Stepper(value: Binding(get: { apps.days }, set: { apps.days = UnusedAppRules.clampDays($0) }),
                        in: UnusedAppRules.minDays...UnusedAppRules.maxDays, step: 30) {
                    Text(L("%@ gün", apps.days)).font(.system(size: 10, weight: .medium).monospacedDigit())
                }
                .controlSize(.small)
                Spacer()
                SmallButton(title: L("Tara"), icon: "magnifyingglass", prominent: apps.unused == nil) { apps.onScan() }
            }
            Text(L("Yalnızca listelenir, hiçbir şey kendiliğinden silinmez. Apple uygulamaları ve şu an açık olanlar gösterilmez."))
                .font(.system(size: 9)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            if let n = apps.note {
                Text(n).font(.system(size: 10)).foregroundColor(apps.noteIsError ? .orange : .green).fixedSize(horizontal: false, vertical: true)
            }
            if let list = apps.unused {
                if list.isEmpty {
                    Text(L("%@ günden uzun süredir açılmayan uygulama yok.", apps.days)).font(.system(size: 10)).foregroundColor(.secondary)
                } else {
                    Text(L("%@ uygulama · %@", list.count, CleanerFormat.bytes(list.reduce(0) { $0 + $1.bytes })))
                        .font(.system(size: 10, weight: .medium)).foregroundColor(.accentColor)
                    ForEach(list) { (a: AppRecord) in UnusedAppRow(apps: apps, app: a) }
                }
            }
        }
        .cardStyle()
    }
}

private struct UnusedAppRow: View {
    @ObservedObject var apps: AppsModel
    let app: AppRecord
    var body: some View {
        let when: String = app.lastUsed.map { L("son açılma %@", CleanerRules.ageText($0)) }
            ?? L("hiç açılmamış (eklenme %@)", CleanerRules.ageText(app.added ?? app.modified))
        return HStack(spacing: 6) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.path)).resizable().frame(width: 18, height: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(app.name).font(.system(size: 11, weight: .medium)).lineLimit(1)
                Text(when).font(.system(size: 9)).foregroundColor(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            Text(CleanerFormat.bytes(app.bytes)).font(.system(size: 10).monospacedDigit()).foregroundColor(.secondary)
            Button(action: { apps.onPlan(app) }) { Image(systemName: "trash").font(.system(size: 10)) }
                .buttonStyle(.plain).foregroundColor(.secondary).disabled(apps.busy)
                .help(L("Kaldır… (önce kalıntıları gösterir)"))
        }
        .help(app.path)
    }
}

struct UninstallCard: View {
    @ObservedObject var apps: AppsModel
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let a = apps.target {
                HStack(spacing: 8) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: a.path)).resizable().frame(width: 28, height: 28)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(L("%@ kaldırılacak", a.name)).font(.system(size: 12, weight: .semibold))
                        Text(a.bundleID + (a.version.isEmpty ? "" : " · " + a.version)).font(.system(size: 9)).foregroundColor(.secondary)
                    }
                    Spacer()
                    Button(action: { apps.clearTarget() }) { Image(systemName: "xmark") }.buttonStyle(.plain).foregroundColor(.secondary)
                }
                if apps.planning {
                    HStack { ProgressView().controlSize(.small); Text(L("Kalıntılar aranıyor…")).font(.system(size: 10)) }
                } else {
                    Text(L("Uygulama ve bulunan tüm dosyaları seçili. İstemediklerinin işaretini kaldır. Hepsi Çöp Sepeti'ne gider, geri alabilirsin."))
                        .font(.system(size: 9)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                    ForEach(apps.plan) { (i: LeftoverItem) in LeftoverRow(apps: apps, item: i) }
                    if apps.targetRunning {
                        InfoRow(icon: "exclamationmark.triangle", text: L("Uygulama şu an açık; taşımadan önce kapatılacak."))
                            .font(.system(size: 10))
                    }
                    if apps.removing {
                        HStack { ProgressView().controlSize(.small); Text(L("Çöp'e taşınıyor…")).font(.system(size: 10)) }
                    } else if apps.confirming {
                        Text(L("%@ öğe (%@) Çöp Sepeti'ne taşınacak. Emin misin?", apps.selectedCount, CleanerFormat.bytes(apps.selectedBytes)))
                            .font(.system(size: 11, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                        HStack {
                            SmallButton(title: L("Vazgeç"), icon: "xmark", prominent: false) { apps.confirming = false }
                            Spacer()
                            SmallButton(title: L("Evet, kaldır"), icon: "checkmark", prominent: true) { apps.confirming = false; apps.onUninstall() }
                        }
                    } else {
                        StartButton(title: L("Çöp'e taşı (%@)", CleanerFormat.bytes(apps.selectedBytes)), systemImage: "trash",
                                    tint: .red, disabled: apps.selectedCount == 0 || apps.busy) { apps.confirming = true }
                    }
                }
            }
        }
        .cardStyle()
    }
}

private struct LeftoverRow: View {
    @ObservedObject var apps: AppsModel
    let item: LeftoverItem
    var body: some View {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let a = apps, id = item.id
        let sel = Binding<Bool>(get: { a.plan.first { $0.id == id }?.selected ?? false }, set: { a.toggle(id, $0) })
        return HStack(alignment: .top, spacing: 6) {
            Toggle("", isOn: sel).toggleStyle(.checkbox).labelsHidden().controlSize(.small)
            VStack(alignment: .leading, spacing: 1) {
                Text(PathGuard.display(item.path, home: home)).font(.system(size: 10, weight: .medium)).lineLimit(1).truncationMode(.middle)
                Text(item.kind == "app" ? L("uygulama") : item.kind + (item.system ? L(" · yönetici izni") : ""))
                    .font(.system(size: 9)).foregroundColor(.secondary)
            }
            Spacer(minLength: 4)
            Text(item.unreadable ? "?" : CleanerFormat.bytes(item.bytes)).font(.system(size: 10).monospacedDigit()).foregroundColor(.secondary)
                .help(item.unreadable ? L("macOS bu klasörün boyutunu okumaya izin vermiyor") : "")
            Button(action: { apps.onReveal(item.path) }) { Image(systemName: "magnifyingglass").font(.system(size: 9)) }
                .buttonStyle(.plain).foregroundColor(.secondary).help(L("Finder'da göster"))
        }
        .help(item.path)
    }
}
