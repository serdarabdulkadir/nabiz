// Bulut oda role cerceveleri: saf fonksiyonlar (Workers ve node --test ortak). docs/protokol.md bolum 16.
// Misafir -> host: misafirNo(uint32 BE) || yuk. Host -> misafir: hedefNo(uint32 BE; 0xFFFFFFFF = hepsi) || yuk.

export const HEPSI = 0xffffffff;
export const MAKS_MESAJ = 1048576;
export const MAKS_MISAFIR = 8;
export const BOS_SURE_MS = 30 * 60 * 1000;

const ODA_RE = /^[A-Za-z0-9_-]{22,64}$/;
const TOKEN_RE = /^[A-Za-z0-9_-]{22,128}$/;

export function odaIdGecerli(s) {
  return typeof s === "string" && ODA_RE.test(s);
}

export function tokenGecerli(s) {
  return typeof s === "string" && TOKEN_RE.test(s);
}

/** Host belirteci: once `Sec-WebSocket-Protocol` basligindaki `nabiz.<token>` (URL'de/loglarda gorunmez),
 *  yoksa eski `?t=` sorgusu (geriye uyum). Donus { token, protokol }; protokol yanitta secilecek deger (yoksa null). */
export function hostTokenCoz(protokolBasligi, sorguT) {
  for (const p of String(protokolBasligi || "").split(",")) {
    const v = p.trim();
    if (v.startsWith("nabiz.") && tokenGecerli(v.slice(6))) return { token: v.slice(6), protokol: v };
  }
  return { token: tokenGecerli(sorguT) ? sorguT : null, protokol: null };
}

/** "/ws/<odaId>" -> odaId; baska yol null. Oda kimligi ayrica odaIdGecerli ile denetlenir. */
export function yolCoz(yol) {
  const m = /^\/ws\/([^/]+)$/.exec(yol || "");
  return m ? m[1] : null;
}

function u8(veri) {
  if (veri instanceof Uint8Array) return veri;
  if (veri instanceof ArrayBuffer) return new Uint8Array(veri);
  if (ArrayBuffer.isView(veri)) return new Uint8Array(veri.buffer, veri.byteOffset, veri.byteLength);
  throw new TypeError("ikili veri bekleniyor");
}

/** Misafirden gelen ikili mesajin onune misafir numarasini ekler (host'a gider). */
export function misafirCercevesi(no, veri) {
  const v = u8(veri);
  const out = new Uint8Array(4 + v.byteLength);
  new DataView(out.buffer).setUint32(0, no >>> 0, false);
  out.set(v, 4);
  return out;
}

/** Host'tan gelen ikili mesaji hedef + yuk olarak cozer; 4 bayttan kisaysa null. */
export function hostCercevesiCoz(veri) {
  const v = u8(veri);
  if (v.byteLength < 4) return null;
  const hedef = new DataView(v.buffer, v.byteOffset, 4).getUint32(0, false);
  return { hedef, yuk: v.subarray(4) };
}

/** Host'un kendi cercevesi (testler ve deneme betigi icin). */
export function hostCercevesi(hedef, veri) {
  return misafirCercevesi(hedef, veri);
}

/** Metin kontrol mesaji: katildi / ayrildi (no ile), host-yok / host-var. */
export function kontrol(t, no) {
  return JSON.stringify(no === undefined ? { t } : { t, no });
}

/** Siradaki misafir numarasi: 1..0xFFFFFFFE, sonra basa doner (0 ve HEPSI kullanilmaz). */
export function sonrakiNo(son) {
  const n = (Number(son) || 0) + 1;
  return n >= HEPSI ? 1 : n;
}

export async function sha256Hex(metin) {
  const d = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(metin));
  return Array.from(new Uint8Array(d), (b) => b.toString(16).padStart(2, "0")).join("");
}

export const KOVA_MESAJ = 64;               // misafir basina saniyede en cok mesaj
export const KOVA_BAYT = 48 * 1024 * 1024;  // misafir basina saniyede en cok bayt
export const KATILIM_DAKIKA = 30;           // oda basina dakikada en cok misafir katilimi

/** Token bucket (1 sn pencere, saniyede doluyor). Durum { m, b, t } dondurulur; `izin` false ise ihlal. */
export function kovaYeni(simdi) {
  return { m: KOVA_MESAJ, b: KOVA_BAYT, t: simdi };
}

export function kovaTuket(kova, bayt, simdi) {
  const gecen = Math.max(0, simdi - kova.t) / 1000;
  kova.t = simdi;
  kova.m = Math.min(KOVA_MESAJ, kova.m + gecen * KOVA_MESAJ);
  kova.b = Math.min(KOVA_BAYT, kova.b + gecen * KOVA_BAYT);
  if (kova.m < 1 || kova.b < bayt) return false;
  kova.m -= 1;
  kova.b -= bayt;
  return true;
}

/** Katilim zamanlari (ms) penceresi: dakikada `KATILIM_DAKIKA`dan fazlaysa false, aksi halde kaydeder. */
export function katilimIzin(zamanlar, simdi) {
  while (zamanlar.length && simdi - zamanlar[0] >= 60000) zamanlar.shift();
  if (zamanlar.length >= KATILIM_DAKIKA) return false;
  zamanlar.push(simdi);
  return true;
}
