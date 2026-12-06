import Foundation

// Bağlantı durumu (1.9.16): Ekran Paylaşımı izleyicisi bağlı mı, kim (adres + Tailscale düğüm adı), ne kadardır,
// hangi yoldan (doğrudan / Tailscale röle) ve gecikme. Root gerekmez: kurulu 5900 bağlantıları `nettop` ile,
// Tailscale bilgisi `tailscale status --json` ve `tailscale ping` ile okunur. Saf ayrıştırıcılar Linux'ta test edilir.

struct ViewerEndpoint: Equatable {
    var address: String
    var port: Int
}

enum AddressKind: String, Equatable {
    case tailscale   // 100.64.0.0/10 ya da fd7a:115c:a1e0::/48
    case lan         // özel ağ (ev)
    case local       // bu Mac (loopback)
    case internet
}

enum NetPath: Equatable {
    case direct(String?)   // doğrudan eş bağlantısı (uç nokta)
    case relay(String?)    // Tailscale DERP rölesi (bölge kodu)
    case unknown
}

struct TailscalePeer: Equatable {
    var name: String
    var os: String
    var ips: [String]
    var relay: String
    var curAddr: String
    var active: Bool
    var userID: Int64 = 0
}

struct TailscaleStatus: Equatable {
    var selfName: String
    var selfIPs: [String]
    var peers: [TailscalePeer]
    var selfUserID: Int64 = 0
    var selfDNSName: String = ""

    func peer(for ip: String) -> TailscalePeer? { peers.first { $0.ips.contains(ip) } }
}

struct ConnectionViewer: Equatable, Identifiable {
    var address: String
    var kind: AddressKind
    var name: String?
    var os: String?
    var path: NetPath
    var latencyMs: Int?
    var since: Date
    var id: String { address }
}

enum TailscaleAvailability: Equatable { case ok, missing, stopped }

struct ConnectionSnapshot: Equatable {
    var viewers: [ConnectionViewer] = []
    var tailscale: TailscaleAvailability = .ok
    var checkedAt: Date = .distantPast
    var connected: Bool { !viewers.isEmpty }
    static let empty = ConnectionSnapshot()
}

/// Yoklama sıklığı: panel açıkken 5 sn, kapalıyken 20 sn (nettop ≈ 25 ms; root gerekmez).
enum ConnectionPolicy {
    static let foregroundInterval: TimeInterval = 5
    static let backgroundInterval: TimeInterval = 20
    static func interval(panelOpen: Bool) -> TimeInterval { panelOpen ? foregroundInterval : backgroundInterval }
    /// Panelde yeniden çizmeye değer fark mı? (Kapalıyken yalnızca bağlanan/kopan ya da yol değişince.)
    static func shouldPublish(old: ConnectionSnapshot, new: ConnectionSnapshot, panelOpen: Bool) -> Bool {
        if panelOpen { return true }
        return old.viewers != new.viewers || old.tailscale != new.tailscale
    }
}

enum ConnectionStatus {

    // MARK: Ayrıştırıcılar

    /// `nettop -x -L 1 -m tcp -n` çıktısından kurulu 5900 bağlantılarının uzak uçları.
    static func viewerEndpoints(fromNettop output: String, localPort: Int = 5900) -> [ViewerEndpoint] {
        var out: [ViewerEndpoint] = []
        for raw in output.split(whereSeparator: \.isNewline) {
            let cols = raw.split(separator: ",", omittingEmptySubsequences: false)
            guard cols.count > 3, cols[3].lowercased() == "established" else { continue }
            let conn = String(cols[1])
            guard conn.hasPrefix("tcp"), let arrow = conn.range(of: "<->"), let sp = conn.firstIndex(of: " ") else { continue }
            let sep: Character = conn.hasPrefix("tcp6") ? "." : ":"
            let local = String(conn[conn.index(after: sp)..<arrow.lowerBound])
            let remote = String(conn[arrow.upperBound...])
            guard let (_, lp) = splitHostPort(local, sep: sep), lp == localPort,
                  let (host, port) = splitHostPort(remote, sep: sep) else { continue }
            let ep = ViewerEndpoint(address: host, port: port)
            if !out.contains(ep) { out.append(ep) }
        }
        return out
    }

    private static func splitHostPort(_ s: String, sep: Character) -> (String, Int)? {
        guard let i = s.lastIndex(of: sep), let p = Int(s[s.index(after: i)...]) else { return nil }
        return (String(s[..<i]), p)
    }

    static func kind(of ip: String) -> AddressKind {
        let lower = ip.lowercased()
        if lower == "::1" || lower.hasPrefix("127.") { return .local }
        if lower.hasPrefix("fd7a:115c:a1e0") { return .tailscale }
        let p = ip.split(separator: ".").compactMap { Int($0) }
        if p.count == 4 {
            if p[0] == 100 && (64...127).contains(p[1]) { return .tailscale }
            if p[0] == 10 || (p[0] == 192 && p[1] == 168) || (p[0] == 172 && (16...31).contains(p[1])) || (p[0] == 169 && p[1] == 254) { return .lan }
        }
        if lower.hasPrefix("fe80:") || lower.hasPrefix("fc") || lower.hasPrefix("fd") { return .lan }
        return .internet
    }

    /// `tailscale status --json`.
    static func parseTailscaleStatus(_ data: Data) -> TailscaleStatus? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        let me = root["Self"] as? [String: Any]
        let selfIPs = (root["TailscaleIPs"] as? [String]) ?? (me?["TailscaleIPs"] as? [String]) ?? []
        var peers: [TailscalePeer] = []
        for (_, v) in (root["Peer"] as? [String: Any]) ?? [:] {
            guard let p = v as? [String: Any] else { continue }
            peers.append(TailscalePeer(
                name: (p["HostName"] as? String) ?? "",
                os: (p["OS"] as? String) ?? "",
                ips: (p["TailscaleIPs"] as? [String]) ?? [],
                relay: (p["Relay"] as? String) ?? "",
                curAddr: (p["CurAddr"] as? String) ?? "",
                active: (p["Active"] as? Bool) ?? false,
                userID: (p["UserID"] as? NSNumber)?.int64Value ?? 0))
        }
        return TailscaleStatus(selfName: (me?["HostName"] as? String) ?? "", selfIPs: selfIPs, peers: peers,
                               selfUserID: (me?["UserID"] as? NSNumber)?.int64Value ?? 0,
                               selfDNSName: ((me?["DNSName"] as? String) ?? "").trimmingCharacters(in: CharacterSet(charactersIn: ".")))
    }

    /// `pong from ayaz (100.83.178.65) via DERP(fra) in 45ms` / `… via 192.168.1.5:41641 in 3ms`.
    static func parsePing(_ output: String) -> (path: NetPath, latencyMs: Int)? {
        for raw in output.split(whereSeparator: \.isNewline) {
            let line = String(raw)
            guard line.hasPrefix("pong from"), let via = line.range(of: " via ") else { continue }
            let rest = line[via.upperBound...]
            guard let inR = rest.range(of: " in ", options: .backwards) else { continue }
            let route = String(rest[..<inR.lowerBound])
            let tail = rest[inR.upperBound...].trimmingCharacters(in: .whitespaces)
            let digits = tail.prefix { $0.isNumber || $0 == "." }
            guard let ms = Double(digits) else { continue }
            let latency = Int(ms.rounded())
            if route.hasPrefix("DERP(") {
                let region = route.dropFirst(5).prefix { $0 != ")" }
                return (.relay(String(region)), latency)
            }
            if route.lowercased().contains("peer-relay") || route.lowercased().contains("peerrelay") { return (.relay(nil), latency) }
            return (.direct(route), latency)
        }
        return nil
    }

    /// Durum JSON'undan yol: CurAddr varsa doğrudan; yoksa ve röle bölgesi varsa röle.
    static func path(of peer: TailscalePeer) -> NetPath {
        if !peer.curAddr.isEmpty { return .direct(peer.curAddr) }
        if !peer.relay.isEmpty { return .relay(peer.relay) }
        return .unknown
    }

    /// `ps -axo etime=,comm=` içinden ScreensharingAgent'ın çalışma süresi (oturumun başlangıç ipucu).
    static func agentUptime(fromPS output: String) -> TimeInterval? {
        for raw in output.split(whereSeparator: \.isNewline) where raw.contains("ScreensharingAgent") {
            let first = raw.split(separator: " ", omittingEmptySubsequences: true).first.map(String.init) ?? ""
            if let t = parseElapsed(first) { return t }
        }
        return nil
    }

    /// `[[dd-]hh:]mm:ss`.
    static func parseElapsed(_ s: String) -> TimeInterval? {
        var days = 0.0, rest = s
        if let d = s.firstIndex(of: "-") {
            guard let dv = Double(s[..<d]) else { return nil }
            days = dv
            rest = String(s[s.index(after: d)...])
        }
        let parts = rest.split(separator: ":").map { Double($0) }
        guard !parts.isEmpty, parts.count <= 3, !parts.contains(where: { $0 == nil }) else { return nil }
        var total = 0.0
        for p in parts { total = total * 60 + p! }
        return total + days * 86400
    }

    // MARK: Metinler

    static func durationText(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        if s < 60 { return L("%@ sn", s) }
        let m = s / 60
        if m < 60 { return L("%@ dk", m) }
        let h = m / 60
        let rem = m % 60
        return rem == 0 ? L("%@ sa", h) : L("%@ sa %@ dk", h, rem)
    }

    static func title(_ v: ConnectionViewer) -> String {
        switch v.kind {
        case .tailscale:
            if let n = v.name, !n.isEmpty { return n }
            return L("Tailscale cihazı")
        case .lan: return L("Ev ağı")
        case .local: return L("Bu Mac")
        case .internet: return L("İnternet")
        }
    }

    static func kindText(_ v: ConnectionViewer) -> String {
        switch v.kind {
        case .tailscale: return "Tailscale"
        case .lan: return L("Ev ağı")
        case .local: return L("Bu Mac")
        case .internet: return L("İnternet")
        }
    }

    static func pathText(_ v: ConnectionViewer) -> String {
        var s: String
        switch v.path {
        case .direct: s = v.kind == .tailscale ? L("Doğrudan") : (v.kind == .lan ? L("Ev ağı (doğrudan)") : L("Doğrudan"))
        case .relay(let r): s = r.map { L("Röle (%@)", $0) } ?? L("Röle")
        case .unknown: s = v.kind == .tailscale ? L("Yol bilinmiyor") : L("Doğrudan")
        }
        if let ms = v.latencyMs { s += " · \(ms) ms" }
        return s
    }

    static func isRelay(_ v: ConnectionViewer) -> Bool {
        if case .relay = v.path { return true }
        return false
    }

    static let relayWarning = "Röle üzerinden bağlısın: Yüksek Performans geri düşebilir veya takılabilir."
    static let lanHint = "Ev ağındaysan studio.local adresini (Studio (ev ağı) kısayolu) kullan."

    /// Kısa özet (menü çubuğu ipucu).
    static func tooltip(_ snap: ConnectionSnapshot, now: Date) -> String? {
        guard let v = snap.viewers.first else { return nil }
        let who = v.kind == .tailscale ? title(v) : "\(title(v)) \(v.address)"
        return "Workstation — " + L("Ekran Paylaşımı: %@ bağlı · %@", who, durationText(now.timeIntervalSince(v.since)))
    }

    /// `workstation connection` çıktısı.
    static func cliText(_ snap: ConnectionSnapshot, now: Date) -> String {
        guard snap.connected else { return L("Ekran Paylaşımı: bağlı değil") }
        var lines = [L("Ekran Paylaşımı: bağlı (%@ izleyici)", snap.viewers.count)]
        for v in snap.viewers {
            var who = "\(title(v)) · \(v.address) [\(kindText(v))]"
            if let os = v.os, !os.isEmpty { who = "\(title(v)) (\(os)) · \(v.address) [\(kindText(v))]" }
            lines.append("  " + L("izleyici: %@", who))
            lines.append("  " + L("süre: %@", durationText(now.timeIntervalSince(v.since))))
            lines.append("  " + L("yol: %@", pathText(v)))
            if isRelay(v) { lines.append("  ⚠ " + L(relayWarning)); lines.append("    " + L(lanHint)) }
        }
        if snap.tailscale == .missing, snap.viewers.contains(where: { $0.kind == .tailscale }) {
            lines.append("  " + L("Tailscale komutu bulunamadı: yol ve gecikme okunamadı."))
        }
        return lines.joined(separator: "\n")
    }
}

/// Oturum başlangıcı: bir adres ilk görüldüğü an (ya da bilinen daha erken ipucu) tutulur; kesilince unutulur.
struct ConnectionSessionTracker {
    private var firstSeen: [String: Date] = [:]
    private var primed = false

    /// `hint`: oturumun ilk görüldüğünden önce başladığını gösteren zaman (ör. ScreensharingAgent açılışı).
    /// Yalnızca uygulamanın İLK örneklemesinde (açılışta zaten bağlı bir oturum varsa) kullanılır.
    mutating func update(addresses: [String], now: Date, hint: (() -> Date?)? = nil) -> [String: Date] {
        firstSeen = firstSeen.filter { addresses.contains($0.key) }
        let first = !primed
        primed = true
        for a in addresses where firstSeen[a] == nil {
            var start = now
            if first, firstSeen.isEmpty, let h = hint?(), h < now { start = h }
            firstSeen[a] = start
        }
        return firstSeen
    }
}

/// Tailscale komutu (uygulama paketi ya da brew). Gecikmeli çalışır, sonuçlar önbelleğe alınır.
final class TailscaleProbe {
    static let candidates = ["/Applications/Tailscale.app/Contents/MacOS/Tailscale", "/opt/homebrew/bin/tailscale",
                             "/usr/local/bin/tailscale", "/usr/bin/tailscale"]
    static var cliPath: String? { candidates.first { FileManager.default.isExecutableFile(atPath: $0) } }

    private var statusCache: (at: Date, value: TailscaleStatus?)?
    private var pingCache: [String: (at: Date, value: (NetPath, Int)?)] = [:]
    private let lock = NSLock()
    var statusTTL: TimeInterval = 8
    var pingTTL: TimeInterval = 30

    func status(now: Date = Date()) -> TailscaleStatus? {
        lock.lock(); let c = statusCache; lock.unlock()
        if let c = c, now.timeIntervalSince(c.at) < statusTTL { return c.value }
        guard let cli = Self.cliPath else { return nil }
        let r = Shell.run(cli, ["status", "--json"], timeout: 4)
        let v = r.succeeded ? ConnectionStatus.parseTailscaleStatus(Data(r.stdout.utf8)) : nil
        lock.lock(); statusCache = (now, v); lock.unlock()
        return v
    }

    func ping(_ ip: String, now: Date = Date()) -> (path: NetPath, latencyMs: Int)? {
        lock.lock(); let c = pingCache[ip]; lock.unlock()
        if let c = c, now.timeIntervalSince(c.at) < pingTTL { return c.value.map { ($0.0, $0.1) } }
        guard let cli = Self.cliPath else { return nil }
        let r = Shell.run(cli, ["ping", "-c", "1", "--timeout", "2s", ip], timeout: 5)
        let v = ConnectionStatus.parsePing(r.stdout + "\n" + r.stderr)
        lock.lock(); pingCache[ip] = (now, v.map { ($0.path, $0.latencyMs) }); lock.unlock()
        return v
    }
}

/// Tüm bilgiyi toplar. Ana iş parçacığında ÇAĞIRMA (nettop ≈ 25 ms, Tailscale ping ≤ 2 sn).
final class ConnectionCollector {
    private var tracker = ConnectionSessionTracker()
    private let probe = TailscaleProbe()
    private let lock = NSLock()

    func collect(now: Date = Date(), withPing: Bool = true) -> ConnectionSnapshot {
        lock.lock(); defer { lock.unlock() }
        let eps = readEndpoints()
        var addresses: [String] = []
        for e in eps where !addresses.contains(e.address) { addresses.append(e.address) }
        let since = tracker.update(addresses: addresses, now: now, hint: { Self.agentStart(now: now) })
        guard !addresses.isEmpty else { return ConnectionSnapshot(viewers: [], tailscale: .ok, checkedAt: now) }

        var availability = TailscaleAvailability.ok
        var status: TailscaleStatus?
        if addresses.contains(where: { ConnectionStatus.kind(of: $0) == .tailscale }) {
            if TailscaleProbe.cliPath == nil { availability = .missing }
            else { status = probe.status(now: now); if status == nil { availability = .stopped } }
        }
        var viewers: [ConnectionViewer] = []
        for a in addresses {
            let kind = ConnectionStatus.kind(of: a)
            var v = ConnectionViewer(address: a, kind: kind, name: nil, os: nil, path: kind == .local ? .direct(nil) : (kind == .lan ? .direct(nil) : .unknown),
                                     latencyMs: nil, since: since[a] ?? now)
            if kind == .tailscale, let st = status {
                if st.selfIPs.contains(a) {
                    v.name = st.selfName; v.path = .direct(nil)
                } else if let p = st.peer(for: a) {
                    v.name = p.name; v.os = p.os; v.path = ConnectionStatus.path(of: p)
                    if withPing, let png = probe.ping(a, now: now) { v.path = png.path; v.latencyMs = png.latencyMs }
                }
            }
            viewers.append(v)
        }
        return ConnectionSnapshot(viewers: viewers, tailscale: availability, checkedAt: now)
    }

    private func readEndpoints() -> [ViewerEndpoint] {
        #if os(macOS)
        let r = Shell.run("/usr/bin/nettop", ["-x", "-L", "1", "-m", "tcp", "-n"], timeout: 2)
        guard r.succeeded else { return [] }
        return ConnectionStatus.viewerEndpoints(fromNettop: r.stdout)
        #else
        return []
        #endif
    }

    private static func agentStart(now: Date) -> Date? {
        #if os(macOS)
        let r = Shell.run("/bin/ps", ["-axo", "etime=,comm="], timeout: 2)
        guard r.succeeded, let up = ConnectionStatus.agentUptime(fromPS: r.stdout) else { return nil }
        return now.addingTimeInterval(-up)
        #else
        return nil
        #endif
    }
}
