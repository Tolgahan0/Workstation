import AppKit
import CoreServices

// Tam taramanın macOS'a özgü yardımcıları (uygulama adları, açık uygulamalar).
enum FullScanPlatform {
    private static var nameCache: [String: String?] = [:]
    private static let lock = NSLock()

    static func appName(_ bundleID: String) -> String? {
        lock.lock(); if let c = nameCache[bundleID] { lock.unlock(); return c }; lock.unlock()
        var name: String?
        if bundleID.contains("."), let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        }
        lock.lock(); nameCache[bundleID] = name; lock.unlock()
        return name
    }

    /// Finder'daki "Tür" (localizedTypeDescription): "Document", "Log File", "PDF document" …
    static func kind(_ path: String) -> String? {
        (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.localizedTypeDescriptionKey]))?.localizedTypeDescription
    }

    /// Son açılma (Finder'daki "Son açılma"): Spotlight kMDItemLastUsedDate.
    static func lastOpened(_ path: String) -> Date? {
        guard let item = MDItemCreate(kCFAllocatorDefault, path as CFString) else { return nil }
        return MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
    }

    static func configure(_ s: FullScanner) {
        s.appName = { appName($0) }
        s.kindOf = { kind($0) }
        s.lastOpened = { lastOpened($0) }
        s.runningBundleIDs = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier })
    }
}
