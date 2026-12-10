#!/bin/bash
# Kalıcı imza kimliği (kendinden imzalı "Workstation Code Signing" sertifikası).
#
# Neden: ad-hoc imzada (codesign -s -) tanımlı gereksinim (designated requirement) yalnızca cdhash'tir;
# her sürümde cdhash değiştiği için macOS (TCC) Tam Disk Erişimi vb. izinleri yeni sürüme uygulamaz.
# Aynı sertifikayla imzalanınca gereksinim `identifier "…" and certificate root = H"…"` olur ve
# sürümden sürüme aynı kalır → izinler güncellemelerde korunur.
#
#   eval "$(scripts/signing.sh setup)"   → WS_SIGN_ID ve WS_SIGN_KEYCHAIN (geçici anahtarlık) ayarlanır
#   scripts/signing.sh cleanup "$WS_SIGN_KEYCHAIN"
#
# Kaynak sırası: WS_SIGNING_P12 (base64, CI gizlisi) + WS_SIGNING_P12_PASSWORD,
#                yoksa ~/.workstation-signing/signing.p12 + p12-password.txt (yerel Mac).
# Hiçbiri yoksa WS_SIGN_ID="-" (ad-hoc) döner ve uyarı yazar.
set -euo pipefail

cmd="${1:-setup}"
case "$cmd" in
  setup)
    TMPD="$(mktemp -d)"
    P12="$TMPD/signing.p12"
    PW=""
    if [[ -n "${WS_SIGNING_P12:-}" ]]; then
      printf %s "$WS_SIGNING_P12" | base64 --decode > "$P12"
      PW="${WS_SIGNING_P12_PASSWORD:-}"
    elif [[ -f "$HOME/.workstation-signing/signing.p12" ]]; then
      cp "$HOME/.workstation-signing/signing.p12" "$P12"
      PW="$(cat "$HOME/.workstation-signing/p12-password.txt" 2>/dev/null || true)"
    else
      echo "echo '⚠ İmza sertifikası yok; ad-hoc imzalanacak (TCC izinleri güncellemede korunmaz).' >&2"
      echo "WS_SIGN_ID=-; WS_SIGN_KEYCHAIN="
      rm -rf "$TMPD"; exit 0
    fi
    KC="$TMPD/ws-signing.keychain-db"
    KPW="$(openssl rand -hex 16)"
    security create-keychain -p "$KPW" "$KC" >/dev/null
    security set-keychain-settings "$KC" >/dev/null           # otomatik kilitlenmesin
    security unlock-keychain -p "$KPW" "$KC" >/dev/null
    security import "$P12" -k "$KC" -P "$PW" -T /usr/bin/codesign -f pkcs12 >/dev/null
    security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$KPW" "$KC" >/dev/null 2>&1 || true
    rm -f "$P12"
    # codesign kimliği arama listesinden bulur: geçici anahtarlığı listeye ekle (cleanup çıkarır).
    EXISTING=()
    while IFS= read -r k; do k="${k//\"/}"; k="${k#"${k%%[![:space:]]*}"}"; [[ -n "$k" ]] && EXISTING+=("$k"); done < <(security list-keychains -d user)
    security list-keychains -d user -s "$KC" "${EXISTING[@]}"
    # Kendinden imzalı olduğu için "geçerli" listesinde görünmeyebilir; parmak izini doğrudan al.
    ID="$(security find-certificate -a -Z -c "Workstation" "$KC" | awk '/SHA-1 hash:/ {print $3; exit}')"
    [[ -n "$ID" ]] || { echo "echo '✖ İmza kimliği içe aktarılamadı' >&2; exit 1"; exit 0; }
    echo "WS_SIGN_ID=$ID; WS_SIGN_KEYCHAIN=$KC"
    ;;
  cleanup)
    KC="${2:-}"
    if [[ -n "$KC" && -f "$KC" ]]; then
      REST=()
      while IFS= read -r k; do k="${k//\"/}"; k="${k#"${k%%[![:space:]]*}"}"; [[ -n "$k" && "$k" != "$KC" && "$k" != *"/ws-signing.keychain-db" ]] && REST+=("$k"); done < <(security list-keychains -d user)
      security list-keychains -d user -s "${REST[@]}"
      security delete-keychain "$KC" 2>/dev/null || true
      rm -rf "$(dirname "$KC")"
    fi
    exit 0
    ;;
  *) echo "kullanım: $0 setup|cleanup <keychain>" >&2; exit 2 ;;
esac
