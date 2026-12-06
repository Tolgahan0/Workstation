import Foundation

// Pano köprüsü (1.9.17) — saf parçalar (Linux'ta test edilir): küçük HTTP ayrıştırıcı, kimlik denetimi, pano türü seçimi.
//
// Neden: Ekran Paylaşımı'nın "Ortak Pano"su (Düzen › Ortak Panoyu Kullan) bazı oturumlarda (özellikle Yüksek Performans)
// güvenilmez; MacBook'ta tek satırla kurulan küçük bir yardımcı ile mini arasında Tailscale üzerinden metin / görsel / dosya
// panosu eşitlenir. Güvenlik: yalnızca Tailscale arayüzüne bağlanır (0.0.0.0 yok), yalnızca AYNI kullanıcıya ait tailnet
// cihazlarından (tailscale status UserID) ve yalnızca bir Ekran Paylaşımı oturumu açıkken yanıt verir; pano içeriği asla
// diske yazılmaz ya da günlüğe girmez (dosyalar hariç: aktarılan dosyalar önbellek klasöründe kalır).

enum ClipKind: String, Equatable {
    case text, image, files
}

enum ClipboardPolicy {
    static let port: UInt16 = 47831
    static let maxTextBytes = 5 * 1024 * 1024
    static let maxImageBytes = 40 * 1024 * 1024
    static let maxFileBytes: Int64 = 1_000_000_000
    static let maxFiles = 30
    static let maxHeaderBytes = 16 * 1024
    /// Parola yöneticileri ve geçici girdiler eşitlenmez.
    static let skippedTypes: Set<String> = [
        "org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType",
        "com.agilebits.onepassword", "de.petermaurer.TransientPasteboardType", "com.typeit4me.clipping",
    ]

    static func shouldSkip(types: [String]) -> Bool { types.contains { skippedTypes.contains($0) } }

    /// Dosya > metin > görsel (Excel hücresi gibi hem metin hem görsel taşıyanlar metin sayılır).
    static func chooseKind(hasFileURLs: Bool, hasText: Bool, hasImage: Bool) -> ClipKind? {
        if hasFileURLs { return .files }
        if hasText { return .text }
        if hasImage { return .image }
        return nil
    }

    /// Alınan dosya adını güvenli yap: yol ayırıcı, `..`, gizli başlangıç ve denetim karakterleri yok.
    static func sanitizeFileName(_ raw: String) -> String {
        let last = raw.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? ""
        var s = String(last.unicodeScalars.filter { $0.value >= 32 && $0.value != 127 })
        while s.hasPrefix(".") { s.removeFirst() }
        s = s.trimmingCharacters(in: .whitespaces)
        if s.isEmpty || s == ".." { s = "dosya" }
        return String(s.prefix(200))
    }

    /// Aynı adlı dosyalar için ` 2`, ` 3` ekle.
    static func uniqueName(_ name: String, taken: Set<String>) -> String {
        if !taken.contains(name) { return name }
        let ns = name as NSString
        let ext = ns.pathExtension, base = ns.deletingPathExtension
        var i = 2
        while true {
            let cand = ext.isEmpty ? "\(base) \(i)" : "\(base) \(i).\(ext)"
            if !taken.contains(cand) { return cand }
            i += 1
        }
    }
}

struct HTTPRequest: Equatable {
    var method: String
    var path: String
    var query: [String: String]
    var headers: [String: String]   // anahtarlar küçük harf
    var contentLength: Int
    var headerBytes: Int            // başlık bölümünün (\r\n\r\n dahil) uzunluğu

    func header(_ k: String) -> String? { headers[k.lowercased()] }
}

enum HTTPParse: Equatable {
    case needMore
    case bad
    case request(HTTPRequest)
}

enum MiniHTTP {
    static func parse(_ data: Data) -> HTTPParse {
        let sep = Data("\r\n\r\n".utf8)
        guard let r = data.range(of: sep) else {
            return data.count > ClipboardPolicy.maxHeaderBytes ? .bad : .needMore
        }
        guard r.upperBound <= ClipboardPolicy.maxHeaderBytes + 4,
              let head = String(data: data[..<r.lowerBound], encoding: .utf8) else { return .bad }
        var lines = head.components(separatedBy: "\r\n")
        let first = lines.removeFirst().split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        guard first.count == 3, first[2].hasPrefix("HTTP/1.") else { return .bad }
        var headers: [String: String] = [:]
        for l in lines {
            guard let c = l.firstIndex(of: ":") else { return .bad }
            headers[l[..<c].lowercased().trimmingCharacters(in: .whitespaces)] = l[l.index(after: c)...].trimmingCharacters(in: .whitespaces)
        }
        var cl = 0
        if let v = headers["content-length"] {
            guard let n = Int(v), n >= 0 else { return .bad }
            cl = n
        }
        if headers["transfer-encoding"] != nil { return .bad }
        let target = first[1]
        var path = target, query: [String: String] = [:]
        if let q = target.firstIndex(of: "?") {
            path = String(target[..<q])
            for pair in target[target.index(after: q)...].split(separator: "&") {
                let kv = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                let k = String(kv[0]).removingPercentEncoding ?? String(kv[0])
                let v = kv.count > 1 ? (String(kv[1]).removingPercentEncoding ?? String(kv[1])) : ""
                query[k] = v
            }
        }
        return .request(HTTPRequest(method: first[0].uppercased(), path: path, query: query, headers: headers,
                                    contentLength: cl, headerBytes: r.upperBound))
    }

    static func reason(_ status: Int) -> String {
        switch status {
        case 200: return "OK"
        case 204: return "No Content"
        case 400: return "Bad Request"
        case 403: return "Forbidden"
        case 404: return "Not Found"
        case 405: return "Method Not Allowed"
        case 410: return "Gone"
        case 413: return "Payload Too Large"
        case 503: return "Service Unavailable"
        default: return "Error"
        }
    }

    /// "\r\n" tek bir Character sayıldığından contains("\r") yetmez; skalerlere bakılır.
    static func hasLineBreak(_ s: String) -> Bool { s.unicodeScalars.contains { $0.value == 10 || $0.value == 13 } }

    static func responseHead(status: Int, headers: [String: String] = [:], contentLength: Int) -> Data {
        var s = "HTTP/1.1 \(status) \(reason(status))\r\nContent-Length: \(contentLength)\r\nConnection: close\r\nCache-Control: no-store\r\n"
        for (k, v) in headers.sorted(by: { $0.key < $1.key }) where !hasLineBreak(k) && !hasLineBreak(v) {
            s += "\(k): \(v)\r\n"
        }
        return Data((s + "\r\n").utf8)
    }
}

enum ClipboardAuth {
    /// Uzak adres bu tailnet kullanıcısının cihazı mı? (WireGuard kaynak adresi sahte olamaz.)
    static func allows(remoteIP: String, status: TailscaleStatus?) -> Bool {
        guard let st = status, !st.selfIPs.isEmpty else { return false }
        if st.selfIPs.contains(remoteIP) { return true }
        guard st.selfUserID != 0, let p = st.peer(for: remoteIP) else { return false }
        return p.userID == st.selfUserID
    }

    /// DNS yeniden bağlama / tarayıcı saldırılarına karşı: Host başlığı bu makinenin tailnet adlarından biri olmalı.
    static func hostAllowed(_ host: String?, status: TailscaleStatus?, ip: String, port: UInt16) -> Bool {
        guard let host = host?.lowercased(), let st = status else { return false }
        var ok: Set<String> = ["\(ip):\(port)"]
        if !st.selfDNSName.isEmpty { ok.insert("\(st.selfDNSName.lowercased()):\(port)") }
        if !st.selfName.isEmpty { ok.insert("\(st.selfName.lowercased()):\(port)") }
        return ok.contains(host)
    }

    static func requestAllowed(_ req: HTTPRequest, remoteIP: String, status: TailscaleStatus?, localIP: String,
                               port: UInt16, viewerConnected: Bool, testMode: Bool = false) -> (ok: Bool, code: Int) {
        guard req.header("x-ws-clip") == "1" else { return (false, 403) }
        guard ClipboardAuth.hostAllowed(req.header("host"), status: status, ip: localIP, port: port) || testMode else { return (false, 403) }
        guard ClipboardAuth.allows(remoteIP: remoteIP, status: status) || testMode else { return (false, 403) }
        guard viewerConnected || testMode else { return (false, 503) }
        return (true, 200)
    }
}

/// Panelde gösterilen köprü durumu.
struct ClipboardBridgeStatus: Equatable {
    var enabled = true
    var listening = false
    var helperLastSeen: Date?
    var lastSyncAt: Date?
    var lastKind: ClipKind?
    var lastDirection: String = ""   // "→ mini" / "→ MacBook"
    var note: String = ""

    /// Yardımcı son 15 sn içinde konuştuysa canlı sayılır.
    func helperActive(now: Date) -> Bool {
        guard let t = helperLastSeen else { return false }
        return now.timeIntervalSince(t) < 15
    }

    static func line(_ s: ClipboardBridgeStatus, viewerConnected: Bool, now: Date) -> String {
        if !s.enabled { return L("Pano köprüsü kapalı.") }
        if !s.listening { return L("Pano köprüsü: Tailscale bulunamadı, bekleniyor.") }
        if s.helperActive(now: now) {
            if let t = s.lastSyncAt, let k = s.lastKind {
                return L("Pano köprüsü: MacBook yardımcısı bağlı · son: %@ %@ (%@ önce)", kindWord(k), s.lastDirection,
                         ConnectionStatus.durationText(now.timeIntervalSince(t)))
            }
            return L("Pano köprüsü: MacBook yardımcısı bağlı.")
        }
        return viewerConnected ? L("Pano köprüsü: MacBook'ta yardımcı görünmüyor (kurulum komutunu çalıştır).")
                               : L("Pano köprüsü hazır: bağlanınca eşitler.")
    }

    static func kindWord(_ k: ClipKind) -> String {
        switch k {
        case .text: return L("metin")
        case .image: return L("görsel")
        case .files: return L("dosya")
        }
    }
}
