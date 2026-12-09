import Foundation

/// BetterDisplay lisans durumu: Pro süresi dolunca fiziksel monitörlerin `connected` işlemleri "Failed." döner;
/// Pro gerektiren bir okuma (`get -hdr`) ise açıkça "Failed. Pro required." yazar.
enum BetterDisplayLicense {
    static let recheckInterval: TimeInterval = 1800
    static func indicatesProMissing(_ output: String) -> Bool { output.lowercased().contains("pro required") }
}

/// Başarısız kapatma denemeleri için geri çekilme. Eskiden her ekran değişikliğinde (uyanma, kablo) aynı başarısız
/// kesme 2 kez denenip günlüğü dolduruyordu. Aynı monitör `window` içinde yeniden denenmez; açık bir mod isteği
/// (quick) ya da kullanıcının monitör anahtarı geri çekilmeyi yok sayar.
struct DisableBackoff {
    static let window: TimeInterval = 600
    private(set) var failedAt: [String: Date] = [:]

    mutating func record(_ key: String, failed: Bool, now: Date) {
        if failed { failedAt[key] = now } else { failedAt[key] = nil }
    }

    func shouldSkip(_ key: String, now: Date) -> Bool {
        guard let t = failedAt[key] else { return false }
        return now.timeIntervalSince(t) < Self.window
    }
}
