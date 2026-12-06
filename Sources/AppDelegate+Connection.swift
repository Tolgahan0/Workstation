import Cocoa

// Bağlantı durumu: Ekran Paylaşımı izleyicisi bağlı mı (kart + menü çubuğu noktası). Root gerekmez;
// panel açıkken 5 sn'de, kapalıyken 20 sn'de bir tek `nettop` (≈ 25 ms). Tailscale ping yalnızca panel açıkken ve 30 sn'de bir.
extension AppDelegate {

    func startConnectionMonitor() {
        scheduleConnectionPoll(after: 4)
    }

    func scheduleConnectionPoll(after delay: TimeInterval) {
        connectionTimer?.invalidate()
        let t = Timer(timeInterval: max(0.1, delay), repeats: false) { [weak self] _ in self?.pollConnection() }
        t.tolerance = min(2, delay * 0.2)
        RunLoop.main.add(t, forMode: .common)
        connectionTimer = t
    }

    /// Panel açılınca beklemeden bir okuma.
    func connectionPollNow() {
        scheduleConnectionPoll(after: 0.1)
    }

    private func pollConnection() {
        guard !connectionPolling else {
            scheduleConnectionPoll(after: 1)
            return
        }
        connectionPolling = true
        let panelOpen = popover != nil
        connectionQueue.async { [weak self] in
            guard let self = self else { return }
            let snap = self.connectionCollector.collect(withPing: panelOpen)
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.connectionPolling = false
                self.applyConnection(snap)
                self.scheduleConnectionPoll(after: ConnectionPolicy.interval(panelOpen: self.popover != nil))
            }
        }
    }

    private func applyConnection(_ snap: ConnectionSnapshot) {
        let old = panelModel.connection
        if old.connected != snap.connected || old.viewers.map({ $0.address }) != snap.viewers.map({ $0.address }) {
            if let v = snap.viewers.first {
                Log.info("Bağlantı: izleyici bağlı — \(ConnectionStatus.title(v)) \(v.address) [\(ConnectionStatus.kindText(v))] · \(ConnectionStatus.pathText(v))")
            } else {
                Log.info("Bağlantı: izleyici kalmadı")
            }
        } else if let a = old.viewers.first, let b = snap.viewers.first, a.path != b.path, ConnectionStatus.isRelay(b) != ConnectionStatus.isRelay(a) {
            Log.info("Bağlantı: yol değişti — \(ConnectionStatus.pathText(b))")
        }
        if ConnectionPolicy.shouldPublish(old: old, new: snap, panelOpen: popover != nil) { panelModel.connection = snap }
        setViewerIndicator(connected: snap.connected, tooltip: ConnectionStatus.tooltip(snap, now: snap.checkedAt))
    }
}
