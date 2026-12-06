#!/bin/bash
# MacBook'ta bir kez çalıştır: Ekran Paylaşımı'nı studio mini'ye Yüksek Performans
# (1 sanal ekran) ile bağlayan masaüstü kısayolları yazar ve kopyala-yapıştırı (pano) açar.
#
# Anahtarlar bu makinedeki Screen Sharing 7.1 ikilisinden okundu (doğrulama, tahmin değil):
#   ?quality=high&numVirtualDisplays=1
#   numVirtualDisplays=0  → Standart
#   numVirtualDisplays=1  veya 2 → Yüksek Performans (tip penceresi çıkmaz)
# Dinamik Çözünürlük için varsayılan bir defaults anahtarı bulunamadı; ilk oturumda
# araç çubuğundan açılır. Parola yazılmaz.
#
# Pano (kopyala-yapıştır):
#   1) Screen Sharing'in kendi "Use Shared Clipboard"ı: `com.apple.ScreenSharing disableAutoPasteboard`
#      anahtarı (ikilide doğrulandı) açıkça false yapılır.
#   2) Kendi pano köprümüz (Workstation 1.9.17+): yalnızca Tailscale üzerinden metin / görsel / dosya eşitleyen
#      küçük bir yardımcı + LaunchAgent kurulur (ağır uygulama yok). Kapatmak için WORKSTATION_NO_CLIP=1.
#      Kaldırmak için: WORKSTATION_CLIP_UNINSTALL=1 (aynı komut).
set -euo pipefail

USER_NAME="${WORKSTATION_VNC_USER:-${USER:-}}"
LAN_HOST="${WORKSTATION_VNC_LAN:-studio.local}"
TS_HOST="${WORKSTATION_VNC_TS:-studio.tail9cb433.ts.net}"
DEST="${WORKSTATION_VNC_DIR:-$HOME/Desktop}"
CLIP_PORT=47831
CLIP_URL="${WORKSTATION_CLIP_URL:-http://${TS_HOST}:${CLIP_PORT}}"
CLIP_LABEL="${WORKSTATION_CLIP_LABEL:-com.tolgahanayaz.workstation.clipbridge}"
CLIP_DIR="${WORKSTATION_CLIP_DIR:-$HOME/Library/Application Support/Workstation}"
CLIP_JS="$CLIP_DIR/clip-helper.js"
CLIP_PLIST="${WORKSTATION_CLIP_PLIST:-$HOME/Library/LaunchAgents/${CLIP_LABEL}.plist}"
CLIP_LOG="$HOME/Library/Logs/WorkstationClipHelper.log"
HELPER_URL="${WORKSTATION_CLIP_HELPER_URL:-https://raw.githubusercontent.com/Tolgahan0/Workstation/main/scripts/macos-clipboard-helper.js}"

url() {
  local host="$1"
  local auth=""
  if [[ -n "$USER_NAME" ]]; then auth="${USER_NAME}@"; fi
  printf 'vnc://%s%s?quality=high&numVirtualDisplays=1' "$auth" "$host"
}

write_vncloc() {
  local path="$1" link="$2"
  local escaped
  escaped="${link//&/&amp;}"
  cat > "$path" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>URL</key>
	<string>${escaped}</string>
</dict>
</plist>
EOF
}

clip_unload() {
  launchctl bootout "gui/$(id -u)/${CLIP_LABEL}" >/dev/null 2>&1 || true
}

clip_uninstall() {
  clip_unload
  rm -f "$CLIP_PLIST" "$CLIP_JS"
  echo "Pano yardımcısı kaldırıldı."
}

clip_install() {
  mkdir -p "$CLIP_DIR" "$(dirname "$CLIP_PLIST")" "$HOME/Library/Logs"
  local tmp here
  tmp="$(mktemp)"
  here="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" 2>/dev/null && pwd || true)"
  if [[ -n "$here" && -f "$here/macos-clipboard-helper.js" ]]; then
    cp "$here/macos-clipboard-helper.js" "$tmp"
  elif ! curl -fsSL --max-time 30 "$HELPER_URL" -o "$tmp"; then
    echo "UYARI: pano yardımcısı indirilemedi ($HELPER_URL); pano köprüsü kurulmadı."
    rm -f "$tmp"; return 0
  fi
  if ! head -n1 "$tmp" | grep -q 'osascript -l JavaScript'; then
    echo "UYARI: indirilen pano yardımcısı beklenen biçimde değil; kurulmadı."
    rm -f "$tmp"; return 0
  fi
  install -m 0644 "$tmp" "$CLIP_JS"
  rm -f "$tmp"
  if [[ -f "$CLIP_LOG" && "$(stat -f%z "$CLIP_LOG" 2>/dev/null || echo 0)" -gt 1000000 ]]; then : > "$CLIP_LOG"; fi

  cat > "$CLIP_PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>Label</key>
	<string>${CLIP_LABEL}</string>
	<key>ProgramArguments</key>
	<array>
		<string>/usr/bin/osascript</string>
		<string>-l</string>
		<string>JavaScript</string>
		<string>${CLIP_JS}</string>
	</array>
	<key>EnvironmentVariables</key>
	<dict>
		<key>WS_CLIP_URL</key>
		<string>${CLIP_URL}</string>
	</dict>
	<key>RunAtLoad</key>
	<true/>
	<key>KeepAlive</key>
	<true/>
	<key>ThrottleInterval</key>
	<integer>10</integer>
	<key>ProcessType</key>
	<string>Background</string>
	<key>StandardOutPath</key>
	<string>${CLIP_LOG}</string>
	<key>StandardErrorPath</key>
	<string>${CLIP_LOG}</string>
</dict>
</plist>
EOF
  plutil -lint "$CLIP_PLIST" >/dev/null
  clip_unload
  if [[ "${WORKSTATION_CLIP_NO_LOAD:-0}" == "1" ]]; then
    echo "Pano yardımcısı yazıldı (başlatılmadı): $CLIP_PLIST"
  elif launchctl bootstrap "gui/$(id -u)" "$CLIP_PLIST" 2>/dev/null; then
    echo "Pano yardımcısı çalışıyor → $CLIP_URL  (günlük: $CLIP_LOG; içinde pano içeriği yok)"
  else
    echo "UYARI: pano yardımcısı başlatılamadı; çıkış/giriş yapınca otomatik başlar."
  fi
}

if [[ "${WORKSTATION_CLIP_UNINSTALL:-0}" == "1" ]]; then
  clip_uninstall
  exit 0
fi

# Screen Sharing'in kendi paylaşılan panosu: açıkça açık (anahtar yoksa da açıktır; kapalı kalmış bir değer düzelir).
if [[ "${WORKSTATION_NO_DEFAULTS:-0}" != "1" ]]; then
  if defaults write com.apple.ScreenSharing disableAutoPasteboard -bool false 2>/dev/null; then
    echo "Screen Sharing: paylaşılan pano açık (disableAutoPasteboard = false)."
  else
    echo "UYARI: Screen Sharing ayarı yazılamadı; Screen Sharing'de Düzen › Use Shared Clipboard'ı elle işaretle."
  fi
fi

mkdir -p "$DEST"
LAN_FILE="$DEST/Studio (ev ağı).vncloc"
TS_FILE="$DEST/Studio (Tailscale).vncloc"
write_vncloc "$LAN_FILE" "$(url "$LAN_HOST")"
write_vncloc "$TS_FILE" "$(url "$TS_HOST")"

echo "Yazıldı:"
echo "  $LAN_FILE"
echo "    $(url "$LAN_HOST")"
echo "  $TS_FILE"
echo "    $(url "$TS_HOST")"
echo
echo "Nasıl kullanılır:"
echo "  1) Ev ağındayken 'Studio (ev ağı)'ne, dışarıdayken Tailscale açıkken 'Studio (Tailscale)'e çift tıkla."
echo "  2) İlk seferde yalnızca parolanı gir (kullanıcı adı kısayolda). Tip penceresi (Standart / Yüksek Performans) çıkmamalı."
echo "  3) Bağlanınca araç çubuğunda Dinamik Çözünürlük'ü aç (pencere tam ekranı doldursun), sonra View › Enter Full Screen veya yeşil düğme."
echo "  4) Sonraki açılışlarda All Connections kaydı Yüksek Performans'ı hatırlar."
echo

if [[ "${WORKSTATION_NO_CLIP:-0}" != "1" ]]; then
  clip_install
  echo
  echo "Pano (kopyala-yapıştır):"
  echo "  - Ekran Paylaşımı açıkken MacBook'ta kopyaladığını mini'de yapıştır (ve tersi): metin, görsel, dosya/klasör."
  echo "  - Köprü yalnızca Ekran Paylaşımı oturumu açıkken çalışır; mini'deki Workstation'ın Bağlantı kartında durumu görünür."
  echo "  - Screen Sharing'in kendi panosu da açık: Düzen (Edit) menüsünde 'Use Shared Clipboard' işaretli olmalı;"
  echo "    gerekirse 'Send Clipboard' / 'Get Clipboard' ile elle gönder."
  echo "  - macOS 'Diğer uygulamalardan yapıştırmaya izin ver' sorarsa İzin Ver de (Sistem Ayarları › Gizlilik ve Güvenlik)."
  echo "  - Kaldırmak: WORKSTATION_CLIP_UNINSTALL=1 bash <(curl -fsSL https://raw.githubusercontent.com/Tolgahan0/Workstation/main/scripts/macos-screen-sharing-setup.sh)"
  echo
fi
echo "Gereksinimler: her iki Mac Apple çip + macOS 14 veya daha yeni; Yüksek Performans için UDP 5900–5902 (Tailscale doğrudan yolunda çalışır, DERP rölesinde sorun çıkabilir)."
