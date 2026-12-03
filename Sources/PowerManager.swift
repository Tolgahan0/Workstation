import Foundation
#if os(macOS)
import IOKit.pwr_mgt
#endif

/// `pmset` ile güç profillerini uygular. Parolasız çalışması için install.sh,
/// /etc/sudoers.d/workstation_toggle dosyasına `NOPASSWD: /usr/bin/pmset` kuralını ekler.
final class PowerManager {
    private static let sudo = "/usr/bin/sudo"
    private static let pmset = "/usr/bin/pmset"

    /// Remote modunda uygulama süreci boyunca boşta uyku *ve ekran* uykusunu engelleyen etkinlik
    /// (pmset displaysleep 0'a ek emniyet). Yalnızca `.idleSystemSleepDisabled` tutulursa
    /// loginwindow oturum bitince ekranı yine uyutur (fiziksel monitörler kapalı olduğu için
    /// eve dönen kullanıcı siyah ekran görür).
    private var remoteActivity: NSObjectProtocol?
    #if os(macOS)
    private var remoteAssertions: [IOPMAssertionID] = []
    #endif

    /// Masaüstü: `sudo pmset -a sleep 0 displaysleep 15 lowpowermode 0`
    func applyDesktopProfile() {
        endRemoteActivity()
        pmsetSudo(["-a", "sleep", "0", "displaysleep", "15", "lowpowermode", "0"])
    }

    /// Uyku/Gece: `sudo pmset -a lowpowermode 1 sleep 1 displaysleep 1 womp 1`
    func applySleepProfile() {
        endRemoteActivity()
        pmsetSudo(["-a", "lowpowermode", "1", "sleep", "1", "displaysleep", "1", "womp", "1"])
    }

    /// Remote: `sudo pmset -a sleep 0 disksleep 0 displaysleep 0 lowpowermode 0 tcpkeepalive 1 autorestart 1 womp 1`
    /// (womp 1: Mac yine de uyursa workstation-connect Wake-on-LAN ile uyandırabilsin.)
    func applyRemoteProfile() {
        pmsetSudo(["-a", "sleep", "0", "disksleep", "0", "displaysleep", "0", "lowpowermode", "0", "tcpkeepalive", "1", "autorestart", "1", "womp", "1"])
        beginRemoteActivity()
    }

    /// `pmset displaysleepnow` — ekranları hemen uyutur (root gerekmez).
    func displaySleepNow() {
        let r = Shell.run(Self.pmset, ["displaysleepnow"], timeout: 10)
        if r.succeeded {
            Log.info("pmset displaysleepnow çalıştırıldı.")
        } else {
            Log.error("pmset displaysleepnow başarısız (\(r.status)): \(r.stderr.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
    }

    /// Zamanlanmış uyanma: `sudo pmset repeat wakeorpoweron <günler> <saat>` veya `repeat cancel` (args nil).
    @discardableResult
    func setRepeatWake(_ args: [String]?) -> Bool {
        pmsetSudo(args ?? ["repeat", "cancel"])
    }

    /// `sudo -n` parolasız çalışır; sudoers kuralı yoksa parola sormak yerine hata verir ve günlüğe yazılır.
    @discardableResult
    private func pmsetSudo(_ args: [String]) -> Bool {
        let r = Shell.run(Self.sudo, ["-n", Self.pmset] + args, timeout: 15)
        let cmd = "sudo pmset \(args.joined(separator: " "))"
        if r.succeeded {
            Log.info("\(cmd) uygulandı.")
            return true
        }
        let err = r.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        if err.lowercased().contains("password") {
            Log.error("\(cmd) başarısız: sudo parola istiyor. /etc/sudoers.d/workstation_toggle kuralını kontrol edin (install.sh'yi tekrar çalıştırın).")
        } else {
            Log.error("\(cmd) başarısız (\(r.status)): \(err)")
        }
        return false
    }

    private func beginRemoteActivity() {
        #if os(macOS)
        guard remoteActivity == nil else { return }
        remoteActivity = ProcessInfo.processInfo.beginActivity(
            options: [.idleSystemSleepDisabled, .idleDisplaySleepDisabled,
                      .suddenTerminationDisabled, .automaticTerminationDisabled],
            reason: L("Workstation Remote modu: Mac mini uykuya geçmemeli"))
        #if os(macOS)
        // loginwindow VNC kopunca "requesting display idle" der; PreventUserIdleDisplaySleep
        // yetmez, NoDisplaySleepAssertion açık isteği de keser.
        let reason = L("Workstation Remote modu: ekran uykuya geçmemeli") as CFString
        for type in [kIOPMAssertionTypePreventUserIdleSystemSleep,
                     kIOPMAssertionTypePreventUserIdleDisplaySleep,
                     kIOPMAssertionTypeNoDisplaySleep] {
            var id: IOPMAssertionID = 0
            if IOPMAssertionCreateWithName(type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), reason, &id) == kIOReturnSuccess {
                remoteAssertions.append(id)
            } else {
                Log.warn("Remote uyku onayı oluşturulamadı: \(type)")
            }
        }
        #endif
        Log.info("Remote uyku engelleme etkinliği başlatıldı (sistem + ekran).")
        #endif
    }

    private func endRemoteActivity() {
        #if os(macOS)
        if let a = remoteActivity {
            ProcessInfo.processInfo.endActivity(a)
            remoteActivity = nil
            #if os(macOS)
            for id in remoteAssertions { IOPMAssertionRelease(id) }
            remoteAssertions.removeAll()
            #endif
            Log.info("Remote uyku engelleme etkinliği sonlandırıldı.")
        }
        #endif
    }
}
