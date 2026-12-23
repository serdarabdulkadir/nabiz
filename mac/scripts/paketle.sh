#!/bin/bash
# Nabız.app paketini üretir: scripts/paketle.sh [--ac] [--zip]  -> ~/Applications/Nabız.app
# --zip: yayin icin dist/Nabiz-mac.zip ve dist/Nabiz-mac.zip.sha256 uretir (scripts/install-mac.sh dogrular).
set -euo pipefail
cd "$(dirname "$0")/.."

APP_NAME="Nabız"
EXEC_NAME="Nabiz"
BUNDLE_ID="com.nabiz.mac"
OPEN=0
ZIP=0
for a in "$@"; do
  case "$a" in
    --ac) OPEN=1 ;;
    --zip) ZIP=1 ;;
    *) echo "Bilinmeyen secenek: $a" >&2; exit 2 ;;
  esac
done
PLIST_SRC="Sources/Nabiz/Info.plist"

# --universal: Intel + Apple Silicon tek ikili (yayin icin)
if [ "${UNIVERSAL:-0}" = 1 ]; then swift build -c release --arch arm64 --arch x86_64; BIN=$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/$EXEC_NAME; else swift build -c release; BIN=.build/release/$EXEC_NAME; fi

APP="$HOME/Applications/$APP_NAME.app"
mkdir -p "$HOME/Applications"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/$EXEC_NAME"
cp "$PLIST_SRC" "$APP/Contents/Info.plist"
# Tek surum kaynagi: kokteki VERSION (satir1 surum, satir2 build no). Yoksa kaynak Info.plist degerleri kalir.
VERSION_FILE="../VERSION"
if [ -f "$VERSION_FILE" ]; then
  V_SHORT=$(sed -n '1p' "$VERSION_FILE" | tr -d '[:space:]')
  V_BUILD=$(sed -n '2p' "$VERSION_FILE" | tr -d '[:space:]')
  [ -n "$V_SHORT" ] && /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $V_SHORT" "$APP/Contents/Info.plist"
  [ -n "$V_BUILD" ] && /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $V_BUILD" "$APP/Contents/Info.plist"
fi
# Yerellestirme: Resources/*.lproj (en, tr) -> Contents/Resources (imzadan once kopyalanir).
for L in Resources/*.lproj; do
  [ -d "$L" ] && cp -R "$L" "$APP/Contents/Resources/"
done
# Ikon: once repo kokundeki guncel logo (assets/logo, v2 zumrut), yoksa mac/assets yedegi; ikisi de yoksa atla.
ICON=""
for c in ../assets/logo/AppIcon.icns assets/AppIcon.icns; do
  if [ -f "$c" ]; then ICON="$c"; break; fi
done
if [ -n "$ICON" ]; then
  # Ad surumlu: macOS bildirim simgesini onbellekte tutuyor, ayni adla degisen logo eski gorunuyordu. Logo degisince adi artir.
  ICON_NAME="NabizIkon2"
  cp "$ICON" "$APP/Contents/Resources/$ICON_NAME.icns"
  /usr/libexec/PlistBuddy -c "Delete :CFBundleIconFile" "$APP/Contents/Info.plist" 2>/dev/null || true
  /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string $ICON_NAME" "$APP/Contents/Info.plist"
fi
# Ad-hoc imza (notarize degil)
# Kalici imza: bu Mac'te Apple Development kimligi varsa onunla imzala. macOS izinleri (Erisilebilirlik,
# Ekran Kaydi, Tam Disk Erisimi) imzaya baglidir; ad-hoc imza her derlemede degistigi icin izinler kayboluyordu.
SIGN_ID="${NABIZ_SIGN_ID:-$(security find-identity -v -p codesigning 2>/dev/null | awk '/Apple Development/{print $2; exit}')}"
if [ -n "$SIGN_ID" ]; then
  codesign --force --deep --sign "$SIGN_ID" --identifier "$BUNDLE_ID" "$APP" || codesign --force --deep --sign - --identifier "$BUNDLE_ID" "$APP"
else
  codesign --force --deep --sign - --identifier "$BUNDLE_ID" "$APP"
fi

if [ "$ZIP" = 1 ]; then
  DIST="../dist"
  mkdir -p "$DIST"
  rm -f "$DIST/Nabiz-mac.zip" "$DIST/Nabiz-mac.zip.sha256"
  ditto -c -k --keepParent "$APP" "$DIST/Nabiz-mac.zip"
  # Bicim: "<hex>  Nabiz-mac.zip" (shasum -a 256 -c ile dogrulanabilir)
  (cd "$DIST" && shasum -a 256 Nabiz-mac.zip > Nabiz-mac.zip.sha256)
  echo "Yayin dosyalari: $DIST/Nabiz-mac.zip, $DIST/Nabiz-mac.zip.sha256"
fi

# Ikon/bildirim onbellegi: paketi LaunchServices'e yeniden kaydet, kullanici bildirim surecini tazele (sudo yok).
touch "$APP" "$APP/Contents/Info.plist" 2>/dev/null || true
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP" >/dev/null 2>&1 || true
killall usernoted NotificationCenter 2>/dev/null || true

pkill -x "$EXEC_NAME" 2>/dev/null || true
echo "Hazir: $APP"
if [ "$OPEN" = 1 ]; then open "$APP"; fi
