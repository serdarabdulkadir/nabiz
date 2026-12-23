#!/usr/bin/env python3
"""Nabız simge v2 üreteci.

Üç halka (300/225/150 derece), saat 12'de düz başlangıç, yuvarlak bitiş.
Yay boyunca ton kayması: halka dış hattı clipPath, içinde kısa dilimler
(birbirinin üstüne 0,6 derece binen) ile açısal gradyan. Malzeme: tüp
gölgelemesi (merkezden radyal gradyan), üstten ışık, ince parlak çizgi,
uç kapağının önüne düşen yumuşak gölge (blur yok, radyal gradyan).
Tek feGaussianBlur: halkaların zemine düşen gölgesi.

Çalıştır: python3 assets/logo/icon_v2.py  (aynı klasöre yazar)
"""
import math, os, re

HERE = os.path.dirname(os.path.abspath(__file__))
C = 512.0
RADII = (276.0, 192.0, 108.0)
SWEEPS = (300.0, 225.0, 150.0)
W = 48.0

# ---------- renk: OKLCH -> sRGB ----------
def oklch(L, Cc, H):
    a = Cc * math.cos(math.radians(H)); b = Cc * math.sin(math.radians(H))
    l_ = L + 0.3963377774 * a + 0.2158037573 * b
    m_ = L - 0.1055613458 * a - 0.0638541728 * b
    s_ = L - 0.0894841775 * a - 1.2914855480 * b
    l, m, s = l_ ** 3, m_ ** 3, s_ ** 3
    r = 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s
    g = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s
    bb = -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
    def enc(x):
        x = max(0.0, min(1.0, x))
        return 12.92 * x if x <= 0.0031308 else 1.055 * x ** (1 / 2.4) - 0.055
    return tuple(round(enc(v) * 255) for v in (r, g, bb))

def hx(rgb):
    return "#%02X%02X%02X" % rgb

def lum(h):
    h = h.lstrip('#'); v = [int(h[i:i + 2], 16) / 255 for i in (0, 2, 4)]
    v = [x / 12.92 if x <= 0.04045 else ((x + 0.055) / 1.055) ** 2.4 for x in v]
    return 0.2126 * v[0] + 0.7152 * v[1] + 0.0722 * v[2]

def contrast(a, b):
    la, lb = sorted((lum(a), lum(b)), reverse=True)
    return (la + 0.05) / (lb + 0.05)

# ---------- varyantlar ----------
# (başlangıç L, bitiş L, kroma başlangıç, kroma bitiş, ton) + zemin
VARIANTS = {
    "A": dict(name="Derin yeşim", H=176, L0=0.45, L1=0.635, C0=0.080, C1=0.112,
              bg0="#0D1C1A", bg1="#050B0B"),
    "B": dict(name="Petrol", H=196, L0=0.44, L1=0.630, C0=0.072, C1=0.100,
              bg0="#0C1A1E", bg1="#050A0D"),
    "C": dict(name="Zümrüt", H=160, L0=0.45, L1=0.640, C0=0.090, C1=0.125,
              bg0="#0D1C17", bg1="#050B09"),
}
RING_SHIFT = ((0.0, 1.0), (-0.035, 0.95), (-0.07, 0.90))  # (L farkı, kroma çarpanı)

def ring_color(v, ring, t, light=0.0):
    """light: -1 (alt) .. 1 (üst); üstten gelen ışık tonu biraz açar."""
    dL, kc = RING_SHIFT[ring]
    dL += 0.03 * light
    e = t * t * (3 - 2 * t)  # yumuşak geçiş
    L = v["L0"] + (v["L1"] - v["L0"]) * e + dL
    Cc = (v["C0"] + (v["C1"] - v["C0"]) * e) * kc
    H = v["H"] - 4 * e  # uçta çok hafif sarıya
    return hx(oklch(L, Cc, H))

# ---------- geometri ----------
def P(r, deg, cx=C, cy=C):
    a = math.radians(deg)
    return (cx + r * math.sin(a), cy - r * math.cos(a))

def f(x):
    return ("%.1f" % x).rstrip('0').rstrip('.')

def pt(p):
    return f"{f(p[0])} {f(p[1])}"

def ring_outline(r, sweep):
    ro, ri, hw = r + W / 2, r - W / 2, W / 2
    large = 1 if sweep > 180 else 0
    s_o, e_o = P(ro, 0), P(ro, sweep)
    s_i, e_i = P(ri, 0), P(ri, sweep)
    return (f"M{pt(s_o)} A{f(ro)} {f(ro)} 0 {large} 1 {pt(e_o)} "
            f"A{f(hw)} {f(hw)} 0 0 1 {pt(e_i)} "
            f"A{f(ri)} {f(ri)} 0 {large} 0 {pt(s_i)}Z")

def arc_path(r, sweep):
    large = 1 if sweep > 180 else 0
    return f"M{pt(P(r, 0))} A{f(r)} {f(r)} 0 {large} 1 {pt(P(r, sweep))}"

def wedges(v, ring, r, sweep, step=4.0):
    out = []
    cap = math.degrees(W / 2 / r) + 2
    a = -2.0
    big = r + W / 2 + 12
    while a < sweep + cap:
        a1 = min(a + step, sweep + cap)
        t = max(0.0, min(1.0, (a + step / 2) / sweep))
        p0, p1 = P(big, a), P(big, a1 + 0.6)
        light = max(-1.0, min(1.0, (C - P(r, a + step / 2)[1]) / 276.0))
        out.append(f'<path d="M512 512L{pt(p0)}L{pt(p1)}Z" fill="{ring_color(v, ring, t, light)}"/>')
        a = a1
    return "".join(out)

def squircle():
    src = open(os.path.join(HERE, "icon-master.svg")).read()
    return re.search(r'<clipPath id="sq"><path d="([^"]+)"', src).group(1)

# ---------- ana simge ----------
def ring_layers(v, pre, with_track=True, track_col=None):
    """Halka katmanları (1024 ızgara). pre: id öneki."""
    defs, body = [], []
    # iz
    if with_track:
        for r in RADII:
            body.append(f'<circle cx="512" cy="512" r="{f(r)}" fill="none" stroke="{track_col}" stroke-width="{f(W)}"/>')
        # iz oluk gölgesi: iç kenar hafif koyu, dış alt kenar hafif açık
        for i, r in enumerate(RADII):
            ro, ri = r + W / 2, r - W / 2
            gid = f"{pre}tg{i}"
            defs.append(
                f'<radialGradient id="{gid}" cx="512" cy="512" r="{f(ro)}" gradientUnits="userSpaceOnUse">'
                f'<stop offset="{ri/ro:.4f}" stop-color="#000" stop-opacity=".35"/>'
                f'<stop offset="{(ri+14)/ro:.4f}" stop-color="#000" stop-opacity="0"/>'
                f'<stop offset="{(ro-5)/ro:.4f}" stop-color="#fff" stop-opacity="0"/>'
                f'<stop offset="1" stop-color="#fff" stop-opacity=".05"/></radialGradient>')
            body.append(f'<circle cx="512" cy="512" r="{f(r)}" fill="none" stroke="url(#{gid})" stroke-width="{f(W)}"/>')
    # uç gölgeleri (blur yok)
    defs.append(f'<radialGradient id="{pre}cs"><stop offset="0" stop-color="#000" stop-opacity=".72"/>'
                f'<stop offset=".55" stop-color="#000" stop-opacity=".28"/><stop offset="1" stop-color="#000" stop-opacity="0"/></radialGradient>')
    for r, s in zip(RADII, SWEEPS):
        ex, ey = P(r, s)
        a = math.radians(s)
        tx, ty = math.cos(a), math.sin(a)  # ileri teğet
        cx, cy = ex + tx * 15, ey + ty * 15 + 6
        body.append(f'<ellipse cx="{f(cx)}" cy="{f(cy)}" rx="36" ry="34" fill="url(#{pre}cs)" '
                    f'transform="rotate({f(s)} {f(cx)} {f(cy)})"/>')
    # ortak ışık gradyanları
    defs.append(f'<linearGradient id="{pre}spec" gradientUnits="userSpaceOnUse" x1="0" y1="220" x2="0" y2="620">'
                f'<stop offset="0" stop-color="#fff" stop-opacity=".40"/><stop offset=".5" stop-color="#fff" stop-opacity=".06"/>'
                f'<stop offset="1" stop-color="#fff" stop-opacity="0"/></linearGradient>')
    defs.append(f'<linearGradient id="{pre}low" gradientUnits="userSpaceOnUse" x1="0" y1="420" x2="0" y2="812">'
                f'<stop offset="0" stop-color="#fff" stop-opacity="0"/><stop offset="1" stop-color="#fff" stop-opacity=".16"/></linearGradient>')
    defs.append(f'<filter id="{pre}ds" x="-15%" y="-15%" width="130%" height="135%" color-interpolation-filters="sRGB">'
                f'<feGaussianBlur in="SourceAlpha" stdDeviation="9"/><feOffset dy="9" result="o"/>'
                f'<feFlood flood-color="#000" flood-opacity=".5"/><feComposite in2="o" operator="in"/>'
                f'<feMerge><feMergeNode/><feMergeNode in="SourceGraphic"/></feMerge></filter>')
    rings = []
    for i, (r, s) in enumerate(zip(RADII, SWEEPS)):
        ro, ri = r + W / 2, r - W / 2
        cid, gid = f"{pre}c{i}", f"{pre}tb{i}"
        defs.append(f'<clipPath id="{cid}"><path d="{ring_outline(r, s)}"/></clipPath>')
        # tüp gölgelemesi: kenarlar koyu, ortanın biraz dışı açık (emaye kabarıklığı)
        defs.append(
            f'<radialGradient id="{gid}" cx="512" cy="512" r="{f(ro)}" gradientUnits="userSpaceOnUse">'
            f'<stop offset="{ri/ro:.4f}" stop-color="#000" stop-opacity=".30"/>'
            f'<stop offset="{(ri+10)/ro:.4f}" stop-color="#000" stop-opacity=".06"/>'
            f'<stop offset="{(r+4)/ro:.4f}" stop-color="#fff" stop-opacity=".07"/>'
            f'<stop offset="{(ro-9)/ro:.4f}" stop-color="#fff" stop-opacity=".02"/>'
            f'<stop offset="1" stop-color="#000" stop-opacity=".26"/></radialGradient>')
        rings.append(
            f'<g clip-path="url(#{cid})">{wedges(v, i, r, s)}'
            f'<rect x="200" y="200" width="624" height="624" fill="url(#{gid})"/>'
            f'<circle cx="512" cy="512" r="{f(r + 12)}" fill="none" stroke="url(#{pre}spec)" stroke-width="4"/>'
            f'<circle cx="512" cy="512" r="{f(r - 15)}" fill="none" stroke="url(#{pre}low)" stroke-width="3"/>'
            f'</g>')
    body.append(f'<g filter="url(#{pre}ds)">' + "".join(rings) + '</g>')
    return "".join(defs), "".join(body)

def macos_icon(v, pre=""):
    sq = squircle()
    rd, rb = ring_layers(v, pre, track_col=v["track"])
    return f'''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="1024" height="1024" role="img" aria-label="Nabız">
<defs>
<path id="{pre}sq" d="{sq}"/>
<clipPath id="{pre}sqc"><use href="#{pre}sq"/></clipPath>
<linearGradient id="{pre}bg" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="{v["bg0"]}"/><stop offset="1" stop-color="{v["bg1"]}"/></linearGradient>
<radialGradient id="{pre}glow" cx="512" cy="140" r="560" gradientUnits="userSpaceOnUse"><stop offset="0" stop-color="#fff" stop-opacity=".10"/><stop offset=".6" stop-color="#fff" stop-opacity=".02"/><stop offset="1" stop-color="#fff" stop-opacity="0"/></radialGradient>
<radialGradient id="{pre}amb" cx="512" cy="560" r="380" gradientUnits="userSpaceOnUse"><stop offset="0" stop-color="{v["amb"]}" stop-opacity=".16"/><stop offset="1" stop-color="{v["amb"]}" stop-opacity="0"/></radialGradient>
<radialGradient id="{pre}vg" cx="512" cy="470" r="660" gradientUnits="userSpaceOnUse"><stop offset=".62" stop-color="#000" stop-opacity="0"/><stop offset="1" stop-color="#000" stop-opacity=".45"/></radialGradient>
<linearGradient id="{pre}rim" x1=".3" y1="0" x2=".7" y2="1"><stop offset="0" stop-color="#fff" stop-opacity=".42"/><stop offset=".3" stop-color="#fff" stop-opacity=".07"/><stop offset=".85" stop-color="#fff" stop-opacity=".04"/><stop offset="1" stop-color="#fff" stop-opacity=".12"/></linearGradient>
{rd}
</defs>
<g clip-path="url(#{pre}sqc)">
<rect x="100" y="100" width="824" height="824" fill="url(#{pre}bg)"/>
<rect x="100" y="100" width="824" height="824" fill="url(#{pre}amb)"/>
<rect x="100" y="100" width="824" height="824" fill="url(#{pre}glow)"/>
<rect x="100" y="100" width="824" height="824" fill="url(#{pre}vg)"/>
{rb}
</g>
<use href="#{pre}sq" fill="none" stroke="url(#{pre}rim)" stroke-width="5" transform="translate(512 512) scale(.9965) translate(-512 -512)"/>
</svg>
'''

def android_fg(v):
    rd, rb = ring_layers(v, "", track_col=v["track"])
    s = 33.0 / 300.0
    return f'''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 108 108" width="108" height="108">
<!-- Android adaptif ön plan: 108 dp tuval, işaret 66 dp güvenli alan (çap). Zemin ayrı: {v["bg0"]} (icon-v2-android-background.svg) -->
<defs>{rd}</defs>
<g transform="translate(54 54) scale({s:.5f}) translate(-512 -512)">{rb}</g>
</svg>
'''

def android_bg(v):
    return f'''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 108 108" width="108" height="108">
<rect width="108" height="108" fill="{v["bg0"]}"/>
</svg>
'''

# Tek renk geometri: daha kalın, iz yok
MONO_R = (284.0, 180.0, 76.0)
MONO_W = 64.0

def mono_paths(color):
    out = []
    for r, s in zip(MONO_R, SWEEPS):
        ex, ey = P(r, s)
        out.append(f'<path d="{arc_path(r, s)}" fill="none" stroke="{color}" stroke-width="{f(MONO_W)}"/>'
                   f'<circle cx="{f(ex)}" cy="{f(ey)}" r="{f(MONO_W/2)}" fill="{color}"/>')
    return "".join(out)

def android_mono():
    s = 30.0 / 316.0
    return f'''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 108 108" width="108" height="108">
<!-- Android tema (monokrom) simgesi: yalnız alfa kullanılır, tek renk, iz yok -->
<g transform="translate(54 54) scale({s:.5f}) translate(-512 -512)">{mono_paths("#000")}</g>
</svg>
'''

def menubar():
    return f'''<svg xmlns="http://www.w3.org/2000/svg" viewBox="196 196 632 632" width="18" height="18">
<!-- macOS menü çubuğu şablonu (isTemplate = true): 18 pt, siyah + saydam, derinlik yok -->
{mono_paths("#000")}
</svg>
'''

def finish(v):
    v["track"] = hx(oklch(0.205, 0.020, v["H"]))
    v["amb"] = ring_color(v, 0, 0.5)
    v["end"] = ring_color(v, 0, 1.0)
    v["start"] = ring_color(v, 0, 0.0)
    v["mid"] = ring_color(v, 0, 0.5)
    v["inner_end"] = ring_color(v, 2, 1.0)
    return v

for k in VARIANTS:
    finish(VARIANTS[k])

if __name__ == "__main__":
    import sys
    rec = sys.argv[1] if len(sys.argv) > 1 else "C"
    v = VARIANTS[rec]
    open(os.path.join(HERE, "icon-v2.svg"), "w").write(macos_icon(v))
    open(os.path.join(HERE, "icon-v2-android-foreground.svg"), "w").write(android_fg(v))
    open(os.path.join(HERE, "icon-v2-android-background.svg"), "w").write(android_bg(v))
    open(os.path.join(HERE, "icon-v2-monochrome.svg"), "w").write(android_mono())
    open(os.path.join(HERE, "icon-v2-menubar.svg"), "w").write(menubar())
    for kk, vv in VARIANTS.items():
        open(os.path.join(os.environ.get("OUTDIR", "/tmp"), f"icon-v2-{kk}.svg"), "w").write(macos_icon(vv, pre=kk.lower()))
        print(kk, vv["name"], "start", vv["start"], "mid", vv["mid"], "end", vv["end"], "inner_end", vv["inner_end"], "track", vv["track"], "bg", vv["bg0"], vv["bg1"])
