#!/bin/bash
# MacBook'ta bir kez çalıştır: Ekran Paylaşımı'nı studio mini'ye Yüksek Performans
# (1 sanal ekran) ile bağlayan masaüstü kısayolları yazar.
#
# Anahtarlar bu makinedeki Screen Sharing 7.1 ikilisinden okundu (doğrulama, tahmin değil):
#   ?quality=high&numVirtualDisplays=1
#   numVirtualDisplays=0  → Standart
#   numVirtualDisplays=1  veya 2 → Yüksek Performans (tip penceresi çıkmaz)
# Dinamik Çözünürlük için varsayılan bir defaults anahtarı bulunamadı; ilk oturumda
# araç çubuğundan açılır. Parola yazılmaz.
set -euo pipefail

USER_NAME="${WORKSTATION_VNC_USER:-${USER:-}}"
LAN_HOST="${WORKSTATION_VNC_LAN:-studio.local}"
TS_HOST="${WORKSTATION_VNC_TS:-studio.tail9cb433.ts.net}"
DEST="${WORKSTATION_VNC_DIR:-$HOME/Desktop}"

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
echo "Gereksinimler: her iki Mac Apple çip + macOS 14 veya daha yeni; Yüksek Performans için UDP 5900–5902 (Tailscale doğrudan yolunda çalışır, DERP rölesinde sorun çıkabilir)."
