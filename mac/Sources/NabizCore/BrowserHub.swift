import Foundation
import CryptoKit
import os

// Tarayicidan aktar: oturum, tarayici izinleri, teklifler, yukleme / indirme uclari. Ag yok (HTTP katmani
// uygulama hedefinde); `handle` tek bir seri kuyruktan cagrilir (kendi kilidi yok, yalniz `expiresAt` kilitlidir).
// Belirtim: docs/protokol.md bolum 14.

public struct BrowserRequest: Sendable {
    public var head: HTTPRequestHead
    public var body: Data
    public var host: String?
    public init(head: HTTPRequestHead, body: Data, host: String?) { self.head = head; self.body = body; self.host = host }
}

public struct BrowserReply: Sendable {
    public var status: Int
    public var contentType: String
    public var body: Data
    public init(status: Int, contentType: String = "application/octet-stream", body: Data = Data()) {
        self.status = status; self.contentType = contentType; self.body = body
    }
}

public enum BrowserEvent: Sendable {
    /// Yeni tarayici ilk dogrulanmis istegini yapti: Mac'te "Bu tarayiciya izin ver?".
    case clientNew(cid: String, name: String, glyph: String, host: String?)
    /// Tarayici dosya teklif etti. `auto` ise hub kendisi kabul etti.
    case offer(aid: String, cid: String, files: [AktarDosya], auto: Bool)
    case progress(aid: String, bytes: Int64)
    case fileDone(aid: String, fid: Int, url: URL)
    case offerDone(aid: String, failed: Int)
    /// Mac'ten tarayiciya: parca sunuldu.
    case sendProgress(cid: String, fid: Int, bytes: Int64)
    case sendDone(cid: String, fid: Int)
    /// Bulut oda (bolum 16): misafir ayrildi / izinli misafir geri geldi / aktarim yarida kaldi
    /// (`id` = aid ya da "send-<cid>-<fid>").
    case clientGone(cid: String)
    case clientBack(cid: String, name: String, glyph: String)
    case aborted(id: String, reason: String)
    case ended
}

public final class BrowserHub: @unchecked Sendable {
    public static let maxBody = BrowserCrypto.chunkSize + 4096
    public static let maxClients = 8
    public static let maxFilesPerOffer = 500
    /// Sira disi gelen yukleme parcalari icin toplam bellek tavani (tum tarayicilar).
    public static let maxReorderBytes = 32 * 1024 * 1024

    public enum ClientState: Sendable { case pending, allowed, denied }

    private struct Client {
        var ua: String?
        var host: String?
        var state: ClientState = .pending
        var replay = BrowserReplayGuard()           // tarayici anahtariyla gelen istekler
        var helloReplay = BrowserReplayGuard()      // QR anahtariyla gelen /api/merhaba istekleri
        var keys: BrowserKeys                       // yalniz bu tarayiciya ozel (X25519 + HKDF)
        var clientPub: Data
        var macPub: Data
        var outbox: [(fid: Int, ad: String, tur: String, degisme: Int64?, source: BrowserSource)] = []
    }

    private enum OfferState { case bekliyor, kabul, red, yerYok, iptal }

    private struct Offer {
        var cid: String
        var files: [AktarDosya]
        var state: OfferState = .bekliyor
        var fids: [Int] = []          // kabulden sonra: dosya sirasina gore fid
        var bytes: Int64 = 0
        var finishedBytes: Int64 = 0
        var done = 0
        var failed = 0
        var finished = false
    }

    private let sid: String
    private let master: Data
    private let qrKeys: BrowserKeys
    private let macName: String
    private let ttl: TimeInterval
    private let now: @Sendable () -> Date
    private let destination: @Sendable () -> URL
    private let autoAccept: @Sendable () -> Bool
    private let hasSpace: @Sendable (Int64, URL) -> Bool
    private let onEvent: @Sendable (BrowserEvent) -> Void
    private let expiry: OSAllocatedUnfairLock<Date>

    private var clients: [String: Client] = [:]
    private var offers: [String: Offer] = [:]
    private var uploads: [Int: (aid: String, cid: String, index: Int, up: BrowserUpload)] = [:]
    private var nextFid = 0
    private var closed = false

    /// Son yetkili istekten itibaren gecerlilik sonu (herhangi bir is parcacigindan okunabilir).
    public var expiresAt: Date { expiry.withLock { $0 } }

    public init(master: Data, sessionID: String, macName: String, ttl: TimeInterval = 900,
                now: @escaping @Sendable () -> Date = { Date() },
                destination: @escaping @Sendable () -> URL,
                autoAccept: @escaping @Sendable () -> Bool,
                hasSpace: @escaping @Sendable (Int64, URL) -> Bool = { _, _ in true },
                onEvent: @escaping @Sendable (BrowserEvent) -> Void) {
        sid = sessionID; self.master = master; qrKeys = BrowserKeys(master: master); self.macName = macName; self.ttl = ttl; self.now = now
        self.destination = destination; self.autoAccept = autoAccept; self.hasSpace = hasSpace; self.onEvent = onEvent
        expiry = OSAllocatedUnfairLock(initialState: now().addingTimeInterval(ttl))
    }

    // MARK: Mac tarafi eylemleri (ayni seri kuyruktan)

    public func allow(cid: String, _ ok: Bool) {
        guard var c = clients[cid], c.state == .pending || c.state == .allowed else { return }
        c.state = ok ? .allowed : .denied
        clients[cid] = c
    }

    /// "Unut": tarayicinin izni, anahtari ve acik aktarimlari silinir; ayni tarayici tekrar gelirse yeniden izin istenir.
    public func forget(cid: String) {
        guard clients[cid] != nil else { return }
        for (fid, u) in uploads where u.cid == cid { u.up.kapat(sil: true); uploads[fid] = nil }
        for (aid, o) in offers where o.cid == cid { offers[aid] = nil }
        clients[cid] = nil
    }

    /// Teklifi kabul / red. Kabulde dosyalar icin fid atanir ve yukleme yazicilari acilir.
    public func decide(aid: String, accept: Bool) {
        guard var o = offers[aid], o.state == .bekliyor, !closed else { return }
        guard accept else { o.state = .red; offers[aid] = o; return }
        let total = o.files.reduce(Int64(0)) { $0 &+ max(0, $1.boyut) }
        let dir = destination()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard hasSpace(total, dir) else { o.state = .yerYok; offers[aid] = o; return }
        for (i, f) in o.files.enumerated() {
            let fid = nextFid; nextFid += 1
            guard let ck = clients[o.cid]?.keys, let up = try? BrowserUpload(fid: UInt32(fid), aid: aid, ad: f.ad, boyut: f.boyut, degisme: f.degisme,
                                                                              klasor: dir, encKey: ck.enc) else {
                for id in o.fids { uploads[id]?.up.kapat(sil: true); uploads[id] = nil }
                o.fids = []; o.state = .red; offers[aid] = o
                return
            }
            o.fids.append(fid)
            uploads[fid] = (aid, o.cid, i, up)
        }
        o.state = .kabul
        offers[aid] = o
    }

    /// Mac'ten tarayiciya dosya sun; atanan fid'ler dosya sirasiyla doner.
    @discardableResult
    public func publish(cid: String, files: [(url: URL, ad: String, tur: String, boyut: UInt64, degisme: Int64?)]) -> [Int] {
        guard var c = clients[cid], c.state == .allowed else { return [] }
        var ids: [Int] = []
        for f in files {
            let fid = nextFid; nextFid += 1
            c.outbox.append((fid, f.ad, f.tur, f.degisme, BrowserSource(url: f.url, boyut: f.boyut)))
            ids.append(fid)
        }
        clients[cid] = c
        return ids
    }

    public func state(of cid: String) -> ClientState? { clients[cid]?.state }

    /// Oturum bitti: yarim yuklemeler silinir.
    public func close() {
        guard !closed else { return }
        closed = true
        for (_, u) in uploads { u.up.kapat(sil: true) }
        uploads = [:]
        expiry.withLock { $0 = .distantPast }
        onEvent(.ended)
    }

    // MARK: HTTP

    public func handle(_ req: BrowserRequest) -> BrowserReply {
        let h = req.head
        if h.path == "/" {
            guard h.method == "GET" || h.method == "HEAD" else { return BrowserReply(status: 405) }
            return BrowserReply(status: 200, contentType: "text/html; charset=utf-8", body: Data(BrowserPage.html(macName: macName).utf8))
        }
        guard h.path.hasPrefix("/api/") else { return BrowserReply(status: 404) }
        guard !closed, now() < expiresAt, h.header("x-nabiz-oturum") == sid,
              let cid = h.header("x-nabiz-tarayici"), (1...64).contains(cid.count), cid.allSatisfy({ $0.isLetter || $0.isNumber }),
              let ctr = h.header("x-nabiz-sayac").flatMap({ UInt64($0) }),
              let sig = h.header("x-nabiz-imza")
        else { return BrowserReply(status: 401) }

        // El sikisma: QR anahtari yalniz bu uc icin gecerlidir; diger tum uclar tarayiciya ozel anahtarla imzalanir.
        if h.path == "/api/merhaba" {
            guard h.method == "POST",
                  BrowserAuth.verify(mac: qrKeys.mac, method: h.method, target: h.target, cid: cid, counter: ctr, signature: sig)
            else { return BrowserReply(status: 401) }
            return merhaba(Ctx(cid: cid, counter: ctr, req: req, keys: qrKeys), ua: h.header("user-agent"), host: req.host)
        }

        guard var c = clients[cid],
              BrowserAuth.verify(mac: c.keys.mac, method: h.method, target: h.target, cid: cid, counter: ctr, signature: sig)
        else { return BrowserReply(status: 401) }
        guard c.replay.accept(ctr) else { return BrowserReply(status: 401) }
        clients[cid] = c
        expiry.withLock { $0 = now().addingTimeInterval(ttl) }
        let ctx = Ctx(cid: cid, counter: ctr, req: req, keys: c.keys)
        let state = c.state

        if h.path == "/api/gelen", h.method == "GET" { return gelen(ctx, state) }
        guard state == .allowed else { return json(ctx, ["durum": state == .denied ? "reddedildi" : "bekliyor"], status: 403) }

        switch (h.method, h.path) {
        case ("POST", "/api/teklif"): return teklif(ctx)
        case ("GET", "/api/teklif"): return teklifDurum(ctx)
        case ("PUT", "/api/parca"): return parca(ctx)
        case ("POST", "/api/bitti"): return bitti(ctx)
        case ("GET", "/api/indir"): return indir(ctx)
        default: return BrowserReply(status: 404)
        }
    }

    // MARK: Uclar

    private struct Ctx { let cid: String; let counter: UInt64; let req: BrowserRequest; let keys: BrowserKeys }

    /// POST /api/merhaba {pub, cid} (QR anahtariyla imzali / sifreli): tarayici icin X25519 anahtar cifti kurar.
    /// Ayni cid ayni pub ile tekrar gelirse ayni yanit doner; farkli pub ile gelirse 409 (anahtar degistirilemez).
    private func merhaba(_ ctx: Ctx, ua: String?, host: String?) -> BrowserReply {
        var existing = clients[ctx.cid]
        if existing == nil, clients.count >= Self.maxClients { return BrowserReply(status: 429) }
        var guardCopy = existing?.helloReplay ?? BrowserReplayGuard()
        guard guardCopy.accept(ctx.counter) else { return BrowserReply(status: 401) }
        guard let o = bodyJSON(ctx), o["cid"] as? String == ctx.cid, let pubStr = o["pub"] as? String,
              let pub = Base64URL.decode(pubStr), pub.count == 32 else { return json(ctx, ["hata": "gecersiz"], status: 400) }
        expiry.withLock { $0 = now().addingTimeInterval(ttl) }
        if var c = existing {
            guard c.clientPub == pub else { return BrowserReply(status: 409) }
            c.helloReplay = guardCopy
            clients[ctx.cid] = c
            return json(ctx, ["pub": Base64URL.encode(c.macPub)])
        }
        guard let theirs = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: pub) else { return json(ctx, ["hata": "gecersiz"], status: 400) }
        let mine = Curve25519.KeyAgreement.PrivateKey()
        guard let shared = try? mine.sharedSecretFromKeyAgreement(with: theirs) else { return json(ctx, ["hata": "gecersiz"], status: 400) }
        let keys = BrowserKeys(shared: shared.withUnsafeBytes { Data($0) }, master: master, cid: ctx.cid)
        let macPub = mine.publicKey.rawRepresentation
        existing = Client(ua: ua, host: host, helloReplay: guardCopy, keys: keys, clientPub: pub, macPub: macPub)
        clients[ctx.cid] = existing
        let g = BrowserUA.guess(ua)
        onEvent(.clientNew(cid: ctx.cid, name: g.name, glyph: g.glyph, host: host))
        return json(ctx, ["pub": Base64URL.encode(macPub)])
    }

    private func json(_ ctx: Ctx, _ obj: [String: Any], status: Int = 200) -> BrowserReply {
        guard let data = try? JSONSerialization.data(withJSONObject: obj),
              let sealed = try? BrowserCrypto.sealJSON(data, key: ctx.keys.enc, aad: "r|\(ctx.counter)")
        else { return BrowserReply(status: 500) }
        return BrowserReply(status: status, body: sealed)
    }

    private func bodyJSON(_ ctx: Ctx) -> [String: Any]? {
        let h = ctx.req.head
        guard let plain = try? BrowserCrypto.openJSON(ctx.req.body, key: ctx.keys.enc, aad: "j|\(h.method)|\(h.target)|\(ctx.counter)"),
              let o = try? JSONSerialization.jsonObject(with: plain) as? [String: Any] else { return nil }
        return o
    }

    private func gelen(_ ctx: Ctx, _ state: ClientState) -> BrowserReply {
        var files: [[String: Any]] = []
        if state == .allowed, let c = clients[ctx.cid] {
            for f in c.outbox {
                var d: [String: Any] = ["f": f.fid, "ad": f.ad, "boyut": f.source.boyut, "tur": f.tur, "parcalar": f.source.parcaSayisi]
                if let t = f.degisme { d["degisme"] = t }
                files.append(d)
            }
        }
        let durum = state == .allowed ? "izinli" : (state == .denied ? "reddedildi" : "bekliyor")
        return json(ctx, ["durum": durum, "mac": macName, "dosyalar": files])
    }

    private func teklif(_ ctx: Ctx) -> BrowserReply {
        guard let o = bodyJSON(ctx), let arr = o["dosyalar"] as? [[String: Any]], !arr.isEmpty, arr.count <= Self.maxFilesPerOffer
        else { return json(ctx, ["hata": "gecersiz"], status: 400) }
        var files: [AktarDosya] = []
        for (i, d) in arr.enumerated() {
            guard let ad = d["ad"] as? String, let b = (d["boyut"] as? NSNumber)?.int64Value, b >= 0 else { return json(ctx, ["hata": "gecersiz"], status: 400) }
            files.append(AktarDosya(fid: i, ad: AktarAd.temizle(ad), boyut: b,
                                    tur: (d["tur"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? AktarDosya.bilinmeyenTur,
                                    degisme: (d["degisme"] as? NSNumber)?.int64Value))
        }
        let aid = UUID().uuidString.lowercased()
        offers[aid] = Offer(cid: ctx.cid, files: files)
        let auto = autoAccept()
        onEvent(.offer(aid: aid, cid: ctx.cid, files: files, auto: auto))
        if auto { decide(aid: aid, accept: true) }
        return json(ctx, ["aid": aid, "durum": auto ? offerStateName(aid) : "bekliyor"])
    }

    private func offerStateName(_ aid: String) -> String {
        switch offers[aid]?.state {
        case .kabul: "kabul"
        case .red: "red"
        case .yerYok: "yer_yok"
        case .iptal: "iptal"
        default: "bekliyor"
        }
    }

    private func teklifDurum(_ ctx: Ctx) -> BrowserReply {
        guard let aid = ctx.req.head.query["aid"], let o = offers[aid], o.cid == ctx.cid else { return json(ctx, ["hata": "yok"], status: 404) }
        var out: [String: Any] = ["durum": offerStateName(aid)]
        if o.state == .kabul {
            out["dosyalar"] = zip(o.fids, o.files).map { ["f": $0, "ad": $1.ad, "boyut": $1.boyut] as [String: Any] }
        }
        return json(ctx, out)
    }

    private func parca(_ ctx: Ctx) -> BrowserReply {
        let q = ctx.req.head.query
        guard let f = q["f"].flatMap({ Int($0) }), let n = q["n"].flatMap({ Int($0) }),
              let u = uploads[f], u.cid == ctx.cid else { return json(ctx, ["hata": "yok"], status: 404) }
        // Sira disi parca tamponu tum yuklemelerde toplam en cok `maxReorderBytes` (DoS tavani); dolunca 409, tarayici bekler.
        let tamponda = uploads.values.reduce(0) { $0 + $1.up.tampondaki }
        switch u.up.put(n: n, body: ctx.req.body, tamponIzni: tamponda + BrowserCrypto.chunkSize <= Self.maxReorderBytes) {
        case .tamam(let alinan), .tekrar(let alinan):
            if var o = offers[u.aid] {
                o.bytes = o.fids.reduce(o.finishedBytes) { $0 &+ Int64(uploads[$1]?.up.alinan ?? 0) }
                offers[u.aid] = o
                onEvent(.progress(aid: u.aid, bytes: o.bytes))
            }
            return json(ctx, ["alinan": alinan])
        case .sira(let beklenen): return json(ctx, ["beklenen": beklenen], status: 409)
        case .gecersiz: return json(ctx, ["hata": "gecersiz"], status: 400)
        }
    }

    private func bitti(_ ctx: Ctx) -> BrowserReply {
        guard let o = bodyJSON(ctx), let f = (o["f"] as? NSNumber)?.intValue, let sha = o["sha256"] as? String,
              let u = uploads[f], u.cid == ctx.cid else { return json(ctx, ["hata": "yok"], status: 404) }
        guard let r = u.up.bitir(sha256: sha, klasor: destination()) else { return json(ctx, ["hata": "disk"], status: 500) }
        switch r {
        case .tamam(let url):
            uploads[f] = nil
            offers[u.aid]?.finishedBytes += Int64(u.up.boyut)
            onEvent(.fileDone(aid: u.aid, fid: f, url: url))
            complete(u.aid, failed: false)
            return json(ctx, ["durum": "tamam"])
        case .shaUyusmuyor:
            // Yarim dosya silindi: ayni fid icin bastan yuklemeye izin ver.
            if let o = offers[u.aid], let meta = o.files[safe: u.index],
               let up = try? BrowserUpload(fid: UInt32(f), aid: u.aid, ad: meta.ad, boyut: meta.boyut, degisme: meta.degisme,
                                           klasor: destination(), encKey: ctx.keys.enc) {
                uploads[f] = (u.aid, u.cid, u.index, up)
            } else {
                uploads[f] = nil
                complete(u.aid, failed: true)
            }
            return json(ctx, ["durum": "sha"])
        case .eksik:
            return json(ctx, ["durum": "eksik"])
        }
    }

    private func complete(_ aid: String, failed: Bool) {
        guard var o = offers[aid], !o.finished else { return }
        if failed { o.failed += 1 } else { o.done += 1 }
        if o.done + o.failed >= o.files.count {
            o.finished = true
            offers[aid] = o
            onEvent(.offerDone(aid: aid, failed: o.failed))
        } else { offers[aid] = o }
    }

    private func indir(_ ctx: Ctx) -> BrowserReply {
        let q = ctx.req.head.query
        guard let f = q["f"].flatMap({ Int($0) }), let n = q["n"].flatMap({ Int($0) }),
              let c = clients[ctx.cid], let i = c.outbox.firstIndex(where: { $0.fid == f }) else { return BrowserReply(status: 404) }
        let item = c.outbox[i]
        guard let data = item.source.sifreliParca(n: n, fid: UInt32(f), key: ctx.keys.enc) else { return BrowserReply(status: 404) }
        let bytes = Int64(min(item.source.boyut, UInt64(n + 1) * UInt64(BrowserCrypto.chunkSize)))
        onEvent(.sendProgress(cid: ctx.cid, fid: f, bytes: bytes))
        if n == item.source.parcaSayisi - 1 {
            onEvent(.sendDone(cid: ctx.cid, fid: f))
        }
        return BrowserReply(status: 200, body: data)
    }
}

private extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
