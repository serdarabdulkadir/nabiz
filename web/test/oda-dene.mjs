// Yerel deneme: once `npx wrangler dev` (varsayilan http://localhost:8787), sonra `node test/oda-dene.mjs [adres]`.
// Sayfa acilir mi, host/misafir rolesi cerceveyi dogru ekleyip soyuyor mu, yanlis token 403, kisa oda 400.
import assert from "node:assert/strict";
import http from "node:http";
import { randomBytes } from "node:crypto";

const site = process.argv[2] || "http://localhost:8787";
const wsSite = site.replace(/^http/, "ws");
const b64u = (b) => Buffer.from(b).toString("base64url");
const oda = b64u(randomBytes(16)), token = b64u(randomBytes(32));

function ac(url) {
  return new Promise((coz, red) => {
    const ws = new WebSocket(url);
    ws.binaryType = "arraybuffer";
    ws.gelen = [];
    ws.bekleyen = [];
    ws.onmessage = (e) => { const f = ws.bekleyen.shift(); if (f) f(e.data); else ws.gelen.push(e.data); };
    ws.onopen = () => coz(ws);
    ws.onerror = () => red(new Error("baglanamadi " + url));
  });
}
function al(ws, ms = 3000) {
  if (ws.gelen.length) return Promise.resolve(ws.gelen.shift());
  return new Promise((coz, red) => { const t = setTimeout(() => red(new Error("zaman asimi")), ms); ws.bekleyen.push((d) => { clearTimeout(t); coz(d); }); });
}
function yukseltmeDurumu(yol) {
  return new Promise((coz) => {
    const u = new URL(yol, site);
    const r = http.request({ host: u.hostname, port: u.port, path: u.pathname + u.search, headers: {
      Connection: "Upgrade", Upgrade: "websocket", "Sec-WebSocket-Version": "13", "Sec-WebSocket-Key": b64u(randomBytes(16)) + "==" } });
    r.on("response", (res) => { coz(res.statusCode); res.resume(); });
    r.on("upgrade", (res, sock) => { coz(101); sock.destroy(); });
    r.on("error", () => coz(-1));
    r.end();
  });
}

const sayfa = await fetch(site + "/");
assert.equal(sayfa.status, 200);
assert.match(await sayfa.text(), /oda-kripto/);
console.log("sayfa: tamam");

assert.equal(await yukseltmeDurumu("/ws/kisa?r=g"), 400);
console.log("kisa oda 400: tamam");

const host = await ac(`${wsSite}/ws/${oda}?r=h&t=${token}`);
const misafir = await ac(`${wsSite}/ws/${oda}?r=g`);
const k1 = JSON.parse(await al(misafir));
assert.equal(k1.t, "katildi");
assert.deepEqual(JSON.parse(await al(misafir)), { t: "host-var" });
assert.deepEqual(JSON.parse(await al(host)), { t: "katildi", no: k1.no });
console.log("katilim: tamam, misafir no", k1.no);

misafir.send(new Uint8Array([0x7b, 1, 2, 3]));
const h1 = new Uint8Array(await al(host));
assert.deepEqual([...h1], [0, 0, 0, k1.no, 0x7b, 1, 2, 3]);
host.send(new Uint8Array([0, 0, 0, k1.no, 9, 9]));
assert.deepEqual([...new Uint8Array(await al(misafir))], [9, 9]);
host.send(new Uint8Array([0xff, 0xff, 0xff, 0xff, 5]));
assert.deepEqual([...new Uint8Array(await al(misafir))], [5]);
const buyuk = new Uint8Array(512 * 1024 + 64).fill(7);
misafir.send(buyuk);
assert.equal((await al(host)).byteLength, buyuk.length + 4);
console.log("role (iki yon, hepsi, 512 KiB): tamam");

assert.equal(await yukseltmeDurumu(`/ws/${oda}?r=h&t=${b64u(randomBytes(32))}`), 403);
console.log("yanlis host token 403: tamam");

host.close();
assert.deepEqual(JSON.parse(await al(misafir)), { t: "host-yok" });
misafir.send(new Uint8Array([1]));
assert.deepEqual(JSON.parse(await al(misafir)), { t: "host-yok" });
console.log("host-yok: tamam");

const host2 = await ac(`${wsSite}/ws/${oda}?r=h&t=${token}`);
assert.deepEqual(JSON.parse(await al(host2)), { t: "katildi", no: k1.no });
assert.deepEqual(JSON.parse(await al(misafir)), { t: "host-var" });
misafir.close();
assert.deepEqual(JSON.parse(await al(host2)), { t: "ayrildi", no: k1.no });
console.log("host yeniden baglanir, ayrildi: tamam");
host2.close();
console.log("HEPSI TAMAM");
process.exit(0);
