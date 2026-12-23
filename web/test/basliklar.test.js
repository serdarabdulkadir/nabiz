import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { basliklar } from "../araclar/basliklar.mjs";

test("_headers sayfadaki betiklerle guncel (npm run basliklar)", () => {
  const dosya = readFileSync(new URL("../public/_headers", import.meta.url), "utf8");
  assert.equal(dosya, basliklar());
  assert.ok(Math.max(...dosya.split("\n").map((s) => s.length)) <= 2000, "Cloudflare satir siniri 2000");
  assert.equal((dosya.match(/'sha256-/g) || []).length, 2);
});
