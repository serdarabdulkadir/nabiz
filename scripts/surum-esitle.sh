#!/bin/bash
# Calistirma: bash scripts/surum-esitle.sh   (dosya calistirilabilir isaretli degilse)
# Kokteki VERSION (satir1 surum, satir2 build no) degerini su dosyalara yazar:
#   mac/Sources/Nabiz/Info.plist (kaynak degerler), dist/homebrew/nabiz.rb (cask version),
#   desktop/build.gradle.kts (version = "..."), desktop Platform.kt (APP_VERSION). Android gradle dosyasi VERSION'u kendisi okur.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
V=$(sed -n '1p' "$ROOT/VERSION" | tr -d '[:space:]')
B=$(sed -n '2p' "$ROOT/VERSION" | tr -d '[:space:]')
[ -n "$V" ] && [ -n "$B" ] || { echo "VERSION bos ya da eksik (satir1 surum, satir2 build)" >&2; exit 1; }

PLIST="$ROOT/mac/Sources/Nabiz/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $V" "$PLIST"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $B" "$PLIST"

sed -i '' -E "s/^([[:space:]]*version )\"[^\"]*\"/\1\"$V\"/" "$ROOT/dist/homebrew/nabiz.rb"
sed -i '' -E "s/^version = \"[^\"]*\"/version = \"$V\"/" "$ROOT/desktop/build.gradle.kts"
sed -i '' -E "s/(const val APP_VERSION = )\"[^\"]*\"/\1\"$V\"/" "$ROOT/desktop/src/main/kotlin/com/nabiz/desktop/Platform.kt"

echo "Surum $V (build $B) esitlendi."
