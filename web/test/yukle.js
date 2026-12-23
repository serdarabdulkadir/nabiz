// index.html icindeki <script id="oda-kripto"> blogunu node'da calistirip NabizOda nesnesini dondurur.
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

export function nabizOda() {
  const html = readFileSync(fileURLToPath(new URL("../public/index.html", import.meta.url)), "utf8");
  const m = /<script id="oda-kripto">([\s\S]*?)<\/script>/.exec(html);
  if (!m) throw new Error("oda-kripto blogu yok");
  const mod = { exports: null };
  new Function("module", m[1])(mod);
  return mod.exports;
}
