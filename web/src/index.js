// Nabiz bulut oda: statik sayfa + Durable Object rolesi. Icerik uctan uca sifrelidir; burasi yalniz bayt aktarir,
// hicbir mesaji saklamaz. Depolamada yalniz SHA-256(hostToken) ve son misafir no tutulur. docs/protokol.md bolum 16.
import { DurableObject } from "cloudflare:workers";
import {
  HEPSI, MAKS_MESAJ, MAKS_MISAFIR, BOS_SURE_MS,
  odaIdGecerli, hostTokenCoz, kovaYeni, kovaTuket, katilimIzin, yolCoz, misafirCercevesi, hostCercevesiCoz, kontrol, sonrakiNo, sha256Hex,
} from "./cerceve.js";

export default {
  async fetch(req, env) {
    const url = new URL(req.url);
    if (url.pathname.startsWith("/ws/")) {
      const oda = yolCoz(url.pathname);
      if (!odaIdGecerli(oda)) return new Response("gecersiz oda", { status: 400 });
      const r = url.searchParams.get("r");
      if (r !== "h" && r !== "g") return new Response("gecersiz rol", { status: 400 });
      if (r === "h" && !hostTokenCoz(req.headers.get("Sec-WebSocket-Protocol"), url.searchParams.get("t")).token) {
        return new Response("gecersiz token", { status: 400 });
      }
      if ((req.headers.get("Upgrade") || "").toLowerCase() !== "websocket") {
        return new Response("websocket gerekli", { status: 426 });
      }
      // Oda acmadan once IP basina sinir: kimliksiz oda / kota suistimalini keser (wrangler.toml [[ratelimits]]).
      if (env.WS_SINIR) {
        const ip = req.headers.get("CF-Connecting-IP") || "bilinmiyor";
        const { success } = await env.WS_SINIR.limit({ key: ip });
        if (!success) return new Response("cok sik baglanti", { status: 429, headers: { "Retry-After": "60" } });
      }
      const stub = env.ODA.get(env.ODA.idFromName(oda));
      return stub.fetch(req);
    }
    return env.ASSETS.fetch(req);
  },
};

export class Oda extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env);
    // Uygulama uyumadan canli tutma: "ping" metnine calisma zamani "pong" der (DO uyanmaz).
    this.ctx.setWebSocketAutoResponse(new WebSocketRequestResponsePair("ping", "pong"));
    this.kovalar = new Map();   // misafir no -> token bucket (bellekte; uyku sifirlar)
    this.katilimlar = [];       // son dakikadaki misafir katilim zamanlari
  }

  async fetch(req) {
    const url = new URL(req.url);
    const r = url.searchParams.get("r");
    if (r === "h") return this.hostKatil(hostTokenCoz(req.headers.get("Sec-WebSocket-Protocol"), url.searchParams.get("t")));
    return this.misafirKatil();
  }

  async hostKatil({ token, protokol }) {
    const hash = await sha256Hex(token);
    const kayitli = await this.ctx.storage.get("host");
    if (kayitli && kayitli !== hash) return new Response("yasak", { status: 403 });
    if (!kayitli) await this.ctx.storage.put("host", hash);
    const gen = ((await this.ctx.storage.get("hostGen")) || 0) + 1;
    await this.ctx.storage.put("hostGen", gen);
    for (const eski of this.ctx.getWebSockets("h")) {
      try { eski.close(4000, "yeni host"); } catch (e) { /* zaten kapali */ }
    }
    const pair = new WebSocketPair();
    const [istemci, sunucu] = [pair[0], pair[1]];
    this.ctx.acceptWebSocket(sunucu, ["h"]);
    sunucu.serializeAttachment({ r: "h", gen });
    for (const g of this.ctx.getWebSockets("g")) {
      const a = g.deserializeAttachment() || {};
      try { sunucu.send(kontrol("katildi", a.no)); } catch (e) { /* yok say */ }
      try { g.send(kontrol("host-var")); } catch (e) { /* yok say */ }
    }
    await this.alarmKur();
    // Belirtec baslikla geldiyse ayni alt protokol secilir (istemci baska degeri kabul etmez).
    const headers = protokol ? { "Sec-WebSocket-Protocol": protokol } : undefined;
    return new Response(null, { status: 101, webSocket: istemci, headers });
  }

  async misafirKatil() {
    if (this.ctx.getWebSockets("g").length >= MAKS_MISAFIR) return new Response("oda dolu", { status: 429 });
    if (!katilimIzin(this.katilimlar, Date.now())) return new Response("cok sik katilim", { status: 429 });
    const son = Number(await this.ctx.storage.get("son")) || 0;
    const no = sonrakiNo(son);
    // 32-bit sarma: aktif no ile cakisma riski; oda kapatilir.
    if (son + 1 >= HEPSI || this.ctx.getWebSockets("g:" + no).length > 0) {
      for (const w of this.ctx.getWebSockets()) { try { w.close(1013, "oda doldu"); } catch (e) { /* yok say */ } }
      return new Response("oda kapandi", { status: 503 });
    }
    await this.ctx.storage.put("son", no);
    const pair = new WebSocketPair();
    const [istemci, sunucu] = [pair[0], pair[1]];
    this.ctx.acceptWebSocket(sunucu, ["g", "g:" + no]);
    sunucu.serializeAttachment({ r: "g", no });
    const host = this.host();
    sunucu.send(kontrol("katildi", no));
    sunucu.send(kontrol(host ? "host-var" : "host-yok"));
    if (host) { try { host.send(kontrol("katildi", no)); } catch (e) { /* yok say */ } }
    await this.alarmKur();
    return new Response(null, { status: 101, webSocket: istemci });
  }

  /** Gecerli host: en buyuk nesil numarali acik host soketi (`haric` disinda). */
  host(haric) {
    let en = null, enGen = -1;
    for (const ws of this.ctx.getWebSockets("h")) {
      if (ws === haric) continue;
      const a = ws.deserializeAttachment() || {};
      if ((a.gen || 0) > enGen) { en = ws; enGen = a.gen || 0; }
    }
    return en;
  }

  async webSocketMessage(ws, mesaj) {
    if (typeof mesaj === "string") return; // metin yalniz kontrol; "ping" otomatik yanitlanir
    if (mesaj.byteLength > MAKS_MESAJ) { try { ws.close(1009, "mesaj buyuk"); } catch (e) { /* yok say */ } return; }
    const a = ws.deserializeAttachment() || {};
    if (a.r === "g") {
      let kova = this.kovalar.get(a.no);
      if (!kova) { kova = kovaYeni(Date.now()); this.kovalar.set(a.no, kova); }
      if (!kovaTuket(kova, mesaj.byteLength, Date.now())) { try { ws.close(1008, "cok hizli"); } catch (e) { /* yok say */ } return; }
      const h = this.host();
      if (!h) { try { ws.send(kontrol("host-yok")); } catch (e) { /* yok say */ } return; }
      try { h.send(misafirCercevesi(a.no, mesaj)); } catch (e) { /* yok say */ }
      return;
    }
    if (a.r === "h") {
      if (this.host() !== ws) return; // eski host
      const c = hostCercevesiCoz(mesaj);
      if (!c) return;
      const hedefler = c.hedef === HEPSI ? this.ctx.getWebSockets("g") : this.ctx.getWebSockets("g:" + c.hedef);
      for (const g of hedefler) { try { g.send(c.yuk); } catch (e) { /* yok say */ } }
    }
  }

  async webSocketClose(ws, kod) {
    try { ws.close(kod >= 1000 && kod < 5000 && kod !== 1005 && kod !== 1006 ? kod : 1000, "kapandi"); } catch (e) { /* yok say */ }
    await this.ayrildi(ws);
  }

  async webSocketError(ws) {
    await this.ayrildi(ws);
  }

  async ayrildi(ws) {
    const a = ws.deserializeAttachment() || {};
    if (a.r === "g") {
      const h = this.host();
      if (h) { try { h.send(kontrol("ayrildi", a.no)); } catch (e) { /* yok say */ } }
    } else if (a.r === "h") {
      const yeni = this.host(ws);
      if (!yeni || ((yeni.deserializeAttachment() || {}).gen || 0) < (a.gen || 0)) {
        for (const g of this.ctx.getWebSockets("g")) { try { g.send(kontrol("host-yok")); } catch (e) { /* yok say */ } }
      }
    }
    await this.alarmKur();
  }

  async alarmKur() {
    await this.ctx.storage.setAlarm(Date.now() + BOS_SURE_MS);
  }

  /** 30 dk bos kalan oda silinir; birisi bagliysa alarm ertelenir. */
  async alarm() {
    if (this.ctx.getWebSockets().length > 0) { await this.alarmKur(); return; }
    await this.ctx.storage.deleteAlarm();
    await this.ctx.storage.deleteAll();
  }
}
