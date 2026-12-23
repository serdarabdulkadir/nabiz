#!/bin/bash
# Nabız macOS kurulumu: son sürümü GitHub'dan indirir, SHA-256 ve imzayı doğrular, /Applications'a koyar, açar.
# Kullanım: curl -fsSL https://raw.githubusercontent.com/serdarabdulkadir/nabiz/main/scripts/install-mac.sh | bash
set -euo pipefail
REPO="serdarabdulkadir/nabiz"
APP="Nabız.app"
TEAM_ID="2D7AB2FL8C"
DEST="/Applications"
[ -w "$DEST" ] || DEST="$HOME/Applications"
mkdir -p "$DEST"

echo "→ Son sürüm aranıyor…"
JSON=$(curl -fsSL "https://api.github.com/repos/$REPO/releases/latest")
asset() { printf '%s' "$JSON" | grep -o "\"browser_download_url\": *\"[^\"]*/$1\"" | head -1 | sed 's/.*"\(https[^"]*\)"/\1/'; }
URL=$(asset 'Nabiz-mac\.zip')
SUM_URL=$(asset 'Nabiz-mac\.zip\.sha256')
[ -n "$URL" ] || { echo "İndirme bağlantısı bulunamadı: https://github.com/$REPO/releases" >&2; exit 1; }
[ -n "$SUM_URL" ] || { echo "Hata: sürümde Nabiz-mac.zip.sha256 yok; doğrulanamayan dosya kurulmaz." >&2; exit 1; }

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
echo "→ İndiriliyor: $URL"
curl -fsSL "$URL" -o "$TMP/Nabiz-mac.zip"
curl -fsSL "$SUM_URL" -o "$TMP/Nabiz-mac.zip.sha256"

echo "→ SHA-256 doğrulanıyor…"
BEKLENEN=$(awk '{print tolower($1); exit}' "$TMP/Nabiz-mac.zip.sha256")
GERCEK=$(shasum -a 256 "$TMP/Nabiz-mac.zip" | awk '{print tolower($1)}')
if ! printf '%s' "$BEKLENEN" | grep -Eq '^[0-9a-f]{64}$' || [ "$BEKLENEN" != "$GERCEK" ]; then
  echo "Hata: SHA-256 uyuşmuyor (beklenen $BEKLENEN, inen $GERCEK). Kurulum durduruldu." >&2
  exit 1
fi

mkdir "$TMP/ac"
ditto -x -k "$TMP/Nabiz-mac.zip" "$TMP/ac"
[ -d "$TMP/ac/$APP" ] || { echo "Hata: arşivde $APP yok." >&2; exit 1; }

echo "→ İmza doğrulanıyor…"
codesign --verify --deep --strict "$TMP/ac/$APP" || { echo "Hata: imza geçersiz; kurulum durduruldu." >&2; exit 1; }
IMZA=$(codesign -dv "$TMP/ac/$APP" 2>&1 || true)
if printf '%s\n' "$IMZA" | grep -q "^Signature=adhoc"; then
  echo "Uyarı: uygulama ad-hoc imzalı (Team ID yok); kimliği yalnız SHA-256 ile doğrulandı." >&2
elif printf '%s\n' "$IMZA" | grep -q "^TeamIdentifier=$TEAM_ID\$"; then
  echo "✓ İmza: Team ID $TEAM_ID"
else
  echo "Hata: beklenmeyen imza kimliği ($(printf '%s\n' "$IMZA" | grep '^TeamIdentifier=' || echo 'yok')). Beklenen $TEAM_ID." >&2
  exit 1
fi

pkill -x Nabiz 2>/dev/null || true
rm -rf "${DEST:?}/$APP"
ditto "$TMP/ac/$APP" "$DEST/$APP"
# Uygulama notarize edilmedi: karantina işaretini kaldır ki Gatekeeper engellemesin (SHA-256 ve imza yukarıda doğrulandı).
xattr -dr com.apple.quarantine "$DEST/$APP" 2>/dev/null || true

echo "✓ Kuruldu: $DEST/$APP"
open "$DEST/$APP"
