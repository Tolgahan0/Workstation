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
        let running = NSWorkspace.shared.runningApplications
        s.runningBundleIDs = Set(running.compactMap { $0.bundleIdentifier })
        s.codexRunning = {
            NSWorkspace.shared.runningApplications.contains { a in
                let n = (a.localizedName ?? "").lowercased()
                let b = (a.bundleIdentifier ?? "").lowercased()
                return n == "codex" || b.contains("codex")
            }
        }
        s.connectedDevices = {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
            p.arguments = ["devicectl", "list", "devices", "--json-output", "/dev/stdout", "--quiet"]
            let out = Pipe(); p.standardOutput = out; p.standardError = Pipe()
            do { try p.run() } catch { return [] }
            let data = out.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            return DeviceListParser.parse(data)
        }
    }
}
