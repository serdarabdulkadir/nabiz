import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const html = readFileSync(new URL("../public/index.html", import.meta.url), "utf8");

function sozluk() {
  const m = /\/\*SOZLUK\*\/([\s\S]*?)\/\*SOZLUK-SON\*\//.exec(html);
  assert.ok(m, "SOZLUK isaretleri yok");
  return new Function(m[1] + "; return { TR: TR, EN: EN };")();
}
const yer = (s) => (s.match(/\{\w+\}/g) || []).sort().join(",");

test("sozluk: Turkce ve Ingilizce anahtarlari esit", () => {
  const { TR, EN } = sozluk();
  assert.deepEqual(Object.keys(TR).sort(), Object.keys(EN).sort());
});

test("sozluk: degerler dolu metin, yer tutucular iki dilde ayni", () => {
  const { TR, EN } = sozluk();
  for (const k of Object.keys(TR)) {
    assert.equal(typeof TR[k], "string", k);
    assert.equal(typeof EN[k], "string", k);
    assert.ok(TR[k].trim() && EN[k].trim(), k + " bos");
    assert.equal(yer(TR[k]), yer(EN[k]), k + " yer tutucusu uyusmuyor");
  }
});

test("sozluk: sayfada kullanilan L.anahtar sozlukte var", () => {
  const { TR } = sozluk();
  const kullanilan = new Set([...html.matchAll(/\bL\.(\w+)/g)].map((m) => m[1]));
  for (const k of kullanilan) assert.ok(k in TR, "L." + k + " sozlukte yok");
});

test("sozluk: coğul ayrimi (1 file / 3 files)", () => {
  const { EN } = sozluk();
  assert.equal(EN.f1.replace("{n}", "1"), "1 file");
  assert.equal(EN.fn.replace("{n}", "3"), "3 files");
});

test("sayfa: satir ici olay ozniteligi yok", () => {
  assert.ok(!/\son(click|change|load|error)\s*=\s*["']/i.test(html));
});
