<p align="center">
  <img src="docs/assets/banner.svg" alt="Workstation" width="100%">
</p>

<p align="center">
  <a href="https://github.com/Tolgahan0/Workstation/releases/latest"><img alt="Sürüm" src="https://img.shields.io/github/v/release/Tolgahan0/Workstation?label=s%C3%BCr%C3%BCm&color=2f6fde"></a>
  <a href="https://github.com/Tolgahan0/Workstation/releases/latest/download/Workstation.dmg"><img alt="İndir: Workstation.dmg" src="https://img.shields.io/badge/indir-Workstation.dmg-0071e3?logo=apple"></a>
  <img alt="macOS 13+" src="https://img.shields.io/badge/macOS-13%2B-111?logo=apple">
  <img alt="Apple Silicon ve Intel" src="https://img.shields.io/badge/Apple%20Silicon%20%2B%20Intel-evrensel-555">
  <img alt="Swift 5" src="https://img.shields.io/badge/Swift-5-F05138?logo=swift&logoColor=white">
  <a href="LICENSE"><img alt="Lisans: GPL-3.0" src="https://img.shields.io/badge/lisans-GPL--3.0-34c759"></a>
</p>

# Workstation

🌐 **Web sitesi:** [tolgahan0.github.io/Workstation](https://tolgahan0.github.io/Workstation/) (Türkçe / English)

**Mac mini'ni tek tıkla işe, uykuya ya da uzaktan çalışmaya hazırlayan menü çubuğu uygulaması.**
Monitörleri kapatıp açar, MacBook'tan bağlanınca doğru boyutta bir ekran hazırlar, fanları yönetir, geliştirici araçlarının şişirdiği diski güvenle temizler ve kendini günceller.

> Görseller **çizimdir**; gerçek ekran görüntüleri yakında [`docs/screenshots/`](docs/screenshots/) klasörüne eklenecek.

<p align="center">
  <img src="docs/assets/panel-modes.svg" alt="Panel çizimi: modlar ve Remote" width="360">
  &nbsp;&nbsp;
  <img src="docs/assets/panel-cleaner.svg" alt="Panel çizimi: disk temizleyici" width="360">
</p>

## Neler yapar?

| | | |
|---|---|---|
| 🖥️ **Masaüstü** <br> Monitörler açılır, her biri son parlaklığıyla gelir. | 🌙 **Uyku** <br> Monitörler ekran uykusuna girer (bağlantıları kesilmez, uyanınca son durumlarıyla gelir), Mac az enerjiyle dinlenir. | 🛰️ **Remote** <br> Monitörler kapanır, MacBook'un boyutunda sanal ekran açılır. |
| 🌀 **Fan kontrolü** <br> Otomatik · Yarım · Tam hız; ısınınca kendiliğinden güvenli moda geçer. | 🧹 **Disk temizleyici** <br> Eski derlemeler, önbellekler, yapay zekâ araçlarının artıkları. Kullanılan hiçbir şeye dokunmaz. | ⬆️ **Otomatik güncelleme** <br> Yeni sürüm çıkınca haber verir, istersen kendisi kurar. |
| 📡 **Uyandır ve bağlan** <br> MacBook'tan tek komutla uyandır, Remote'a al, Ekran Paylaşımı'nı aç. | ⏰ **Zamanlama ve otomasyon** <br> Belli saatlerde mod değiştir; biri bağlanınca Remote'a geç. | 🔗 **Kestirmeler ve terminal** <br> `workstation://` adresleri ve `workstation` komutu. |

Boştayken arka planda dönen bir şey yok: her şey bir olay olunca (uyanma, bağlantı, zamanı gelen bir plan) çalışır. Yeni özelliklerin hepsi **varsayılan olarak kapalıdır**.

## Kurulum

### Kolay yol: DMG (önerilen)

<p align="center"><img src="docs/screenshots/dmg-window.png" alt="DMG penceresi: Workstation'ı Applications'a sürükle" width="520"></p>

1. **[Workstation.dmg'yi indir](https://github.com/Tolgahan0/Workstation/releases/latest/download/Workstation.dmg)** (her zaman son sürüm) ve aç. Eski sürümler: [Releases](https://github.com/Tolgahan0/Workstation/releases).
2. **Workstation**'ı sağdaki **Applications** klasörüne sürükle.
3. Applications'ta Workstation'a **sağ tıkla › Aç**. İlk seferde macOS "geliştirici doğrulanamadı" diyebilir; yine **Aç**'a bas. Menü çubuğunda Mac mini simgesi belirir.
4. **Önerilir — bir kez:** DMG penceresinde **aşağı kaydır**, **`Kurulum.command`** dosyasına **sağ tıkla › Aç**. Mac parolan bir kez sorulur ve şunlar kurulur:
   - fan kontrolü (`wm-fanhelper` yardımcısı),
   - parolasız mod geçişi (`pmset` için sudoers kuralı; bu olmadan Uyku/Remote'un güç ayarları uygulanamaz),
   - `workstation` / `workstation-connect` komutları (`ssh studio workstation remote`),
   - açılışta otomatik başlatma.

   Sürükleyerek kurduğunda uygulama bunları kendisi kurmaz; fan kartı "kurulumu bir kez daha çalıştır" der. `Kurulum.command` uygulamayı Applications'a da kopyaladığı için 2–3. adımları atlayıp doğrudan onu da kullanabilirsin. DMG elinde değilse aynı adım: `/Applications/Workstation.app/Contents/Resources/postinstall.sh`

> **"Açılamıyor" uyarısı mı çıktı?** Uygulama Apple'a ücretli geliştirici hesabıyla imzalatılmadı. Şunlardan biri yeter:
> - Sistem Ayarları › Gizlilik ve Güvenlik › en altta **"Yine de Aç"**
> - ya da Terminal'de: `xattr -dr com.apple.quarantine /Applications/Workstation.app`

### Kaynaktan

Yalnızca Xcode Command Line Tools gerekir (Xcode gerekmez):

```bash
git clone https://github.com/Tolgahan0/Workstation.git && cd workstation
./install.sh      # sudo olmadan çalıştır; parola bir kez sorulur
```

`install.sh` → BetterDisplay'i hazırlar → `build.sh` ile derler → `/Applications/Workstation.app`'e kopyalar → fan yardımcısını, komutları ve açılış öğesini kurar. Eski adıyla kurulmuş **WorkstationMode.app** ve giriş öğesi otomatik kaldırılır; ayarların korunur.

## Kullanım

Menü çubuğundaki Mac mini simgesine tıkla. Simgenin köşesindeki nokta modu gösterir:
yok = **Masaüstü** · mavi = **Uyku** · yeşil = **Remote** · sarı = geçiş sürüyor.

Uyku ve Remote başlamadan önce ekranda kısa bir geri sayım çıkar; **İptal** ya da **Esc** ile vazgeçebilirsin.

```mermaid
stateDiagram-v2
    [*] --> Masaüstü
    Masaüstü --> Uyku: Başlat / plan / komut
    Masaüstü --> Remote: Başlat / biri bağlandı / komut
    Uyku --> Masaüstü: fare, klavye ya da uyanma
    Remote --> Masaüstü: sadece elle (Masaüstü'ne dön)
    Remote --> Uyku: bağlantı bitti + süre doldu (isteğe bağlı)
    note right of Remote
      Remote'dayken monitörler
      kendiliğinden asla açılmaz
    end note
```

## Uzaktan çalışma (Remote) kurulumu

1. **Mac mini'de:** Sistem Ayarları › Genel › Paylaşma › **Uzaktan Giriş** ve **Ekran Paylaşımı**'nı aç.
2. **MacBook'ta** Workstation'ı aç (iki Mac'te de [Tailscale](https://tailscale.com) kurulu olsun). Komut yazmak gerekmez:
   - Mac mini kendini ev ağında duyurur; MacBook evdeyken onu bulur, ev adresini, Tailscale adresini, SSH kullanıcısını ve MAC adresini `~/.config/workstation/config`'e kendisi yazar (ilk seferde **Yerel Ağ** iznine onay ver).
   - Remote sekmesindeki **Mac mini'ye bağlan** kartında **Bağlan**: evde değilsen Tailscale'i açar ve bağlanmasını bekler, Mac mini'yi uyandırır, bu MacBook'un tam ekran alanına (14": çentik altı 1512x945) uyan sanal ekranla Remote'a alır ve Ekran Paylaşımı'nı gerçekten yanıt veren adresle açar.
   - Ekran Paylaşımı penceresini tam ekran yapınca ya da pencereyi yeniden boyutlandırınca sanal ekran birkaç saniye içinde pencerenin oranına yeniden uydurulur (Ekran Paylaşımı'nı elle açsan da). Pencere oranları için hazır bir mod ızgarası vardır (1512 genişlikte 1.40–2.10), bu yüzden uydurma sanal ekranı yeniden bağlamaz ve yanlarda bant kalmaz.
   - Tailscale kapalıysa Workstation açılışta onu arka planda başlatır ve kartta uyarır. Güncellemeler MacBook'ta Mac boştayken (Ekran Paylaşımı kapalıyken) kendiliğinden kurulur.
   - Terminalden: `workstation-connect` (aynı akış), `workstation fit 1512x945` (Mac mini'de sanal ekranı elle uydurur).

- **Evden dışarıda:** `studio.local` ve `192.168.…` yalnızca ev ağında çalışır; Tailscale adresine kendiliğinden geçilir. Ekran Paylaşımı, SSH'nin gerçekten ulaştığı adres üzerinden açılır; hiçbir adres erişilemezse ne kontrol edileceğini söyler. Ekran Paylaşımı uygulamasıyla elle bağlanıyorsan Remote kartındaki **Dışarıdan** adresini (`vnc://…ts.net`) kullan.
- **MacBook'ta Workstation yoksa (yalnızca Ekran Paylaşımı):** istemci boyutunu Mac mini bilemez (Standart bağlantı pencere boyutunu göndermez). En iyisi **Yüksek Performans** + **Dinamik Çözünürlük**: Ekran Paylaşımı Mac mini'de pencere boyutunda kendi sanal ekranını açar ve tam ekranı doldurur. Workstation, HP sanal ekranı gelince kendi BetterDisplay ekranını kapatır (ikisi birden açıkken Dinamik Çözünürlük çalışmaz), oturum bitince geri bağlar. MacBook'ta bir kez şu komutu çalıştır; masaüstüne Yüksek Performans kısayolları yazar (parola yazılmaz):

  ```bash
  curl -fsSL https://raw.githubusercontent.com/Tolgahan0/Workstation/main/scripts/macos-screen-sharing-setup.sh | bash
  ```

  Evde `Studio (ev ağı).vncloc`, dışarıda (Tailscale açıkken) `Studio (Tailscale).vncloc` dosyasına çift tıkla. İlk seferde parolanı gir; Standart/Yüksek Performans penceresi çıkmamalı (`numVirtualDisplays=1`, Screen Sharing 7.1 ikilisinde doğrulandı). Bağlanınca araç çubuğunda **Dinamik Çözünürlük**'ü aç, sonra View › Enter Full Screen. Standart bağlantı yedekse Remote kartından ön ayar seç: 14 inç tam ekran (çentik altı) **1512x945**, tüm panel (çentik dahil) **1512x982**, pencere **1512x893**.
- **Neden bant oluyordu:** Ekran Paylaşımı görüntüyü ölçekler ama en-boy oranını korur. Eski otomatik algılama MacBook'tan ölçü almadığında 1512x982'ye (çentik dahil tüm ekran) düşüyordu; tam ekran Ekran Paylaşımı ise çentiğin altındaki 1512x945 alanı kullanır, bu yüzden iki yanda bant kalıyordu. Artık varsayılan 1512x945 ve gerçek ölçü istemciden gelir; en-boy oranı bağlıyken değiştirilmez (sanal ekran yeniden bağlanmaz).
- **Eve dönünce:** Remote'tayken Mac mini'ye **takılı** klavye/fareye dokunmak (USB/Bluetooth; tık, tuş ya da belirgin hareket) monitörleri geri açar. Ekran Paylaşımı oturumu bittikten sonra sanal ekran uyuyabilir; bu durumda fare çoğu zaman yalnızca görünmeyen sanal ekranı uyandırır. Artık iki ek güvence var: Remote süresince ekranın uyuması engellenir (loginwindow isteği dahil) ve izleyici yokken ekranın yerel girdiyle uyanması da Masaüstü'ne geçer. Ekran Paylaşımı'ndan gelen girdi bir HID aygıtından gelmediği için monitörleri asla açmaz; biri uzaktan bağlıyken yalnızca 3 sn içinde iki tık/tuş sayılır. Ayarlar › **Eve dönünce** (varsayılan açık). Giriş İzleme izni olmadan da çalışır: Ekran Paylaşımı bağlı değilken fare hareketi/tıklaması, uzun boşta sonra gelen uyandırma ve sistemin "son girdi" sayacı (klavye dahil) yeter; izin verilirse biri uzaktan bağlıyken de takılı klavye/fare (3 sn içinde 2 tuş/tık) monitörleri açar. İzleyici tespiti `screensharingd` sürecinin kalmasına bakmaz, kurulu bağlantı yoksa oturum bitmiş sayılır. İzin penceresi ilk açılışta bir kez çıkar; sonradan `workstation://input/access`. Denemek için Masaüstünde `open 'workstation://input/test'` (yalnızca günlüğe yazar). Bağlanan olmadı diye Remote kendiliğinden bırakılmaz; 10 dk sonra günlüğe teşhis yazılır.
- **Uzak oturumda takılma (kasma):** Varsayılan sanal ekran HiDPI'dir; 16 inç ön ayarı (1728×1117 HiDPI) 7,7 megapikseldir ve standart (hızlandırılmamış) Ekran Paylaşımı için ağırdır. Remote kartında **Daha akıcı (1x, 60 Hz)** veya **Performans (1x, 60 Hz)** (1280×800) seç; piksel sayısı dörtte bire / yaklaşık 1/8'e iner. İstemci tarafında Ekran Paylaşımı'nda **Yüksek Performans** bağlantısını aç (macOS 14+, her iki Mac'te; Donanım kodlaması kullanır). Görünüm › Kalite ayarını **Uyarlanabilir** bırak. Tailscale mümkünse doğrudan (DERP rölesi değil) bağlanır; ilk saniyeler röle olsa bile genellikle hemen doğruya geçer. Ev ağındaysan `vnc://studio.local` daha kısa yoldur.
- Uyandırma kablolu ağda (Ethernet) en güveniliridir; Remote sekmesindeki **Uyandır ve bağlan** kartı bağlantı türünü ve gerçek MAC adresini gösterir.
- Sanal ekran için [BetterDisplay](https://github.com/waydabber/BetterDisplay) kullanılır; yoksa uygulama ilk Remote'ta kendisi kurar. BetterDisplay'de bir kez **Settings › Integration › CLI** erişimini aç.

### Kapatma ve açılış planı

**Uyku › Kapatma ve açılış planı** bölümünden Mac'in kapanacağı ve açılacağı günleri ve saatleri ayrı ayrı seçebilirsin. Açılış saati seçmezsen istersen mevcut mod kuralına göre uyandırabilirsin. macOS'un planlı kapanışı için Mac'in o saatte uyanık ve oturumun açık olması gerekir. Kaydedilmemiş belgeler kapanışı engelleyebilir.

**Mac açıldıktan sonra Remote’a geç** seçeneği, ilk oturum açıldığında Workstation'ı Remote moduna alır. Fiziksel monitörler sanal ekran hazır olunca kapatılır. FileVault açıksa önce diskin kilidini açıp oturum açman gerekir. Workstation'ın otomatik başlaması için Giriş Öğeleri'nde kayıtlı olması gerekir.

İlk açılışta **Kurulumu tamamla** düğmesiyle macOS yönetici onayı vererek fan ve güç yardımcılarını kurabilirsin. Bu düğme gerektiğinde Fan ve Kapatma ve açılış planı bölümlerinde de görünür.

## Tools

### Fan
**Otomatik** (macOS yönetir) · **Yarım** · **Tam hız**. Mac 95 °C'yi geçerse fanlar kendiliğinden tam hıza çıkar; uygulama kapanınca ya da çökerse fanlar her zaman macOS'a geri bırakılır.

### Kaynaklar
Gerçek ölçüt olan **bellek baskısı** (yeşil · sarı · kırmızı), bellek dökümü (uygulama · sabit · sıkıştırılmış · önbellek — önbellek gerektiğinde hemen boşaltılır), takas, CPU ve GPU. **En çok kullananlar** uygulamaya göre toplanır (tüm Chrome yardımcıları → Google Chrome, simülatör süreçleri → iOS Simülatörü, Claude Code / Cursor Agent / Node.js ajanları); bellek Etkinlik Monitörü'yle aynı ölçüdür (phys_footprint). Panel açıkken 2 sn'de bir, kapalıyken 60 sn'de bir yalnızca baskı ölçülür.

**Boştakileri kapat**: açık iOS simülatörleri (`simctl shutdown all`), terminale bağlı olmayan ve 15 dk'dır boşta duran, etkin bir projede çalışmayan Claude/Cursor/Node CLI ajanları ve Docker Desktop. Kapatılacaklar önce bir onay listesinde gösterilir; süreçler düzgünce (SIGTERM / uygulamadan çık) kapatılır, öndeki uygulamaya ve sistem süreçlerine dokunulmaz. İsteğe bağlı: **Remote/Uyku'ya geçerken ağır boştakileri kapat** (varsayılan kapalı; Docker'a dokunmaz). Bellek baskısı sarı/kırmızıya çıkınca en çok kullanan uygulamayı söyleyen bir bildirim gelir (30 dk'da en fazla bir).

### Sistem
Disk ve ağ özetleri; **Uyanık tut** (1 sa · 3 sa · kapatana dek). Yalnızca panel açıkken ölçülür.

### Disk temizleyici
Xcode, Android, JavaScript, CocoaPods, Homebrew, Docker, Python/Rust/Go ve Claude/Cursor gibi yapay zekâ araçlarının bıraktığı artıkları bulur. **Önce listeler, sen onaylayınca temizler.** Tools sekmesinde kendi kartı var: **Tara** ile elle tarama, hemen altındaki **Otomatik temizlik** kartından açma/kapama, günlük saat ve "disk dolunca" tetikleyicisi.

**Güvenlik kuralları — hepsi her silmeden hemen önce yeniden kontrol edilir:**

| Kural | Ne demek |
|---|---|
| 🔒 Açık dosya yok | `lsof` ile o anda açık olan dosyası olan klasörlere dokunulmaz. |
| 🏃 Çalışan program yok | İçinde çalışan bir programın bulunduğu klasörler atlanır. |
| 🕒 Proje dinleniyor | Yakın zamanda üzerinde çalışılan projelerin çıktıları silinmez (derlemeler için 7, `node_modules` için 14 gün; ayarlanabilir). |
| 🌿 Git'e saygı | Git'te takip edilen hiçbir dosya silinmez; `dist` gibi klasörler ancak `.gitignore`'daysa temizlenir. |
| 🗑️ Önce Çöp | Varsayılan olarak her şey **Çöp Sepeti**'ne gider. Önbellekler için isteğe bağlı **Kalıcı sil**. |
| 🚫 Dokunulmazlar | Ev klasörü, `~/Library`, `.ssh`, anahtar zinciri, `.git`, `.env`, Claude ayarları/hafızası… ve senin **Asla dokunma** listen. |
| 🔗 Kısayol izlenmez | Sembolik bağlantıların hedefine asla gidilmez. |
| 📝 Kayıt | Her temizlik `~/Library/Application Support/Workstation/cleaner-history.json` ve günlüğe yazılır. |

**Otomatik temizlik** varsayılan olarak **kapalıdır**. Açarsan günde bir kez (varsayılan 04:00) ya da disk 20 GB / %10'un altına inince çalışır; pil %30'un altındaysa veya işlemci yoğunsa bekler. Otomatik modda yalnızca güvenli küme temizlenir: Xcode derleme artıkları, kullanılmayan simülatörler, Homebrew önbelleği, Android ve JS derleme çıktıları, npm/pnpm/uv önbellekleri. Docker, Çöp Sepeti, uygulama önbellekleri ve Xcode arşivleri **yalnızca sen seçersen** temizlenir.

> Çöp'e taşınan dosyalar Çöp boşaltılana kadar yer kaplamaya devam eder.

**Disk halkası:** Tools'taki disk kartında halka üç parçadır — gri dolu, mavi temizlenebilir (Temizle düğmesiyle aynı renk), yeşil boş (%20 altı turuncu, %10 altı kırmızı); ortada boş yüzde ve GB yazar, üstüne gelince ayrıntı çıkar.

**Tara → Temizle:** Tarama hiçbir şeyi silmez. Tools kartında taramadan sonra **Temizle** düğmesi çıkar; bir kez daha onaylayınca temizlik başlar. Son temizliğin sonucu kategori kategori (açılan alan, atlananlar ve hatalar) temizleyici sayfasında görünür; `workstation clean --yes` aynı dökümü yazar. Docker derleme önbelleği artık `docker builder prune -a` ile tamamen temizlenir ve açılan alan `docker system df` ile önce/sonra ölçülür (eskiden yalnızca "sahipsiz" kayıtlar silindiği için raporlanan GB'lar açılmıyordu).

**Uzun süredir açılmayan .txt dosyaları:** Ev klasöründe (Library, gizli klasörler, `node_modules` ve proje klasörleri hariç) son açılması (Spotlight `kMDItemLastUsedDate`, yoksa değişiklik tarihi) eşikten (varsayılan 180 gün, kategori kartından ayarlanır) eski `.txt`'ler listelenir. **Hiçbiri seçili gelmez**, otomatik modda ve `clean --yes`'te asla silinmez; işaretlediklerin Çöp'e gider. `requirements.txt`, `CMakeLists.txt`, `LICENSE.txt` gibi proje dosyaları hiç listelenmez.

### Uygulamalar
Tools › **Uygulamalar** kartı ayrı bir **Uygulama Kaldırıcı** penceresi açar (menü panelinin içinde değil — panel dosya seçici açılınca kapanıyordu). Pencereye uygulamayı **sürükleyip bırakabilir**, **Uygulama seç…** ile (pencereye bağlı sayfa olarak açılır) seçebilir ya da kullanılmayanlar listesinden **Kaldır…** diyebilirsin. `workstation://apps` · `workstation://apps?app=/Applications/X.app` · `workstation://apps?bundle=com.foo.App&name=X` (paketi silinmiş uygulamanın kalıntıları).

- **Kullanılmayanları bul:** `/Applications` ve `~/Applications`'ta eşikten (30–730 gün, varsayılan 120) uzun süredir açılmayan uygulamalar boyut ve son açılma tarihiyle listelenir. Apple uygulamaları ve şu an açık olanlar gösterilmez. **Yalnızca liste — hiçbir şey kendiliğinden silinmez.**
- **Uygulama kaldır…:** Listeden ya da herhangi bir uygulamayı seç; paket ve kalıntıları (`~/Library` ve `/Library` altındaki Application Support, Caches, Preferences, Containers, Group Containers, Saved Application State, Logs, HTTPStorages, WebKit, Cookies, LaunchAgents/Daemons, PrivilegedHelperTools) boyutlarıyla seçili gelir; istemediğinin işaretini kaldırırsın. **Çöp'e taşı → Evet, kaldır** dedikten sonra uygulama açıksa kapatılır ve her şey **Çöp Sepeti'ne** taşınır (geri alınabilir). Önce Finder/NSWorkspace ile taşınır; olmazsa yönetici izniyle (macOS parola sorar) öğe öğe denenir — biri başarısız olsa diğerleri yine taşınır. macOS'un koruduğu `~/Library/Containers` öğeleri taşınamazsa liste pencerede kalır; Finder'da göster ile Çöp'e sürükleyebilir ya da Workstation'a Tam Disk Erişimi verebilirsin.
- **Eşleştirme muhafazakârdır:** yalnızca tam paket kimliği (`com.foo.App`, `com.foo.App.plist`, `TEAMID.com.foo.App`…), kimliğin harfi harfine uzantıları (`com.foo.App.helper`) ya da Application Support/Caches/Logs'ta **tam uygulama adı**. Ortak üretici klasörleri (`Google`, `Adobe`, `JetBrains`…) asla seçilmez; yalnızca içlerindeki ürüne özel alt klasör (ör. `Google/Chrome`). Başka bir kurulu uygulamanın kimliğine ait dosyalar (ör. `com.google.chrome.for.testing`) dışarıda kalır.
- Komut satırı: `workstation apps unused [--days N]`, `workstation apps leftovers <Uygulama>`, `workstation apps uninstall <Uygulama>` (deneme) / `--yes` (Çöp'e taşır).

## Adresler ve komutlar

| İş | Kestirme / URL | Terminal (yerelde ya da `ssh studio …`) |
|---|---|---|
| Masaüstü / Uyku | `workstation://desktop` · `workstation://sleep` | `workstation desktop` · `workstation sleep` |
| Remote | `workstation://remote?res=1512x982` · `?preset=mbp16` | `workstation remote 1512x982` · `workstation remote mbp16` |
| Profil uygula | `workstation://profile/Kod` | `workstation profile Kod` |
| Fan | `workstation://fan/auto` · `/half` · `/max` | `workstation fan max` |
| Uyanık tut | `workstation://keepawake/on` · `/off` · `/3h` | `workstation keepawake 90m` |
| Disk taraması | `workstation://clean/scan` | `workstation clean --dry-run` |
| Otomatik temizlik | `workstation://clean/auto` | `workstation clean --auto` |
| Tam disk taraması | `workstation://clean/full` | `workstation clean --full` (`--save`, `--json`, `--out f.json`) |
| Seçilenleri temizle | — | `workstation clean --yes` |
| Durum / günlük | — | `workstation status` · `workstation log` |
| Bağlantı durumu | `workstation://` yok | `workstation connection` (ya da `workstation status -v`): Ekran Paylaşımı izleyicisi, Tailscale düğüm adı, süre, yol (doğrudan / röle) ve gecikme |

### Kestirmeler (Shortcuts)
Kestirmeler › yeni kestirme › **URL'yi Aç** → yukarıdaki adreslerden biri. Siri ile de çalışır ("Hey Siri, Remote").

## Otomatik güncelleme

Uygulama açılıştan kısa süre sonra, uykudan uyanınca, panel her açıldığında (son bakıştan 2 dk geçtiyse) ve 15 dakikada bir GitHub'daki son sürüme bakar. Yeni sürüm varsa menü çubuğu simgesi kırmızı olur ve başlıkta **"Güncelleme var"** rozeti çıkar; **Ayarlar › Güncelleme › Güncelle**'ye basman yeter.

```mermaid
flowchart LR
    A[Açılış / 24 saatte bir] --> B{Yeni sürüm var mı?}
    B -- Hayır --> Z[Bekle]
    B -- Evet --> C[Rozet + bildirim]
    C --> D[Güncelle]
    D --> E[zip indir]
    E --> F{SHA-256, paket kimliği<br/>ve imza doğru mu?}
    F -- Hayır --> X[Vazgeç, eski sürüm kalır]
    F -- Evet --> G[Uygulama kapanır]
    G --> H[Yeni sürüm yerleşir<br/>karantina kaldırılır]
    H --> I{Fan yardımcısı değişti mi?}
    I -- Evet --> J[Bir kez parola sorulur]
    I -- Hayır --> K[Yeniden açılır]
    J --> K
```

- **Otomatik güncelle** (varsayılan kapalı = sadece haber verir). Açıksa Remote modundayken kurulum yapılmaz.
- **Beta sürümleri** isteğe bağlıdır.
- Depo gizliyse Ayarlar'dan **GitHub anahtarı** ekle (yalnızca okuma izni yeter); anahtar macOS Anahtar Zinciri'nde saklanır.

## Sık sorulanlar

<details>
<summary><b>Remote "BetterDisplay CLI kapalı" diyor.</b></summary>

BetterDisplay › Settings › Application (Integration) bölümünde **CLI / URL scheme** erişimini aç. Uygulama bunu açılışta bir kez hatırlatır; kapalıyken güvenlik için monitörlerin kapatılmaz.
</details>

<details>
<summary><b>BetterDisplay Pro lisansı gerekiyor mu?</b></summary>

Monitörleri kapatmak için **hayır**; bunu Workstation kendisi yapar. Sanal ekran özelliği BetterDisplay'in ücretsiz sürümünde sınırlı olabilir. Sanal ekran açılamazsa Remote durur ve monitörlerin açık kalır.
</details>

<details>
<summary><b>Mod değişirken ekranlar neden bir an kararıyor?</b></summary>

Monitör kapatıp açmak macOS'un tüm ekran düzenini yeniden kurmasına yol açar; bu yüzden geçişte ekranlar bir iki saniye kararıp gelir. Bu normaldir, pencerelerin yerinde kalır.
</details>

<details>
<summary><b>Temizleyici Desktop/Documents için izin istiyor.</b></summary>

Projelerini bulmak için bu klasörlere bakar. İzin vermezsen o klasörler atlanır. Çöp Sepeti'ni temizlemek için **Tam Disk Erişimi** gerekir.
</details>

<details>
<summary><b>Fan modu yeniden başlatınca ne oluyor?</b></summary>

Mac her açılışta fanları macOS'a verir. Workstation açılınca seçtiğin modu yeniden uygular.
</details>

## Kaldırma

```bash
osascript -e 'tell application "System Events" to delete login item "Workstation"'
sudo /usr/local/libexec/wm-fanhelper reset     # fanları macOS'a bırak
sudo pmset repeat cancel                        # Workstation'ın güç planını kullandıysan
pkill -x Workstation; rm -rf /Applications/Workstation.app
sudo rm -f /etc/sudoers.d/workstation_toggle /usr/local/bin/workstation /usr/local/bin/workstation-connect \
           /usr/local/libexec/wm-fanhelper /usr/local/libexec/wm-fanhelper.version
defaults delete com.tolgahanayaz.workstationmode
security delete-generic-password -s com.tolgahanayaz.workstation.github 2>/dev/null   # GitHub anahtarı
rm -rf ~/Library/Application\ Support/Workstation ~/Library/Logs/Workstation.log*
rm -rf ~/.config/workstation                    # MacBook'ta (workstation-connect ayarı)
```

## Geliştirme ve yayın

```bash
./build.sh                         # build/Workstation.app (bu Mac'in mimarisi)
./build.sh --universal --build 42  # sürüm her zaman VERSION dosyasından
Tests/run-tests.sh                 # çekirdek testleri (macOS ya da Linux)
```

- Kod yalnızca **Command Line Tools** ile derlenir; bu yüzden SwiftUI makroları (`@State`, `@Observable`, `#Preview`) kullanılmaz.
- **Tek sürüm kaynağı:** depo kökündeki [`VERSION`](VERSION). Uygulama (`Info.plist`), fan yardımcısı (`wm-fanhelper version`), `workstation version` / `workstation-connect --version`, sitedeki sürüm yazısı, bu README ve `latest.json` hep bu sürümü taşır. `scripts/version.sh check` farkı yakalar; CI her push'ta ve her yayında bunu denetler.
- **Yeni sürüm yayınlamak:** `VERSION`'ı artır, `scripts/version.sh sync` çalıştır, commit'le, sonra

  ```bash
  git tag v1.9.23 && git push origin v1.9.23
  ```

  GitHub Actions ([`release.yml`](.github/workflows/release.yml)) testleri çalıştırır, evrensel derler ve sürüme `Workstation-<sürüm>.dmg`, `.zip`, `SHA256SUMS.txt` ve `latest.json` ekler. Sürüm adında `-` varsa (ör. `v1.9.0-beta.1`) beta olarak yayınlanır.
- İç işleyiş, ayrıntılı ayarlar ve sınırlamalar: [`docs/TECHNICAL.md`](docs/TECHNICAL.md).

## Web sitesi (Vercel)

`site/` derleme adımı olmayan statik bir sitedir (HTML/CSS/JS). Şu an GitHub Pages'te yayında
([`pages.yml`](.github/workflows/pages.yml)); aynı klasör Vercel'e de olduğu gibi konabilir:

1. [vercel.com/new](https://vercel.com/new) › bu depoyu içe aktar.
2. **Framework Preset:** Other · **Root Directory:** `site` · **Build Command:** boş · **Output Directory:** boş (ya da `.`).
   Alternatif: Root Directory'yi depo kökü bırak; kökteki [`vercel.json`](vercel.json) `outputDirectory: "site"` ile aynı sonucu verir.
3. Deploy. Her `main` push'u otomatik yayınlanır.

## Dil

Arayüz, menü, bildirimler, HUD ve CLI macOS'un ilk tercih edilen dili Türkçe ise Türkçe, değilse İngilizcedir
(Sistem Ayarları › Genel › Dil ve Bölge). Denemek için: `WORKSTATION_LANG=en open -a Workstation` ya da `WORKSTATION_LANG=en workstation`.
Günlük (log) satırları tanı amaçlı olduğu için Türkçe kalır.

## Lisans

[GNU GPL v3.0](LICENSE) © 2026 Tolgahan Ayaz. Bu programı GPL-3.0 koşullarıyla dağıtabilir ve değiştirebilirsin;
türetilmiş sürümler de aynı lisansla, kaynak koduyla birlikte dağıtılmalıdır.

---

### English summary

**Workstation** is a macOS menu bar app for a Mac mini that switches between **Desktop**, **Sleep** and **Remote** modes in one click. Remote turns off the physical monitors and creates a HiDPI virtual display sized to the connecting MacBook. It also includes fan control, a **safe developer disk cleaner** and an **auto-updater** that works through GitHub Releases. The cleaner re-checks open files, running processes, git-tracked files and project activity right before each delete, and moves items to the Trash by default. The updater verifies SHA-256, bundle id and code signature before it swaps the app. Website: https://tolgahan0.github.io/Workstation/. Install from the DMG ([download the latest Workstation.dmg](https://github.com/Tolgahan0/Workstation/releases/latest/download/Workstation.dmg)): drag Workstation to Applications, right-click › Open, then run `Kurulum.command` once for fan control, password-less mode switching and the CLI, or run `./install.sh` from source (Command Line Tools only). Publish a release by pushing a `v*` tag. The UI, menu, notifications and CLI are English unless the first preferred macOS language is Turkish. The `site/` folder is a static site that deploys to Vercel with Root Directory `site` and no build step. Licensed under GPL-3.0.

## Bağlantı kartı (1.9.16)

Panelde (Remote sekmesi; Masaüstü sekmesinde yalnızca biri bağlıyken) **Bağlantı** kartı: Ekran Paylaşımı izleyicisi bağlı mı, adresi ve Tailscale düğüm adı (ör. `ayaz` = MacBook), süre, ağ yolu (doğrudan / Tailscale rölesi) ve gecikme. Röleyse Yüksek Performans için uyarı ve ev ağı önerisi çıkar. Biri bağlıyken menü çubuğu simgesinin sağ üstünde turkuaz bir nokta yanar (kırmızı güncelleme rengiyle çakışmaz; ayrı katmandır, üzerine gelince ipucu). Okuma root gerektirmez: kurulu 5900 bağlantısı `nettop` ile, Tailscale bilgisi `tailscale status --json` ve `tailscale ping` ile alınır (Tailscale yoksa yol/gecikme gösterilmez). Panel açıkken 5 sn'de, kapalıyken 20 sn'de bir tek `nettop` çalışır.

## Pano köprüsü: MacBook ↔ Mac mini kopyala-yapıştır (1.9.17)

**Sorun:** Ekran Paylaşımı'nın kendi paylaşılan panosu (Düzen › *Use Shared Clipboard*) yalnızca istemci tarafında bir ayarla (`com.apple.ScreenSharing` › `disableAutoPasteboard`, ikilide doğrulandı) ve oturumun menüsüyle çalışır; Yüksek Performans'ta davranışı Apple tarafından belgelenmemiştir ve mini'nin günlüklerinde hiçbir aktarım izi yazılmaz, yani sessizce çalışmayabilir.

**Çözüm (iki katman):**
1. `scripts/macos-screen-sharing-setup.sh` MacBook'ta `disableAutoPasteboard=false` yazar (her çalıştırmada aynı sonuç; yazılamazsa uyarır).
2. Workstation, **Tailscale arayüzünde** (`100.x`, `47831`) küçük bir HTTP köprüsü açar; MacBook'ta kurulan küçük bir yardımcı (LaunchAgent, `osascript -l JavaScript`, ağır uygulama yok) panoyu iki yönde eşitler: **metin, görsel (PNG), dosya ve klasör** (klasör zip olarak gelir; en çok 30 dosya, dosya başına 1 GB).

**Güvenlik:** internete açık port yok; yalnızca Tailscale adresine bağlanır. İstek, aynı Tailscale hesabına ait bir cihazdan gelmeli (WireGuard kaynak adresi sahte olamaz), `X-WS-Clip` başlığı taşımalı ve `Host` başlığı mini'nin tailnet adlarından biri olmalı (DNS-rebinding/tarayıcı saldırılarına karşı). **Yalnızca Ekran Paylaşımı izleyicisi bağlıyken** yanıt verir ve mini'nin panosuna dokunur; izleyici yokken 503. Pano içeriği yalnızca bellekte tutulur, günlüğe sadece "metin/görsel/dosya eşitlendi" yazılır. Parola yöneticilerinin gizli/geçici panoları (`org.nspasteboard.ConcealedType` vb.) eşitlenmez. Alınan dosyalar `~/Library/Caches/Workstation/Pano` (mini) ve `~/Library/Caches/WorkstationPano` (MacBook) altına iner; 3 günden eskiler silinir.

**Kurulum (MacBook, bir kez):**

```
curl -fsSL https://raw.githubusercontent.com/Tolgahan0/Workstation/main/scripts/macos-screen-sharing-setup.sh | bash
```

Aynı komut kısayolları da yeniler. Atlamak için `WORKSTATION_NO_CLIP=1`, kaldırmak için `WORKSTATION_CLIP_UNINSTALL=1` ortam değişkeniyle çalıştır. Mini'de ek bir şey gerekmez (uygulama güncellenince köprü kendiliğinden açılır); Bağlantı kartında **Pano köprüsü** anahtarı ve durum satırı vardır.

## Tam disk taraması, günlük ve belge dosyaları (1.9.18)

**Disk › Tam tarama** (ya da `workstation clean --full`) tüm ev klasörünü tarar: Xcode DerivedData ve simülatörler, Go/npm/pnpm/CocoaPods/Gradle önbellekleri, proje `node_modules`/`build` klasörleri, yapay zekâ modelleri, uygulama artıkları. 1.9.18 ile iki grup daha eklendi:

- **Günlük dosyaları:** `.log` dosyaları ve Finder türü "Günlük Dosyası" olanlar. Yalnızca `~/Library/Logs` gibi uygulama/sistem günlük klasörlerindekiler **güvenli** sayılır; son 24 saatte yazılanlar, Workstation'ın kendi günlüğü ve proje klasörlerindeki günlükler **dikkat** olarak gelir ve önceden seçilmez.
- **Belgeler (PDF, Word, Pages, Keynote, RTF, Excel…):** Belgeler, Masaüstü ve İndirilenler'deki 2 MB üzeri belgeler ile adında "logics" geçen her dosya. Belgeler **asla önceden seçilmez** (son 6 ayda açıldıysa "dikkat", değilse "sadece öneri"); boyut ve son açılma tarihi gösterilir, silme yalnızca onaydan sonra **Çöp Sepeti'ne** yapılır.

Tarama hiçbir şeyi silmez; `workstation clean --full --save` raporu Masaüstü'ne kaydeder.

**Ekranlar:** BetterDisplay Pro'nun süresi dolduğunda (CLI "Pro required" der) Workstation bunu fark eder ve HP'yi macOS'un kendi yöntemiyle kapatır; kapatma sonrası oluşabilecek aynalamayı geri alır ve başarısız kapatmaları 10 dakika boyunca tekrar denemez.

## 1.9.21

- **"0 B temizlendi" hatası düzeltildi.** (1) Araç komutları uygulamanın çalışma klasörü olan salt okunur `/` içinde çalışıyordu; `pnpm store prune` oraya geçici dosya yazmaya çalışıp `EROFS` veriyordu — artık ev klasöründe çalışır. (2) Bir klasörün içinde tek bir açık dosya bile olsa (Chrome, Codex, macOS hizmetleri önbelleklerini hep açık tutar) bütün klasör atlanıyordu — artık yalnızca açık dosyalar yerinde kalır, gerisi Çöp'e gider ve kaç dosyanın bırakıldığı yazılır. (3) Araçların kendi temizlik komutları (pnpm, uv, docker, simctl) açık dosya yüzünden atlanmaz. (4) uv için `uv cache clean` yerine `uv cache prune` (çalışan uvx araçlarının dosyaları kalır). Sonuçta Çöp'e taşınan, araçla silinen ve diskteki gerçek boş alan değişimi ayrı ayrı gösterilir.
- **macOS hizmeti önbellekleri** (CloudKit, GeoServices, mediaanalysisd ve tüm `com.apple.*`) artık silinmez ve seçili gelmez: sistem bunları kendisi yönetir, disk dolunca kendisi boşaltır ve silinince hemen yeniden yazar. Açık uygulama tespiti iyileşti ("Google" → Chrome, "Codex" → Codex): açık uygulamanın önbelleği "dikkat" olur.
- **Güvenli temizlik: Docker** — Docker Desktop / OrbStack / Colima algılanır. Docker kapalıysa sanal disk boyutu gösterilir ve "Docker'ı başlat ve tara" ile açılıp hazır olunca önizleme yapılır (daha önce kapalıysa temizlikten sonra ya da 15 dakika içinde yeniden kapatılır). Güvenli: sarkan imajlar, 7 günden eski küçük durmuş kapsayıcılar, kullanılmayan ağlar, derleme önbelleği. Dikkat: kullanılmayan etiketli imajlar, içine 100 MB'tan fazla yazılmış durmuş kapsayıcılar. Birimler yalnızca listelenir. Gerçek açılan alan Docker'ın kendi çıktısından okunur; Docker.raw'ın küçülmesi hakkında not.
- **Güvenli temizlik: Simülatörler** — kullanılamayan simülatörler (`simctl delete unavailable`), simülatör önbelleği, SwiftUI önizleme ve test cihazları, eski cihaz desteği güvenli; eski iOS sürümleri ve 30 günden uzun süredir açılmamış cihazlar "dikkat". Her platformda en son kullanılan cihaz kalır; açık simülatörler asla silinmez/sıfırlanmaz.
- **Güvenli temizlik: Yapay zekâ önbellekleri** — yarım indirmeler ve kilit dosyaları, Hugging Face eski revizyonları, Codex'in eski sürümleri/çalışma zamanları (güncel olan kalır), eski Cursor günlükleri güvenli; modeller (HF, Ollama, LM Studio) hiçbir zaman önceden seçilmez, Ollama modelleri yalnızca öneri ve kaç gündür kullanılmadığıyla.

## 1.9.20

- **Tam Disk Erişimi döngüsü düzeltildi.** Neden: sürümler ad-hoc imzalanıyordu; macOS'un izin kaydı (TCC) yalnızca o sürümün cdhash'ine bağlıydı ve her güncellemede düşüyordu (1.9.18'de izinli tarama: erişilemeyen 0; 1.9.19'a geçince: 300). Sistem Ayarları'nda anahtar açık görünse de eski kayıt kullanılıyor, her değişiklikte macOS uygulamayı "Çık ve Yeniden Aç" ile kapatıyordu.
- **Kalıcı imza:** sürümler artık kendinden imzalı "Workstation Code Signing" sertifikasıyla imzalanır; tanımlı gereksinim `identifier "com.tolgahanayaz.workstationmode" and certificate root = H"568207cf…"` sürümden sürüme aynı kalır, izinler güncellemelerde korunur (bkz. `scripts/signing.sh`; CI'da sertifika yoksa derleme durur).
- **Güvenilir yoklama:** izin, `~/Library/Application Support/com.apple.TCC/TCC.db` okunarak anlaşılır (EPERM saymak yerine). Tarama penceresinde "Tam Disk Erişimi: var / yok" satırı. İzin varken asla sorulmaz; izin varken hâlâ okunamayan klasörler "macOS korumalı, normal" olarak ayrı gösterilir.
- **Sürdürme:** son tarama raporu diske kaydedilir ve açılışta geri yüklenir. "Tam Disk Erişimi ver…" sonrası macOS uygulamayı yeniden açınca izin geldiyse tarama önceki sonuçlar görünürken kendiliğinden yeniden çalışır; gelmediyse döngüye girmeden tek seferlik düzeltme anlatılır.
- **Bir kez yapılacak:** 1.9.20'ye geçince Sistem Ayarları › Gizlilik ve Güvenlik › Tam Disk Erişimi'nde Workstation'ı "–" ile kaldırıp "+" ile `/Applications/Workstation.app`'i yeniden ekleyin. Sonraki güncellemelerde gerekmez.

## 1.9.19

- **Disk kartı düğmeleri:** Tara · Temizle · Ayrıntılar · Tam tarama satırı kartın sağından taşıyordu; sığmazsa "Tam tarama" sağa hizalı ikinci satıra iner.
- **Büyük bilinmeyenler:** yanlış 48 GB gösteren `~/Library/CloudStorage` (taranmayan klasörde sayaç sıfırlanmıyordu) düzeltildi. Bulut depolama (iCloud Drive, Google Drive, OneDrive, Dropbox, Box) ve WhatsApp/Telegram/Slack kapsayıcıları asla silinmez; "Yalnızca çevrimiçi tut" / uygulamanın depolama ayarı önerilir, Finder'da göster / uygulamayı aç düğmesi vardır. Xcode cihaz desteği sürüm klasörü düzeyinde: bağlı/eşleşmiş cihazın sürümü ya da modelin en yenisi "dikkat", eskiler "güvenli". Codex çalışma zamanları önbellek olarak (Codex açıksa "dikkat"). Application Support, Containers, Caches, ~/.cache gibi büyük üst klasörler uygulama bazında bölünür. Kendi proje klasörlerindeki `release`/`outputs` gibi build çıktıları "Kendi build çıktın, eskiyse silinebilir" (önceden seçilmez, son 14 günde değiştiyse "dikkat").
- **Mole karşılaştırması:** [tw93/Mole](https://github.com/tw93/Mole) (GPL-3.0) `mo clean` yollarıyla karşılaştırıldı; eksik olan 27 geliştirici önbelleği eklendi. Bkz. `THIRD_PARTY_NOTICES`.
- **Kaynaklar:** "En çok kullananlar" içinde iOS Simülatörü grubunun belleği, paylaşılan bölgeler bir kez sayılarak hesaplanır. Simulator penceresi yokken uzun süre açık kalan simülatörler için "Gizli açık simülatör: N cihaz, ~X GB. Durdurulsun mu?" önerisi (yalnızca onayla `simctl shutdown`, asla erase; 1/8/24 saat yoksay).
