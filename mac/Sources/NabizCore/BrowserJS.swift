import Foundation

// Tarayici sayfasina gomulu saf JS sifreleme (SHA-256, HMAC-SHA256, HKDF, X25519 / RFC 7748, ChaCha20-Poly1305 / RFC 8439).
// http'de crypto.subtle yok; harici kutuphane / CDN yok. Swift testi bu kodu JavaScriptCore ile CryptoKit'le karsilastirir.
// Ayrica `node` ile calisir: NabizCrypto global degiskendir (module.exports varsa disari verilir).

public enum BrowserJS {
    public static let crypto = #"""
var NabizCrypto = (function () {
"use strict";
function utf8(s) {
  var o = [], i, c, d;
  for (i = 0; i < s.length; i++) {
    c = s.charCodeAt(i);
    if (c >= 0xd800 && c < 0xdc00 && i + 1 < s.length) {
      d = s.charCodeAt(i + 1);
      if (d >= 0xdc00 && d < 0xe000) { c = 0x10000 + ((c - 0xd800) << 10) + (d - 0xdc00); i++; }
    }
    if (c < 0x80) o.push(c);
    else if (c < 0x800) o.push(0xc0 | (c >> 6), 0x80 | (c & 63));
    else if (c < 0x10000) o.push(0xe0 | (c >> 12), 0x80 | ((c >> 6) & 63), 0x80 | (c & 63));
    else o.push(0xf0 | (c >> 18), 0x80 | ((c >> 12) & 63), 0x80 | ((c >> 6) & 63), 0x80 | (c & 63));
  }
  return new Uint8Array(o);
}
function fromUtf8(u) {
  var s = "", i = 0, c;
  while (i < u.length) {
    c = u[i++];
    if (c >= 0xf0) c = ((c & 7) << 18) | ((u[i++] & 63) << 12) | ((u[i++] & 63) << 6) | (u[i++] & 63);
    else if (c >= 0xe0) c = ((c & 15) << 12) | ((u[i++] & 63) << 6) | (u[i++] & 63);
    else if (c >= 0xc0) c = ((c & 31) << 6) | (u[i++] & 63);
    if (c >= 0x10000) { c -= 0x10000; s += String.fromCharCode(0xd800 + (c >> 10), 0xdc00 + (c & 1023)); }
    else s += String.fromCharCode(c);
  }
  return s;
}
function toHex(u) {
  var s = "", i;
  for (i = 0; i < u.length; i++) s += (u[i] < 16 ? "0" : "") + u[i].toString(16);
  return s;
}
function fromHex(h) {
  var o = new Uint8Array(h.length >> 1), i;
  for (i = 0; i < o.length; i++) o[i] = parseInt(h.substr(i * 2, 2), 16);
  return o;
}

/* ---------- SHA-256 ---------- */
var K = new Uint32Array([
0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5,
0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,
0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,
0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,0x06ca6351,0x14292967,
0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,
0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,
0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3,
0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2]);
function Sha256() {
  this.h = new Uint32Array([0x6a09e667,0xbb67ae85,0x3c6ef372,0xa54ff53a,0x510e527f,0x9b05688c,0x1f83d9ab,0x5be0cd19]);
  this.b = new Uint8Array(64); this.bl = 0; this.len = 0; this.w = new Uint32Array(64);
}
Sha256.prototype.blk = function (m, o) {
  var w = this.w, h = this.h, i, x, y, s0, s1, t1, t2, S0, S1, ch, mj;
  for (i = 0; i < 16; i++, o += 4) w[i] = (m[o] << 24) | (m[o + 1] << 16) | (m[o + 2] << 8) | m[o + 3];
  for (; i < 64; i++) {
    x = w[i - 15]; y = w[i - 2];
    s0 = ((x >>> 7) | (x << 25)) ^ ((x >>> 18) | (x << 14)) ^ (x >>> 3);
    s1 = ((y >>> 17) | (y << 15)) ^ ((y >>> 19) | (y << 13)) ^ (y >>> 10);
    w[i] = (w[i - 16] + s0 + w[i - 7] + s1) | 0;
  }
  var a = h[0], b = h[1], c = h[2], d = h[3], e = h[4], f = h[5], g = h[6], hh = h[7];
  for (i = 0; i < 64; i++) {
    S1 = ((e >>> 6) | (e << 26)) ^ ((e >>> 11) | (e << 21)) ^ ((e >>> 25) | (e << 7));
    ch = (e & f) ^ (~e & g);
    t1 = (hh + S1 + ch + K[i] + w[i]) | 0;
    S0 = ((a >>> 2) | (a << 30)) ^ ((a >>> 13) | (a << 19)) ^ ((a >>> 22) | (a << 10));
    mj = (a & b) ^ (a & c) ^ (b & c);
    t2 = (S0 + mj) | 0;
    hh = g; g = f; f = e; e = (d + t1) | 0; d = c; c = b; b = a; a = (t1 + t2) | 0;
  }
  h[0] += a; h[1] += b; h[2] += c; h[3] += d; h[4] += e; h[5] += f; h[6] += g; h[7] += hh;
};
Sha256.prototype.update = function (d) {
  var i = 0, n = d.length;
  this.len += n;
  if (this.bl) {
    while (i < n && this.bl < 64) this.b[this.bl++] = d[i++];
    if (this.bl < 64) return this;
    this.blk(this.b, 0); this.bl = 0;
  }
  while (i + 64 <= n) { this.blk(d, i); i += 64; }
  while (i < n) this.b[this.bl++] = d[i++];
  return this;
};
Sha256.prototype.digest = function () {
  var bits = this.len * 8, hi = Math.floor(bits / 4294967296), lo = bits >>> 0;
  var pad = new Uint8Array((this.bl < 56 ? 64 : 128) - this.bl), L = pad.length, i, out = new Uint8Array(32);
  pad[0] = 0x80;
  pad[L - 8] = hi >>> 24; pad[L - 7] = hi >>> 16; pad[L - 6] = hi >>> 8; pad[L - 5] = hi;
  pad[L - 4] = lo >>> 24; pad[L - 3] = lo >>> 16; pad[L - 2] = lo >>> 8; pad[L - 1] = lo;
  this.update(pad);
  for (i = 0; i < 8; i++) { out[i * 4] = this.h[i] >>> 24; out[i * 4 + 1] = this.h[i] >>> 16; out[i * 4 + 2] = this.h[i] >>> 8; out[i * 4 + 3] = this.h[i]; }
  return out;
};
function sha256(d) { return new Sha256().update(d).digest(); }
function hmac(key, msg) {
  var ip = new Uint8Array(64), op = new Uint8Array(64), i;
  if (key.length > 64) key = sha256(key);
  for (i = 0; i < 64; i++) { ip[i] = (key[i] || 0) ^ 0x36; op[i] = (key[i] || 0) ^ 0x5c; }
  var inner = new Sha256().update(ip).update(msg).digest();
  return new Sha256().update(op).update(inner).digest();
}

/* ---------- ChaCha20 (RFC 8439) ----------
   Hiz icin yerel degiskenlerle acilmis tur; tam 64 baytlik bloklar (hizali veri, little-endian) 32 bit kelimeyle XOR'lanir. */
function le32(u, o) { return (u[o] | (u[o + 1] << 8) | (u[o + 2] << 16) | (u[o + 3] << 24)) >>> 0; }
var LE = new Uint8Array(new Uint32Array([1]).buffer)[0] === 1;
function chachaXor(key, nonce, counter, data) {
  var n = data.length, out = new Uint8Array(n), ks = new Uint32Array(16), pos, r, t, i, k, w, idx;
  var j0 = 0x61707865, j1 = 0x3320646e, j2 = 0x79622d32, j3 = 0x6b206574;
  var j4 = le32(key, 0) | 0, j5 = le32(key, 4) | 0, j6 = le32(key, 8) | 0, j7 = le32(key, 12) | 0;
  var j8 = le32(key, 16) | 0, j9 = le32(key, 20) | 0, j10 = le32(key, 24) | 0, j11 = le32(key, 28) | 0;
  var j12 = counter | 0, j13 = le32(nonce, 0) | 0, j14 = le32(nonce, 4) | 0, j15 = le32(nonce, 8) | 0;
  var fast = LE && data instanceof Uint8Array && (data.byteOffset & 3) === 0;
  var dw = fast ? new Uint32Array(data.buffer, data.byteOffset, n >> 2) : null, ow = fast ? new Uint32Array(out.buffer, 0, n >> 2) : null;
  var x0, x1, x2, x3, x4, x5, x6, x7, x8, x9, x10, x11, x12, x13, x14, x15;
  for (pos = 0; pos < n; pos += 64) {
    x0 = j0; x1 = j1; x2 = j2; x3 = j3; x4 = j4; x5 = j5; x6 = j6; x7 = j7;
    x8 = j8; x9 = j9; x10 = j10; x11 = j11; x12 = j12; x13 = j13; x14 = j14; x15 = j15;
    for (r = 0; r < 10; r++) {
      x0 = (x0 + x4) | 0; t = x12 ^ x0; x12 = (t << 16) | (t >>> 16);
      x8 = (x8 + x12) | 0; t = x4 ^ x8; x4 = (t << 12) | (t >>> 20);
      x0 = (x0 + x4) | 0; t = x12 ^ x0; x12 = (t << 8) | (t >>> 24);
      x8 = (x8 + x12) | 0; t = x4 ^ x8; x4 = (t << 7) | (t >>> 25);
      x1 = (x1 + x5) | 0; t = x13 ^ x1; x13 = (t << 16) | (t >>> 16);
      x9 = (x9 + x13) | 0; t = x5 ^ x9; x5 = (t << 12) | (t >>> 20);
      x1 = (x1 + x5) | 0; t = x13 ^ x1; x13 = (t << 8) | (t >>> 24);
      x9 = (x9 + x13) | 0; t = x5 ^ x9; x5 = (t << 7) | (t >>> 25);
      x2 = (x2 + x6) | 0; t = x14 ^ x2; x14 = (t << 16) | (t >>> 16);
      x10 = (x10 + x14) | 0; t = x6 ^ x10; x6 = (t << 12) | (t >>> 20);
      x2 = (x2 + x6) | 0; t = x14 ^ x2; x14 = (t << 8) | (t >>> 24);
      x10 = (x10 + x14) | 0; t = x6 ^ x10; x6 = (t << 7) | (t >>> 25);
      x3 = (x3 + x7) | 0; t = x15 ^ x3; x15 = (t << 16) | (t >>> 16);
      x11 = (x11 + x15) | 0; t = x7 ^ x11; x7 = (t << 12) | (t >>> 20);
      x3 = (x3 + x7) | 0; t = x15 ^ x3; x15 = (t << 8) | (t >>> 24);
      x11 = (x11 + x15) | 0; t = x7 ^ x11; x7 = (t << 7) | (t >>> 25);
      x0 = (x0 + x5) | 0; t = x15 ^ x0; x15 = (t << 16) | (t >>> 16);
      x10 = (x10 + x15) | 0; t = x5 ^ x10; x5 = (t << 12) | (t >>> 20);
      x0 = (x0 + x5) | 0; t = x15 ^ x0; x15 = (t << 8) | (t >>> 24);
      x10 = (x10 + x15) | 0; t = x5 ^ x10; x5 = (t << 7) | (t >>> 25);
      x1 = (x1 + x6) | 0; t = x12 ^ x1; x12 = (t << 16) | (t >>> 16);
      x11 = (x11 + x12) | 0; t = x6 ^ x11; x6 = (t << 12) | (t >>> 20);
      x1 = (x1 + x6) | 0; t = x12 ^ x1; x12 = (t << 8) | (t >>> 24);
      x11 = (x11 + x12) | 0; t = x6 ^ x11; x6 = (t << 7) | (t >>> 25);
      x2 = (x2 + x7) | 0; t = x13 ^ x2; x13 = (t << 16) | (t >>> 16);
      x8 = (x8 + x13) | 0; t = x7 ^ x8; x7 = (t << 12) | (t >>> 20);
      x2 = (x2 + x7) | 0; t = x13 ^ x2; x13 = (t << 8) | (t >>> 24);
      x8 = (x8 + x13) | 0; t = x7 ^ x8; x7 = (t << 7) | (t >>> 25);
      x3 = (x3 + x4) | 0; t = x14 ^ x3; x14 = (t << 16) | (t >>> 16);
      x9 = (x9 + x14) | 0; t = x4 ^ x9; x4 = (t << 12) | (t >>> 20);
      x3 = (x3 + x4) | 0; t = x14 ^ x3; x14 = (t << 8) | (t >>> 24);
      x9 = (x9 + x14) | 0; t = x4 ^ x9; x4 = (t << 7) | (t >>> 25);
    }
    x0 = (x0 + j0) | 0; x1 = (x1 + j1) | 0; x2 = (x2 + j2) | 0; x3 = (x3 + j3) | 0;
    x4 = (x4 + j4) | 0; x5 = (x5 + j5) | 0; x6 = (x6 + j6) | 0; x7 = (x7 + j7) | 0;
    x8 = (x8 + j8) | 0; x9 = (x9 + j9) | 0; x10 = (x10 + j10) | 0; x11 = (x11 + j11) | 0;
    x12 = (x12 + j12) | 0; x13 = (x13 + j13) | 0; x14 = (x14 + j14) | 0; x15 = (x15 + j15) | 0;
    if (fast && pos + 64 <= n) {
      w = pos >> 2;
      ow[w] = dw[w] ^ x0; ow[w + 1] = dw[w + 1] ^ x1; ow[w + 2] = dw[w + 2] ^ x2; ow[w + 3] = dw[w + 3] ^ x3;
      ow[w + 4] = dw[w + 4] ^ x4; ow[w + 5] = dw[w + 5] ^ x5; ow[w + 6] = dw[w + 6] ^ x6; ow[w + 7] = dw[w + 7] ^ x7;
      ow[w + 8] = dw[w + 8] ^ x8; ow[w + 9] = dw[w + 9] ^ x9; ow[w + 10] = dw[w + 10] ^ x10; ow[w + 11] = dw[w + 11] ^ x11;
      ow[w + 12] = dw[w + 12] ^ x12; ow[w + 13] = dw[w + 13] ^ x13; ow[w + 14] = dw[w + 14] ^ x14; ow[w + 15] = dw[w + 15] ^ x15;
    } else {
      ks[0] = x0; ks[1] = x1; ks[2] = x2; ks[3] = x3; ks[4] = x4; ks[5] = x5; ks[6] = x6; ks[7] = x7;
      ks[8] = x8; ks[9] = x9; ks[10] = x10; ks[11] = x11; ks[12] = x12; ks[13] = x13; ks[14] = x14; ks[15] = x15;
      for (i = 0; i < 16; i++) {
        w = ks[i];
        for (k = 0; k < 4; k++) {
          idx = pos + i * 4 + k;
          if (idx < n) out[idx] = data[idx] ^ ((w >>> (8 * k)) & 255);
        }
      }
    }
    j12 = (j12 + 1) | 0;
  }
  return out;
}

/* ---------- Poly1305 (13 bit uzuvlar, 2^130-5) ---------- */
function limbs(t, out) {
  var i, bp, by, v;
  for (i = 0; i < 10; i++) {
    bp = 13 * i; by = bp >> 3;
    v = (t[by] | 0) | ((t[by + 1] | 0) << 8) | ((t[by + 2] | 0) << 16);
    out[i] = (v >>> (bp & 7)) & 0x1fff;
  }
}
function Poly(key) {
  var rb = new Uint8Array(17), i;
  for (i = 0; i < 16; i++) rb[i] = key[i];
  rb[3] &= 15; rb[7] &= 15; rb[11] &= 15; rb[15] &= 15; rb[4] &= 252; rb[8] &= 252; rb[12] &= 252;
  this.r = new Float64Array(10); this.h = new Float64Array(10);
  limbs(rb, this.r);
  this.s = key.subarray(16, 32);
  this.buf = new Uint8Array(16); this.bl = 0;
}
/* n bayt (16'nin kati) blok; hib = 1 tam blok (2^128 biti), 0 dolgulu son blok. Uzuvlar double: carpim toplamlari < 2^35, tam. */
Poly.prototype.blocks = function (m, o, n, hib) {
  var h = this.h, r = this.r, end = o + n, hb = hib ? 2048 : 0, c, t0, t1, t2, t3, t4, t5, t6, t7, d0, d1, d2, d3, d4, d5, d6, d7, d8, d9;
  var h0 = h[0], h1 = h[1], h2 = h[2], h3 = h[3], h4 = h[4], h5 = h[5], h6 = h[6], h7 = h[7], h8 = h[8], h9 = h[9];
  var r0 = r[0], r1 = r[1], r2 = r[2], r3 = r[3], r4 = r[4], r5 = r[5], r6 = r[6], r7 = r[7], r8 = r[8], r9 = r[9];
  var s1 = r1 * 5, s2 = r2 * 5, s3 = r3 * 5, s4 = r4 * 5, s5 = r5 * 5, s6 = r6 * 5, s7 = r7 * 5, s8 = r8 * 5, s9 = r9 * 5;
  for (; o < end; o += 16) {
    t0 = m[o] | (m[o + 1] << 8); t1 = m[o + 2] | (m[o + 3] << 8); t2 = m[o + 4] | (m[o + 5] << 8); t3 = m[o + 6] | (m[o + 7] << 8);
    t4 = m[o + 8] | (m[o + 9] << 8); t5 = m[o + 10] | (m[o + 11] << 8); t6 = m[o + 12] | (m[o + 13] << 8); t7 = m[o + 14] | (m[o + 15] << 8);
    h0 += t0 & 0x1fff; h1 += ((t0 >>> 13) | (t1 << 3)) & 0x1fff; h2 += ((t1 >>> 10) | (t2 << 6)) & 0x1fff;
    h3 += ((t2 >>> 7) | (t3 << 9)) & 0x1fff; h4 += ((t3 >>> 4) | (t4 << 12)) & 0x1fff; h5 += (t4 >>> 1) & 0x1fff;
    h6 += ((t4 >>> 14) | (t5 << 2)) & 0x1fff; h7 += ((t5 >>> 11) | (t6 << 5)) & 0x1fff; h8 += ((t6 >>> 8) | (t7 << 8)) & 0x1fff;
    h9 += (t7 >>> 5) | hb;
    d0 = h0 * r0 + h1 * s9 + h2 * s8 + h3 * s7 + h4 * s6 + h5 * s5 + h6 * s4 + h7 * s3 + h8 * s2 + h9 * s1;
    d1 = h0 * r1 + h1 * r0 + h2 * s9 + h3 * s8 + h4 * s7 + h5 * s6 + h6 * s5 + h7 * s4 + h8 * s3 + h9 * s2;
    d2 = h0 * r2 + h1 * r1 + h2 * r0 + h3 * s9 + h4 * s8 + h5 * s7 + h6 * s6 + h7 * s5 + h8 * s4 + h9 * s3;
    d3 = h0 * r3 + h1 * r2 + h2 * r1 + h3 * r0 + h4 * s9 + h5 * s8 + h6 * s7 + h7 * s6 + h8 * s5 + h9 * s4;
    d4 = h0 * r4 + h1 * r3 + h2 * r2 + h3 * r1 + h4 * r0 + h5 * s9 + h6 * s8 + h7 * s7 + h8 * s6 + h9 * s5;
    d5 = h0 * r5 + h1 * r4 + h2 * r3 + h3 * r2 + h4 * r1 + h5 * r0 + h6 * s9 + h7 * s8 + h8 * s7 + h9 * s6;
    d6 = h0 * r6 + h1 * r5 + h2 * r4 + h3 * r3 + h4 * r2 + h5 * r1 + h6 * r0 + h7 * s9 + h8 * s8 + h9 * s7;
    d7 = h0 * r7 + h1 * r6 + h2 * r5 + h3 * r4 + h4 * r3 + h5 * r2 + h6 * r1 + h7 * r0 + h8 * s9 + h9 * s8;
    d8 = h0 * r8 + h1 * r7 + h2 * r6 + h3 * r5 + h4 * r4 + h5 * r3 + h6 * r2 + h7 * r1 + h8 * r0 + h9 * s9;
    d9 = h0 * r9 + h1 * r8 + h2 * r7 + h3 * r6 + h4 * r5 + h5 * r4 + h6 * r3 + h7 * r2 + h8 * r1 + h9 * r0;
    c = Math.floor(d0 / 8192); h0 = d0 - c * 8192; d1 += c;
    c = Math.floor(d1 / 8192); h1 = d1 - c * 8192; d2 += c;
    c = Math.floor(d2 / 8192); h2 = d2 - c * 8192; d3 += c;
    c = Math.floor(d3 / 8192); h3 = d3 - c * 8192; d4 += c;
    c = Math.floor(d4 / 8192); h4 = d4 - c * 8192; d5 += c;
    c = Math.floor(d5 / 8192); h5 = d5 - c * 8192; d6 += c;
    c = Math.floor(d6 / 8192); h6 = d6 - c * 8192; d7 += c;
    c = Math.floor(d7 / 8192); h7 = d7 - c * 8192; d8 += c;
    c = Math.floor(d8 / 8192); h8 = d8 - c * 8192; d9 += c;
    c = Math.floor(d9 / 8192); h9 = d9 - c * 8192;
    h0 += c * 5; c = Math.floor(h0 / 8192); h0 -= c * 8192; h1 += c;
  }
  h[0] = h0; h[1] = h1; h[2] = h2; h[3] = h3; h[4] = h4; h[5] = h5; h[6] = h6; h[7] = h7; h[8] = h8; h[9] = h9;
};
Poly.prototype.update = function (m) {
  var i = 0, n = m.length, k;
  if (this.bl) {
    while (i < n && this.bl < 16) this.buf[this.bl++] = m[i++];
    if (this.bl < 16) return;
    this.blocks(this.buf, 0, 16, 1); this.bl = 0;
  }
  k = (n - i) & ~15;
  if (k) { this.blocks(m, i, k, 1); i += k; }
  while (i < n) this.buf[this.bl++] = m[i++];
};
Poly.prototype.pad = function () { if (this.bl) this.update(new Uint8Array(16 - this.bl)); };
Poly.prototype.finish = function () {
  var h = this.h, g = new Float64Array(10), i, c, v, p, out = new Uint8Array(16), acc, ab, idx, t;
  if (this.bl) {
    t = new Uint8Array(16);
    for (i = 0; i < this.bl; i++) t[i] = this.buf[i];
    t[this.bl] = 1;
    this.blocks(t, 0, 16, 0);
  }
  for (p = 0; p < 3; p++) {
    c = 0;
    for (i = 0; i < 10; i++) { v = h[i] + c; c = Math.floor(v / 8192); h[i] = v - c * 8192; }
    h[0] += c * 5;
  }
  c = 0;
  for (i = 0; i < 10; i++) { v = h[i] + c; c = Math.floor(v / 8192); h[i] = v - c * 8192; }
  c = 5;
  for (i = 0; i < 10; i++) { v = h[i] + c; c = Math.floor(v / 8192); g[i] = v - c * 8192; }
  if (c) for (i = 0; i < 10; i++) h[i] = g[i];
  acc = 0; ab = 0; idx = 0;
  for (i = 0; i < 10; i++) {
    acc |= h[i] << ab; ab += 13;
    while (ab >= 8 && idx < 16) { out[idx++] = acc & 255; acc >>>= 8; ab -= 8; }
  }
  c = 0;
  for (i = 0; i < 16; i++) { v = out[i] + this.s[i] + c; out[i] = v & 255; c = v >> 8; }
  return out;
};
function le64(u, o, n) {
  var lo = n >>> 0, hi = Math.floor(n / 4294967296), i;
  for (i = 0; i < 4; i++) { u[o + i] = (lo >>> (8 * i)) & 255; u[o + 4 + i] = (hi >>> (8 * i)) & 255; }
}
function aeadTag(otk, aad, ct) {
  var p = new Poly(otk), l = new Uint8Array(16);
  p.update(aad); p.pad(); p.update(ct); p.pad();
  le64(l, 0, aad.length); le64(l, 8, ct.length);
  p.update(l);
  return p.finish();
}
function seal(key, nonce, aad, pt) {
  var otk = chachaXor(key, nonce, 0, new Uint8Array(32)), ct = chachaXor(key, nonce, 1, pt), tag = aeadTag(otk, aad, ct);
  var o = new Uint8Array(ct.length + 16);
  o.set(ct); o.set(tag, ct.length);
  return o;
}
function open(key, nonce, aad, box) {
  if (box.length < 16) return null;
  var n = box.length - 16, ct = box.subarray(0, n), otk = chachaXor(key, nonce, 0, new Uint8Array(32));
  var tag = aeadTag(otk, aad, ct), diff = 0, i;
  for (i = 0; i < 16; i++) diff |= tag[i] ^ box[n + i];
  if (diff) return null;
  return chachaXor(key, nonce, 1, ct);
}

/* ---------- Nabiz tarayici protokolu (docs/protokol.md bolum 14) ---------- */
function keys(master) {
  return { enc: hmac(master, utf8("nabiz/tarayici/v1/sifre")), mac: hmac(master, utf8("nabiz/tarayici/v1/imza")) };
}

/* ---------- X25519 (RFC 7748, BigInt Montgomery merdiveni) ----------
   BigInt degerleri BigInt(...) ile uretilir (literal yok): eski tarayicida betik yine ayristirilir, yalniz bu islev hata verir. */
var FE = null;
function fe() {
  if (!FE) FE = { p: (BigInt(1) << BigInt(255)) - BigInt(19), a24: BigInt(121665), z: BigInt(0), o: BigInt(1) };
  return FE;
}
function fmod(a, p) { a %= p; return a < BigInt(0) ? a + p : a; }
function powmod(b, e, p, F) {
  var r = F.o; b = fmod(b, p);
  while (e > F.z) { if (e & F.o) r = (r * b) % p; b = (b * b) % p; e >>= F.o; }
  return r;
}
function leToBig(u) { var r = BigInt(0), i; for (i = u.length - 1; i >= 0; i--) r = (r << BigInt(8)) | BigInt(u[i]); return r; }
function bigToLe(v, n) {
  var o = new Uint8Array(n), i, m = BigInt(255), e = BigInt(8);
  for (i = 0; i < n; i++) { o[i] = Number(v & m); v >>= e; }
  return o;
}
function x25519(k, u) {
  var F = fe(), p = F.p, kk = new Uint8Array(k), uu = new Uint8Array(u);
  kk[0] &= 248; kk[31] &= 127; kk[31] |= 64; uu[31] &= 127;
  var kn = leToBig(kk), x1 = fmod(leToBig(uu), p), x2 = F.o, z2 = F.z, x3 = x1, z3 = F.o, swap = F.z;
  var t, kt, tmp, A, AA, B, BB, E, C, D, DA, CB;
  for (t = 254; t >= 0; t--) {
    kt = (kn >> BigInt(t)) & F.o;
    if ((swap ^ kt) !== F.z) { tmp = x2; x2 = x3; x3 = tmp; tmp = z2; z2 = z3; z3 = tmp; }
    swap = kt;
    A = x2 + z2; AA = (A * A) % p; B = fmod(x2 - z2, p); BB = (B * B) % p; E = fmod(AA - BB, p);
    C = x3 + z3; D = fmod(x3 - z3, p); DA = (D * A) % p; CB = (C * B) % p;
    tmp = DA + CB; x3 = (tmp * tmp) % p;
    tmp = fmod(DA - CB, p); z3 = (x1 * ((tmp * tmp) % p)) % p;
    x2 = (AA * BB) % p; z2 = (E * (AA + F.a24 * E)) % p;
  }
  if (swap !== F.z) { tmp = x2; x2 = x3; x3 = tmp; tmp = z2; z2 = z3; z3 = tmp; }
  return bigToLe(fmod(x2 * powmod(z2, p - BigInt(2), p, F), p), 32);
}
function keyPair(priv) {
  if (!priv) { priv = new Uint8Array(32); (self.crypto || window.crypto).getRandomValues(priv); }
  var base = new Uint8Array(32); base[0] = 9;
  return { priv: priv, pub: x25519(priv, base) };
}
/* HKDF-SHA256 (RFC 5869) */
function hkdf(ikm, salt, info, len) {
  var prk = hmac(salt, ikm), out = new Uint8Array(len), prev = new Uint8Array(0), pos = 0, c = 1, m, i;
  while (pos < len) {
    m = new Uint8Array(prev.length + info.length + 1);
    m.set(prev); m.set(info, prev.length); m[m.length - 1] = c++;
    prev = hmac(prk, m);
    for (i = 0; i < prev.length && pos < len; i++) out[pos++] = prev[i];
  }
  return out;
}
/* Tarayici basina anahtar: HKDF(ikm = X25519 ortak sir, salt = QR anahtari, info = "nabiz/tarayici/v1|" + cid, L = 64). */
function tkeys(shared, master, cid) {
  var o = hkdf(shared, master, utf8("nabiz/tarayici/v1|" + cid), 64);
  return { enc: o.subarray(0, 32), mac: o.subarray(32, 64) };
}
var B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";
function toB64u(u) {
  var s = "", i, v;
  for (i = 0; i < u.length; i += 3) {
    v = (u[i] << 16) | ((u[i + 1] || 0) << 8) | (u[i + 2] || 0);
    s += B64[(v >> 18) & 63] + B64[(v >> 12) & 63];
    if (i + 1 < u.length) s += B64[(v >> 6) & 63];
    if (i + 2 < u.length) s += B64[v & 63];
  }
  return s;
}
function fromB64u(s) {
  var o = [], acc = 0, bits = 0, i, v;
  for (i = 0; i < s.length; i++) {
    v = B64.indexOf(s[i]); if (v < 0) continue;
    acc = (acc << 6) | v; bits += 6;
    if (bits >= 8) { bits -= 8; o.push((acc >> bits) & 255); acc &= (1 << bits) - 1; }
  }
  return new Uint8Array(o);
}
function be32(o, off, v) { o[off] = v >>> 24; o[off + 1] = v >>> 16; o[off + 2] = v >>> 8; o[off + 3] = v; }
function chunkNonce(dir, f, n) {
  var o = new Uint8Array(12);
  be32(o, 4, (((dir & 1) << 31) | (f & 0x7fffffff)) >>> 0);
  be32(o, 8, n >>> 0);
  return o;
}
function chunkAad(dir, f, n) { return utf8("c|" + (dir ? "d" : "u") + "|" + f + "|" + n); }
function sealChunk(encKey, dir, f, n, pt) { return seal(encKey, chunkNonce(dir, f, n), chunkAad(dir, f, n), pt); }
function openChunk(encKey, dir, f, n, box) { return open(encKey, chunkNonce(dir, f, n), chunkAad(dir, f, n), box); }
function sign(macKey, method, target, cid, counter) { return toHex(hmac(macKey, utf8(method + "|" + target + "|" + cid + "|" + counter))); }
function sealJson(encKey, aad, plain, nonce) {
  if (!nonce) { nonce = new Uint8Array(12); (self.crypto || window.crypto).getRandomValues(nonce); }
  var box = seal(encKey, nonce, utf8(aad), plain), o = new Uint8Array(12 + box.length);
  o.set(nonce); o.set(box, 12);
  return o;
}
function openJson(encKey, aad, data) {
  if (data.length < 28) return null;
  return open(encKey, data.subarray(0, 12), utf8(aad), data.subarray(12));
}
return {
  utf8: utf8, fromUtf8: fromUtf8, toHex: toHex, fromHex: fromHex, Sha256: Sha256, sha256: sha256, hmac: hmac,
  chachaXor: chachaXor, seal: seal, open: open, keys: keys, chunkNonce: chunkNonce, chunkAad: chunkAad,
  sealChunk: sealChunk, openChunk: openChunk, sign: sign, x25519: x25519, keyPair: keyPair, hkdf: hkdf, tkeys: tkeys,
  toB64u: toB64u, fromB64u: fromB64u, sealJson: sealJson, openJson: openJson
};
})();
if (typeof module !== "undefined" && module.exports) module.exports = NabizCrypto;
"""#
}
