// Sabit test vektoru uretir (bolum 16). Cikti test/vektor.json; Swift testi (BulutOdaTests) ayni degerleri kullanir.
// Calistirma: node test/vektor-uret.mjs > test/vektor.json
import { nabizOda } from "./yukle.js";
const O = nabizOda();
const anahtarlar = {
  g: { d: "QR7kJOjfmtm-1eLSYvL8vjcWTn8n-HHs8Yd6n9wi8t4", x: "bIBaKnXc0afRMA8Tl1hS53PfTsoYzcpnlaWXYjnBeqs", y: "6LWWjQGAtygkphvZqIRRIl_H2ewaddyk2BESJ44e7kM" },
  h: { d: "ahg-umeH6T-_TuPZq0kluS4FWNIS2L0snfFWssQpNUQ", x: "GzzGPrEUXjo3mi1DpwXtb3Qj0qA3EktgJd52FtKb0pk", y: "25s9gxGHammqsYNlKfrB88yAK9XD63xQDbqbLCvT5PQ" },
};
export async function vektor() {
  const jwk = (a) => ({ kty: "EC", crv: "P-256", d: a.d, x: a.x, y: a.y, ext: true, key_ops: ["deriveBits"] });
  const g = await O.ciftIce(jwk(anahtarlar.g)), h = await O.ciftIce(jwk(anahtarlar.h));
  const k = new Uint8Array(32).map((_, i) => i);
  const gpub = await O.pubHam(g), hpub = await O.pubHam(h);
  const ag = await O.anahtarlar(g.privateKey, hpub, k), ah = await O.anahtarlar(h.privateKey, gpub, k);
  if (O.hex(ag.okm) !== O.hex(ah.okm)) throw new Error("okm uyusmuyor");
  const json = O.jsonIcerik({ t: "selam", ua: "test" });
  const parca = O.parcaIcerik(7, 524288, new Uint8Array([1, 2, 3, 4, 5]));
  return {
    k: O.hex(k),
    misafirOzel: O.hex(O.unb64u(anahtarlar.g.d)), hostOzel: O.hex(O.unb64u(anahtarlar.h.d)),
    misafirPub: O.hex(gpub), hostPub: O.hex(hpub),
    misafirMac: O.hex(await O.misafirMac(k, gpub)), hostMac: O.hex(await O.hostMac(k, gpub, hpub)),
    okm: O.hex(ag.okm),
    jsonIcerik: O.hex(json), parcaIcerik: O.hex(parca),
    misafirPaket1: O.hex(await O.muhurle(ag.gh, 1, json)),
    hostPaket2: O.hex(await O.muhurle(ag.hg, 2, parca)),
  };
}
if (process.argv[1] && process.argv[1].endsWith("vektor-uret.mjs")) console.log(JSON.stringify(await vektor(), null, 2));
