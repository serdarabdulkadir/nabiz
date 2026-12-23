import Foundation
import CryptoKit
import os

// Bulut oda host'u (Mac): misafir el sikismalari, izinler, teklifler, yukleme / indirme ve akis kontrolu.
// Ag yok: gelen role cerceveleri `metin` / `ikili` ile verilir, giden cerceveler `gonder` ile cikar.
// Tum cagrilar tek seri kuyruktan yapilir (kendi kilidi yok, yalniz `expiresAt` kilitlidir). Belirtim: docs/protokol.md bolum 16.

public final class BulutOdaHub: @unchecked Sendable {
    /// Bulut misafirlerin cid'leri bu onekle baslar (yerel tarayici cid'leri yalniz harf / rakam).
    public static let cidOnEk = "o-"
    public static let maxFilesPerOffer = 500
    /// Tek dosya ust siniri (1 TB); asan teklif reddedilir.
    public static let maxDosyaBoyut: Int64 = 1 << 40

    private struct Misafir {
        var anahtar: BulutOdaAnahtar?
        var gidenSayac: UInt64 = 0
        var gelenSayac: UInt64 = 0
        var cid: String?
    }

    private struct OutItem { let fid: Int; let ad: String; let tur: String; let degisme: Int64?; let url: URL; let boyut: UInt64 }

    private struct Istemci {
        var ua: String?
        var state: BrowserHub.ClientState = .pending
        var no: UInt32?
        var outbox: [OutItem] = []
    }

    private enum TeklifDurum { case bekliyor, kabul, bitti }

    private struct Teklif {
        var cid: String
        var files: [AktarDosya]
        var state: TeklifDurum = .bekliyor
        var fids: [Int] = []
        var finishedBytes: Int64 = 0
        var done = 0
        var failed = 0
    }

    private struct Yukleme {
        let aid: String
        let cid: String
        let meta: AktarDosya
        var writer: AktarDosyaYazici?
        var sonOnay: UInt64 = 0
    }

    private struct Gonderim {
        let cid: String
        let item: OutItem
        var handle: FileHandle?
        var gonderilen: UInt64 = 0
        var onaylanan: UInt64 = 0
        var sonYollandi = false
    }

    private let k: Data
    private let macName: String
    private let ttl: TimeInterval
    private let now: @Sendable () -> Date
    private let destination: @Sendable () -> URL
    private let autoAccept: @Sendable () -> Bool
    private let hasSpace: @Sendable (Int64, URL) -> Bool
    private let onEvent: @Sendable (BrowserEvent) -> Void
    private let gonder: @Sendable (Data) -> Void
    private let expiry: OSAllocatedUnfairLock<Date>

    private var misafirler: [UInt32: Misafir] = [:]
    private var istemciler: [String: Istemci] = [:]
    private var teklifler: [String: Teklif] = [:]
    private var yuklemeler: [Int: Yukleme] = [:]
    private var gonderimler: [Int: Gonderim] = [:]
    private var nextFid = 0
    private var closed = false

    /// Bagli misafir yoksa son etkinlikten `ttl` sonra; bagli misafir varken suresizdir.
    public var expiresAt: Date { expiry.withLock { $0 } }

    public init(k: Data, macName: String, ttl: TimeInterval = 900,
                now: @escaping @Sendable () -> Date = { Date() },
                destination: @escaping @Sendable () -> URL,
                autoAccept: @escaping @Sendable () -> Bool,
                hasSpace: @escaping @Sendable (Int64, URL) -> Bool = { _, _ in true },
                onEvent: @escaping @Sendable (BrowserEvent) -> Void,
                gonder: @escaping @Sendable (Data) -> Void) {
        self.k = k; self.macName = macName; self.ttl = ttl; self.now = now
        self.destination = destination; self.autoAccept = autoAccept; self.hasSpace = hasSpace
        self.onEvent = onEvent; self.gonder = gonder
        expiry = OSAllocatedUnfairLock(initialState: now().addingTimeInterval(ttl))
    }

    public static func cid(pub: Data) -> String {
        cidOnEk + AktarHex.string(Data(SHA256.hash(data: pub)).prefix(8))
    }

    // MARK: Ag girdileri

    /// Roleden metin kontrol mesaji: {"t":"katildi","no":n} / {"t":"ayrildi","no":n}.
    public func metin(_ s: String) {
        guard !closed, let o = try? JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any],
              let t = o["t"] as? String else { return }
        let no = (o["no"] as? NSNumber).map { UInt32(truncatingIfNeeded: $0.int64Value) }
        switch t {
        case "katildi":
            if let no, misafirler[no] == nil { misafirler[no] = Misafir() }
            tazele()
        case "ayrildi":
            if let no { ayrildi(no) }
        default: break
        }
    }

    /// Roleden ikili mesaj: misafirNo(u32 BE) || yuk.
    public func ikili(_ veri: Data) {
        guard !closed, veri.count <= BulutOdaSabit.maksMesaj + 4, let (no, yuk) = BulutOdaRole.misafirCercevesiCoz(veri),
              no != 0, no != BulutOdaSabit.hepsi else { return }
        if yuk.first == 0x7B { merhaba(no, yuk); return }
        guard var m = misafirler[no], let a = m.anahtar else { return }
        // Cozme hatasi, sayac tekrari / geri gitmesi ya da kisa paket olumcul: misafirin oturumu dusurulur.
        guard let (sayac, acik) = try? BulutOdaKripto.ac(yuk, key: a.gh, sonSayac: m.gelenSayac) else {
            guvenlikIhlali(no); return
        }
        m.gelenSayac = sayac
        misafirler[no] = m
        tazele()
        switch BulutOdaIcerik.coz(acik) {
        case .json(let d):
            guard let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let t = o["t"] as? String else { return }
            kontrol(no, t, o)
        case .parca(let fid, let ofset, let bayt):
            parca(no, Int(fid), ofset, bayt)
        case nil: break
        }
    }

    /// Host baglantisi koptu: tum misafirler gitti sayilir (role yeniden baglaninca katildi + yeni el sikisma gelir).
    public func koptu() {
        for no in Array(misafirler.keys) { ayrildi(no) }
        misafirler = [:]
        tazele()
    }

    // MARK: Mac eylemleri

    public func allow(cid: String, _ ok: Bool) {
        guard var c = istemciler[cid], c.state != .denied else { return }
        c.state = ok ? .allowed : .denied
        istemciler[cid] = c
        if !ok { aktarimlariKes(cid: cid, neden: String(localized: "Bağlantı kesildi")) }
        durumYolla(cid)
        if ok { gelenYolla(cid) }
    }

    /// "Unut": izin ve istemci kaydi silinir, acik aktarimlar kesilir, misafire "reddedildi" bildirilir;
    /// ayni misafir tekrar gelirse yeni istemci gibi yeniden izin istenir.
    public func forget(cid: String) {
        guard var c = istemciler[cid] else { return }
        aktarimlariKes(cid: cid, neden: String(localized: "Cihaz unutuldu"))
        c.state = .denied
        istemciler[cid] = c
        durumYolla(cid)
        istemciler[cid] = nil
        tazele()
    }

    public func decide(aid: String, accept: Bool) {
        guard var o = teklifler[aid], o.state == .bekliyor, !closed else { return }
        guard accept else {
            teklifler[aid] = nil
            yolla(cid: o.cid, ["t": "yanit", "aid": aid, "kabul": false, "neden": "reddedildi"])
            return
        }
        let total = o.files.reduce(Int64(0)) { $0.addingReportingOverflow(max(0, $1.boyut)).partialValue }
        let dir = destination()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard hasSpace(total, dir) else {
            teklifler[aid] = nil
            yolla(cid: o.cid, ["t": "yanit", "aid": aid, "kabul": false, "neden": "yer_yok"])
            onEvent(.aborted(id: aid, reason: String(localized: "Diskte yer yok")))
            return
        }
        for f in o.files {
            let fid = nextFid; nextFid += 1
            o.fids.append(fid)
            yuklemeler[fid] = Yukleme(aid: aid, cid: o.cid, meta: f)
        }
        o.state = .kabul
        teklifler[aid] = o
        yolla(cid: o.cid, ["t": "yanit", "aid": aid, "kabul": true, "fidler": o.fids])
    }

    /// Mac kullanicisi gelen aktarimi iptal etti.
    public func cancel(aid: String) {
        guard let o = teklifler[aid] else { return }
        yolla(cid: o.cid, ["t": "iptal", "aid": aid])
        teklifKapat(aid)
    }

    /// Mac'ten misafire dosya sun; atanan fid'ler dosya sirasiyla doner.
    @discardableResult
    public func publish(cid: String, files: [(url: URL, ad: String, tur: String, boyut: UInt64, degisme: Int64?)]) -> [Int] {
        guard var c = istemciler[cid], c.state == .allowed else { return [] }
        var ids: [Int] = []
        for f in files {
            let fid = nextFid; nextFid += 1
            c.outbox.append(OutItem(fid: fid, ad: f.ad, tur: f.tur, degisme: f.degisme, url: f.url, boyut: f.boyut))
            ids.append(fid)
        }
        istemciler[cid] = c
        gelenYolla(cid)
        return ids
    }

    /// Mac kullanicisi gonderimi iptal etti: dosya listeden kalkar.
    public func cancelSend(cid: String, fid: Int) {
        if var g = gonderimler.removeValue(forKey: fid) { try? g.handle?.close(); g.handle = nil }
        guard var c = istemciler[cid] else { return }
        c.outbox.removeAll { $0.fid == fid }
        istemciler[cid] = c
        yolla(cid: cid, ["t": "iptal", "fid": fid])
        gelenYolla(cid)
    }

    public func state(of cid: String) -> BrowserHub.ClientState? { istemciler[cid]?.state }

    public func close() {
        guard !closed else { return }
        for (_, y) in yuklemeler { y.writer?.kapat(sil: true) }
        for (_, g) in gonderimler { try? g.handle?.close() }
        yuklemeler = [:]; gonderimler = [:]
        closed = true
        expiry.withLock { $0 = .distantPast }
        onEvent(.ended)
    }

    // MARK: El sikisma

    private func merhaba(_ no: UInt32, _ yuk: Data) {
        guard let o = try? JSONSerialization.jsonObject(with: yuk) as? [String: Any], o["t"] as? String == "merhaba",
              let pub = (o["pub"] as? String).flatMap(Base64URL.decode), pub.count == 65,
              let mac = (o["mac"] as? String).flatMap(Base64URL.decode),
              BulutOdaKripto.misafirMacDogru(k: k, pub: pub, mac: mac) else { return }
        let mine = P256.KeyAgreement.PrivateKey()
        guard let a = try? BulutOdaKripto.anahtar(ozel: mine, karsi: pub, k: k) else { return }
        let cid = Self.cid(pub: pub)
        // Ayni misafir yeniden el sikisti (host / misafir yeniden baglandi): eski aktarimlar yarida kalir.
        if let eski = misafirler[no]?.cid { aktarimlariKes(cid: eski, neden: String(localized: "Bağlantı koptu")) }
        if var c = istemciler[cid], c.no != nil, c.no != no {
            aktarimlariKes(cid: cid, neden: String(localized: "Bağlantı koptu"))
            c.no = nil
            istemciler[cid] = c
        }
        misafirler[no] = Misafir(anahtar: a, cid: cid)
        let hostPub = mine.publicKey.x963Representation
        let yanit: [String: Any] = ["t": "merhaba", "pub": Base64URL.encode(hostPub),
                                    "mac": Base64URL.encode(BulutOdaKripto.hostMac(k: k, misafirPub: pub, hostPub: hostPub))]
        guard let d = try? JSONSerialization.data(withJSONObject: yanit) else { return }
        gonder(BulutOdaRole.hostCercevesi(hedef: no, yuk: d))
        tazele()
    }

    /// Ilk sifreli mesaj: {t:"selam", ua}. Izin durumu burada belirlenir.
    private func selam(_ no: UInt32, ua: String?) {
        defer { tazele() }   // geri gelen misafir de son kullanmayi gunceller (Android'de bulunan hata)
        guard let cid = misafirler[no]?.cid else { return }
        let g = BrowserUA.guess(ua)
        if var c = istemciler[cid] {
            let geriGeldi = c.no == nil
            c.no = no
            c.ua = ua ?? c.ua
            istemciler[cid] = c
            durumYolla(cid)
            switch c.state {
            case .allowed:
                gelenYolla(cid)
                if geriGeldi { onEvent(.clientBack(cid: cid, name: g.name, glyph: g.glyph)) }
            case .pending:
                if geriGeldi { onEvent(.clientNew(cid: cid, name: g.name, glyph: g.glyph, host: nil)) }
            case .denied: break
            }
            return
        }
        guard istemciler.values.filter({ $0.no != nil }).count < BulutOdaSabit.maksMisafir else { return }
        istemciler[cid] = Istemci(ua: ua, state: .pending, no: no)
        durumYolla(cid)
        onEvent(.clientNew(cid: cid, name: g.name, glyph: g.glyph, host: nil))
    }

    /// Guvenlik ihlali: misafirin anahtari ve aktarimlari silinir; yeni el sikisma gelene dek mesajlari yok sayilir.
    private func guvenlikIhlali(_ no: UInt32) {
        guard let cid = misafirler[no]?.cid else { return }
        misafirler[no] = Misafir()
        aktarimlariKes(cid: cid, neden: String(localized: "Bağlantı güvenliği bozuldu"))
        if var c = istemciler[cid], c.no == no {
            c.no = nil
            istemciler[cid] = c
            if c.state != .denied { onEvent(.clientGone(cid: cid)) }
        }
        tazele()
    }

    private func ayrildi(_ no: UInt32) {
        defer { tazele() }
        guard let m = misafirler.removeValue(forKey: no) else { return }
        guard let cid = m.cid, var c = istemciler[cid], c.no == no else { return }
        c.no = nil
        istemciler[cid] = c
        aktarimlariKes(cid: cid, neden: String(localized: "Bağlantı koptu"))
        if c.state != .denied { onEvent(.clientGone(cid: cid)) }
    }

    // MARK: Kontrol mesajlari

    private func kontrol(_ no: UInt32, _ t: String, _ o: [String: Any]) {
        if t == "selam" { selam(no, ua: o["ua"] as? String); return }
        guard let cid = misafirler[no]?.cid, let c = istemciler[cid], c.no == no, c.state == .allowed else { return }
        let fid = (o["fid"] as? NSNumber)?.intValue
        switch t {
        case "teklif": teklif(cid, o)
        case "dosya.son": if let fid { dosyaSon(cid, fid) }
        case "iptal":
            if let aid = o["aid"] as? String, teklifler[aid]?.cid == cid {
                onEvent(.aborted(id: aid, reason: String(localized: "Gönderen vazgeçti")))
                teklifKapat(aid)
            }
            if let fid, let g = gonderimler[fid], g.cid == cid {
                try? g.handle?.close()
                gonderimler[fid] = nil
                onEvent(.aborted(id: "send-\(cid)-\(fid)", reason: String(localized: "Tarayıcıda iptal edildi")))
            }
        case "indir": if let fid { indir(cid, fid) }
        case "tamam":
            if let fid, let ofset = (o["ofset"] as? NSNumber)?.uint64Value { onay(cid, fid, ofset) }
        default: break
        }
    }

    private func teklif(_ cid: String, _ o: [String: Any]) {
        guard let aid = o["aid"] as? String, (1...64).contains(aid.count), teklifler[aid] == nil,
              let arr = o["dosyalar"] as? [[String: Any]], !arr.isEmpty, arr.count <= Self.maxFilesPerOffer else { return }
        var files: [AktarDosya] = []
        var toplam: Int64 = 0
        for (i, d) in arr.enumerated() {
            guard let ad = d["ad"] as? String, let b = (d["boyut"] as? NSNumber)?.int64Value,
                  b >= 0, b <= Self.maxDosyaBoyut else { reddet(cid, aid); return }
            let (t, tasti) = toplam.addingReportingOverflow(b)
            guard !tasti else { reddet(cid, aid); return }
            toplam = t
            files.append(AktarDosya(fid: i, ad: AktarAd.temizle(ad), boyut: b,
                                    tur: (d["tur"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? AktarDosya.bilinmeyenTur,
                                    degisme: (d["degisme"] as? NSNumber)?.int64Value))
        }
        teklifler[aid] = Teklif(cid: cid, files: files)
        let auto = autoAccept()
        onEvent(.offer(aid: aid, cid: cid, files: files, auto: auto))
        if auto { decide(aid: aid, accept: true) }
    }

    private func reddet(_ cid: String, _ aid: String) {
        yolla(cid: cid, ["t": "yanit", "aid": aid, "kabul": false, "neden": "reddedildi"])
    }

    private func parca(_ no: UInt32, _ fid: Int, _ ofset: UInt64, _ bayt: Data) {
        guard let cid = misafirler[no]?.cid, istemciler[cid]?.no == no, var y = yuklemeler[fid], y.cid == cid else { return }
        do {
            if y.writer == nil { y.writer = try yaziciAc(y, fid) }
            guard let w = y.writer else { return }
            try w.yaz(ofset: ofset, bayt: bayt)
            if w.yazilan - y.sonOnay >= BulutOdaSabit.onayAraligi {
                y.sonOnay = w.yazilan
                yolla(cid: cid, ["t": "tamam", "fid": fid, "ofset": w.yazilan])
            }
            yuklemeler[fid] = y
            if let o = teklifler[y.aid] {
                let bytes = o.fids.reduce(o.finishedBytes) { $0 &+ Int64(yuklemeler[$1]?.writer?.yazilan ?? 0) }
                onEvent(.progress(aid: y.aid, bytes: bytes))
            }
        } catch {
            dosyaBitti(fid, y, url: nil)
        }
    }

    private func yaziciAc(_ y: Yukleme, _ fid: Int) throws -> AktarDosyaYazici {
        let dir = destination()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let part = dir.appendingPathComponent(AktarAd.partAdi(aid: y.aid, fid: fid, ad: y.meta.ad))
        try? FileManager.default.removeItem(at: part)
        return try AktarDosyaYazici(partURL: part, ad: y.meta.ad, boyut: y.meta.boyut, degisme: y.meta.degisme, fid: fid, devamEt: 0)
    }

    /// Misafir dosyanin sonunu bildirdi. Butunluk: her parca AES-GCM ile dogrulanir, ofsetler ardisik ve
    /// boyut tam olmali (ayri SHA-256 yok, bolum 16). Yazici kendi SHA'siyla kapatilir.
    private func dosyaSon(_ cid: String, _ fid: Int) {
        guard var y = yuklemeler[fid], y.cid == cid else { return }
        if y.writer == nil { y.writer = try? yaziciAc(y, fid) }
        guard let w = y.writer, let r = try? w.bitir(sha256: w.sha256, hedefKlasor: destination()), case .tamam(let url) = r else {
            dosyaBitti(fid, y, url: nil); return
        }
        dosyaBitti(fid, y, url: url)
    }

    private func dosyaBitti(_ fid: Int, _ y: Yukleme, url: URL?) {
        yuklemeler[fid] = nil
        guard var o = teklifler[y.aid] else { return }
        if let url {
            o.done += 1
            o.finishedBytes += max(0, y.meta.boyut)
            onEvent(.fileDone(aid: y.aid, fid: fid, url: url))
            yolla(cid: y.cid, ["t": "bitti", "fid": fid, "sonuc": "tamam"])
        } else {
            y.writer?.kapat(sil: true)
            o.failed += 1
            yolla(cid: y.cid, ["t": "bitti", "fid": fid, "sonuc": "hata"])
        }
        if o.done + o.failed >= o.files.count {
            teklifler[y.aid] = nil
            onEvent(.offerDone(aid: y.aid, failed: o.failed))
        } else {
            teklifler[y.aid] = o
        }
    }

    private func teklifKapat(_ aid: String) {
        guard let o = teklifler.removeValue(forKey: aid) else { return }
        for fid in o.fids { yuklemeler.removeValue(forKey: fid)?.writer?.kapat(sil: true) }
    }

    // MARK: Indirme (Mac -> misafir)

    private func indir(_ cid: String, _ fid: Int) {
        guard let item = istemciler[cid]?.outbox.first(where: { $0.fid == fid }) else {
            yolla(cid: cid, ["t": "iptal", "fid": fid]); return
        }
        if let eski = gonderimler[fid] { try? eski.handle?.close() }
        guard let h = try? FileHandle(forReadingFrom: item.url) else {
            yolla(cid: cid, ["t": "iptal", "fid": fid])
            onEvent(.aborted(id: "send-\(cid)-\(fid)", reason: String(localized: "Dosya okunamadı")))
            return
        }
        gonderimler[fid] = Gonderim(cid: cid, item: item, handle: h)
        pompala(fid)
    }

    private func onay(_ cid: String, _ fid: Int, _ ofset: UInt64) {
        guard var g = gonderimler[fid], g.cid == cid else { return }
        g.onaylanan = max(g.onaylanan, min(ofset, g.gonderilen))
        gonderimler[fid] = g
        onEvent(.sendProgress(cid: cid, fid: fid, bytes: Int64(g.onaylanan)))
        if g.sonYollandi, g.onaylanan >= g.item.boyut {
            gonderimler[fid] = nil
            onEvent(.sendDone(cid: cid, fid: fid))
            return
        }
        pompala(fid)
    }

    /// Pencere dolana dek parca yollar; dosya bitince {t:"dosya.son"}.
    private func pompala(_ fid: Int) {
        guard var g = gonderimler[fid] else { return }
        defer { if gonderimler[fid] != nil { gonderimler[fid] = g } }
        while g.gonderilen < g.item.boyut, g.gonderilen - g.onaylanan < BulutOdaSabit.pencere, let h = g.handle {
            let n = Int(min(UInt64(BulutOdaSabit.parca), g.item.boyut - g.gonderilen))
            guard let d = try? h.read(upToCount: n), d.count == n else {
                try? h.close(); g.handle = nil
                gonderimler[fid] = nil
                yolla(cid: g.cid, ["t": "iptal", "fid": fid])
                onEvent(.aborted(id: "send-\(g.cid)-\(fid)", reason: String(localized: "Dosya okunamadı")))
                return
            }
            yollaIcerik(cid: g.cid, .parca(fid: UInt32(fid), ofset: g.gonderilen, bayt: d))
            g.gonderilen += UInt64(n)
        }
        if g.gonderilen >= g.item.boyut, !g.sonYollandi {
            try? g.handle?.close(); g.handle = nil
            g.sonYollandi = true
            yolla(cid: g.cid, ["t": "dosya.son", "fid": fid])
        }
    }

    // MARK: Yardimcilar

    private func aktarimlariKes(cid: String, neden: String) {
        for (aid, o) in teklifler where o.cid == cid {
            onEvent(.aborted(id: aid, reason: neden))
            teklifKapat(aid)
        }
        for (fid, g) in gonderimler where g.cid == cid {
            try? g.handle?.close()
            gonderimler[fid] = nil
            onEvent(.aborted(id: "send-\(cid)-\(fid)", reason: neden))
        }
    }

    private func durumYolla(_ cid: String) {
        guard let c = istemciler[cid] else { return }
        let d = c.state == .allowed ? "izinli" : (c.state == .denied ? "reddedildi" : "bekliyor")
        yolla(cid: cid, ["t": "durum", "durum": d, "mac": macName])
    }

    private func gelenYolla(_ cid: String) {
        guard let c = istemciler[cid], c.state == .allowed else { return }
        let list: [[String: Any]] = c.outbox.map { f in
            var d: [String: Any] = ["fid": f.fid, "ad": f.ad, "boyut": f.boyut, "tur": f.tur]
            if let t = f.degisme { d["degisme"] = t }
            return d
        }
        yolla(cid: cid, ["t": "gelen", "dosyalar": list])
    }

    private func yolla(cid: String, _ o: [String: Any]) {
        guard let ic = BulutOdaIcerik.json(o) else { return }
        yollaIcerik(cid: cid, ic)
    }

    private func yollaIcerik(cid: String, _ ic: BulutOdaIcerik) {
        guard !closed, let no = istemciler[cid]?.no, var m = misafirler[no], let a = m.anahtar, m.cid == cid else { return }
        m.gidenSayac += 1
        guard let p = try? BulutOdaKripto.muhurle(ic.kodla, key: a.hg, sayac: m.gidenSayac) else { return }
        misafirler[no] = m
        gonder(BulutOdaRole.hostCercevesi(hedef: no, yuk: p))
    }

    /// Son kullanma: bagli misafir varken suresiz, yoksa simdiden `ttl` sonra.
    private func tazele() {
        let bagli = istemciler.values.contains { $0.no != nil }
        let t = bagli ? Date.distantFuture : now().addingTimeInterval(ttl)
        expiry.withLock { $0 = t }
    }
}
