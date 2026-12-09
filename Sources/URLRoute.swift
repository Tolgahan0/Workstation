import Foundation

/// workstation:// URL yolları (Kestirmeler › "URL'yi Aç" ile kullanılabilir).
///   workstation://remote[?res=WxH|preset=mbp14] · workstation://sleep · workstation://desktop
///   workstation://profile/<ad>
///   workstation://fan/auto|half|max
///   workstation://keepawake/on|off[?hours=2|minutes=90] · workstation://keepawake/3h
///   workstation://clean/scan · workstation://clean/auto · workstation://clean/full
///   workstation://fit?res=WxH (Remote sürerken sanal ekranı istemciye uydur)
///   workstation://update (denetle, varsa kur) · workstation://update/check (yalnızca denetle)
///   workstation://input/test[?sec=30] (Masaüstünde yerel girdi algılamayı dener, yalnızca günlüğe yazar)
///   workstation://input/access (Giriş İzleme iznini ister / ayarı açar)
enum URLRoute: Equatable {
    enum CleanAction: Equatable { case scan, auto, full }

    case mode(WorkMode, resolution: String?)
    case profile(String)
    case fan(FanMode)
    case keepAwake(on: Bool, seconds: TimeInterval?)
    case clean(CleanAction)
    case update(install: Bool)
    /// Remote sürerken sanal ekranı istemcinin Ekran Paylaşımı alanına uydur: workstation://fit?res=WxH
    case fit(String)
    case inputTest(seconds: Int)
    case inputAccess
    /// Panelin monitör listesini günlüğe yazar (teşhis): workstation://monitors
    case monitors
    /// Uygulama Kaldırıcı penceresi: workstation://apps[?app=/Applications/X.app][&scan=1]
    case apps(app: String?, scan: Bool, bundle: String? = nil, name: String? = nil)
    /// Paneli aç: workstation://panel[/tools|desktop|sleep|remote]
    case panel(tab: String?)

    static func parse(_ str: String, scheme: String = "workstation") -> URLRoute? {
        let full = str.contains("://") ? str : "\(scheme)://\(str)"
        guard let comps = URLComponents(string: full) ?? URLComponents(string: full.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "") else {
            return nil
        }
        let host = (comps.host ?? "").lowercased()
        let pathParts = comps.path.split(separator: "/").map(String.init).filter { !$0.isEmpty }
        let query = comps.queryItems ?? []
        func q(_ name: String) -> String? { query.first { $0.name.lowercased() == name }?.value }

        switch host {
        case "profile", "profil":
            guard let name = pathParts.first ?? q("name"), !name.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            return .profile(pathParts.isEmpty ? name : pathParts.joined(separator: "/"))
        case "clean", "temizle", "cleaner":
            switch (pathParts.first ?? "scan").lowercased() {
            case "scan", "tara": return .clean(.scan)
            case "auto", "otomatik", "run": return .clean(.auto)
            case "full", "tam", "all", "hepsi": return .clean(.full)
            default: return nil
            }
        case "fit", "uydur":
            guard let r = (q("res") ?? pathParts.first).flatMap(RemotePreset.normalize) else { return nil }
            return .fit(r)
        case "monitors", "monitorler":
            return .monitors
        case "apps", "uygulamalar", "uninstall", "kaldir":
            let app = q("app").flatMap { $0.isEmpty ? nil : $0 }
            return .apps(app: app, scan: q("scan") == "1" || pathParts.first?.lowercased() == "scan",
                         bundle: q("bundle").flatMap { $0.isEmpty ? nil : $0 }, name: q("name"))
        case "panel":
            return .panel(tab: pathParts.first?.lowercased())
        case "input", "girdi":
            switch (pathParts.first ?? "test").lowercased() {
            case "access", "izin": return .inputAccess
            case "test":
                let s = q("sec").flatMap(Int.init) ?? 30
                return .inputTest(seconds: min(max(s, 5), 120))
            default: return nil
            }
        case "update", "guncelle":
            let arg = (pathParts.first ?? "install").lowercased()
            return .update(install: arg != "check" && arg != "denetle")
        case "fan":
            guard let raw = pathParts.first ?? q("mode"), let m = fanMode(raw) else { return nil }
            return .fan(m)
        case "keepawake", "awake", "uyanik":
            let arg = (pathParts.first ?? "on").lowercased()
            if arg == "off" || arg == "false" || arg == "kapat" { return .keepAwake(on: false, seconds: nil) }
            if let h = q("hours").flatMap(Double.init), h > 0 { return .keepAwake(on: true, seconds: h * 3600) }
            if let m = q("minutes").flatMap(Double.init), m > 0 { return .keepAwake(on: true, seconds: m * 60) }
            guard let secs = KeepAwake.Duration.seconds(argument: arg) else { return nil }
            return .keepAwake(on: true, seconds: secs)
        default:
            var candidate = host
            if candidate.isEmpty || candidate == "mode" { candidate = pathParts.last ?? "" }
            guard let mode = WorkMode(argument: candidate) else { return nil }
            var res: String?
            for item in query {
                guard let v = item.value else { continue }
                if item.name == "res" { res = RemotePreset.normalize(v) }
                if item.name == "preset", let p = RemotePreset.preset(id: v.lowercased()), p.id != "auto" { res = p.resolution }
            }
            return .mode(mode, resolution: res)
        }
    }

    static func fanMode(_ raw: String) -> FanMode? {
        switch raw.lowercased() {
        case "auto", "otomatik", "system": return .auto
        case "half", "yarim", "yarım", "50": return .half
        case "max", "full", "fullblast", "full-blast", "blast": return .max
        default: return nil
        }
    }
}
