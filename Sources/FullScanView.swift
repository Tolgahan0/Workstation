import SwiftUI
import AppKit

// Tam disk taraması penceresi: arka planda tarama (ilerleme), bölüm toplamları, "En büyük kazanç",
// öğe öğe seçim (yalnızca "güvenli" olanlar önceden seçili), toplamı gösteren onay ve öğe öğe sonuçlar.

final class FullScanModel: ObservableObject {
    @Published var report: FullScanReport?
    @Published var scanning = false
    @Published var cleaning = false
    @Published var stage = ""
    @Published var fraction: Double = 0
    @Published var results: [FullItemResult] = []
    @Published var confirming = false
    @Published var expanded: Set<FullSection> = []
    @Published var note: String?
    /// Canlı Tam Disk Erişimi yoklaması (pencere açılınca, uygulama öne gelince ve her taramada yenilenir).
    @Published var fda: FDAStatus = .unknown
    /// İzin istendi ama yeniden açılışta hâlâ yok: tek seferlik düzeltme talimatı.
    @Published var fdaHint: String?
    /// Güvenli temizlik alanları: onay bekleyen alan, açık listeler, Docker başlatma durumu.
    @Published var areaConfirm: SafeArea?
    @Published var expandedAreas: Set<SafeArea> = []
    @Published var dockerStarting = false
    @Published var dockerStartedByUs = false
    @Published var stopDockerAfter = true
    @Published var dockerNote: String?
    /// Son temizliğin gerçek sonucu (Çöp'e taşınan, araçla silinen, disk boş alanı değişimi).
    @Published var freedSummary: String?

    var onScan: () -> Void = {}
    var onCancel: () -> Void = {}
    var onClean: () -> Void = {}
    var onSave: () -> Void = {}
    var onGrantFDA: () -> Void = {}
    var onCleanArea: (SafeArea) -> Void = { _ in }
    var onDockerStart: () -> Void = {}
    var onDockerStop: () -> Void = {}

    var busy: Bool { scanning || cleaning }

    func toggle(_ id: String, _ on: Bool) {
        guard var r = report, let i = r.items.firstIndex(where: { $0.id == id }), r.items[i].removable else { return }
        r.items[i].selected = on
        report = r
    }

    func setAll(_ s: FullSection?, safety: FullSafety?, _ on: Bool) {
        guard var r = report else { return }
        for i in r.items.indices where r.items[i].removable && (s == nil || r.items[i].section == s) && (safety == nil || r.items[i].safety == safety) {
            r.items[i].selected = on
        }
        report = r
    }

    func setArea(_ a: SafeArea, safeOnly: Bool, _ on: Bool) {
        guard var r = report else { return }
        for i in r.items.indices where r.items[i].removable && r.items[i].area == a && (!safeOnly || r.items[i].safety == .safe) {
            r.items[i].selected = on
        }
        report = r
    }

    func resetSelection() {
        guard var r = report else { return }
        for i in r.items.indices { r.items[i].selected = FullRules.preselect(safety: r.items[i].safety, removal: r.items[i].removal) }
        report = r
    }
}

struct FullScanWindowView: View {
    @ObservedObject var model: FullScanModel
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            FullScanHeader(model: model).padding(.horizontal, 18).padding(.top, 30).padding(.bottom, 10)
            Divider()
            if let r = model.report {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        FullScanSummary(model: model, report: r)
                        if !model.results.isEmpty { FullScanResults(results: model.results, summary: model.freedSummary) }
                        ForEach(SafeArea.allCases, id: \.self) { a in SafeAreaCard(model: model, report: r, area: a) }
                        FullScanTopGains(model: model, report: r)
                        ForEach(FullSection.allCases, id: \.self) { s in
                            if !r.items(in: s).isEmpty { FullScanSectionView(model: model, report: r, section: s) }
                        }
                        Text(L("Yollar silinmeden hemen önce yeniden denetlenir: açık dosyası olan, korunan ya da artık olmayan öğeler atlanır. Çöp Sepeti'ne taşınanlar Çöp boşaltılınca yer açar."))
                            .font(.system(size: 10)).foregroundColor(.secondary).padding(.bottom, 8)
                    }
                    .padding(16)
                }
                Divider()
                FullScanFooter(model: model, report: r).padding(12)
            } else {
                FullScanEmpty(model: model)
            }
        }
        .frame(minWidth: 700, minHeight: 560)
        .background(Color(NSColor.windowBackgroundColor))
    }
}

private struct FullScanHeader: View {
    @ObservedObject var model: FullScanModel
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "internaldrive").font(.system(size: 20, weight: .semibold)).foregroundColor(.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Tam disk taraması")).font(.system(size: 16, weight: .bold))
                    Text(diskLine).font(.system(size: 11)).foregroundColor(.secondary)
                    FDAStatusLine(model: model)
                }
                Spacer()
                if model.busy {
                    Button(action: model.onCancel) { Label(L("Durdur"), systemImage: "stop.fill") }
                } else {
                    if model.report != nil {
                        Button(action: model.onSave) { Label(L("Raporu kaydet"), systemImage: "square.and.arrow.down") }
                    }
                    Button(action: model.onScan) { Label(model.report == nil ? L("Tara") : L("Yeniden tara"), systemImage: "magnifyingglass") }
                        .keyboardShortcut(.defaultAction)
                }
            }
            if model.busy {
                ProgressView(value: model.fraction).progressViewStyle(.linear)
                Text(model.stage).font(.system(size: 11)).foregroundColor(.secondary).lineLimit(1)
            } else if let n = model.note {
                Text(n).font(.system(size: 11)).foregroundColor(.secondary)
            }
        }
    }

    var diskLine: String {
        guard let r = model.report, let f = r.diskFree, let t = r.diskTotal else { return L("Geliştirici önbellekleri, yapay zekâ modelleri, sürüm yöneticileri, uygulama önbellekleri ve büyük bilinmeyenler.") }
        var s = L("Boş %@ / %@", CleanerRules.formatBytes(f), CleanerRules.formatBytes(t))
        if let p = r.purgeable, p > 1_000_000_000 { s += L(" · macOS'un kendisinin boşaltabileceği (purgeable) ≈ %@", CleanerRules.formatBytes(p)) }
        return s
    }
}

private struct FullScanEmpty: View {
    @ObservedObject var model: FullScanModel
    var body: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "magnifyingglass.circle").font(.system(size: 46)).foregroundColor(.secondary)
            Text(L("Her şeyi tara")).font(.system(size: 15, weight: .semibold))
            Text(L("JetBrains, VS Code/Cursor, Xcode, Android, npm/pnpm/yarn, pip/conda, Cargo, Go, Homebrew, Docker, Hugging Face, Ollama, LM Studio, nvm/pyenv/rustup… ve hiçbir kurala uymayan büyük klasörler. Tarama hiçbir şey silmez."))
                .font(.system(size: 11)).foregroundColor(.secondary).multilineTextAlignment(.center).frame(maxWidth: 480)
            if !model.busy { Button(action: model.onScan) { Label(L("Taramayı başlat"), systemImage: "play.fill") }.controlSize(.large) }
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}

private struct SafetyBadge: View {
    let safety: FullSafety
    var body: some View {
        let c: Color = safety == .safe ? .green : (safety == .caution ? .orange : .gray)
        Text(safety.label)
            .font(.system(size: 9, weight: .semibold))
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(RoundedRectangle(cornerRadius: 4).fill(c.opacity(0.18)))
            .foregroundColor(c)
    }
}

private struct FullScanSummary: View {
    @ObservedObject var model: FullScanModel
    let report: FullScanReport
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Kaldırılabilir")).font(.system(size: 10)).foregroundColor(.secondary)
                    Text(CleanerRules.formatBytes(report.reclaimable)).font(.system(size: 22, weight: .bold))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Seçili")).font(.system(size: 10)).foregroundColor(.secondary)
                    Text(CleanerRules.formatBytes(report.selectedBytes)).font(.system(size: 22, weight: .bold)).foregroundColor(.accentColor)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(L("%@ dosya · %@ tarandı", report.scannedFiles, CleanerRules.formatBytes(report.scannedBytes)))
                    Text(L("%@ sn", Int(report.duration)) + (report.cancelled ? L(" · durduruldu") : ""))
                }
                .font(.system(size: 10)).foregroundColor(.secondary)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8)], alignment: .leading, spacing: 6) {
                ForEach(FullSection.allCases, id: \.self) { s in
                    if report.seen(s) > 0 {
                        HStack(spacing: 5) {
                            Image(systemName: s.icon).frame(width: 14)
                            Text(s.title).lineLimit(1)
                            Spacer(minLength: 2)
                            Text(CleanerRules.formatBytes(s == .unknown ? report.seen(s) : report.total(s))).fontWeight(.semibold)
                        }
                        .font(.system(size: 10))
                        .padding(6)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.05)))
                    }
                }
            }
            HStack(spacing: 10) {
                SafetyBadge(safety: .safe); Text(L("önceden seçili, yeniden oluşur")).font(.system(size: 10)).foregroundColor(.secondary)
                SafetyBadge(safety: .caution); Text(L("silinebilir ama emin ol")).font(.system(size: 10)).foregroundColor(.secondary)
                SafetyBadge(safety: .suggest); Text(L("öneri / yalnızca rapor")).font(.system(size: 10)).foregroundColor(.secondary)
            }
            FDADeniedBox(model: model, report: report)
            ForEach(report.notes, id: \.self) { n in Text("• " + n).font(.system(size: 10)).foregroundColor(.secondary) }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.04)))
    }
}

private struct FullScanTopGains: View {
    @ObservedObject var model: FullScanModel
    let report: FullScanReport
    var body: some View {
        let top = report.topGains(12)
        return VStack(alignment: .leading, spacing: 6) {
            Label(L("En büyük kazanç"), systemImage: "chart.bar.fill").font(.system(size: 13, weight: .semibold))
            ForEach(top) { it in
                HStack(spacing: 8) {
                    Toggle("", isOn: Binding(get: { it.selected }, set: { model.toggle(it.id, $0) })).labelsHidden().toggleStyle(.checkbox)
                    Text(CleanerRules.formatBytes(it.bytes)).font(.system(size: 11, weight: .semibold).monospacedDigit()).frame(width: 70, alignment: .trailing)
                    SafetyBadge(safety: it.safety)
                    Text("\(it.group): \(it.title)").font(.system(size: 11)).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Text(it.section.title).font(.system(size: 9)).foregroundColor(.secondary).lineLimit(1)
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.04)))
    }
}

private struct FullScanSectionView: View {
    @ObservedObject var model: FullScanModel
    let report: FullScanReport
    let section: FullSection
    var body: some View {
        let list = report.items(in: section)
        let open = model.expanded.contains(section)
        return VStack(alignment: .leading, spacing: 6) {
            Button(action: { if open { model.expanded.remove(section) } else { model.expanded.insert(section) } }) {
                HStack(spacing: 8) {
                    Image(systemName: open ? "chevron.down" : "chevron.right").font(.system(size: 10, weight: .bold)).frame(width: 12)
                    Image(systemName: section.icon).frame(width: 16)
                    Text(section.title).font(.system(size: 13, weight: .semibold))
                    Text(L("%@ öğe", list.count)).font(.system(size: 10)).foregroundColor(.secondary)
                    Spacer()
                    Text(CleanerRules.formatBytes(section == .unknown ? report.seen(section) : report.total(section))).font(.system(size: 12, weight: .semibold).monospacedDigit())
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open {
                HStack(spacing: 8) {
                    Button(L("Güvenlileri seç")) { model.setAll(section, safety: .safe, true) }
                    Button(L("Tümünü bırak")) { model.setAll(section, safety: nil, false) }
                }
                .controlSize(.small)
                ForEach(list) { it in FullItemRow(model: model, item: it, home: report.home) }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.04)))
    }
}

private struct FullItemRow: View {
    @ObservedObject var model: FullScanModel
    let item: FullItem
    let home: String
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Toggle("", isOn: Binding(get: { item.selected }, set: { model.toggle(item.id, $0) }))
                .labelsHidden().toggleStyle(.checkbox).disabled(!item.removable || model.busy)
                .help(item.removable ? "" : L("Yalnızca rapor: buradan silinmez"))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(CleanerRules.formatBytes(item.bytes)).font(.system(size: 11, weight: .semibold).monospacedDigit()).frame(width: 64, alignment: .leading)
                    SafetyBadge(safety: item.safety)
                    Text(item.group == item.title ? item.title : "\(item.group) · \(item.title)").font(.system(size: 11, weight: .medium)).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 4)
                    if let d = item.lastUsed { Text(L("son: %@", CleanerRules.ageText(d))).font(.system(size: 9)).foregroundColor(.secondary) }
                    if let p = item.allPaths.first {
                        Button(action: { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p)]) }) { Image(systemName: "magnifyingglass") }
                            .buttonStyle(.borderless).help(L("Finder'da göster"))
                    }
                    if case .openApp(let bid, let name)? = item.action {
                        Button(action: {
                            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid) { NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) }
                        }) { Label(L("%@ uygulamasını aç", name), systemImage: "arrow.up.forward.app") }
                            .buttonStyle(.borderless).font(.system(size: 10))
                    } else if item.action == .revealFinder, let p = item.allPaths.first {
                        Button(action: { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p)]) }) { Label(L("Finder'da göster"), systemImage: "folder") }
                            .buttonStyle(.borderless).font(.system(size: 10))
                    }
                }
                if let p = item.path {
                    Text(PathGuard.display(p, home: home)).font(.system(size: 9, design: .monospaced)).foregroundColor(.secondary).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                } else if item.paths.count > 1 {
                    Text(L("%@ klasör", item.paths.count) + " · " + PathGuard.display((item.paths[0] as NSString).deletingLastPathComponent, home: home))
                        .font(.system(size: 9, design: .monospaced)).foregroundColor(.secondary).lineLimit(1).truncationMode(.middle)
                }
                Text(item.explain + (item.note.isEmpty ? "" : " — " + item.note))
                    .font(.system(size: 10)).foregroundColor(item.note.contains(L("kullanmıyorsun")) ? .orange : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 3)
    }
}

private struct FullScanResults: View {
    let results: [FullItemResult]
    var summary: String? = nil
    var body: some View {
        let freed = results.filter { $0.status == .trashed || $0.status == .command }.reduce(Int64(0)) { $0 + $1.bytes }
        return VStack(alignment: .leading, spacing: 4) {
            Label(L("Sonuç: %@ açıldı/Çöp'e taşındı", CleanerRules.formatBytes(freed)), systemImage: freed > 0 ? "checkmark.seal.fill" : "exclamationmark.triangle")
                .font(.system(size: 13, weight: .semibold)).foregroundColor(freed > 0 ? .green : .orange)
            if let s = summary { Text(s).font(.system(size: 10)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true) }
            ForEach(results) { r in
                HStack(spacing: 6) {
                    Image(systemName: icon(r.status)).foregroundColor(color(r.status)).frame(width: 14)
                    Text(CleanerRules.formatBytes(r.bytes)).font(.system(size: 10).monospacedDigit()).frame(width: 60, alignment: .trailing)
                    Text(r.title).font(.system(size: 10)).lineLimit(1)
                    if !r.message.isEmpty { Text(r.message).font(.system(size: 9)).foregroundColor(.secondary).lineLimit(1).truncationMode(.middle) }
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.green.opacity(0.06)))
    }
    func icon(_ s: FullItemResult.Status) -> String {
        switch s { case .trashed: return "trash"; case .command: return "gearshape"; case .skipped: return "minus.circle"; case .failed: return "xmark.octagon" }
    }
    func color(_ s: FullItemResult.Status) -> Color {
        switch s { case .trashed, .command: return .green; case .skipped: return .secondary; case .failed: return .red }
    }
}

private struct FullScanFooter: View {
    @ObservedObject var model: FullScanModel
    let report: FullScanReport
    var body: some View {
        let sel = report.selectedItems
        let risky = sel.filter { $0.safety != .safe }.count
        return HStack(spacing: 10) {
            if model.confirming {
                Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.orange)
                Text(L("%@ öğe, toplam %@ temizlensin mi?", sel.count, CleanerRules.formatBytes(report.selectedBytes))
                     + (risky > 0 ? L(" (%@ tanesi güvenli değil)", risky) : ""))
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Button(L("Vazgeç")) { model.confirming = false }
                Button(L("Evet, temizle")) { model.confirming = false; model.onClean() }.keyboardShortcut(.defaultAction)
            } else {
                Button(L("Seçimi sıfırla")) { model.resetSelection() }.disabled(model.busy)
                Spacer()
                Text(L("Seçili: %@ · %@ öğe", CleanerRules.formatBytes(report.selectedBytes), sel.count)).font(.system(size: 11)).foregroundColor(.secondary)
                Button(action: { model.confirming = true }) { Label(L("Seçilenleri temizle"), systemImage: "sparkles") }
                    .disabled(sel.isEmpty || model.busy).controlSize(.large)
            }
        }
    }
}

/// "Tam Disk Erişimi: var / yok" — canlı yoklama.
struct FDAStatusLine: View {
    @ObservedObject var model: FullScanModel
    var body: some View {
        let c: Color = model.fda == .granted ? .green : (model.fda == .denied ? .orange : .secondary)
        HStack(spacing: 4) {
            Circle().fill(c).frame(width: 7, height: 7)
            Text(FullDiskAccess.statusLine(model.fda)).font(.system(size: 11, weight: .medium)).foregroundColor(c)
        }
    }
}

/// Erişilemeyen klasörler: izinle açılacaklar (yalnızca izin yoksa "ver…" düğmesi) ve macOS korumalı olanlar (normal).
struct FDADeniedBox: View {
    @ObservedObject var model: FullScanModel
    let report: FullScanReport

    var status: FDAStatus { model.fda == .unknown ? (report.fullDiskAccess ?? .unknown) : model.fda }

    var body: some View {
        let split = FullDiskAccess.classify(report.denied, status: report.fullDiskAccess ?? status, home: report.home)
        let prompt = FullDiskAccess.promptNeeded(status: status, denied: report.denied, home: report.home)
        VStack(alignment: .leading, spacing: 6) {
            if !split.fixable.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "lock.shield").foregroundColor(.orange)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L("%@ klasöre erişilemedi; boyutları eksik olabilir.", split.fixable.count)).font(.system(size: 11, weight: .semibold))
                        Text(split.fixable.prefix(4).map { PathGuard.display($0, home: report.home) }.joined(separator: " · ")).font(.system(size: 10)).foregroundColor(.secondary).lineLimit(2)
                        if prompt {
                            Text(L("İzni verdikten sonra macOS Workstation'ı yeniden açar; son sonuçlar korunur ve tarama kendiliğinden yeniden çalışır."))
                                .font(.system(size: 10)).foregroundColor(.secondary)
                            Button(L("Tam Disk Erişimi ver…"), action: model.onGrantFDA).controlSize(.small)
                        } else if status == .granted {
                            Text(L("Tam Disk Erişimi artık var; eksik boyutlar için yeniden tara.")).font(.system(size: 10)).foregroundColor(.secondary)
                        }
                        if let h = model.fdaHint {
                            Text(h).font(.system(size: 10, weight: .medium)).foregroundColor(.orange).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(8).background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.08)))
            }
            if !split.normal.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "lock").foregroundColor(.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("%@ klasör macOS korumalı, normal", split.normal.count)).font(.system(size: 11, weight: .semibold))
                        Text(split.normal.prefix(3).map { PathGuard.display($0, home: report.home) }.joined(separator: " · ")).font(.system(size: 10)).foregroundColor(.secondary).lineLimit(1)
                    }
                }
                .padding(8).background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
            }
        }
    }
}

// MARK: - Güvenli temizlik kartları

struct SafeAreaCard: View {
    @ObservedObject var model: FullScanModel
    let report: FullScanReport
    let area: SafeArea

    var body: some View {
        let list = report.items(area: area)
        let t = report.areaTotals(area)
        let open = model.expandedAreas.contains(area)
        let shown = open ? list : Array(list.prefix(6))
        let selCount = list.filter { $0.removable && $0.selected }.count
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: area.icon).font(.system(size: 15, weight: .semibold)).foregroundColor(.accentColor).frame(width: 20)
                Text(area.title).font(.system(size: 13, weight: .bold))
                Spacer()
                Text(CleanerRules.formatBytes(t.safe)).font(.system(size: 13, weight: .bold).monospacedDigit()).foregroundColor(.green)
                Text(L("güvenli")).font(.system(size: 10)).foregroundColor(.secondary)
            }
            Text(area.explain).font(.system(size: 10)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                AreaChip(label: L("güvenli"), bytes: t.safe, color: .green)
                AreaChip(label: L("dikkat"), bytes: t.caution, color: .orange)
                AreaChip(label: L("sadece öneri"), bytes: t.suggest, color: .gray)
                Spacer()
                Text(L("Seçili: %@", CleanerRules.formatBytes(t.selected))).font(.system(size: 10, weight: .semibold)).foregroundColor(.accentColor)
            }
            if area == .docker { DockerStatusRow(model: model, status: report.docker) }
            if list.isEmpty {
                Text(area == .docker && report.docker?.running != true ? L("Docker kapalıyken imaj ve önbellek boyutları okunamaz.") : L("Temizlenecek bir şey bulunamadı."))
                    .font(.system(size: 10)).foregroundColor(.secondary)
            } else {
                ForEach(shown) { it in FullItemRow(model: model, item: it, home: report.home) }
                if list.count > 6 {
                    Button(open ? L("Daha az göster") : L("Tümünü göster (%@)", list.count)) {
                        if open { model.expandedAreas.remove(area) } else { model.expandedAreas.insert(area) }
                    }.buttonStyle(.borderless).font(.system(size: 10))
                }
            }
            if area == .docker, report.docker?.diskImage != nil { Text(DockerRules.shrinkNote).font(.system(size: 9)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true) }
            HStack(spacing: 8) {
                if model.areaConfirm == area {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.orange)
                    let risky = list.filter { $0.removable && $0.selected && $0.safety != .safe }.count
                    Text(L("%@ öğe, toplam %@ temizlensin mi?", selCount, CleanerRules.formatBytes(t.selected)) + (risky > 0 ? L(" (%@ tanesi güvenli değil)", risky) : ""))
                        .font(.system(size: 11, weight: .semibold))
                    Spacer()
                    Button(L("Vazgeç")) { model.areaConfirm = nil }
                    Button(L("Evet, temizle")) { model.areaConfirm = nil; model.onCleanArea(area) }
                } else {
                    Button(L("Güvenlileri seç")) { model.setArea(area, safeOnly: true, true) }.disabled(model.busy)
                    Button(L("Tümünü bırak")) { model.setArea(area, safeOnly: false, false) }.disabled(model.busy)
                    Spacer()
                    Button(action: { model.areaConfirm = area }) { Label(L("Bu alanı temizle"), systemImage: "sparkles") }
                        .disabled(selCount == 0 || model.busy)
                }
            }
            .controlSize(.small)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.accentColor.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.accentColor.opacity(0.25), lineWidth: 1))
    }
}

private struct AreaChip: View {
    let label: String
    let bytes: Int64
    let color: Color
    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(label).font(.system(size: 10)).foregroundColor(.secondary)
            Text(CleanerRules.formatBytes(bytes)).font(.system(size: 10, weight: .semibold).monospacedDigit())
        }
    }
}

private struct DockerStatusRow: View {
    @ObservedObject var model: FullScanModel
    let status: DockerStatus?
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Circle().fill(status?.running == true ? Color.green : Color.orange).frame(width: 7, height: 7)
                Text(line).font(.system(size: 11, weight: .medium))
                Spacer()
                if model.dockerStarting {
                    ProgressView().controlSize(.small)
                    Text(L("Docker açılıyor…")).font(.system(size: 10)).foregroundColor(.secondary)
                } else if let s = status, s.installed, !s.running {
                    Toggle(L("Bitince kapat"), isOn: $model.stopDockerAfter).toggleStyle(.checkbox).font(.system(size: 10))
                    Button(L("Docker'ı başlat ve tara"), action: model.onDockerStart).controlSize(.small).disabled(model.busy)
                } else if model.dockerStartedByUs {
                    Button(L("Docker'ı şimdi kapat"), action: model.onDockerStop).controlSize(.small).disabled(model.busy)
                }
            }
            if let n = model.dockerNote { Text(n).font(.system(size: 10)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(8).background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
    }

    var line: String {
        guard let s = status, s.installed else { return L("Docker kurulu değil") }
        var t = s.engine.name + " · " + (s.running ? L("çalışıyor") : L("çalışmıyor"))
        if s.diskBytes > 0 { t += " · " + L("sanal disk %@", CleanerRules.formatBytes(s.diskBytes)) }
        return t
    }
}
