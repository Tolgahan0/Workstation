import Foundation
#if os(macOS)
import Darwin
#endif

/// Uzak oturum bitince ne yapılsın.
enum AfterRemoteAction: String, CaseIterable, Identifiable, Codable {
    case sleep, desktop, none
    var id: String { rawValue }
    var title: String {
        switch self {
        case .sleep: return L("Uyku")
        case .desktop: return L("Masaüstü")
        case .none: return L("Hiçbir şey")
        }
    }
    var mode: WorkMode? {
        switch self {
        case .sleep: return .sleep
        case .desktop: return .desktop
        case .none: return nil
        }
    }
}

/// Ayarlar > Otomatik mod geçişi (varsayılan kapalı).
struct AutoSwitchSettings: Codable, Equatable {
    var enabled = false
    var includeSSH = false
    var idleMinutes = 15
    var after: AfterRemoteAction = .sleep

    static let key = "autoSwitchSettings"
    static let checkInterval: TimeInterval = 10

    static func load(_ d: UserDefaults = .standard) -> AutoSwitchSettings {
        guard let data = d.data(forKey: key), var s = try? JSONDecoder().decode(AutoSwitchSettings.self, from: data) else {
            return AutoSwitchSettings()
        }
        s.idleMinutes = Swift.max(1, Swift.min(240, s.idleMinutes))
        return s
    }

    func save(_ d: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { d.set(data, forKey: Self.key) }
    }
}

/// Uzak oturum durum makinesi (saf; Linux'ta test edilir).
/// - Oturum BAŞLADIĞINDA (geçiş anında) mod Remote değilse → Remote'a geç. Oturum sürerken kullanıcı elle
///   başka moda geçerse tekrar zorlanmaz.
/// - Oturum BİTTİKTEN sonra `idleMinutes` boyunca yeni oturum olmazsa ve mod hâlâ Remote ise → `after`.
struct AutoSwitchEngine {
    enum Action: Equatable {
        case none
        case enterRemote(reason: String)
        case leaveRemote(WorkMode)
    }

    private(set) var sessionActive = false
    private(set) var endedAt: Date?

    mutating func update(screenSharing: Bool, ssh: Bool, now: Date, currentMode: WorkMode,
                         settings: AutoSwitchSettings) -> Action {
        let sshCounts = settings.includeSSH && ssh
        let active = screenSharing || sshCounts
        if active {
            endedAt = nil
            if !sessionActive {
                sessionActive = true
                if currentMode != .remote {
                    return .enterRemote(reason: screenSharing ? L("Ekran Paylaşımı oturumu") : L("SSH oturumu"))
                }
            }
            return .none
        }
        if sessionActive {
            sessionActive = false
            endedAt = now
        }
        guard currentMode == .remote else { endedAt = nil; return .none }
        guard let e = endedAt, let target = settings.after.mode else { return .none }
        if now.timeIntervalSince(e) >= Double(settings.idleMinutes) * 60 {
            endedAt = nil
            return .leaveRemote(target)
        }
        return .none
    }

    /// Ayarlar kapatıldığında / mod elle değiştiğinde sıfırla.
    mutating func reset() {
        sessionActive = false
        endedAt = nil
    }
}

/// Uzak oturum algılama: süreç listesi süreç içinde taranır (komut çalıştırılmaz).
///  - Ekran Paylaşımı: `screensharingd` bağlantı gelince başlar; izleyici kopunca ~15 sn daha
///    yaşayabilir. Yalnızca süreç varsa "bağlı" saymak, kopuştan sonra yerel fare/klavye
///    yedeklerini susturur. Kurulu bir TCP/UDP izleyici yoksa bağlı sayılmaz.
///  - SSH: `sshd-session` (macOS 15+) veya bağlantı başına başlatılan `sshd` süreçleri.
enum RemoteSessionProbe {
    /// `hasViewer`: soketler incelenabildiyse (true/false); nil ise yalnızca süreç adına bakılır.
    static func classify(processNames: [String], hasViewer: Bool? = nil) -> (screenSharing: Bool, ssh: Bool) {
        var vnc = false, ssh = false
        for n in processNames {
            if n == "screensharingd" { vnc = true }
            if n == "sshd-session" || n == "sshd" { ssh = true }
        }
        if let hasViewer { vnc = hasViewer }
        return (vnc, ssh)
    }

    /// lsof satırında gerçek bir izleyici var mı? LISTEN / `*:5900` yetmez; ESTABLISHED veya `->` olmalı.
    static func lsofIndicatesViewer(_ output: String) -> Bool {
        for raw in output.split(whereSeparator: \.isNewline) {
            let line = String(raw)
            if line.hasPrefix("COMMAND") || line.isEmpty { continue }
            let u = line.uppercased()
            if u.contains("ESTABLISHED") { return true }
            if u.contains("->") && (u.contains("TCP") || u.contains("UDP")) { return true }
        }
        return false
    }

    /// `netstat -an` çıktısında Ekran Paylaşımı izleyicisi var mı? (TCP 5900 kurulu bağlantı ya da bağlı UDP 5900–5902.)
    /// screensharingd root'a ait: kullanıcı olarak ne süreç adı (proc_name) ne de lsof görür, ama netstat tüm soketleri gösterir.
    static func netstatIndicatesViewer(_ output: String, ports: ClosedRange<Int> = 5900...5902) -> Bool {
        for raw in output.split(whereSeparator: \.isNewline) {
            let f = raw.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard f.count >= 5 else { continue }
            let proto = f[0].lowercased()
            let local = f[3], foreign = f[4]
            guard let lp = local.split(separator: ".").last.flatMap({ Int($0) }), ports.contains(lp) else { continue }
            if proto.hasPrefix("tcp") {
                if lp == 5900, f.count >= 6, f[5] == "ESTABLISHED" { return true }
            } else if proto.hasPrefix("udp") {
                if foreign != "*.*" { return true }
            }
        }
        return false
    }

    /// `nettop -x -L 1 -m tcp -n` çıktısında kurulu izleyici var mı? Satır: `22:24:09.4,tcp4 100.98.61.110:5900<->100.83.178.65:52257,utun6,Established,...`.
    /// Bu makinede uygulama bağlamından netstat internet soketlerini göstermiyor, nettop gösteriyor (root'a ait screensharingd dahil).
    static func nettopIndicatesViewer(_ output: String, port: Int = 5900) -> Bool {
        for raw in output.split(whereSeparator: \.isNewline) {
            let cols = raw.split(separator: ",", omittingEmptySubsequences: false)
            guard cols.count > 3 else { continue }
            let conn = cols[1]
            guard conn.hasPrefix("tcp"), let arrow = conn.range(of: "<->") else { continue }
            guard cols[3].lowercased() == "established" else { continue }
            let local = conn[conn.index(after: conn.firstIndex(of: " ") ?? conn.startIndex)..<arrow.lowerBound]
            let digits = local.reversed().prefix { $0.isNumber }.reversed()
            if Int(String(digits)) == port { return true }
        }
        return false
    }

    static func current() -> (screenSharing: Bool, ssh: Bool) {
        let names = processNames()
        // screensharingd (root) süreç listesinde görünmez; kuruluş soketlerine bakmak tek güvenilir yol.
        var hasViewer: Bool? = inspectViewer()
        if hasViewer == nil, !names.contains("screensharingd") { hasViewer = false }
        return classify(processNames: names, hasViewer: hasViewer)
    }

    /// Kurulu izleyici var mı? nettop (izin gerekmez), olmazsa netstat / lsof. Hiçbiri yanıt vermezse nil.
    static func inspectViewer() -> Bool? {
        #if os(macOS)
        // nettop (≈25 ms) yetkili kaynak: yanıt verdiyse (başlık satırı var) olumsuz da kesindir.
        let nt = Shell.run("/usr/bin/nettop", ["-x", "-L", "1", "-m", "tcp", "-n"], timeout: 2)
        if nt.succeeded, nt.stdout.contains("interface,state") { return nettopIndicatesViewer(nt.stdout) }
        // Yedekler (nettop çalışmazsa): yalnız olumlu kanıt sayılır; hiçbiri görmezse nil (süreç adına düşülür).
        // netstat: bazı bağlamlarda internet soketlerini hiç göstermez (boş = "yok" demek değil); yalnız olumlu kanıt sayılır.
        let ns = Shell.run("/usr/sbin/netstat", ["-an"], timeout: 2)
        if ns.succeeded, netstatIndicatesViewer(ns.stdout) { return true }
        let l = Shell.run("/usr/sbin/lsof", ["-nP", "-c", "screensharingd", "-a", "-i"], timeout: 2)
        if l.succeeded, lsofIndicatesViewer(l.stdout) { return true }
        return nil
        #else
        return nil
        #endif
    }

    static func processNames() -> [String] {
        #if os(macOS)
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(count) + 32)
        let n = pids.withUnsafeMutableBufferPointer { buf -> Int32 in
            proc_listallpids(buf.baseAddress, Int32(buf.count * MemoryLayout<pid_t>.size))
        }
        guard n > 0 else { return [] }
        var names: [String] = []
        var buf = [CChar](repeating: 0, count: 256)
        for pid in pids.prefix(Int(n)) where pid > 0 {
            let len = proc_name(pid, &buf, UInt32(buf.count))
            if len > 0 { names.append(String(cString: buf)) }
        }
        return names
        #else
        return []
        #endif
    }
}
