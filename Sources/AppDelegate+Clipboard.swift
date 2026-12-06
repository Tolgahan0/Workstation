import Cocoa

// Pano köprüsü bağlantısı: MacBook'taki küçük yardımcıyla metin/görsel/dosya eşitler (bkz. ClipboardBridge).
// Varsayılan açık; panelden kapatılabilir. Ekran Paylaşımı izleyicisi yokken pano hiç okunmaz.
extension AppDelegate {
    static let clipboardEnabledKey = "clipboardBridgeEnabled"

    var clipboardBridgeEnabled: Bool {
        get { UserDefaults.standard.object(forKey: Self.clipboardEnabledKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: Self.clipboardEnabledKey) }
    }

    func startClipboardBridge() {
        let probe = TailscaleProbe()
        clipboardBridge.statusProvider = { probe.status() }
        clipboardBridge.onStatus = { [weak self] s in self?.panelModel.clipStatus = s }
        panelModel.clipEnabled = clipboardBridgeEnabled
        panelModel.onToggleClipboard = { [weak self] on in self?.setClipboardBridge(enabled: on) }
        if clipboardBridgeEnabled { clipboardBridge.start() } else { clipboardBridge.publishDisabled() }
    }

    func setClipboardBridge(enabled: Bool) {
        clipboardBridgeEnabled = enabled
        panelModel.clipEnabled = enabled
        if enabled { clipboardBridge.start() } else { clipboardBridge.stop(); clipboardBridge.publishDisabled() }
        Log.info("Pano köprüsü \(enabled ? "açıldı" : "kapatıldı")")
    }
}
