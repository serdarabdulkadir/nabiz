import Foundation

// Belirtim: docs/protokol.md bolum 3-6.
// El sikisma -> SAS onayi -> sifreli oturum durum makinesi. Ag yok: bayt girer, cerceveli bayt cikar.

public enum PeerSessionState: Equatable, Sendable {
    case baslangic, elSikismaBekliyor, sasBekliyor, kurulu, kapali
}

public enum PeerSessionError: Error, Equatable, Sendable {
    case yanlisDurum
    case gecersizElSikisma
    case surumUyusmuyor(Int)   // karsi tarafin protokol surumu
    case ayniRol
    case anahtarUyusmuyor      // sabitlenmis anahtar ile gelen anahtar farkli
    case sasReddedildi
    case cerceve(PeerFrameError)
    case sifre(PeerCryptoError)
    case gecersizMesaj
    /// QR eslesme (bolum 24): Mac kaniti reddetti (`error` {kod:"esles_red"}) ya da QR yolunda beklenmeyen adim.
    case eslesReddedildi
    /// SAS / QR onayi beklenirken biriken mesajlar tavani asti (DoS korumasi).
    case bekleyenTasti
    /// Taahhutlu eslesme (bolum 25): telefonun acilan nonce'u taahhutle uyusmadi.
    case taahhutUyusmuyor
    /// Taahhutlu eslesme (bolum 25): karsi taraf v2 yerine v1 ile yanit verdi (surum dusurme); sessizce v1'e dusulmez.
    case surumDusurme
}

extension PeerSessionError {
    /// Kullaniciya gosterilecek acik neden (docs/protokol.md bolum 7, Surum uyumsuzlugu). Yoksa nil.
    public var surumMetni: String? {
        if case .surumUyusmuyor(let v) = self {
            return String(localized: "Telefondaki Nabız farklı protokol sürümünde (v\(v)). İki uygulamayı da güncelleyin.")
        }
        if self == .surumDusurme {
            return String(localized: "Mac'teki Nabız'ı güncelle ya da QR ile eşleş.")
        }
        return nil
    }
}

public enum PeerSessionEvent: Equatable, Sendable {
    /// Ilk eslesme: iki ekranda ayni kod gorulup onaylanmali (`confirmSAS`).
    case sasGerekli(code: String, peerKey: Data)
    /// Mac, QR eslesme (bolum 24): pinsiz oturumda telefon `esles.qr` kaniti yolladi. Uygulama jetonla dogrulayip
    /// `confirmQR(accepted:)` cagirir. `peerKey` telefonun acik anahtari.
    case eslesQrKanit(kanit: Data, peerKey: Data)
    /// Sifreli oturum hazir. Uygulama `peerKey`i sabitler (ilk eslesmede).
    case kuruldu(peerKey: Data, peerName: String)
    case mesaj(PeerEnvelope)
    /// Dogrulanmis ama taninmayan mesaj tipi (olumcul degil; `error` {kod:"bilinmeyen_tip"} ile yanitlanir).
    case bilinmeyenTip(String)
    case kapandi(PeerSessionError)
    /// Mac: pinsiz telefon eski (v1, taahhutsuz) el sikismayla geldi ve QR yok; kod gosterilmez, yalniz `esles.qr` beklenir.
    case taahhutsuzTelefon
}

public struct PeerSessionOutput: Equatable, Sendable {
    /// Karsi tarafa sirayla yazilacak, uzunluk onekli cerceveler.
    public var frames: [Data] = []
    public var events: [PeerSessionEvent] = []
    public init() {}
}

struct PeerHandshake: Codable, Equatable {
    var t = "hs"
    var v: Int
    var rol: String
    var pub: String        // base64, 65 bayt X9.63
    var nonce: String?     // base64, 16 bayt (v1 ve Mac); v2 telefonda yok
    var taahhut: String?   // base64, 32 bayt (yalniz v2 telefon)
    var ad: String
}

/// Gelen el sikisma / hs.ac cercevesi: alanlar gevsek okunur, kurallari PeerSession uygular.
private struct PeerGelenHs: Decodable {
    var t: String
    var v: Int?
    var rol: String?
    var pub: String?
    var nonce: String?
    var taahhut: String?
    var ad: String?
}

private struct PeerHsAc: Codable {
    var t = "hs.ac"
    var nonce: String
}

public struct PeerSession: Sendable {
    /// v1: nonce hs icinde (pinli / QR). v2: telefon taahhut yollar, nonce'u hs.ac ile acar (bolum 25).
    public static let protocolVersion = 1
    public static let protocolVersionV2 = 2
    /// SAS / QR onayi beklenirken tutulan mesaj tavani: adet ve toplam duz metin bayti. Asilirsa oturum kapanir.
    public static let heldMaxCount = 16
    public static let heldMaxBytes = 1 << 20

    /// Karsi tarafin anahtari geldi ve sabitlenmis anahtarla ayni (aday onceligi, PeerSlots).
    public var pinliEslesti: Bool { etkinPin != nil && !peerKey.isEmpty && peerKey == etkinPin }

    /// El sikismada gelen karsi acik anahtar; henuz gelmediyse bos.
    public var karsiAnahtar: Data { peerKey }

    public private(set) var state: PeerSessionState = .baslangic
    public let role: PeerRole

    private let identity: PeerIdentity
    private let hello: PeerHello
    private let pinnedPeerKey: Data?
    /// Mac, coklu es (bolum 26): pinli anahtar kumesi. `pinnedPeerKey` ile birlikte taninan anahtarlar.
    private let pinliKume: Set<Data>
    /// Mac: listede olmayan anahtar yeni es olarak kabul edilebilir (eslesme ekrani acik, yerel ag, liste dolu degil).
    private let yeniEsKabul: Bool
    /// El sikismada belirlenen gecerli pin: karsi anahtar taninan bir pinse o, degilse (ya da pinsiz) nil.
    private var etkinPin: Data?
    private let localNonce: Data
    private var buffer = PeerFrameBuffer()
    private var cipher: PeerCipher?
    private var sessionKeys: PeerSessionKeys?
    private var peerKey = Data()
    private var peerName = ""
    private var held: [PeerEnvelope] = [] { didSet { if held.isEmpty { heldBytes = 0 } } }
    private var heldBytes = 0
    /// Dogrulanmamis esten gelen `esles.unut`: eslesme tamamlanana dek bekletilir (bolum 26.4); red / kapanista dusar.
    private var bekleyenUnut: PeerEnvelope?
    /// Telefon, QR eslesme: QR'daki tek kullanimlik jeton (bolum 24). `pinnedPeerKey` = QR `pk`.
    private let qrJeton: Data?
    /// Mac, QR eslesme: QR ekrani acik. Sabitlenmis anahtar uyusmasa da oturum kapanmaz, yalniz `esles.qr` ile kurulur.
    private let qrKabul: Bool
    /// Bu oturum yalniz QR kanitiyla kurulabilir (SAS onayi yok).
    private var yalnizQR = false
    private var qrKanitGeldi = false
    /// Taahhutlu el sikisma (bolum 25): telefon pinsiz ve QR'siz ise v2.
    private var v2: Bool { role == .telefon && pinnedPeerKey == nil && qrJeton == nil }
    /// Mac: telefon v2 hs yolladi, kendi hs'ini yolladi; telefonun hs.ac'ini bekliyor.
    private var bekleyenTaahhut: (pub: Data, taahhut: Data, ad: String)?
    private var karsiHsGeldi = false

    /// `pinnedPeerKey`: onceden eslesmis karsi tarafin acik anahtari (yoksa ilk eslesme, SAS gerekir).
    public init(role: PeerRole, identity: PeerIdentity, hello: PeerHello,
                pinnedPeerKey: Data? = nil, nonce: Data = PeerCrypto.randomNonce(),
                qrJeton: Data? = nil, qrKabul: Bool = false,
                pinliKume: Set<Data> = [], yeniEsKabul: Bool = false
) {
        self.role = role; self.identity = identity; self.hello = hello
        self.pinnedPeerKey = pinnedPeerKey; self.localNonce = nonce
        self.etkinPin = pinnedPeerKey
        self.pinliKume = role == .mac ? pinliKume : []
        self.yeniEsKabul = role == .mac && yeniEsKabul
        self.qrJeton = role == .telefon ? qrJeton : nil
        self.qrKabul = role == .mac && qrKabul
    }

    /// Baglanti kurulunca iki taraf da cagirir; ilk cerceveyi (el sikisma) uretir.
    public mutating func start() -> PeerSessionOutput {
        var out = PeerSessionOutput()
        guard state == .baslangic else { return fail(.yanlisDurum) }
        // Mac hs'ini telefondan ONCE yollamaz (bolum 25): telefonun hs'i gelince yanit verir.
        guard role == .telefon else { state = .elSikismaBekliyor; return out }
        let hs: PeerHandshake
        if v2 {
            hs = PeerHandshake(v: Self.protocolVersionV2, rol: role.rawValue,
                               pub: identity.publicKey.base64EncodedString(), nonce: nil,
                               taahhut: PeerCrypto.taahhut(telefonPub: identity.publicKey, telefonNonce: localNonce).base64EncodedString(),
                               ad: hello.ad)
        } else {
            hs = macHsYaz(v: Self.protocolVersion)
        }
        guard let f = encodeHs(hs) else { return fail(.gecersizElSikisma) }
        out.frames.append(f)
        state = .elSikismaBekliyor
        return out
    }

    private func macHsYaz(v: Int) -> PeerHandshake {
        PeerHandshake(v: v, rol: role.rawValue, pub: identity.publicKey.base64EncodedString(),
                      nonce: localNonce.base64EncodedString(), taahhut: nil, ad: hello.ad)
    }

    private func encodeHs(_ hs: PeerHandshake) -> Data? {
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]
        guard let json = try? e.encode(hs) else { return nil }
        return try? PeerFrame.encode(json)
    }

    /// Aginizdan gelen ham baytlar (parca olabilir).
    public mutating func receive(_ bytes: Data) -> PeerSessionOutput {
        var out = PeerSessionOutput()
        guard state != .kapali else { return out }
        let frames: [Data]
        do { frames = try buffer.append(bytes) }
        catch let e as PeerFrameError { return fail(.cerceve(e)) }
        catch { return fail(.gecersizMesaj) }
        for frame in frames {
            guard state != .kapali else { break }
            handle(frame, into: &out)
        }
        return out
    }

    /// Kullanici SAS kodunu iki ekranda karsilastirip karar verdi.
    public mutating func confirmSAS(accepted: Bool) -> PeerSessionOutput {
        guard state == .sasBekliyor, !yalnizQR else { return fail(.yanlisDurum) }
        guard accepted else { return fail(.sasReddedildi) }
        var out = PeerSessionOutput()
        establish(into: &out)
        for env in held where state == .kurulu { out.events.append(.mesaj(env)) }
        held = []
        bekleyenUnutuIlet(&out)
        return out
    }

    /// Mac, QR eslesme (bolum 24): uygulama `esles.qr` kanitini jetonla dogruladi. Kabulde `esles.tamam` + `hello`
    /// gider ve oturum SAS'siz kurulur; redde `error` {kod:"esles_red"} gider ve oturum kapanir.
    public mutating func confirmQR(accepted: Bool) -> PeerSessionOutput {
        guard role == .mac, state == .sasBekliyor, qrKanitGeldi else { return fail(.yanlisDurum) }
        var out = PeerSessionOutput()
        guard accepted else {
            if let f = sealFrame(PeerEnvelope(.error(PeerError(kod: "esles_red")))) { out.frames.append(f) }
            return merge(out, fail(.eslesReddedildi))
        }
        if let f = sealFrame(PeerEnvelope(.eslesTamam)) { out.frames.append(f) }
        establish(into: &out)
        for env in held where state == .kurulu { out.events.append(.mesaj(env)) }
        held = []
        bekleyenUnutuIlet(&out)
        return out
    }

    /// Aktar veri baglantisi anahtarlari icin oturum malzemesi: `okm[0..64)` = macToPhone || phoneToMac
    /// (docs/protokol.md bolum 13). Yalniz kurulu oturumda; aksi halde nil.
    public var aktarKeyMaterial: Data? {
        guard state == .kurulu, let k = sessionKeys else { return nil }
        return k.macToPhone.withUnsafeBytes { Data($0) } + k.phoneToMac.withUnsafeBytes { Data($0) }
    }

    /// Kurulu oturumda mesaj gonderir; cerceveli bayt dondurur.
    public mutating func send(_ envelope: PeerEnvelope) throws -> Data {
        guard state == .kurulu else { throw PeerSessionError.yanlisDurum }
        do {
            let packet = try cipher!.seal(try PeerCodec.encode(envelope))
            return try PeerFrame.encode(packet)
        } catch let e as PeerCryptoError { throw PeerSessionError.sifre(e) }
        catch let e as PeerFrameError { throw PeerSessionError.cerceve(e) }
        catch { throw PeerSessionError.gecersizMesaj }
    }

    // MARK: Ic

    /// Durumdan bagimsiz sifreleme (QR adimlari oturum kurulmadan once gider).
    private mutating func sealFrame(_ envelope: PeerEnvelope) -> Data? {
        guard cipher != nil, let plain = try? PeerCodec.encode(envelope), let packet = try? cipher!.seal(plain) else { return nil }
        return try? PeerFrame.encode(packet)
    }

    private mutating func fail(_ error: PeerSessionError) -> PeerSessionOutput {
        state = .kapali; cipher = nil; sessionKeys = nil; held = []; bekleyenUnut = nil
        var out = PeerSessionOutput()
        out.events.append(.kapandi(error))
        return out
    }

    private mutating func establish(into out: inout PeerSessionOutput) {
        state = .kurulu
        if let frame = try? send(PeerEnvelope(.hello(hello))) { out.frames.append(frame) }
        out.events.append(.kuruldu(peerKey: peerKey, peerName: peerName))
    }

    private mutating func handle(_ frame: Data, into out: inout PeerSessionOutput) {
        switch state {
        case .baslangic, .kapali: out = merge(out, fail(.yanlisDurum))
        case .elSikismaBekliyor: handleHandshake(frame, into: &out)
        case .sasBekliyor, .kurulu: handleEncrypted(frame, into: &out)
        }
    }

    private func merge(_ a: PeerSessionOutput, _ b: PeerSessionOutput) -> PeerSessionOutput {
        var r = a; r.frames += b.frames; r.events += b.events; return r
    }

    private mutating func handleHandshake(_ frame: Data, into out: inout PeerSessionOutput) {
        guard let hs = try? JSONDecoder().decode(PeerGelenHs.self, from: frame) else {
            out = merge(out, fail(.gecersizElSikisma)); return
        }
        // Mac, v2 telefonun hs.ac'ini bekliyor: baska hicbir sey kabul edilmez (ikinci hs dahil).
        if let b = bekleyenTaahhut {
            guard hs.t == "hs.ac", let nb = hs.nonce, let nonce = Data(base64Encoded: nb), nonce.count == PeerCrypto.nonceLength,
                  hs.pub == nil, hs.taahhut == nil else { out = merge(out, fail(.gecersizElSikisma)); return }
            guard PeerCrypto.sabitZamanliEsit(PeerCrypto.taahhut(telefonPub: b.pub, telefonNonce: nonce), b.taahhut) else {
                out = merge(out, fail(.taahhutUyusmuyor)); return
            }
            bekleyenTaahhut = nil
            kur(pub: b.pub, ad: b.ad, macNonce: localNonce, phoneNonce: nonce, into: &out)
            return
        }
        guard hs.t == "hs", !karsiHsGeldi, let v = hs.v, let pubB = hs.pub, let pub = Data(base64Encoded: pubB), pub.count == 65,
              let rol = hs.rol, let ad = hs.ad else {
            out = merge(out, fail(.gecersizElSikisma)); return
        }
        karsiHsGeldi = true
        let nonceData = hs.nonce.flatMap { Data(base64Encoded: $0) }
        let taahhutData = hs.taahhut.flatMap { Data(base64Encoded: $0) }
        // Hem nonce hem taahhut, ya da bozuk bicim: reddedilir.
        guard !(hs.nonce != nil && hs.taahhut != nil),
              hs.nonce == nil || nonceData?.count == PeerCrypto.nonceLength,
              hs.taahhut == nil || taahhutData?.count == 32 else { out = merge(out, fail(.gecersizElSikisma)); return }
        if role == .telefon {
            // Telefon: yanit hs'i Mac'ten; v2 telefon v2 yanit ister, sessizce v1'e dusmez.
            if v2 && v == Self.protocolVersion { out = merge(out, fail(.surumDusurme)); return }
            guard v == (v2 ? Self.protocolVersionV2 : Self.protocolVersion) else { out = merge(out, fail(.surumUyusmuyor(v))); return }
        } else {
            guard v == Self.protocolVersion || v == Self.protocolVersionV2 else { out = merge(out, fail(.surumUyusmuyor(v))); return }
        }
        guard rol != role.rawValue, PeerRole(rawValue: rol) != nil else { out = merge(out, fail(.ayniRol)); return }
        if role == .mac, pinliKume.contains(pub) { etkinPin = pub }
        if (etkinPin != nil || !pinliKume.isEmpty), etkinPin != pub {
            // Taninan es(ler) var, bu anahtar onlardan degil. Mac, QR ekrani acik: yalniz QR kanitiyla kabul edilir.
            // Bolum 26: eslesme ekrani acikken yeni es de kabul edilir (pinsiz akis: v2 kod, v1 yalniz esles.qr).
            if qrKabul { yalnizQR = true }
            else if yeniEsKabul { etkinPin = nil }
            else { out = merge(out, fail(.anahtarUyusmuyor)); return }
        }
        if role == .telefon {
            // Mac'in hs'i her zaman nonce tasir, taahhut tasimaz.
            guard let macNonce = nonceData, taahhutData == nil else { out = merge(out, fail(.gecersizElSikisma)); return }
            if v2 {
                guard let f = encodeAc() else { out = merge(out, fail(.gecersizElSikisma)); return }
                out.frames.append(f)
            }
            kur(pub: pub, ad: ad, macNonce: macNonce, phoneNonce: localNonce, into: &out)
            return
        }
        // Mac
        if v == Self.protocolVersionV2 {
            guard let t = taahhutData, nonceData == nil else { out = merge(out, fail(.gecersizElSikisma)); return }
            guard let f = encodeHs(macHsYaz(v: Self.protocolVersionV2)) else { out = merge(out, fail(.gecersizElSikisma)); return }
            out.frames.append(f)
            bekleyenTaahhut = (pub, t, ad)
            return
        }
        guard let phoneNonce = nonceData, taahhutData == nil else { out = merge(out, fail(.gecersizElSikisma)); return }
        if etkinPin == nil && !yalnizQR {
            // Pinsiz telefon v1 (taahhutsuz) ile geldi: 6 haneli kod AKISI BASLAMAZ; yalniz esles.qr ile kurulur.
            yalnizQR = true
            if !qrKabul { out.events.append(.taahhutsuzTelefon) }
        }
        guard let f = encodeHs(macHsYaz(v: Self.protocolVersion)) else { out = merge(out, fail(.gecersizElSikisma)); return }
        out.frames.append(f)
        kur(pub: pub, ad: ad, macNonce: localNonce, phoneNonce: phoneNonce, into: &out)
    }

    private func encodeAc() -> Data? {
        guard let json = try? JSONEncoder().encode(PeerHsAc(nonce: localNonce.base64EncodedString())) else { return nil }
        return try? PeerFrame.encode(json)
    }

    /// Anahtarlari turetir ve el sikismayi bitirir (bolum 4).
    private mutating func kur(pub: Data, ad: String, macNonce: Data, phoneNonce: Data, into out: inout PeerSessionOutput) {
        do {
            let keys = try PeerCrypto.deriveKeys(
                role: role, identity: identity, peerPublicKey: pub,
                macNonce: macNonce, phoneNonce: phoneNonce)
            cipher = PeerCipher(role: role, keys: keys)
            sessionKeys = keys
            peerKey = pub; peerName = ad
            if let jeton = qrJeton, pinnedPeerKey != nil {
                // Telefon, QR: Mac kimligi QR `pk` ile dogrulandi; SAS beklemeden kanit gider, `esles.tamam` beklenir.
                state = .sasBekliyor
                let kanit = EslesQR.kanit(jeton: jeton, telefonPub: identity.publicKey, macPub: pub)
                if let f = sealFrame(PeerEnvelope(.eslesQr(kanit: EslesQR.base64url(kanit)))) { out.frames.append(f) }
            } else if yalnizQR {
                state = .sasBekliyor   // SAS gosterilmez; esles.qr gelmezse uygulamanin zaman asimi kapatir
            } else if etkinPin != nil {
                establish(into: &out)
            } else {
                state = .sasBekliyor
                out.events.append(.sasGerekli(code: keys.sas, peerKey: pub))
            }
        } catch let e as PeerCryptoError {
            out = merge(out, fail(.sifre(e)))
        } catch {
            out = merge(out, fail(.gecersizElSikisma))
        }
    }

    private mutating func handleEncrypted(_ frame: Data, into out: inout PeerSessionOutput) {
        let plain: Data
        do { plain = try cipher!.open(frame) }
        catch let e as PeerCryptoError { out = merge(out, fail(.sifre(e))); return }
        catch { out = merge(out, fail(.gecersizMesaj)); return }
        do {
            let env = try PeerCodec.decode(plain)
            if case .hello(let h) = env.message, h.protokol != Self.protocolVersion {
                out = merge(out, fail(.surumUyusmuyor(h.protokol))); return
            }
            if state == .sasBekliyor {
                if handleQR(env, into: &out) { return }
                guard held.count < Self.heldMaxCount, heldBytes + plain.count <= Self.heldMaxBytes else {
                    out = merge(out, fail(.bekleyenTasti)); return
                }
                held.append(env)
                heldBytes += plain.count
            } else { out.events.append(.mesaj(env)) }
        } catch PeerMessageError.bilinmeyenTip(let t) {
            if state == .kurulu { out.events.append(.bilinmeyenTip(t)) }
        } catch {
            out = merge(out, fail(.gecersizMesaj))
        }
    }

    private mutating func bekleyenUnutuIlet(_ out: inout PeerSessionOutput) {
        if let u = bekleyenUnut, state == .kurulu { out.events.append(.mesaj(u)) }
        bekleyenUnut = nil
    }

    /// QR eslesme adimlari (bolum 24). Islendiyse true.
    private mutating func handleQR(_ env: PeerEnvelope, into out: inout PeerSessionOutput) -> Bool {
        switch env.message {
        case .eslesQr(let k) where role == .mac:
            guard !qrKanitGeldi, held.isEmpty, let kanit = EslesQR.base64urlCoz(k) else {
                out = merge(out, fail(.eslesReddedildi)); return true
            }
            qrKanitGeldi = true
            out.events.append(.eslesQrKanit(kanit: kanit, peerKey: peerKey))
            return true
        case .eslesTamam where role == .telefon && qrJeton != nil:
            establish(into: &out)
            for e in held where state == .kurulu { out.events.append(.mesaj(e)) }
            held = []
            bekleyenUnutuIlet(&out)
            return true
        case .error(let e) where role == .telefon && qrJeton != nil && e.kod == "esles_red":
            out = merge(out, fail(.eslesReddedildi)); return true
        case .eslesUnut:
            // Bolum 26.4: oturum kapanmaz; dogrulanmamis es "eslesme silindi" olayini tetikleyemez. Eslesme
            // tamamlaninca (kuruldu'dan SONRA) iletilir; esles_red / kapanista hic iletilmez.
            bekleyenUnut = env; return true
        default:
            if yalnizQR && !qrKanitGeldi { out = merge(out, fail(.eslesReddedildi)); return true }
            return false
        }
    }
}
