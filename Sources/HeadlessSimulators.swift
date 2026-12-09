import Foundation

// Gizli (penceresiz) açık simülatörler: Simulator.app penceresi yokken açık kalmış simülatör cihazları.
// Yalnızca öneri: kullanıcı onaylamadan hiçbir cihaz durdurulmaz; "erase" asla kullanılmaz.

struct BootedSimulator: Equatable, Identifiable {
    var udid: String
    var name: String
    var runtime: String
    var id: String { udid }
}

enum HeadlessSimulatorRules {
    /// `simctl list -j devices booted` → açık cihazlar.
    static func parseBooted(_ data: Data) -> [BootedSimulator] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let devices = obj["devices"] as? [String: Any] else { return [] }
        var out: [BootedSimulator] = []
        for (runtime, v) in devices {
            for d in (v as? [[String: Any]]) ?? [] where (d["state"] as? String) == "Booted" {
                guard let u = d["udid"] as? String else { continue }
                let rt = runtime.replacingOccurrences(of: "com.apple.CoreSimulator.SimRuntime.", with: "").replacingOccurrences(of: "-", with: " ")
                out.append(BootedSimulator(udid: u, name: d["name"] as? String ?? u, runtime: rt))
            }
        }
        return out.sorted { $0.name < $1.name }
    }

    /// Yalnızca kapatma: `simctl shutdown <udid>`. Silme (erase) yok.
    static func shutdownArguments(_ udids: [String]) -> [String] { ["simctl", "shutdown"] + udids }

    static let ignoreOptions: [(hours: Int, title: String)] = [(1, "1 saat yoksay"), (8, "8 saat yoksay"), (24, "24 saat yoksay")]

    static func isIgnored(until: Date?, now: Date) -> Bool {
        guard let u = until else { return false }
        return now < u
    }

    /// Öneri gösterilsin mi: açık cihaz var, Simulator penceresi yok, en az `minMinutes` süredir açık, yoksayılmıyor.
    static func shouldSuggest(booted: [BootedSimulator], simulatorWindowVisible: Bool, bootedForMinutes: Double,
                              minMinutes: Double, ignoredUntil: Date?, now: Date) -> Bool {
        guard !booted.isEmpty, !simulatorWindowVisible else { return false }
        guard bootedForMinutes >= minMinutes else { return false }
        return !isIgnored(until: ignoredUntil, now: now)
    }
}
