import Foundation
#if canImport(Glibc)
import Glibc
#endif

// Tam Disk Erişimi (TCC kTCCServiceSystemPolicyAllFiles) — güvenilir yoklama, sınıflandırma ve
// izin sonrası tarama sürdürme (yalnızca Foundation; testlerde de derlenir).
//
// Eskiden "izin gerekli" kararı, taramada EPERM alınan yolların sayısından çıkarılıyordu. Bu hem izin varken
// macOS'un yine de kapalı tuttuğu yollarda gereksiz uyarı verebiliyor, hem de neden reddedildiğini ayırt edemiyordu.
// Şimdi yalnızca Tam Disk Erişimi olmadan asla okunamayan bir yolu açmayı deneriz: kullanıcının TCC veritabanı.

enum FDAStatus: String, Codable, Equatable {
    case granted, denied, unknown
}

enum FullDiskAccess {
    /// Sırayla denenir: ilki kesin (TCC.db her Mac'te vardır); diğerleri yalnızca o yoksa.
    static func probePaths(home: String) -> [String] {
        [home + "/Library/Application Support/com.apple.TCC/TCC.db",
         home + "/Library/Safari/Bookmarks.plist",
         home + "/Library/Safari",
         home + "/Library/Mail"]
    }

    /// Bir yolu okumayı dener; 0 = okundu, aksi hâlde errno. Klasörler listelenir (listeleme TCC'ye takılır).
    static func tryRead(_ path: String) -> Int32 {
        var isDir: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: path, isDirectory: &isDir)
        if exists && isDir.boolValue {
            errno = 0
            guard let d = opendir(path) else { return errno == 0 ? EACCES : errno }
            defer { closedir(d) }
            errno = 0
            _ = readdir(d)
            return errno
        }
        let fd = open(path, O_RDONLY)
        if fd < 0 { return errno }
        var b: UInt8 = 0
        let n = read(fd, &b, 1)
        let e: Int32 = n < 0 ? errno : 0
        close(fd)
        return e
    }

    /// İlk kesin sonuç: okunduysa var, EPERM/EACCES ise yok; yol yoksa bir sonrakine geçilir.
    static func evaluate(_ results: [(path: String, err: Int32)]) -> FDAStatus {
        for r in results {
            if r.err == 0 { return .granted }
            if r.err == EPERM || r.err == EACCES { return .denied }
        }
        return .unknown
    }

    static func probe(home: String = FileManager.default.homeDirectoryForCurrentUser.path, paths: [String]? = nil) -> FDAStatus {
        let list = paths ?? probePaths(home: home)
        return evaluate(list.map { ($0, tryRead($0)) })
    }

    /// İzin yokken "izinle açılacak" sayılan yerler: TCC korumalı klasörler ve ~/Library'nin tamamı
    /// (macOS orada uygulama verisini de korur: CloudDocs, AddressBook, Google, Sharing …).
    /// Ölçüm: izinli 1.9.18 taramasında ev klasöründe erişilemeyen 0, izinsizde 300+.
    static func isFixableByFDA(_ path: String, home: String) -> Bool {
        let rel = PathGuard.display(path, home: home)
        return FullRules.isTCCProtected(path, home: home) || rel == "~/Library" || rel.hasPrefix("~/Library/")
    }

    /// Erişilemeyenleri ikiye ayırır: Tam Disk Erişimi verilince açılacaklar / izin olsa da kapalı kalacaklar
    /// ("macOS korumalı, normal"). İzin varken hâlâ okunamayan her şey ikinci gruptur ve asla soru sebebi olmaz.
    static func classify(_ denied: [String], status: FDAStatus, home: String) -> (fixable: [String], normal: [String]) {
        if status == .granted { return ([], denied) }
        var fix: [String] = [], normal: [String] = []
        for p in denied {
            if isFixableByFDA(p, home: home) { fix.append(p) } else { normal.append(p) }
        }
        return (fix, normal)
    }

    /// "Tam Disk Erişimi ver…" yalnızca yoklama izin yok dediğinde (ya da yoklama yapılamadıysa) ve izinle açılacak bir yol varsa.
    /// İzin varken asla sorulmaz.
    static func promptNeeded(status: FDAStatus, denied: [String], home: String) -> Bool {
        guard status != .granted else { return false }
        return !classify(denied, status: status, home: home).fixable.isEmpty
    }

    static func statusLine(_ s: FDAStatus) -> String {
        switch s {
        case .granted: return L("Tam Disk Erişimi: var")
        case .denied: return L("Tam Disk Erişimi: yok")
        case .unknown: return L("Tam Disk Erişimi: bilinmiyor")
        }
    }
}

// MARK: - İzin verildikten sonra sürdürme

/// "Tam Disk Erişimi ver…" tıklandığında kaydedilir; macOS uygulamayı "Çık ve Yeniden Aç" ile kapatınca
/// yeni süreç bunu okur, son raporu geri yükler ve izin geldiyse taramayı kendisi yeniden çalıştırır.
struct FDAResumeState: Codable, Equatable {
    var requestedAt: Date
    var appVersion: String
    var attempts: Int = 1
}

enum FDAResume {
    enum Decision: Equatable {
        case none            // bekleyen istek yok ya da süresi geçti
        case rescan          // izin geldi → raporu geri yükle, taramayı otomatik yeniden başlat
        case stillMissing    // istek var ama izin hâlâ yok → döngüye girme, tek seferlik düzeltmeyi anlat
    }

    static let window: TimeInterval = 2 * 3600

    static func decide(pending: FDAResumeState?, status: FDAStatus, now: Date = Date()) -> Decision {
        guard let p = pending else { return .none }
        let age = now.timeIntervalSince(p.requestedAt)
        guard age >= -60, age < window else { return .none }
        return status == .granted ? .rescan : .stillMissing
    }
}

/// Son tam tarama raporu ve bekleyen izin isteği diskte (~/Library/Application Support/Workstation) tutulur.
enum FullScanStore {
    static var directoryOverride: URL?
    static var dir: URL {
        directoryOverride ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Workstation", isDirectory: true)
    }
    static var reportURL: URL { dir.appendingPathComponent("fullscan-last.json") }
    static var resumeURL: URL { dir.appendingPathComponent("fullscan-fda-pending.json") }

    static func encoder() -> JSONEncoder { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; return e }
    static func decoder() -> JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }

    @discardableResult
    static func saveReport(_ r: FullScanReport) -> Bool {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let data = try? encoder().encode(r) else { return false }
        return (try? data.write(to: reportURL, options: .atomic)) != nil
    }

    static func loadReport() -> FullScanReport? {
        guard let d = try? Data(contentsOf: reportURL) else { return nil }
        return try? decoder().decode(FullScanReport.self, from: d)
    }

    static func savePending(_ s: FDAResumeState) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let data = try? encoder().encode(s) { try? data.write(to: resumeURL, options: .atomic) }
    }

    static func loadPending() -> FDAResumeState? {
        guard let d = try? Data(contentsOf: resumeURL) else { return nil }
        return try? decoder().decode(FDAResumeState.self, from: d)
    }

    static func clearPending() { try? FileManager.default.removeItem(at: resumeURL) }
}
