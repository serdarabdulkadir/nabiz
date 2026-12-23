// Sayfa kriptosu (index.html "oda-kripto") sabit vektore uyar; Swift BulutOdaTests ayni vektoru kullanir.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { nabizOda } from "./yukle.js";
import { vektor } from "./vektor-uret.mjs";

const O = nabizOda();
const V = JSON.parse(readFileSync(new URL("./vektor.json", import.meta.url), "utf8"));
const unhex = (h) => new Uint8Array(h.match(/../g).map((x) => parseInt(x, 16)));

test("vektor yeniden uretilir (ECDH + HKDF + HMAC + AES-GCM)", async () => {
  assert.deepEqual(await vektor(), V);
});

test("paket acma, tekrar ve geri sayac reddi, icerik cozme", async () => {
  const k = await crypto.subtle.importKey("raw", unhex(V.okm).slice(0, 32), "AES-GCM", false, ["encrypt", "decrypt"]);
  const p = unhex(V.misafirPaket1);
  const r = await O.ac(k, p, 0);
  assert.equal(r.sayac, 1);
  assert.deepEqual(O.icerikCoz(r.acik).json, { t: "selam", ua: "test" });
  await assert.rejects(O.ac(k, p, 1));            // tekrar
  await assert.rejects(O.ac(k, p, 5));            // geri sayac
  const bozuk = p.slice(); bozuk[bozuk.length - 1] ^= 1;
  await assert.rejects(O.ac(k, bozuk, 0));
  const c = O.icerikCoz(unhex(V.parcaIcerik));
  assert.equal(c.fid, 7); assert.equal(c.ofset, 524288); assert.deepEqual([...c.bayt], [1, 2, 3, 4, 5]);
});
