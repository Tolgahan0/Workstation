import AppKit
import Darwin

// Pano köprüsü (mini tarafı). Ayrıntılı tasarım ve güvenlik notları için bkz. ClipboardBridgeCore.swift.
// Tailscale arayüzüne (100.x) bağlanan küçük HTTP sunucusu + genel panonun izlenmesi.
// Pano içeriği yalnızca bellekte tutulur; günlüğe yalnızca "metin/görsel/dosya eşitlendi" yazılır.

final class ClipboardBridge {

    struct SlotFile { var url: URL; var name: String; var size: Int64 }
    private struct Slot { var seq: Int; var kind: ClipKind; var data: Data; var files: [SlotFile] }
    private struct Batch { var expected: Int; var received: [Int: URL]; var taken: Set<String>; var at: Date }

    // Yapılandırma (testler için ayarlanabilir)
    var pasteboardName: NSPasteboard.Name?
    var testMode = false
    var bindAddressOverride: String?
    var portOverride: UInt16?
    var cacheRoot: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches/Workstation/Pano", isDirectory: true)
    var statusProvider: () -> TailscaleStatus? = { nil }
    var viewerCheck: () -> Bool = { RemoteSessionProbe.inspectViewer() ?? false }
    var onStatus: ((ClipboardBridgeStatus) -> Void)?

    private let lock = NSLock()
    private var status = ClipboardBridgeStatus()
    private var listenFD: Int32 = -1
    private var boundIP: String?
    private var acceptSource: DispatchSourceRead?
    private let acceptQueue = DispatchQueue(label: "com.tolgahanayaz.workstationmode.clip.accept", qos: .utility)
    private let ioQueue = DispatchQueue(label: "com.tolgahanayaz.workstationmode.clip.io", qos: .utility, attributes: .concurrent)
    private var monitor: Timer?
    private var rebindTimer: Timer?
    private var lastChangeCount = -1
    private var ownChangeCount = -2
    private var seq = 0
    private var slot: Slot?
    private var batches: [String: Batch] = [:]
    private var viewerCache: (at: Date, value: Bool)?
    private var lastPublish = Date.distantPast
    private(set) var running = false

    var port: UInt16 { portOverride ?? ClipboardPolicy.port }
    private var pb: NSPasteboard { pasteboardName.map { NSPasteboard(name: $0) } ?? .general }

    // MARK: Yaşam döngüsü (ana iş parçacığı)

    func start() {
        guard !running else { return }
        running = true
        lastChangeCount = pb.changeCount
        purgeOldCache()
        let m = Timer(timeInterval: 0.8, repeats: true) { [weak self] _ in self?.tick() }
        m.tolerance = 0.3
        RunLoop.main.add(m, forMode: .common)
        monitor = m
        let r = Timer(timeInterval: 30, repeats: true) { [weak self] _ in self?.bindIfNeeded() }
        r.tolerance = 5
        RunLoop.main.add(r, forMode: .common)
        rebindTimer = r
        bindIfNeeded()
        update { $0.enabled = true }
    }

    func stop() {
        guard running else { return }
        running = false
        monitor?.invalidate(); monitor = nil
        rebindTimer?.invalidate(); rebindTimer = nil
        closeListener()
        lock.lock(); slot = nil; batches = [:]; lock.unlock()
        update { $0.listening = false; $0.helperLastSeen = nil }
    }

    func publishDisabled() { update { $0.enabled = false; $0.listening = false } }

    var currentStatus: ClipboardBridgeStatus { lock.lock(); defer { lock.unlock() }; return status }

    private func update(_ change: (inout ClipboardBridgeStatus) -> Void) {
        lock.lock(); change(&status); let s = status; lock.unlock()
        DispatchQueue.main.async { [weak self] in self?.onStatus?(s) }
    }

    /// Yardımcı konuştu (en çok 2 sn'de bir arayüze yayınlanır).
    private func touchHelper() {
        lock.lock(); status.helperLastSeen = Date(); let due = Date().timeIntervalSince(lastPublish) > 2
        if due { lastPublish = Date() }; let s = status; lock.unlock()
        if due { DispatchQueue.main.async { [weak self] in self?.onStatus?(s) } }
    }

    private func synced(_ kind: ClipKind, _ direction: String) {
        update { $0.lastSyncAt = Date(); $0.lastKind = kind; $0.lastDirection = direction }
        Log.info("Pano köprüsü: \(ClipboardBridgeStatus.kindWord(kind)) eşitlendi \(direction)")
    }

    // MARK: Dinleyici

    private func localIP() -> String? { bindAddressOverride ?? NetworkInfo.tailscaleIPv4() }

    private func bindIfNeeded() {
        let ip = localIP()
        if ip == boundIP, listenFD >= 0 { return }
        closeListener()
        guard let ip = ip else { update { $0.listening = false }; return }
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return }
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        guard inet_pton(AF_INET, ip, &addr.sin_addr) == 1 else { close(fd); return }
        let ok = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        guard ok == 0, listen(fd, 8) == 0 else {
            Log.warn("Pano köprüsü: \(ip):\(port) dinlenemedi (errno \(errno))")
            close(fd); update { $0.listening = false }; return
        }
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        listenFD = fd
        boundIP = ip
        let src = DispatchSource.makeReadSource(fileDescriptor: fd, queue: acceptQueue)
        src.setEventHandler { [weak self] in self?.acceptLoop(fd) }
        src.resume()
        acceptSource = src
        update { $0.listening = true }
        Log.info("Pano köprüsü dinliyor: \(ip):\(port) (yalnızca Tailscale)")
    }

    private func closeListener() {
        acceptSource?.cancel(); acceptSource = nil
        if listenFD >= 0 { close(listenFD); listenFD = -1 }
        boundIP = nil
    }

    private func acceptLoop(_ lfd: Int32) {
        while true {
            var ss = sockaddr_in()
            var len = socklen_t(MemoryLayout<sockaddr_in>.size)
            let c = withUnsafeMutablePointer(to: &ss) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { accept(lfd, $0, &len) } }
            if c < 0 { return }
            var ipbuf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            var a = ss.sin_addr
            inet_ntop(AF_INET, &a, &ipbuf, socklen_t(INET_ADDRSTRLEN))
            let remote = String(cString: ipbuf)
            _ = fcntl(c, F_SETFL, fcntl(c, F_GETFL) & ~O_NONBLOCK)
            ioQueue.async { [weak self] in
                self?.handle(c, remoteIP: remote)
                close(c)
            }
        }
    }

    // MARK: Pano izleme (ana iş parçacığı)

    private func viewerActive() -> Bool {
        if testMode { return true }
        lock.lock(); let c = viewerCache; lock.unlock()
        if let c = c, Date().timeIntervalSince(c.at) < 5 { return c.value }
        let v = viewerCheck()
        lock.lock(); viewerCache = (Date(), v); lock.unlock()
        return v
    }

    private func tick() {
        let p = pb
        let cc = p.changeCount
        guard cc != lastChangeCount else { return }
        lastChangeCount = cc
        if cc == ownChangeCount { return }
        // Ekran Paylaşımı oturumu yokken panoya hiç dokunulmaz.
        guard viewerActive() else { lock.lock(); slot = nil; lock.unlock(); return }
        let types = (p.types ?? []).map { $0.rawValue }
        guard !ClipboardPolicy.shouldSkip(types: types) else { lock.lock(); slot = nil; lock.unlock(); return }
        let urls = (p.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        let text = p.string(forType: .string)
        let hasText = (text?.isEmpty == false)
        let hasImage = types.contains(NSPasteboard.PasteboardType.png.rawValue) || types.contains(NSPasteboard.PasteboardType.tiff.rawValue)
        guard let kind = ClipboardPolicy.chooseKind(hasFileURLs: !urls.isEmpty, hasText: hasText, hasImage: hasImage) else { return }
        switch kind {
        case .text:
            guard let d = text?.data(using: .utf8), d.count <= ClipboardPolicy.maxTextBytes else { return }
            publish(kind: .text, data: d, files: [])
        case .image:
            guard let d = Self.pngData(from: p), d.count <= ClipboardPolicy.maxImageBytes else { return }
            publish(kind: .image, data: d, files: [])
        case .files:
            let next = seq + 1
            ioQueue.async { [weak self] in
                guard let self = self, let files = self.prepareFiles(urls, forSeq: next) else { return }
                self.publish(kind: .files, data: Data(), files: files)
            }
        }
    }

    private func publish(kind: ClipKind, data: Data, files: [SlotFile]) {
        lock.lock()
        seq += 1
        slot = Slot(seq: seq, kind: kind, data: data, files: files)
        lock.unlock()
    }

    private static func pngData(from p: NSPasteboard) -> Data? {
        if let d = p.data(forType: .png) { return d }
        if let t = p.data(forType: .tiff), let rep = NSBitmapImageRep(data: t) { return rep.representation(using: .png, properties: [:]) }
        return nil
    }

    /// Klasörler zip'lenir; sınırları aşanlar atlanır.
    private func prepareFiles(_ urls: [URL], forSeq s: Int) -> [SlotFile]? {
        var out: [SlotFile] = []
        var taken = Set<String>()
        let fm = FileManager.default
        for u in urls.prefix(ClipboardPolicy.maxFiles) {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: u.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                let dir = cacheRoot.appendingPathComponent("out/\(s)", isDirectory: true)
                try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
                let name = ClipboardPolicy.uniqueName(ClipboardPolicy.sanitizeFileName(u.lastPathComponent) + ".zip", taken: taken)
                let dst = dir.appendingPathComponent(name)
                let r = Shell.run("/usr/bin/ditto", ["-c", "-k", "--keepParent", u.path, dst.path], timeout: 120)
                guard r.succeeded, let size = (try? fm.attributesOfItem(atPath: dst.path)[.size] as? NSNumber)?.int64Value,
                      size <= ClipboardPolicy.maxFileBytes else { continue }
                taken.insert(name)
                out.append(SlotFile(url: dst, name: name, size: size))
            } else {
                guard let size = (try? fm.attributesOfItem(atPath: u.path)[.size] as? NSNumber)?.int64Value,
                      size <= ClipboardPolicy.maxFileBytes else { continue }
                let name = ClipboardPolicy.uniqueName(ClipboardPolicy.sanitizeFileName(u.lastPathComponent), taken: taken)
                taken.insert(name)
                out.append(SlotFile(url: u, name: name, size: size))
            }
        }
        return out.isEmpty ? nil : out
    }

    private func purgeOldCache() {
        let fm = FileManager.default
        let cutoff = Date().addingTimeInterval(-3 * 86400)
        for sub in ["in", "out"] {
            let root = cacheRoot.appendingPathComponent(sub, isDirectory: true)
            guard let items = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.contentModificationDateKey]) else { continue }
            for i in items where ((try? i.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()) < cutoff {
                try? fm.removeItem(at: i)
            }
        }
    }

    // MARK: Pano yazma (ana iş parçacığında, kendi yazımımız yok sayılır)

    private func writeText(_ d: Data) {
        guard let s = String(data: d, encoding: .utf8) else { return }
        DispatchQueue.main.sync {
            let p = pb
            p.clearContents()
            p.setString(s, forType: .string)
            ownChangeCount = p.changeCount; lastChangeCount = p.changeCount
        }
    }

    private func writeImage(_ png: Data) {
        DispatchQueue.main.sync {
            let p = pb
            p.clearContents()
            p.setData(png, forType: .png)
            if let rep = NSBitmapImageRep(data: png), let tiff = rep.tiffRepresentation { p.setData(tiff, forType: .tiff) }
            ownChangeCount = p.changeCount; lastChangeCount = p.changeCount
        }
    }

    private func writeFiles(_ urls: [URL]) {
        DispatchQueue.main.sync {
            let p = pb
            p.clearContents()
            p.writeObjects(urls.map { $0 as NSURL })
            ownChangeCount = p.changeCount; lastChangeCount = p.changeCount
        }
    }

    // MARK: HTTP işleme (ioQueue)

    private func handle(_ fd: Int32, remoteIP: String) {
        var tv = timeval(tv_sec: 15, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        var buf = Data()
        var req: HTTPRequest?
        var chunk = [UInt8](repeating: 0, count: 65536)
        while req == nil {
            let n = recv(fd, &chunk, chunk.count, 0)
            if n <= 0 { return }
            buf.append(chunk, count: n)
            switch MiniHTTP.parse(buf) {
            case .needMore: continue
            case .bad: respond(fd, 400); return
            case .request(let r): req = r
            }
        }
        guard let r = req else { return }
        let st = statusProvider()
        let ip = localIP() ?? ""
        let gate = ClipboardAuth.requestAllowed(r, remoteIP: remoteIP, status: st, localIP: ip, port: port,
                                                viewerConnected: viewerActive(), testMode: testMode)
        guard gate.ok else { respond(fd, gate.code); return }
        touchHelper()
        let leftover = buf.subdata(in: r.headerBytes..<buf.count)
        route(fd, r, leftover: leftover)
    }

    private func respond(_ fd: Int32, _ code: Int, headers: [String: String] = [:], body: Data = Data()) {
        sendAll(fd, MiniHTTP.responseHead(status: code, headers: headers, contentLength: body.count))
        if !body.isEmpty { sendAll(fd, body) }
    }

    private func sendAll(_ fd: Int32, _ d: Data) {
        d.withUnsafeBytes { raw in
            var off = 0
            while off < raw.count {
                let n = send(fd, raw.baseAddress!.advanced(by: off), raw.count - off, 0)
                if n <= 0 { return }
                off += n
            }
        }
    }

    private func readBody(_ fd: Int32, length: Int, leftover: Data) -> Data? {
        var body = leftover
        var chunk = [UInt8](repeating: 0, count: 65536)
        while body.count < length {
            let n = recv(fd, &chunk, min(chunk.count, length - body.count), 0)
            if n <= 0 { return nil }
            body.append(chunk, count: n)
        }
        return body.prefix(length)
    }

    private func route(_ fd: Int32, _ r: HTTPRequest, leftover: Data) {
        let parts = r.path.split(separator: "/").map(String.init)
        switch (r.method, parts) {
        case ("GET", ["v1", "ping"]):
            lock.lock(); let s = seq; lock.unlock()
            respond(fd, 200, headers: ["X-Seq": "\(s)"], body: Data("ok".utf8))

        case ("GET", ["v1", "clip"]):
            let since = Int(r.query["since"] ?? "-1") ?? -1
            lock.lock(); let cur = seq; let sl = slot; lock.unlock()
            guard since >= 0, cur > since, let slot = sl, slot.seq == cur else { respond(fd, 204, headers: ["X-Seq": "\(cur)"]); return }
            switch slot.kind {
            case .text: respond(fd, 200, headers: ["X-Seq": "\(cur)", "X-Kind": "text", "Content-Type": "text/plain; charset=utf-8"], body: slot.data)
            case .image: respond(fd, 200, headers: ["X-Seq": "\(cur)", "X-Kind": "image", "Content-Type": "image/png"], body: slot.data)
            case .files:
                let list = slot.files.map { ["name": $0.name, "size": $0.size] as [String: Any] }
                let json = (try? JSONSerialization.data(withJSONObject: list)) ?? Data("[]".utf8)
                respond(fd, 200, headers: ["X-Seq": "\(cur)", "X-Kind": "files", "Content-Type": "application/json"], body: json)
            }
            synced(slot.kind, "→ MacBook")

        case ("PUT", ["v1", "clip"]):
            let kind = ClipKind(rawValue: r.header("x-kind") ?? "")
            let limit = kind == .image ? ClipboardPolicy.maxImageBytes : ClipboardPolicy.maxTextBytes
            guard let k = kind, k != .files else { respond(fd, 400); return }
            guard r.contentLength <= limit else { respond(fd, 413); return }
            guard let body = readBody(fd, length: r.contentLength, leftover: leftover) else { return }
            if k == .text { writeText(body) } else { writeImage(body) }
            respond(fd, 204)
            synced(k, "→ mini")

        case ("GET", _) where parts.count == 4 && parts[0] == "v1" && parts[1] == "file":
            let sq = parts[2], idx = parts[3]
            lock.lock(); let sl = slot; lock.unlock()
            guard let slot = sl, slot.kind == .files, "\(slot.seq)" == sq, let i = Int(idx), slot.files.indices.contains(i) else { respond(fd, 410); return }
            let f = slot.files[i]
            guard let h = try? FileHandle(forReadingFrom: f.url) else { respond(fd, 404); return }
            defer { try? h.close() }
            sendAll(fd, MiniHTTP.responseHead(status: 200, headers: ["Content-Type": "application/octet-stream"], contentLength: Int(f.size)))
            var sent: Int64 = 0
            while sent < f.size, let d = try? h.read(upToCount: 1 << 20), !d.isEmpty {
                sendAll(fd, d); sent += Int64(d.count)
            }

        case ("PUT", ["v1", "file"]):
            receiveFile(fd, r, leftover: leftover)

        default:
            respond(fd, r.path.hasPrefix("/v1/") ? 405 : 404)
        }
    }

    private func receiveFile(_ fd: Int32, _ r: HTTPRequest, leftover: Data) {
        guard let batch = r.query["batch"], batch.count <= 40, batch.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }),
              let i = Int(r.query["i"] ?? ""), let of = Int(r.query["of"] ?? ""), of >= 1, of <= ClipboardPolicy.maxFiles, i >= 0, i < of,
              let rawName = r.query["name"] else { respond(fd, 400); return }
        guard Int64(r.contentLength) <= ClipboardPolicy.maxFileBytes else { respond(fd, 413); return }
        let fm = FileManager.default
        let dir = cacheRoot.appendingPathComponent("in/\(batch)", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        lock.lock(); var b = batches[batch] ?? Batch(expected: of, received: [:], taken: [], at: Date()); lock.unlock()
        let name = ClipboardPolicy.uniqueName(ClipboardPolicy.sanitizeFileName(rawName), taken: b.taken)
        let dst = dir.appendingPathComponent(name)
        fm.createFile(atPath: dst.path, contents: nil)
        guard let h = try? FileHandle(forWritingTo: dst) else { respond(fd, 500); return }
        var written = 0
        func write(_ d: Data) { try? h.write(contentsOf: d); written += d.count }
        if !leftover.isEmpty { write(leftover.prefix(r.contentLength)) }
        var chunk = [UInt8](repeating: 0, count: 1 << 20)
        while written < r.contentLength {
            let n = recv(fd, &chunk, min(chunk.count, r.contentLength - written), 0)
            if n <= 0 { try? h.close(); try? fm.removeItem(at: dst); return }
            write(Data(chunk[0..<n]))
        }
        try? h.close()
        b.taken.insert(name); b.received[i] = dst
        lock.lock(); batches[batch] = b; lock.unlock()
        if b.received.count == b.expected {
            let urls = (0..<b.expected).compactMap { b.received[$0] }
            lock.lock(); batches[batch] = nil; lock.unlock()
            writeFiles(urls)
            synced(.files, "→ mini")
        }
        respond(fd, 204)
    }
}
