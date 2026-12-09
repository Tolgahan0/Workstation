import Foundation

// `workstation clean --full` — tam disk taraması (varsayılan: yalnızca rapor, hiçbir şey silinmez).
//   --json            JSON raporu stdout'a
//   --save            Raporu Masaüstü'ne kaydet (.txt + .json) — arkadaşına göndermek için
//   --out <dosya>     JSON raporunu bu dosyaya yaz
//   --verbose         Tüm öğeler (küçükler dahil)
//   --yes             Yalnızca önceden seçili "güvenli" öğeleri temizle (onay sorulur; terminal yoksa --confirm gerekir)

enum FullScanCLI {
    /// Platforma özgü ayar (uygulama adları, açık uygulamalar): main.swift doldurur.
    static var configure: ((FullScanner) -> Void)?

    static func value(after flag: String, in args: [String]) -> String? {
        guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    static func run(_ args: [String]) -> Int32 {
        let json = args.contains("--json")
        let verbose = args.contains("--verbose") || args.contains("-v")
        let yes = args.contains("--yes") || args.contains("-y")
        let err = FileHandle.standardError
        func note(_ s: String) { err.write((s + "\n").data(using: .utf8)!) }

        let lock = CleanerLock()
        guard lock.acquire() else { note(L("Başka bir temizlik zaten çalışıyor.")); return 2 }
        defer { lock.release() }

        let scanner = FullScanner()
        configure?(scanner)
        var lastStage = ""
        var lastTime = Date.distantPast
        scanner.progress = { stage, _ in
            let key = stage.components(separatedBy: ":").first ?? stage
            if key != lastStage || Date().timeIntervalSince(lastTime) > 3 {
                lastStage = key; lastTime = Date()
                note("  · " + stage)
            }
        }
        note(L("Tam disk taraması başladı (hiçbir şey silinmez). Büyük disklerde birkaç dakika sürebilir…"))
        var report = scanner.scan()
        report.appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        let text = FullRules.render(report, verbose: verbose)
        let data = FullRules.json(report)
        if json { FileHandle.standardOutput.write(data); print("") } else { print(text) }
        if let out = value(after: "--out", in: args) {
            do { try data.write(to: URL(fileURLWithPath: (out as NSString).expandingTildeInPath)); note(L("JSON raporu: %@", out)) } catch { note(L("Rapor yazılamadı: %@", error.localizedDescription)) }
        }
        if args.contains("--save") {
            let saved = save(report: report, text: text, json: data)
            for s in saved { note(L("Kaydedildi: %@", s)) }
        }
        guard yes else {
            if !json { print(L("\nBu bir deneme taramasıydı; hiçbir şey silinmedi. Güvenli öğeleri temizlemek için: workstation clean --full --yes (ya da Workstation › Disk › Tam tarama).")) }
            return 0
        }
        let sel = report.selectedItems
        guard !sel.isEmpty else { print(L("Temizlenecek güvenli öğe yok.")); return 0 }
        print(L("\n%@ güvenli öğe temizlenecek, toplam %@ (Çöp Sepeti'ne taşınır ya da aracın kendi komutu çalışır).", sel.count, CleanerRules.formatBytes(report.selectedBytes)))
        if !args.contains("--confirm") {
            guard isatty(0) != 0 else { note(L("Terminal yok: onay için --confirm ekle.")); return 2 }
            print(L("Devam edilsin mi? \"evet\" yaz: "), terminator: "")
            let answer = (readLine() ?? "").trimmingCharacters(in: .whitespaces).lowercased()
            guard ["evet", "e", "yes", "y"].contains(answer) else { print(L("Vazgeçildi.")); return 0 }
        }
        let exec = FullScanExecutor()
        let results = exec.run(sel)
        for r in results {
            let mark: String
            switch r.status { case .trashed: mark = "🗑"; case .command: mark = "⚙︎"; case .skipped: mark = "·"; case .failed: mark = "✖" }
            print("  \(mark) \(r.title)  \(CleanerRules.formatBytes(r.bytes))\(r.message.isEmpty ? "" : "  (\(r.message))")")
        }
        let freed = results.filter { $0.status == .trashed || $0.status == .command }.reduce(Int64(0)) { $0 + $1.bytes }
        print(L("\nToplam: %@ · atlanan %@ · hata %@. Çöp Sepeti'ne taşınanlar Çöp boşaltılınca yer açar.", CleanerRules.formatBytes(freed),
                results.filter { $0.status == .skipped }.count, results.filter { $0.status == .failed }.count))
        return results.contains { $0.status == .failed } ? 1 : 0
    }

    /// Masaüstü'ne .txt ve .json rapor yazar; yazılan yolları döndürür.
    static func save(report: FullScanReport, text: String, json: Data, dir: String? = nil) -> [String] {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmm"
        f.locale = Locale(identifier: "en_US_POSIX")
        let base = (dir ?? (report.home + "/Desktop")) + "/Workstation-disk-raporu-\(f.string(from: report.date))"
        var out: [String] = []
        if (try? text.write(toFile: base + ".txt", atomically: true, encoding: .utf8)) != nil { out.append(base + ".txt") }
        if (try? json.write(to: URL(fileURLWithPath: base + ".json"))) != nil { out.append(base + ".json") }
        return out
    }
}
