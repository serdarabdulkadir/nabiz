import Foundation
import CryptoKit

// Uzak oda (docs/protokol.md bolum 17): eslesmis iki cihazin ECDH'dan turettigi oda kimligi ve host token'i,
// ve role uzerindeki sanal baglantilar (misafir no = bir sanal TCP akisi). Ag yok: bayt girer, bayt cikar.

public enum UzakOdaKimlik {
    public static let tuz = Data(SHA256.hash(data: Data("nabiz/uzak-oda/v1".utf8)))

    /// okm = HKDF-SHA256(ikm = ECDH, salt = SHA-256("nabiz/uzak-oda/v1"), info = macPub || telefonPub, L = 64).
    /// odaId = base64url(okm[0..18)), hostToken = base64url(okm[18..50)).
    public static func turet(ozel: PeerIdentity, karsiPub: Data, macPub: Data, telefonPub: Data) throws -> (odaId: String, hostToken: String) {
        guard let pub = try? P256.KeyAgreement.PublicKey(x963Representation: karsiPub) else { throw PeerCryptoError.gecersizAnahtar }
        let s = try ozel.privateKey.sharedSecretFromKeyAgreement(with: pub)
        let key = s.hkdfDerivedSymmetricKey(using: SHA256.self, salt: tuz, sharedInfo: macPub + telefonPub, outputByteCount: 64)
        let okm = key.withUnsafeBytes { Data($0) }
        return (Base64URL.encode(okm.prefix(18)), Base64URL.encode(okm.dropFirst(18).prefix(32)))
    }

    /// Mac tarafi: kendi kimligimiz = mac, pinli telefon = karsi.
    public static func macTarafi(kimlik: PeerIdentity, telefonPub: Data) throws -> (odaId: String, hostToken: String) {
        try turet(ozel: kimlik, karsiPub: telefonPub, macPub: kimlik.publicKey, telefonPub: telefonPub)
    }
}

public enum UzakTur: Equatable, Sendable { case nabiz, aktar }

/// Bir misafir no'nun sanal akisi. Her ikili mesaj = bolum 2 cercevesinin YUKU (uzunluk oneki yok).
public final class UzakAkis {
    public let no: UInt32
    /// Misafirden gelen yuk.
    public var onYuk: ((Data) -> Void)?
    /// Misafir ayrildi / oda koptu (biz kapatirsak cagrilmaz).
    public var onKapandi: (() -> Void)?
    public fileprivate(set) var acik = true
    fileprivate weak var hub: UzakOdaHub?

    fileprivate init(no: UInt32, hub: UzakOdaHub) { self.no = no; self.hub = hub }

    public func gonder(_ yuk: Data, tamam: (@Sendable (Bool) -> Void)? = nil) {
        guard acik, let hub else { tamam?(false); return }
        hub.gonderYuk(no: no, yuk: yuk, tamam: tamam)
    }

    /// Hedefli kapatma: `hedef || 0xFF 0x00`. Misafir soketi kapatir. Tekrar cagrilirsa etkisiz.
    public func kapat() {
        guard acik else { return }
        acik = false
        onYuk = nil
        hub?.akisKapandi(self, kapatmaGonder: true)
    }
}

/// Rolenin misafir -> host ikili mesajlarini ve metin kontrollerini sanal akislara dagitir.
/// Tek bir seri baglamdan (ana kuyruk) cagrilmalidir.
public final class UzakOdaHub {
    public static let kapatmaYuku = Data([0xFF, 0x00])

    /// Role cercevesi (`hedef || yuk`) gonderimi; `tamam` herhangi bir kuyrukta cagrilabilir.
    public var gonder: ((Data, (@Sendable (Bool) -> Void)?) -> Void)?
    /// Ilk mesaja gore yeni akis: isleyiciyi (onYuk, onKapandi) AYNI cagri icinde baglamali; ilk mesaj hemen ardindan verilir.
    public var onYeni: ((UzakAkis, UzakTur) -> Void)?

    private var akislar: [UInt32: UzakAkis] = [:]

    public init() {}

    public var akisSayisi: Int { akislar.count }

    /// Roleden gelen ikili mesaj: `misafirNo(4) || yuk`.
    public func ikili(_ veri: Data) {
        guard let (no, yuk) = BulutOdaRole.misafirCercevesiCoz(veri), !yuk.isEmpty,
              yuk.count <= PeerFrame.maxPayload else { return }
        if let a = akislar[no] { a.onYuk?(yuk); return }
        guard let tur = Self.ilkMesajTuru(yuk) else { return }   // taninmayan ilk mesaj: yok say
        let a = UzakAkis(no: no, hub: self)
        akislar[no] = a
        onYeni?(a, tur)
        if a.acik { a.onYuk?(yuk) }
    }

    /// Roleden gelen metin: `ayrildi` o misafirin akisini kapatir; `katildi` ayni no'da kalmis eski akisi dusurur.
    public func metin(_ s: String) {
        guard let d = s.data(using: .utf8), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let t = o["t"] as? String, let n = o["no"] as? Int, n >= 0, n <= Int(UInt32.max) else { return }
        guard t == "ayrildi" || t == "katildi", let a = akislar[UInt32(n)] else { return }
        akislar[UInt32(n)] = nil
        a.acik = false
        a.onYuk = nil
        let k = a.onKapandi; a.onKapandi = nil
        k?()
    }

    /// Role baglantisi koptu: tum akislar kapanir.
    public func koptu() {
        let hepsi = akislar.values
        akislar = [:]
        for a in hepsi {
            a.acik = false; a.onYuk = nil
            let k = a.onKapandi; a.onKapandi = nil
            k?()
        }
    }

    // MARK: Ic

    fileprivate func gonderYuk(no: UInt32, yuk: Data, tamam: (@Sendable (Bool) -> Void)?) {
        guard let gonder else { tamam?(false); return }
        gonder(BulutOdaRole.hostCercevesi(hedef: no, yuk: yuk), tamam)
    }

    fileprivate func akisKapandi(_ a: UzakAkis, kapatmaGonder: Bool) {
        if akislar[a.no] === a { akislar[a.no] = nil }
        a.onKapandi = nil
        if kapatmaGonder { gonder?(BulutOdaRole.hostCercevesi(hedef: a.no, yuk: Self.kapatmaYuku), nil) }
    }

    /// Duz JSON `{"t":"hs",...}` -> Nabiz oturumu, `{"t":"aktar.baglan",...}` -> Aktar veri kanali, baska -> nil.
    static func ilkMesajTuru(_ yuk: Data) -> UzakTur? {
        guard yuk.first == 0x7B, yuk.count <= 4096,
              let o = try? JSONSerialization.jsonObject(with: yuk) as? [String: Any], let t = o["t"] as? String else { return nil }
        switch t {
        case "hs": return .nabiz
        case "aktar.baglan", "kamera.baglan": return .aktar   // kamera akisi Aktar dinleyicisinde ayrilir (bolum 22.1)
        default: return nil
        }
    }
}
