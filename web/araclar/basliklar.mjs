// public/_headers uretir: satir ici betiklerin SHA-256 ozetiyle CSP. Sayfa degisince calistir: npm run basliklar
// (test/basliklar.test.js guncel olmadigini yakalar).
import { createHash } from "node:crypto";
import { readFileSync, writeFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

const kok = new URL("../public/", import.meta.url);

export function basliklar(html = readFileSync(new URL("index.html", kok), "utf8")) {
  const ozetler = [...html.matchAll(/<script\b[^>]*>([\s\S]*?)<\/script>/g)]
    .map((m) => `'sha256-${createHash("sha256").update(m[1]).digest("base64")}'`);
  const csp = [
    "default-src 'none'", `script-src ${ozetler.join(" ")}`, "style-src 'unsafe-inline'",
    "img-src 'self' data: blob:", "media-src blob:", "connect-src 'self' wss://nabiz.nabiz-bulut-oda.workers.dev", "form-action 'none'",
    "base-uri 'none'", "frame-ancestors 'none'",
  ].join("; ");
  return `/*\n  Content-Security-Policy: ${csp}\n  X-Content-Type-Options: nosniff\n  Referrer-Policy: no-referrer\n`
    + "  Permissions-Policy: camera=(), microphone=(), geolocation=()\n"
    + "  Strict-Transport-Security: max-age=31536000\n";
}

if (process.argv[1] === fileURLToPath(import.meta.url)) writeFileSync(new URL("_headers", kok), basliklar());
