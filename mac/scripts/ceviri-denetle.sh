#!/bin/bash
# Ceviri denetimi: derleyicinin cikardigi yerellestirme anahtarlarini (-emit-localized-strings) en.lproj ile karsilastirir.
# Eksik, fazla ya da yer tutucusu uyusmayan anahtarda cikis 1. Ayrica String(localized:) / LocalizedStringKey disinda kalan
# Turkce karakterli metinleri listeler (bilgi; cikis kodunu etkilemez). Kullanim: scripts/ceviri-denetle.sh
set -euo pipefail
cd "$(dirname "$0")/.."
WORK="${TMPDIR:-/tmp}/nabiz-ceviri-denetle"
rm -rf "$WORK/sd" "$WORK/scratch"; mkdir -p "$WORK/sd"   # tam derleme: artimli derleme yalniz degisen dosyalarin anahtarini cikarir
SCRATCH="$WORK/scratch"   # ana .build'den ayri: gunluk derlemeyi bozmaz
swift build --scratch-path "$SCRATCH" \
  -Xswiftc -emit-localized-strings -Xswiftc -emit-localized-strings-path -Xswiftc "$WORK/sd" >"$WORK/build.log" 2>&1 \
  || { echo "Derleme basarisiz, bkz. $WORK/build.log" >&2; exit 2; }
python3 -I - "$WORK/sd" Resources/en.lproj/Localizable.strings Sources <<'PY'
import sys, os, re, json, glob
sd, enf, src = sys.argv[1:4]
keys = set()
for f in glob.glob(os.path.join(sd, '*.stringsdata')):
    for e in json.load(open(f)).get('tables', {}).get('Localizable', []):
        if e['key'] != '': keys.add(e['key'])
# en.lproj ayristirma: "anahtar" = "deger";
pair = re.compile(r'^"((?:[^"\\]|\\.)*)"\s*=\s*"((?:[^"\\]|\\.)*)";\s*$')
def unesc(s): return s.replace('\\n', '\n').replace('\\"', '"').replace('\\\\', '\\')
en = {}
for ln in open(enf, encoding='utf-8'):
    m = pair.match(ln.rstrip('\n'))
    if m: en[unesc(m.group(1))] = unesc(m.group(2))
ph = lambda s: sorted(re.findall(r'%(?:\d+\$)?(?:lld|ld|@|u|d|lf|f)', s))
eksik = sorted(keys - set(en)); fazla = sorted(set(en) - keys - {'dil.kod'})
bozuk = sorted(k for k in keys & set(en) if ph(k) != ph(en[k]))
print(f"Derleyici anahtari: {len(keys)}  en.lproj: {len(en)}")
for t, l in (("EKSIK (kodda var, en.lproj'da yok)", eksik), ("FAZLA (en.lproj'da var, kodda yok)", fazla), ("YER TUTUCU UYUSMUYOR", bozuk)):
    if l:
        print(f"\n{t}: {len(l)}")
        for k in l: print("  " + k.replace('\n', '\\n'))
# Cevrilmeden kalan Turkce karakterli metinler (bilgi)
tr = re.compile(r'[çğıöşüÇĞİÖŞÜ]')
lit = re.compile(r'"((?:[^"\\]|\\.)*)"')
oto = re.compile(r'(String\(localized: |Text\(|Button\(|Label\(|\.help\(|Toggle\(|Section\(|Picker\(|TextField\(|SecureField\(|Menu\(|LabeledContent\(|\.navigationTitle\(|Link\(|\.accessibilityLabel\(|\.accessibilityHint\()$')
rows = []
for root, _, files in os.walk(src):
    for fn in files:
        if not fn.endswith('.swift'): continue
        p = os.path.join(root, fn)
        for n, line in enumerate(open(p, encoding='utf-8'), 1):
            if line.lstrip().startswith('//') or 'NSLog' in line: continue
            for m in lit.finditer(line):
                if tr.search(m.group(1)) and not oto.search(line[:m.start()]):
                    rows.append(f"{p}:{n}: {m.group(0)[:70]}")
print(f"\nString(localized:) / dogal SwiftUI cagrisi disinda Turkce karakterli metin: {len(rows)} (bilgi; ham deger / protokol / arama tablosu olabilir)")
for r in rows: print("  " + r)
sys.exit(1 if (eksik or fazla or bozuk) else 0)
PY
