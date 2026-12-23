import Foundation

// Kanal mesajlari. Tel bicimi: docs/protokol.md bolum 7. Her mesaj {"t":"<tip>","id":n,...alanlar}.

public enum PeerMessageError: Error, Equatable, Sendable {
    case bilinmeyenTip(String)
    case gecersizJSON
}

public struct PeerHello: Codable, Equatable, Sendable {
    public var ad: String
    public var surum: String
    public var protokol: Int
    public var cihazId: String
    public var platform: String   // "mac" | "android"
    public var model: String?
    public var ozellikler: [String]?   // bolum 26.4; yoksa alan yazilmaz
    public init(ad: String, surum: String, protokol: Int = 1, cihazId: String, platform: String, model: String? = nil, ozellikler: [String]? = nil) {
        self.ad = ad; self.surum = surum; self.protokol = protokol; self.cihazId = cihazId
        self.platform = platform; self.model = model; self.ozellikler = ozellikler
    }
}

public enum PeerCommand: String, Codable, Sendable { case yenile, kilitle, uyut, uyandir }
public enum PeerCommandResult: String, Codable, Sendable { case tamam, kapali, hata }

public struct PeerError: Codable, Equatable, Sendable {
    public var kod: String
    public var mesaj: String?
    public init(kod: String, mesaj: String? = nil) { self.kod = kod; self.mesaj = mesaj }
}

public enum PeerMessage: Equatable, Sendable {
    case hello(PeerHello)
    case ping
    case pong
    case stats(Snapshot)
    case sub(aralikSn: Int)
    case cmd(PeerCommand)
    case macState(kilitli: Bool, ekranKapali: Bool, uykuyaGidiyor: Bool)
    case cmdResult(eylem: PeerCommand, sonuc: PeerCommandResult)
    case error(PeerError)
    // Telefon: izinler, arama, kisiler, arama gecmisi, bildirimler (docs/protokol.md bolum 10).
    case permState(PermState)
    case callState(CallState)
    case callAnswer, callReject, callHangup
    case callDial(numara: String)
    case contactsSync(ContactsSync)
    case contactsPage(ContactsPage)
    case contactsChanged
    case callLogSync(CallLogSync)
    case callLogPage(CallLogPage)
    case callLogChanged
    case notifList([PhoneNotification])
    case notifPosted(PhoneNotification)
    case notifRemoved(anahtar: String)
    case notifDismiss(anahtar: String)
    case notifClear
    case notifReply(anahtar: String, metin: String)
    case notifResult(anahtar: String, sonuc: NotifResult)
    case aiState([AIWireProvider])
    /// tel->mac: AI verisini yenilet (bolum 12). `zorla`: gercek yenileme (en cok 15 sn'de bir).
    case aiSync(zorla: Bool)
    // Aktar: dosya aktarimi kontrol mesajlari (docs/protokol.md bolum 13).
    case aktarTeklif(AktarTeklif)
    case aktarYanit(AktarYanit)
    case aktarIptal(AktarIptal)
    case aktarBitti(AktarBitti)
    // Gunluk kolayliklar (docs/protokol.md bolum 18).
    case pano(PanoMesaj)
    case linkAc(url: String)
    case bul(sure: Int?)
    case bulDur
    case medyaDurum(MedyaDurum)
    case medyaKomut(MedyaKomut)
    // Dosyalar, yedekleme, SMS (docs/protokol.md bolum 19).
    case dosyaListe(DosyaListe)
    case dosyaSayfa(DosyaSayfa)
    case dosyaIste(yollar: [String])
    case dosyaKucuk(DosyaKucuk)
    case yedekDurum(YedekDurum)
    case smsKonusmalar(SmsKonusmalarIstek)
    case smsKonusmaSayfa(SmsKonusmaSayfa)
    case smsMesajlar(SmsMesajlarIstek)
    case smsMesajSayfa(SmsMesajSayfa)
    case smsGelen(SmsGelen)
    case smsGonder(SmsGonder)
    case smsSonuc(SmsSonuc)
    // Telefon kontrolu (docs/protokol.md bolum 21).
    case telCmd(TelEylem)
    case telCmdResult(eylem: TelEylem, sonuc: TelSonuc)
    case telState(TelState)
    // Kamera, tarama, kumanda (docs/protokol.md bolum 22).
    case kameraAc(KameraAc)
    case kameraDurum(KameraDurum)
    case kameraAyar(KameraAyar)
    case kameraKapat
    case kameraFoto(istekId: String)
    case taraIste
    case kumandaFare(dx: Double, dy: Double)
    case kumandaTik(KumandaTik)
    case kumandaKaydir(dx: Double, dy: Double)
    case kumandaKlavye(KumandaKlavye)
    case kumandaDurum(izin: Bool)
    case kumandaMutlak(KumandaMutlak)
    // Mac telefonda (docs/protokol.md bolum 23).
    case macNotif(MacNotif)
    case macdosyaListe(DosyaListe)
    case macdosyaSayfa(DosyaSayfa)
    case macdosyaIste(yollar: [String])
    case macdosyaKucuk(DosyaKucuk)
    case macdosyaOnizle(MacDosyaOnizle)
    case macdosyaOnizleme(MacDosyaOnizleme)
    case ekranIste(EkranIste)
    case ekranGoruntu(EkranGoruntu)
    case konumIste
    case konum(TelKonum)
    // QR eslesme (bolum 24): telefon -> mac kanit (base64url HMAC), mac -> telefon onay.
    case eslesQr(kanit: String)
    case eslesTamam
    // Eslesmeyi sildi (bolum 26.4); iki yon, alansiz.
    case eslesUnut

    public var type: String {
        switch self {
        case .hello: "hello"
        case .ping: "ping"
        case .pong: "pong"
        case .stats: "stats"
        case .sub: "sub"
        case .cmd: "cmd"
        case .macState: "mac.state"
        case .cmdResult: "cmd.result"
        case .error: "error"
        case .permState: "perm.state"
        case .callState: "call.state"
        case .callAnswer: "call.answer"
        case .callReject: "call.reject"
        case .callHangup: "call.hangup"
        case .callDial: "call.dial"
        case .contactsSync: "contacts.sync"
        case .contactsPage: "contacts.page"
        case .contactsChanged: "contacts.changed"
        case .callLogSync: "calllog.sync"
        case .callLogPage: "calllog.page"
        case .callLogChanged: "calllog.changed"
        case .notifList: "notif.list"
        case .notifPosted: "notif.posted"
        case .notifRemoved: "notif.removed"
        case .notifDismiss: "notif.dismiss"
        case .notifClear: "notif.clear"
        case .notifReply: "notif.reply"
        case .notifResult: "notif.result"
        case .aiState: "ai.state"
        case .aiSync: "ai.sync"
        case .aktarTeklif: "aktar.teklif"
        case .aktarYanit: "aktar.yanit"
        case .aktarIptal: "aktar.iptal"
        case .aktarBitti: "aktar.bitti"
        case .pano: "pano"
        case .linkAc: "link.ac"
        case .bul: "bul"
        case .bulDur: "bul.dur"
        case .medyaDurum: "medya.durum"
        case .medyaKomut: "medya.komut"
        case .dosyaListe: "dosya.liste"
        case .dosyaSayfa: "dosya.sayfa"
        case .dosyaIste: "dosya.iste"
        case .dosyaKucuk: "dosya.kucuk"
        case .yedekDurum: "yedek.durum"
        case .smsKonusmalar: "sms.konusmalar"
        case .smsKonusmaSayfa: "sms.konusmaSayfa"
        case .smsMesajlar: "sms.mesajlar"
        case .smsMesajSayfa: "sms.mesajSayfa"
        case .smsGelen: "sms.gelen"
        case .smsGonder: "sms.gonder"
        case .smsSonuc: "sms.sonuc"
        case .telCmd: "tel.cmd"
        case .telCmdResult: "tel.cmd.result"
        case .telState: "tel.state"
        case .kameraAc: "kamera.ac"
        case .kameraDurum: "kamera.durum"
        case .kameraAyar: "kamera.ayar"
        case .kameraKapat: "kamera.kapat"
        case .kameraFoto: "kamera.foto"
        case .taraIste: "tara.iste"
        case .kumandaFare: "kumanda.fare"
        case .kumandaTik: "kumanda.tik"
        case .kumandaKaydir: "kumanda.kaydir"
        case .kumandaKlavye: "kumanda.klavye"
        case .kumandaDurum: "kumanda.durum"
        case .kumandaMutlak: "kumanda.mutlak"
        case .macNotif: "mac.notif"
        case .macdosyaListe: "macdosya.liste"
        case .macdosyaSayfa: "macdosya.sayfa"
        case .macdosyaIste: "macdosya.iste"
        case .macdosyaKucuk: "macdosya.kucuk"
        case .macdosyaOnizle: "macdosya.onizle"
        case .macdosyaOnizleme: "macdosya.onizleme"
        case .ekranIste: "ekran.iste"
        case .ekranGoruntu: "ekran.goruntu"
        case .konumIste: "konum.iste"
        case .konum: "konum"
        case .eslesQr: "esles.qr"
        case .eslesTamam: "esles.tamam"
        case .eslesUnut: "esles.unut"
        }
    }
}

/// `{"t":..., "id":...}` zarfi + mesaj.
public struct PeerEnvelope: Codable, Equatable, Sendable {
    public var id: Int?
    public var message: PeerMessage

    public init(_ message: PeerMessage, id: Int? = nil) { self.message = message; self.id = id }

    private enum Keys: String, CodingKey { case t, id, snap, aralikSn, eylem, sonuc, kilitli, ekranKapali, uykuyaGidiyor, numara, bildirimler, bildirim, anahtar, metin, saglayicilar, zorla, url, sure, yollar, istekId, dx, dy, izin, kanit }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        let t = try c.decode(String.self, forKey: .t)
        id = try c.decodeIfPresent(Int.self, forKey: .id)
        switch t {
        case "hello": message = .hello(try PeerHello(from: decoder))
        case "ping": message = .ping
        case "pong": message = .pong
        case "stats": message = .stats(try c.decode(Snapshot.self, forKey: .snap))
        case "sub":
            let n = try c.decode(Int.self, forKey: .aralikSn)
            message = .sub(aralikSn: min(60, max(1, n)))
        case "cmd": message = .cmd(try c.decode(PeerCommand.self, forKey: .eylem))
        case "mac.state":
            message = .macState(kilitli: try c.decode(Bool.self, forKey: .kilitli),
                                ekranKapali: try c.decode(Bool.self, forKey: .ekranKapali),
                                uykuyaGidiyor: try c.decodeIfPresent(Bool.self, forKey: .uykuyaGidiyor) ?? false)
        case "cmd.result":
            message = .cmdResult(eylem: try c.decode(PeerCommand.self, forKey: .eylem),
                                 sonuc: try c.decode(PeerCommandResult.self, forKey: .sonuc))
        case "error": message = .error(try PeerError(from: decoder))
        case "perm.state": message = .permState(try PermState(from: decoder))
        case "call.state": message = .callState(try CallState(from: decoder))
        case "call.answer": message = .callAnswer
        case "call.reject": message = .callReject
        case "call.hangup": message = .callHangup
        case "call.dial": message = .callDial(numara: try c.decode(String.self, forKey: .numara))
        case "contacts.sync": message = .contactsSync(try ContactsSync(from: decoder))
        case "contacts.page": message = .contactsPage(try ContactsPage(from: decoder))
        case "contacts.changed": message = .contactsChanged
        case "calllog.sync": message = .callLogSync(try CallLogSync(from: decoder))
        case "calllog.page": message = .callLogPage(try CallLogPage(from: decoder))
        case "calllog.changed": message = .callLogChanged
        case "notif.list": message = .notifList(try c.decode([PhoneNotification].self, forKey: .bildirimler))
        case "notif.posted": message = .notifPosted(try c.decode(PhoneNotification.self, forKey: .bildirim))
        case "notif.removed": message = .notifRemoved(anahtar: try c.decode(String.self, forKey: .anahtar))
        case "notif.dismiss": message = .notifDismiss(anahtar: try c.decode(String.self, forKey: .anahtar))
        case "notif.clear": message = .notifClear
        case "notif.reply":
            message = .notifReply(anahtar: try c.decode(String.self, forKey: .anahtar), metin: try c.decode(String.self, forKey: .metin))
        case "ai.state": message = .aiState(try c.decode([AIWireProvider].self, forKey: .saglayicilar))
        case "ai.sync": message = .aiSync(zorla: try c.decodeIfPresent(Bool.self, forKey: .zorla) ?? false)
        case "aktar.teklif": message = .aktarTeklif(try AktarTeklif(from: decoder))
        case "aktar.yanit": message = .aktarYanit(try AktarYanit(from: decoder))
        case "aktar.iptal": message = .aktarIptal(try AktarIptal(from: decoder))
        case "aktar.bitti": message = .aktarBitti(try AktarBitti(from: decoder))
        case "pano": message = .pano(try PanoMesaj(from: decoder))
        case "link.ac": message = .linkAc(url: try c.decode(String.self, forKey: .url))
        case "bul": message = .bul(sure: try c.decodeIfPresent(Int.self, forKey: .sure).map { min(BulSinir.enFazlaSn, max(1, $0)) })
        case "bul.dur": message = .bulDur
        case "medya.durum": message = .medyaDurum(try MedyaDurum(from: decoder))
        case "medya.komut": message = .medyaKomut(try c.decode(MedyaKomut.self, forKey: .eylem))
        case "dosya.liste": message = .dosyaListe(try DosyaListe(from: decoder))
        case "dosya.sayfa": message = .dosyaSayfa(try DosyaSayfa(from: decoder))
        case "dosya.iste": message = .dosyaIste(yollar: try c.decode([String].self, forKey: .yollar))
        case "dosya.kucuk": message = .dosyaKucuk(try DosyaKucuk(from: decoder))
        case "yedek.durum": message = .yedekDurum(try YedekDurum(from: decoder))
        case "sms.konusmalar": message = .smsKonusmalar(try SmsKonusmalarIstek(from: decoder))
        case "sms.konusmaSayfa": message = .smsKonusmaSayfa(try SmsKonusmaSayfa(from: decoder))
        case "sms.mesajlar": message = .smsMesajlar(try SmsMesajlarIstek(from: decoder))
        case "sms.mesajSayfa": message = .smsMesajSayfa(try SmsMesajSayfa(from: decoder))
        case "sms.gelen": message = .smsGelen(try SmsGelen(from: decoder))
        case "sms.gonder": message = .smsGonder(try SmsGonder(from: decoder))
        case "sms.sonuc": message = .smsSonuc(try SmsSonuc(from: decoder))
        case "tel.cmd": message = .telCmd(try c.decode(TelEylem.self, forKey: .eylem))
        case "tel.cmd.result":
            message = .telCmdResult(eylem: try c.decode(TelEylem.self, forKey: .eylem), sonuc: try c.decode(TelSonuc.self, forKey: .sonuc))
        case "tel.state": message = .telState(try TelState(from: decoder))
        case "kamera.ac": message = .kameraAc(try KameraAc(from: decoder))
        case "kamera.durum": message = .kameraDurum(try KameraDurum(from: decoder))
        case "kamera.ayar": message = .kameraAyar(try KameraAyar(from: decoder))
        case "kamera.kapat": message = .kameraKapat
        case "kamera.foto": message = .kameraFoto(istekId: try c.decode(String.self, forKey: .istekId))
        case "tara.iste": message = .taraIste
        case "kumanda.fare":
            message = .kumandaFare(dx: try c.decode(Double.self, forKey: .dx), dy: try c.decode(Double.self, forKey: .dy))
        case "kumanda.tik": message = .kumandaTik(try KumandaTik(from: decoder))
        case "kumanda.kaydir":
            message = .kumandaKaydir(dx: try c.decode(Double.self, forKey: .dx), dy: try c.decode(Double.self, forKey: .dy))
        case "kumanda.klavye": message = .kumandaKlavye(try KumandaKlavye(from: decoder))
        case "kumanda.durum": message = .kumandaDurum(izin: try c.decode(Bool.self, forKey: .izin))
        case "kumanda.mutlak": message = .kumandaMutlak(try KumandaMutlak(from: decoder))
        case "mac.notif": message = .macNotif(try MacNotif(from: decoder))
        case "macdosya.liste": message = .macdosyaListe(try DosyaListe(from: decoder))
        case "macdosya.sayfa": message = .macdosyaSayfa(try DosyaSayfa(from: decoder))
        case "macdosya.iste": message = .macdosyaIste(yollar: try c.decode([String].self, forKey: .yollar))
        case "macdosya.kucuk": message = .macdosyaKucuk(try DosyaKucuk(from: decoder))
        case "macdosya.onizle": message = .macdosyaOnizle(try MacDosyaOnizle(from: decoder))
        case "macdosya.onizleme": message = .macdosyaOnizleme(try MacDosyaOnizleme(from: decoder))
        case "ekran.iste": message = .ekranIste(try EkranIste(from: decoder))
        case "ekran.goruntu": message = .ekranGoruntu(try EkranGoruntu(from: decoder))
        case "konum.iste": message = .konumIste
        case "konum": message = .konum(try TelKonum(from: decoder))
        case "esles.qr": message = .eslesQr(kanit: try c.decode(String.self, forKey: .kanit))
        case "esles.tamam": message = .eslesTamam
        case "esles.unut": message = .eslesUnut
        case "notif.result":
            message = .notifResult(anahtar: try c.decode(String.self, forKey: .anahtar), sonuc: try c.decode(NotifResult.self, forKey: .sonuc))
        default: throw PeerMessageError.bilinmeyenTip(t)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(message.type, forKey: .t)
        try c.encodeIfPresent(id, forKey: .id)
        switch message {
        case .hello(let h): try h.encode(to: encoder)
        case .ping, .pong: break
        case .stats(let s): try c.encode(s, forKey: .snap)
        case .sub(let n): try c.encode(n, forKey: .aralikSn)
        case .cmd(let e): try c.encode(e, forKey: .eylem)
        case .macState(let k, let e, let u):
            try c.encode(k, forKey: .kilitli); try c.encode(e, forKey: .ekranKapali); try c.encode(u, forKey: .uykuyaGidiyor)
        case .cmdResult(let e, let r): try c.encode(e, forKey: .eylem); try c.encode(r, forKey: .sonuc)
        case .error(let e): try e.encode(to: encoder)
        case .permState(let p): try p.encode(to: encoder)
        case .callState(let s): try s.encode(to: encoder)
        case .callAnswer, .callReject, .callHangup, .contactsChanged, .callLogChanged, .notifClear: break
        case .callDial(let n): try c.encode(n, forKey: .numara)
        case .contactsSync(let v): try v.encode(to: encoder)
        case .contactsPage(let v): try v.encode(to: encoder)
        case .callLogSync(let v): try v.encode(to: encoder)
        case .callLogPage(let v): try v.encode(to: encoder)
        case .notifList(let l): try c.encode(l, forKey: .bildirimler)
        case .notifPosted(let n): try c.encode(n, forKey: .bildirim)
        case .notifRemoved(let a), .notifDismiss(let a): try c.encode(a, forKey: .anahtar)
        case .notifReply(let a, let m): try c.encode(a, forKey: .anahtar); try c.encode(m, forKey: .metin)
        case .notifResult(let a, let r): try c.encode(a, forKey: .anahtar); try c.encode(r, forKey: .sonuc)
        case .aiState(let l): try c.encode(l, forKey: .saglayicilar)
        case .aiSync(let z): if z { try c.encode(true, forKey: .zorla) }
        case .aktarTeklif(let v): try v.encode(to: encoder)
        case .aktarYanit(let v): try v.encode(to: encoder)
        case .aktarIptal(let v): try v.encode(to: encoder)
        case .aktarBitti(let v): try v.encode(to: encoder)
        case .pano(let v): try v.encode(to: encoder)
        case .linkAc(let u): try c.encode(u, forKey: .url)
        case .bul(let n): try c.encodeIfPresent(n, forKey: .sure)
        case .bulDur: break
        case .medyaDurum(let v): try v.encode(to: encoder)
        case .medyaKomut(let e): try c.encode(e, forKey: .eylem)
        case .dosyaListe(let v): try v.encode(to: encoder)
        case .dosyaSayfa(let v): try v.encode(to: encoder)
        case .dosyaIste(let y): try c.encode(y, forKey: .yollar)
        case .dosyaKucuk(let v): try v.encode(to: encoder)
        case .yedekDurum(let v): try v.encode(to: encoder)
        case .smsKonusmalar(let v): try v.encode(to: encoder)
        case .smsKonusmaSayfa(let v): try v.encode(to: encoder)
        case .smsMesajlar(let v): try v.encode(to: encoder)
        case .smsMesajSayfa(let v): try v.encode(to: encoder)
        case .smsGelen(let v): try v.encode(to: encoder)
        case .smsGonder(let v): try v.encode(to: encoder)
        case .smsSonuc(let v): try v.encode(to: encoder)
        case .telCmd(let e): try c.encode(e, forKey: .eylem)
        case .telCmdResult(let e, let r): try c.encode(e, forKey: .eylem); try c.encode(r, forKey: .sonuc)
        case .telState(let v): try v.encode(to: encoder)
        case .kameraAc(let v): try v.encode(to: encoder)
        case .kameraDurum(let v): try v.encode(to: encoder)
        case .kameraAyar(let v): try v.encode(to: encoder)
        case .kameraKapat, .taraIste: break
        case .kameraFoto(let i): try c.encode(i, forKey: .istekId)
        case .kumandaFare(let x, let y), .kumandaKaydir(let x, let y):
            try c.encode(x, forKey: .dx); try c.encode(y, forKey: .dy)
        case .kumandaTik(let v): try v.encode(to: encoder)
        case .kumandaKlavye(let v): try v.encode(to: encoder)
        case .kumandaDurum(let i): try c.encode(i, forKey: .izin)
        case .kumandaMutlak(let v): try v.encode(to: encoder)
        case .macNotif(let v): try v.encode(to: encoder)
        case .macdosyaListe(let v): try v.encode(to: encoder)
        case .macdosyaSayfa(let v): try v.encode(to: encoder)
        case .macdosyaIste(let y): try c.encode(y, forKey: .yollar)
        case .macdosyaKucuk(let v): try v.encode(to: encoder)
        case .macdosyaOnizle(let v): try v.encode(to: encoder)
        case .macdosyaOnizleme(let v): try v.encode(to: encoder)
        case .ekranIste(let v): try v.encode(to: encoder)
        case .ekranGoruntu(let v): try v.encode(to: encoder)
        case .konumIste: break
        case .konum(let v): try v.encode(to: encoder)
        case .eslesQr(let k): try c.encode(k, forKey: .kanit)
        case .eslesTamam, .eslesUnut: break
        }
    }
}

public enum PeerCodec {
    public static func encode(_ envelope: PeerEnvelope) throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try e.encode(envelope)
    }

    public static func decode(_ data: Data) throws -> PeerEnvelope {
        do { return try JSONDecoder().decode(PeerEnvelope.self, from: data) }
        catch let e as PeerMessageError { throw e }
        catch { throw PeerMessageError.gecersizJSON }
    }
}
