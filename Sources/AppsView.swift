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

    /// İzin hatası veren öğeleri yönetici parolasıyla (macOS'un kendi penceresi) kullanıcının Çöp'üne taşır.
    static func adminTrash(_ paths: [String]) -> [String: String] {
        let trash = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash").path
        let script = AppUninstaller.adminTrashScript(paths, trashDir: trash)
        let esc = script.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let r = Shell.run("/usr/bin/osascript", ["-e", "do shell script \"\(esc)\" with administrator privileges"], timeout: 300)
        guard r.succeeded else {
            let why = r.stderr.contains("-128") ? L("parola girilmedi") : String(r.stderr.suffix(160))
            return Dictionary(uniqueKeysWithValues: paths.map { ($0, why) })
        }
        return Dictionary(uniqueKeysWithValues: paths.filter { FileManager.default.fileExists(atPath: $0) }.map { ($0, L("taşınamadı")) })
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
    @Published var note: String?

    var onScan: () -> Void = {}
    var onPick: () -> Void = {}
    var onPlan: (AppRecord) -> Void = { _ in }
    var onUninstall: () -> Void = {}
    var onReveal: (String) -> Void = { _ in }
    var onOpenPage: () -> Void = {}

    var busy: Bool { scanning || planning || removing }
    var selectedBytes: Int64 { plan.filter { $0.selected }.reduce(0) { $0 + $1.bytes } }
    var selectedCount: Int { plan.filter { $0.selected }.count }

    func toggle(_ id: String, _ on: Bool) {
        guard let i = plan.firstIndex(where: { $0.id == id }) else { return }
        plan[i].selected = on
        confirming = false
    }

    func clearTarget() { target = nil; plan = []; confirming = false }
}

// MARK: - Tools kartı

struct AppsToolCard: View {
    @ObservedObject var apps: AppsModel
    let open: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("Uygulamalar")).font(.system(size: 12, weight: .semibold))
            Text(L("Uzun süredir açmadığın uygulamaları gör; istediğini tüm kalıntılarıyla Çöp'e taşı."))
                .font(.system(size: 10)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                SmallButton(title: L("Kullanılmayanları bul"), icon: "clock.arrow.circlepath", prominent: true) { open(); apps.onScan() }
                SmallButton(title: L("Uygulama kaldır…"), icon: "trash", prominent: false) { open(); apps.onPick() }
                Spacer()
            }
        }
        .cardStyle()
    }
}

// MARK: - Sayfa

struct AppsPage: View {
    @ObservedObject var model: PanelModel
    var body: some View {
        let apps = model.apps
        return VStack(alignment: .leading, spacing: 10) {
            Button(action: { model.page = .main }) { Label(L("Geri"), systemImage: "chevron.left") }
                .buttonStyle(.plain).foregroundColor(.secondary).font(.system(size: 12, weight: .medium))
            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 10) {
                    if apps.target != nil {
                        UninstallCard(apps: apps)
                    }
                    UnusedAppsCard(apps: apps)
                }
                .padding(.trailing, 4)
            }
            .frame(height: 470)
        }
    }
}

private struct UnusedAppsCard: View {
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
                SmallButton(title: L("Başka uygulama…"), icon: "plus.app", prominent: false) { apps.onPick() }
            }
            Text(L("Yalnızca listelenir, hiçbir şey kendiliğinden silinmez. Apple uygulamaları ve şu an açık olanlar gösterilmez."))
                .font(.system(size: 9)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            if let n = apps.note { Text(n).font(.system(size: 10)).foregroundColor(.orange).fixedSize(horizontal: false, vertical: true) }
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

private struct UninstallCard: View {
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
