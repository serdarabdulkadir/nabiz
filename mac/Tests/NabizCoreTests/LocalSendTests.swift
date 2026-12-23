import Testing
import Foundation
import CryptoKit
@testable import NabizCore

// LocalSend uyumu (docs/protokol.md bolum 15): JSON ornekleri Android LsModel testleriyle ayni, sunucu dallari, parmak izi, chunked, port bekleme.

private let me = LsInfo(alias: "Mac", fingerprint: "aabbccddeeff00112233445566778899", deviceModel: "Mac", deviceType: "desktop")
private let peer = LsInfo(alias: "Laptop", fingerprint: "ffeeddccbbaa", deviceType: "desktop", protocol: "https")

private func sha(_ d: Data) -> String { AktarHex.string(SHA256.hash(data: d)) }
private func text(_ d: Data) -> String { String(decoding: d, as: UTF8.self) }

@Suite("LocalSend: JSON") struct LocalSendJSONTests {
    @Test func bilgiVeDuyuruGidisDonus() throws {
        let (i, a) = try LsJSON.decodeInfoText(LsJSON.encodeInfo(me, announce: true))
        #expect(i == me)
        #expect(a == true)
        let (i2, a2) = try LsJSON.decodeInfoText(LsJSON.encodeInfo(peer))
        #expect(i2.protocol == "https")
        #expect(a2 == nil)
        // protocol yoksa https, port yoksa 53317, version yoksa 2.0
        let (i3, _) = try LsJSON.decodeInfoText(Data(#"{"alias":"X","fingerprint":"f"}"#.utf8))
        #expect(i3.protocol == "https" && i3.port == LsConst.port && i3.version == "2.0")
    }

    @Test func bilgiAlanlariBiciminiKorur() throws {
        let m = try #require(JSONSerialization.jsonObject(with: LsJSON.encodeInfo(me, announce: false)) as? [String: Any])
        #expect(m["protocol"] as? String == "http")
        #expect(m["download"] as? Bool == false)
        #expect(m["port"] as? Int == 53317)
        #expect(m["announce"] as? Bool == false)
        #expect(m["deviceType"] as? String == "desktop")
        let n = try #require(JSONSerialization.jsonObject(with: LsJSON.encodeInfo(me)) as? [String: Any])
        #expect(n["announce"] == nil)
    }

    @Test func eksikBilgiHata() {
        #expect(throws: LsError.self) { try LsJSON.decodeInfoText(Data(#"{"alias":"X"}"#.utf8)) }
    }

    @Test func prepareIstegiGidisDonus() throws {
        let files = [LsFile(id: "0", fileName: "a.jpg", size: 10, fileType: "image/jpeg", sha256: "abcd", modifiedSec: 1_700_000_000),
                     LsFile(id: "1", fileName: "b.bin", size: 5)]
        let req = try LsJSON.decodePrepareRequest(LsJSON.encodePrepareRequest(info: me, files: files))
        #expect(req.info == me)
        #expect(req.files == files)
    }

    @Test func prepareIstegiToleransliVeIso() throws {
        let t = #"""
        {"info":{"alias":"A","fingerprint":"f","version":"2.1","protocol":"http"},
         "files":{"x":{"id":"x","fileName":"n.txt","size":3,"fileType":"text","sha256":"ABCD","preview":"zz",
         "metadata":{"modified":"2023-05-01T10:20:30.000+02:00","accessed":"bad"}}}}
        """#
        let f = try #require(try LsJSON.decodePrepareRequest(Data(t.utf8)).files.first)
        #expect(f.fileType == "application/octet-stream")   // MIME degil -> varsayilan
        #expect(f.sha256 == "abcd")
        #expect(f.modifiedSec == 1_682_929_230)
        #expect(LsJSON.parseISO("kotu") == nil)
        #expect(LsJSON.parseISO("2023-11-14T22:13:20Z") == 1_700_000_000)
        #expect(LsJSON.isoString(1_700_000_000) == "2023-11-14T22:13:20Z")
    }

    @Test func bozukPrepareIstegi() {
        for bad in ["[]", "{}", #"{"info":{"alias":"A","fingerprint":"f"},"files":{"0":{"id":"0","size":1}}}"#, "not json",
                    #"{"info":{"alias":"A","fingerprint":"f"},"files":{"0":{"id":"0","fileName":"a","size":-1}}}"#] {
            #expect(throws: LsError.self, "\(bad)") { try LsJSON.decodePrepareRequest(Data(bad.utf8)) }
        }
    }

    @Test func prepareYanitiGidisDonus() throws {
        let r = try LsJSON.decodePrepareResponse(LsJSON.encodePrepareResponse(sessionId: "sid", tokens: ["0": "t0", "1": "t1"]))
        #expect(r.sessionId == "sid")
        #expect(r.tokens == ["0": "t0", "1": "t1"])
    }
}

@Suite("LocalSend: cihaz listesi ve parmak izi") struct LocalSendDeviceTests {
    @Test func ttlVeKendiniYokSay() {
        var l = LsDeviceList(selfFingerprint: "self", ttl: 60)
        let t0 = Date(timeIntervalSince1970: 0)
        #expect(l.seen(LsInfo(alias: "Ben", fingerprint: "self"), ip: "1.1.1.1", now: t0) == false)
        #expect(l.seen(peer, ip: "10.0.0.2", now: t0 + 1) == true)
        #expect(l.seen(peer, ip: "10.0.0.2", now: t0 + 30) == false)       // yenilendi
        #expect(l.prune(now: t0 + 80) == false)                              // 50 sn
        #expect(l.snapshot.count == 1)
        #expect(l.prune(now: t0 + 95) == true)                               // 65 sn
        #expect(l.snapshot.isEmpty)
    }

    @Test func parmakIziEslesme() {
        let der = Data([1, 2, 3, 4])
        let fp = sha(der)
        #expect(LsFingerprint.matches(expected: fp, der: der))
        #expect(LsFingerprint.matches(expected: fp.uppercased(), der: der))
        #expect(!LsFingerprint.matches(expected: "00" + fp.prefix(62), der: der))
        #expect(!LsFingerprint.matches(expected: "", der: der))
        #expect(!LsFingerprint.matches(expected: fp, der: Data([1, 2, 3, 5])))
        #expect(LsFingerprint.randomID().count == 32)
    }

    @Test func glifDeviceTypeIle() {
        #expect(LsText.glyph("mobile") == "smartphone")
        #expect(LsText.glyph("desktop") == "desktopcomputer")
        #expect(LsText.glyph(nil) == "desktopcomputer")
    }
}

@Suite("LocalSend: HTTP") struct LocalSendHTTPTests {
    @Test func chunkedAyristirma() {
        let raw = Data("POST /x HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n".utf8)
        #expect(HTTPHeadParser.parse(raw) == .invalid)                       // tarayici yolu reddeder
        guard case .head(let h, _) = HTTPHeadParser.parse(raw, allowChunked: true) else { Issue.record("ayrismadi"); return }
        #expect(h.chunked)
    }

    @Test func chunkedCozucu() {
        var d = LsChunkedDecoder()
        var out = Data()
        // Parca sinirlarini bolerek besle
        let body = "5\r\nhello\r\n6;ext=1\r\n world\r\n0\r\n\r\nSONRAKI"
        for piece in body.utf8.map({ Data([$0]) }) { for p in d.feed(piece) { out.append(p) } }
        #expect(text(out) == "hello world")
        #expect(d.finished && !d.failed)
        #expect(text(d.leftover) == "SONRAKI")
    }

    @Test func chunkedBozuk() {
        var d = LsChunkedDecoder()
        _ = d.feed(Data("zz\r\nabc".utf8))
        #expect(d.failed)
    }
}

@Suite("Aktar: port bekleme") struct AktarPortTests {
    @Test func hazirOlanaDekBekler() async {
        let n = Counter()
        let p = await AktarPort.bekle(timeout: .seconds(2), aralik: .milliseconds(5)) { n.next() >= 3 ? 55555 : nil }
        #expect(p == 55555)
        #expect(n.value >= 3)
    }

    @Test func hazirDegilseNil() async {
        let p = await AktarPort.bekle(timeout: .milliseconds(60), aralik: .milliseconds(10)) { nil }
        #expect(p == nil)
    }

    @Test func hemenHazirsaBeklemez() async {
        let p = await AktarPort.bekle(timeout: .seconds(2)) { 47823 }
        #expect(p == 47823)
    }

    @Test func ekPortKurali() {
        #expect(AktarPort.ekPort(47823, tercih: 47823) == nil)
        #expect(AktarPort.ekPort(51234, tercih: 47823) == 51234)
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    var value: Int { lock.lock(); defer { lock.unlock() }; return n }
    func next() -> Int { lock.lock(); defer { lock.unlock() }; n += 1; return n }
}

// MARK: Alici cekirdegi

private final class Recorder: LsReceiveEvents, @unchecked Sendable {
    var asked: [[AktarDosya]] = []
    var askedSid: [String] = []
    var finished: [(sid: String, end: LsEnd, detail: String?)] = []
    var doneFiles: [URL] = []
    var lastProgress: Int64 = 0
    func ask(sessionId: String, sender: LsInfo, ip: String, files: [AktarDosya]) { asked.append(files); askedSid.append(sessionId) }
    func progress(sessionId: String, bytes: Int64) { lastProgress = bytes }
    func fileDone(sessionId: String, fid: Int, url: URL) { doneFiles.append(url) }
    func finished(sessionId: String, end: LsEnd, detail: String?) { finished.append((sessionId, end, detail)) }
}

private final class Env {
    let dir: URL
    let rec = Recorder()
    var registered: [(LsInfo, String)] = []
    var space = true
    var clock = Date(timeIntervalSince1970: 1_000_000)
    lazy var core: LsReceiverCore = LsReceiverCore(
        selfInfo: { LsInfo(alias: "Ben", fingerprint: "selffp") }, destination: { [dir] in dir },
        hasSpace: { [unowned self] _, _ in space }, events: rec,
        onRegister: { [unowned self] i, ip in registered.append((i, ip)) }, now: { [unowned self] in clock })

    init() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("nabiz-ls-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    /// Esdeger istegi yapar; yanit bekliyorsa nil.
    func call(_ method: String, _ path: String, query: [String: String] = [:], body: Data = Data(), ip: String = "10.0.0.2") -> LsReply? {
        var out: LsReply?
        core.handle(method: method, path: LsConst.api + "/" + path, query: query, body: body, ip: ip) { out = $0 }
        return out
    }

    /// prepare-upload: yanit kullanici karari sonrasi gelir.
    func prepare(_ files: [LsFile], accept: Bool = true, ip: String = "10.0.0.2") -> LsReply? {
        let body = LsJSON.encodePrepareRequest(info: LsInfo(alias: "Gonderen", fingerprint: "gfp"), files: files)
        var out: LsReply?
        core.handle(method: "POST", path: LsConst.api + "/prepare-upload", query: [:], body: body, ip: ip) { out = $0 }
        if out == nil, let sid = rec.askedSid.last { core.decide(sessionId: sid, accept: accept) }
        return out
    }

    /// Tek parcada upload (sink dogrudan).
    func upload(_ prep: LsPrepareResponse, _ fid: String, _ data: Data, token: String? = nil, ip: String = "10.0.0.2",
                declared: Int? = nil) -> LsReply {
        let q = ["sessionId": prep.sessionId, "fileId": fid, "token": token ?? prep.tokens[fid] ?? ""]
        switch core.beginUpload(query: q, ip: ip, contentLength: declared ?? data.count) {
        case .reply(let r): return r
        case .sink(let s):
            do { try s.write(data) } catch { return LsReply(500) }
            return s.finish()
        }
    }
}

// prepare yaniti test icinde kapanista yakalanir
private func response(_ r: LsReply?) throws -> LsPrepareResponse {
    try LsJSON.decodePrepareResponse(try #require(r).body)
}

@Suite("LocalSend: alici cekirdegi") struct LocalSendReceiverTests {
    @Test func infoVeRegister() throws {
        let e = try Env()
        let r = try #require(e.call("GET", "info"))
        #expect(r.status == 200)
        #expect(try LsJSON.decodeInfoText(r.body).info.alias == "Ben")
        let reg = try #require(e.call("POST", "register", body: LsJSON.encodeInfo(peer), ip: "10.0.0.9"))
        #expect(reg.status == 200)
        #expect(e.registered.first?.0.alias == "Laptop" && e.registered.first?.1 == "10.0.0.9")
        #expect(e.call("POST", "register", body: Data("kotu".utf8))?.status == 400)
        #expect(e.call("GET", "yok")?.status == 404)
    }

    @Test func tamAkisVeOturumBirakilir() throws {
        let e = try Env()
        let data = Data("merhaba".utf8)
        let r = e.prepare([LsFile(id: "f1", fileName: "not.txt", size: Int64(data.count), fileType: "text/plain",
                                  sha256: sha(data), modifiedSec: 1_700_000_000)])
        let prep = try response(r)
        #expect(e.rec.asked.count == 1)
        #expect(e.rec.asked[0][0].degisme == 1_700_000_000)
        #expect(e.core.hasSession)
        let u = e.upload(prep, "f1", data)
        #expect(u.status == 200)
        #expect(e.rec.finished.count == 1 && e.rec.finished[0].end == .done)
        #expect(!e.core.hasSession)
        let url = try #require(e.rec.doneFiles.first)
        #expect(try String(contentsOf: url, encoding: .utf8) == "merhaba")
        let mtime = try #require(try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date)
        #expect(Int(mtime.timeIntervalSince1970) == 1_700_000_000)
        // Oturum bitti: yeni upload 403
        #expect(e.upload(prep, "f1", data).status == 403)
    }

    @Test func shaOlmadanDaKabul() throws {
        let e = try Env()
        let prep = try response(e.prepare([LsFile(id: "a", fileName: "x.bin", size: 3)]))
        #expect(e.upload(prep, "a", Data([1, 2, 3])).status == 200)
    }

    @Test func bosDosyaListesi204() throws {
        let e = try Env()
        #expect(e.call("POST", "prepare-upload", body: LsJSON.encodePrepareRequest(info: peer, files: []))?.status == 204)
        #expect(!e.core.hasSession)
        #expect(e.call("POST", "prepare-upload", body: Data("{}".utf8))?.status == 400)
    }

    @Test func boyutToplamiTasarsaVeyaNegatifseReddedilir() throws {
        let e = try Env()
        #expect(e.prepare([LsFile(id: "a", fileName: "x", size: Int64.max), LsFile(id: "b", fileName: "y", size: 1)])?.status == 400)
        #expect(!e.core.hasSession)
        #expect(e.prepare([LsFile(id: "a", fileName: "x", size: -5)])?.status == 400)
        #expect(!e.core.hasSession)
    }

    @Test func kullaniciReddederse403() throws {
        let e = try Env()
        let r = e.prepare([LsFile(id: "a", fileName: "x", size: 1)], accept: false)
        #expect(r?.status == 403)
        #expect(!e.core.hasSession)
        #expect(e.rec.finished.last?.end == .cancelled)
    }

    @Test func ikinciOturum409() throws {
        let e = try Env()
        let prep = try response(e.prepare([LsFile(id: "a", fileName: "x", size: 2)]))
        let second = e.call("POST", "prepare-upload", body: LsJSON.encodePrepareRequest(info: peer, files: [LsFile(id: "b", fileName: "y", size: 1)]))
        #expect(second?.status == 409)
        // Kullaniciya sorulurken de 409 (ilk oturum henuz kabul edilmedi)
        let e2 = try Env()
        _ = e2.call("POST", "prepare-upload", body: LsJSON.encodePrepareRequest(info: peer, files: [LsFile(id: "a", fileName: "x", size: 1)]))
        #expect(e2.call("POST", "prepare-upload", body: LsJSON.encodePrepareRequest(info: peer, files: [LsFile(id: "b", fileName: "y", size: 1)]))?.status == 409)
        _ = prep
    }

    @Test func hareketsizOturumSuresiDolunca() throws {
        let e = try Env()
        _ = try response(e.prepare([LsFile(id: "a", fileName: "x", size: 2)]))
        e.clock += 301
        // Eski oturum yarida kalmis sayilir; yenisi kabul edilir.
        let again = e.prepare([LsFile(id: "b", fileName: "y", size: 1)])
        #expect(again?.status == 200)
        #expect(e.rec.finished.contains { $0.end == .failed })
    }

    @Test func yerYoksa500() throws {
        let e = try Env()
        e.space = false
        #expect(e.prepare([LsFile(id: "a", fileName: "x", size: 1)])?.status == 500)
        #expect(!e.core.hasSession)
    }

    @Test func uploadDallari403() throws {
        let e = try Env()
        let prep = try response(e.prepare([LsFile(id: "a", fileName: "x", size: 1)]))
        #expect(e.upload(prep, "a", Data([1]), token: "yanlis").status == 403)
        #expect(e.upload(prep, "a", Data([1]), ip: "10.0.0.77").status == 403)
        #expect(e.upload(prep, "zzz", Data([1]), token: "x").status == 403)
        // Eksik parametre
        if case .reply(let r) = e.core.beginUpload(query: ["sessionId": prep.sessionId], ip: "10.0.0.2", contentLength: 1) { #expect(r.status == 400) } else { Issue.record("400 beklenirdi") }
        // Hala gecerli
        #expect(e.upload(prep, "a", Data([1])).status == 200)
    }

    @Test func ayniDosyaAyniAndaIkinciKez409() throws {
        let e = try Env()
        let prep = try response(e.prepare([LsFile(id: "a", fileName: "x", size: 4)]))
        let q = ["sessionId": prep.sessionId, "fileId": "a", "token": prep.tokens["a"]!]
        guard case .sink(let s) = e.core.beginUpload(query: q, ip: "10.0.0.2", contentLength: 4) else { Issue.record("sink"); return }
        if case .reply(let r) = e.core.beginUpload(query: q, ip: "10.0.0.2", contentLength: 4) { #expect(r.status == 409) } else { Issue.record("409 beklenirdi") }
        try s.write(Data([1, 2]))
        #expect(e.rec.lastProgress == 0 || e.rec.lastProgress >= 0)
        s.abort()   // baglanti koptu: yarim dosya silinir, dosya yeniden gonderilebilir
        #expect(e.upload(prep, "a", Data([1, 2, 3, 4])).status == 200)
    }

    @Test func shaUyusmazsa422() throws {
        let e = try Env()
        let prep = try response(e.prepare([LsFile(id: "a", fileName: "x.txt", size: 3, sha256: String(repeating: "0", count: 64))]))
        #expect(e.upload(prep, "a", Data("abc".utf8)).status == 422)
        let left = try FileManager.default.contentsOfDirectory(atPath: e.dir.path)
        #expect(left.isEmpty)   // yarim ve hatali dosya birakilmaz
        #expect(e.core.hasSession)   // oturum surer; gonderen yeniden deneyebilir ya da iptal eder
    }

    @Test func boyutUyusmazsa400() throws {
        let e = try Env()
        let prep = try response(e.prepare([LsFile(id: "a", fileName: "x", size: 5)]))
        #expect(e.upload(prep, "a", Data([1, 2, 3]), declared: 3).status == 400)    // bildirilen Content-Length boyutla ayni degil
        // Content-Length dogru ama govde kisa: eksik
        let q = ["sessionId": prep.sessionId, "fileId": "a", "token": prep.tokens["a"]!]
        guard case .sink(let s) = e.core.beginUpload(query: q, ip: "10.0.0.2", contentLength: 5) else { Issue.record("sink"); return }
        try s.write(Data([1, 2, 3]))
        #expect(s.finish().status == 400)
        // Fazla veri
        guard case .sink(let s2) = e.core.beginUpload(query: q, ip: "10.0.0.2", contentLength: nil) else { Issue.record("sink2"); return }
        #expect(throws: AktarYazmaHatasi.self) { try s2.write(Data(repeating: 1, count: 6)) }
    }

    @Test func gondericiIptali() throws {
        let e = try Env()
        let prep = try response(e.prepare([LsFile(id: "a", fileName: "x", size: 5)]))
        #expect(e.call("POST", "cancel", query: ["sessionId": prep.sessionId], ip: "10.0.0.99")?.status == 403)   // baska istemci
        #expect(e.call("POST", "cancel", query: ["sessionId": prep.sessionId])?.status == 200)
        #expect(!e.core.hasSession)
        #expect(e.rec.finished.last?.end == .cancelled)
        #expect(e.call("POST", "cancel", query: ["sessionId": "yok"])?.status == 200)
    }

    @Test func teklifBeklerkenGondericiVazgecer() throws {
        let e = try Env()
        _ = e.call("POST", "prepare-upload", body: LsJSON.encodePrepareRequest(info: peer, files: [LsFile(id: "a", fileName: "x", size: 1)]))
        let sid = try #require(e.rec.askedSid.last)
        e.core.connectionLost(sessionId: sid)
        #expect(!e.core.hasSession)
        #expect(e.rec.finished.last?.end == .cancelled)
    }

    @Test func iptalSonrasiYazmaHataVerir() throws {
        let e = try Env()
        let prep = try response(e.prepare([LsFile(id: "a", fileName: "x", size: 5)]))
        let q = ["sessionId": prep.sessionId, "fileId": "a", "token": prep.tokens["a"]!]
        guard case .sink(let s) = e.core.beginUpload(query: q, ip: "10.0.0.2", contentLength: 5) else { Issue.record("sink"); return }
        e.core.cancelByUser(sessionId: prep.sessionId)
        #expect(throws: AktarYazmaHatasi.self) { try s.write(Data([1])) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: e.dir.path).isEmpty)
    }

    @Test func cokDosyaAyniAdYenidenAdlandirilir() throws {
        let e = try Env()
        let prep = try response(e.prepare([LsFile(id: "a", fileName: "ayni.txt", size: 1), LsFile(id: "b", fileName: "ayni.txt", size: 1)]))
        #expect(e.upload(prep, "a", Data([1])).status == 200)
        #expect(e.upload(prep, "b", Data([2])).status == 200)
        let names = Set(e.rec.doneFiles.map(\.lastPathComponent))
        #expect(names == ["ayni.txt", "ayni (2).txt"])
        #expect(e.rec.finished.last?.end == .done)
    }
}
