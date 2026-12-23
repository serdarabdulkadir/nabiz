// Role cerceve yardimcilari (wrangler gerektirmez). Calistirma: cd web && node --test test/
import { test } from "node:test";
import assert from "node:assert/strict";
import {
  HEPSI, MAKS_MESAJ, odaIdGecerli, tokenGecerli, yolCoz, misafirCercevesi, hostCercevesiCoz, hostCercevesi, kontrol, sonrakiNo, sha256Hex,
  kovaYeni, kovaTuket, katilimIzin, KOVA_MESAJ, KOVA_BAYT, KATILIM_DAKIKA,
} from "../src/cerceve.js";

test("oda kimligi: 22+ karakter base64url", () => {
  assert.equal(odaIdGecerli("abcdefghijklmnopqrstuv"), true);
  assert.equal(odaIdGecerli("A-_0123456789abcdefghijKLMN"), true);
  assert.equal(odaIdGecerli("kisa"), false);
  assert.equal(odaIdGecerli("abcdefghijklmnopqrstu"), false); // 21
  assert.equal(odaIdGecerli("abcdefghijklmnopqrstuv+"), false);
  assert.equal(odaIdGecerli("abcdefghijklmnopqrstu/v"), false);
  assert.equal(odaIdGecerli("a".repeat(65)), false);
  assert.equal(odaIdGecerli(null), false);
  assert.equal(tokenGecerli("x".repeat(43)), true);
  assert.equal(tokenGecerli("x".repeat(10)), false);
});

test("yol cozumleme", () => {
  assert.equal(yolCoz("/ws/abc"), "abc");
  assert.equal(yolCoz("/ws/abc/def"), null);
  assert.equal(yolCoz("/"), null);
});

test("misafir cercevesi: no(uint32 BE) || yuk", () => {
  const c = misafirCercevesi(0x01020304, new Uint8Array([9, 8, 7]));
  assert.deepEqual([...c], [1, 2, 3, 4, 9, 8, 7]);
  const b = misafirCercevesi(5, new Uint8Array([1, 2]).buffer);
  assert.deepEqual([...b], [0, 0, 0, 5, 1, 2]);
});

test("host cercevesi: hedef soyulur, hepsi = 0xFFFFFFFF", () => {
  const c = hostCercevesiCoz(new Uint8Array([0, 0, 0, 3, 0xaa, 0xbb]));
  assert.equal(c.hedef, 3);
  assert.deepEqual([...c.yuk], [0xaa, 0xbb]);
  const h = hostCercevesiCoz(hostCercevesi(HEPSI, new Uint8Array([1])));
  assert.equal(h.hedef, HEPSI);
  assert.deepEqual([...h.yuk], [1]);
  assert.equal(hostCercevesiCoz(new Uint8Array([1, 2, 3])), null);
  const bos = hostCercevesiCoz(new Uint8Array([0, 0, 0, 1]));
  assert.equal(bos.yuk.length, 0);
  // Alt dizi (ofsetli gorunum) dogru okunur.
  const buyuk = new Uint8Array([9, 9, 0, 0, 0, 2, 7]);
  const alt = hostCercevesiCoz(buyuk.subarray(2));
  assert.equal(alt.hedef, 2);
  assert.deepEqual([...alt.yuk], [7]);
});

test("kontrol mesajlari ve numara", () => {
  assert.equal(kontrol("katildi", 4), '{"t":"katildi","no":4}');
  assert.equal(kontrol("host-yok"), '{"t":"host-yok"}');
  assert.equal(sonrakiNo(undefined), 1);
  assert.equal(sonrakiNo(41), 42);
  assert.equal(sonrakiNo(HEPSI - 1), 1);
  assert.equal(MAKS_MESAJ, 1048576);
});

test("sha256Hex", async () => {
  assert.equal(await sha256Hex("abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
});

test("token bucket: mesaj ve bayt siniri, zamanla dolar", () => {
  const k = kovaYeni(0);
  for (let i = 0; i < KOVA_MESAJ; i++) assert.equal(kovaTuket(k, 10, 0), true);
  assert.equal(kovaTuket(k, 10, 0), false);
  assert.equal(kovaTuket(k, 10, 1000), true);
  const b = kovaYeni(0);
  assert.equal(kovaTuket(b, KOVA_BAYT, 0), true);
  assert.equal(kovaTuket(b, 1, 0), false);
  assert.equal(kovaTuket(kovaYeni(0), KOVA_BAYT + 1, 0), false);
});

test("katilim siniri: dakikada 30", () => {
  const z = [];
  for (let i = 0; i < KATILIM_DAKIKA; i++) assert.equal(katilimIzin(z, 1000 + i), true);
  assert.equal(katilimIzin(z, 5000), false);
  assert.equal(katilimIzin(z, 61500), true);
});

test("host belirteci: Sec-WebSocket-Protocol once, sorgu yedek", async () => {
  const { hostTokenCoz } = await import("../src/cerceve.js");
  const t = "abcdefghijklmnopqrstuvwx";
  assert.deepEqual(hostTokenCoz("nabiz." + t, null), { token: t, protokol: "nabiz." + t });
  assert.deepEqual(hostTokenCoz("baska, nabiz." + t, "zzzzzzzzzzzzzzzzzzzzzzzz"), { token: t, protokol: "nabiz." + t });
  assert.deepEqual(hostTokenCoz(null, t), { token: t, protokol: null });
  assert.deepEqual(hostTokenCoz("nabiz.kisa", null), { token: null, protokol: null });
  assert.deepEqual(hostTokenCoz("", "x y"), { token: null, protokol: null });
});
