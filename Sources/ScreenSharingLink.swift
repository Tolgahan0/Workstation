import Foundation

/// Ekran Paylaşımı (istemci) bağlantı adresi. Anahtarlar Screen Sharing 7.1 ikilisinde doğrulandı:
/// `?%@=%@&%@=%d` biçimi, değerler `high` / `full` / `adaptive` ve `numVirtualDisplays`.
/// `numVirtualDisplays=0` Standart, `1` veya `2` Yüksek Performans (uygulama tip penceresini atlar).
enum ScreenSharingLink {
    static let qualityKey = "quality"
    static let virtualDisplaysKey = "numVirtualDisplays"
    static let highQuality = "high"
    static let fullQuality = "full"
    static let adaptiveQuality = "adaptive"

    /// Yüksek Performans + 1 sanal ekran (Dinamik Çözünürlük için gereken tek ekran).
    static func highPerformanceURL(host: String, user: String? = nil, displays: Int = 1) -> String {
        url(host: host, user: user, quality: highQuality, virtualDisplays: max(1, min(2, displays)))
    }

    static func url(host: String, user: String? = nil, quality: String, virtualDisplays: Int) -> String {
        let n = max(0, min(2, virtualDisplays))
        var hostPart = host
        if hostPart.hasPrefix("vnc://") { hostPart = String(hostPart.dropFirst(6)) }
        if let user, !user.isEmpty, !hostPart.contains("@") { hostPart = "\(user)@\(hostPart)" }
        return "vnc://\(hostPart)?\(qualityKey)=\(quality)&\(virtualDisplaysKey)=\(n)"
    }

    /// Connection › Save As ile üretilen `.vncloc` belgesinin özü (URL yeter; parola yazılmaz).
    static func vnclocPlist(url: String) -> String {
        let escaped = url
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
        	<key>URL</key>
        	<string>\(escaped)</string>
        </dict>
        </plist>

        """
    }
}

/// Remote'ta Ekran Paylaşımı Yüksek Performans sanal ekranı varken BetterDisplay ekranı kapatılmalı:
/// iki sanal ekran birden açıkken Dinamik Çözünürlük devre dışı kalır (`DRUnavailableWithTwoVirtualDisplays`).
enum RemoteHPPolicy {
    static func shouldReleaseWorkstationVirtual(hpDisplayPresent: Bool) -> Bool { hpDisplayPresent }
    static func shouldRestoreWorkstationVirtual(hpDisplayPresent: Bool, modeIsRemote: Bool) -> Bool {
        modeIsRemote && !hpDisplayPresent
    }
}
