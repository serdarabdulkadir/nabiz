import Foundation

// Aktar sekmesi saf mantigi: kayit listesi kisaltma / temizleme ve onaysiz kabul karari. Arayuz yalniz cizer.

public enum AktarListe {
    /// Gorunen son kayit sayisi (aktif / onay bekleyenler sayilmaz).
    public static let varsayilanLimit = 3

    public struct Sonuc<T> {
        public var gorunen: [T]
        /// Biten / basarisiz kayitlarin toplami (aktif olmayanlar).
        public var bitenSayisi: Int
        /// `limit` yuzunden gizlenen biten kayit sayisi.
        public var gizlenen: Int
    }

    /// Aktif olanlar (sirayi koruyarak) uste, ardindan ilk `limit` biten kayit. `tumu` ise bitenlerin hepsi.
    public static func kisalt<T>(_ items: [T], etkin: (T) -> Bool, tumu: Bool, limit: Int = varsayilanLimit) -> Sonuc<T> {
        let aktif = items.filter(etkin)
        let biten = items.filter { !etkin($0) }
        let gorunenBiten = tumu ? biten : Array(biten.prefix(max(0, limit)))
        return Sonuc(gorunen: aktif + gorunenBiten, bitenSayisi: biten.count, gizlenen: biten.count - gorunenBiten.count)
    }

    /// "Temizle": biten / basarisiz kayitlar silinir, aktif olanlara dokunulmaz.
    public static func temizle<T>(_ items: [T], etkin: (T) -> Bool) -> [T] { items.filter(etkin) }
}

public enum AktarKaynak: Sendable {
    /// Eslesmis Nabiz telefonu (`aktar.teklif`).
    case telefon
    /// Izin verilmis tarayici (QR, yerel ya da bulut oda).
    case tarayici
    case localSend
    case quickShare
}

/// Onaysiz kabul ayarlari; anahtar adlari ve varsayilanlar tek yerde. Yeni anahtar adlari (".v2" / yeni) sayesinde
/// kullanici eski varsayilanla (KAPALI) kaydedilmis degeri okunmaz, yeni varsayilan (ACIK) gecerli olur.
public struct AktarOtoAyar: Equatable, Sendable {
    public static let telefonAnahtar = "aktar.autoAccept.v2"
    public static let tarayiciAnahtar = "browser.autoAccept.v2"
    public static let taniyanmayanAnahtar = "aktar.autoAcceptUnknown"

    public var telefon = true
    public var tarayici = true
    public var taniyanmayan = false

    public init(telefon: Bool = true, tarayici: Bool = true, taniyanmayan: Bool = false) {
        self.telefon = telefon; self.tarayici = tarayici; self.taniyanmayan = taniyanmayan
    }

    public static func oku(_ d: UserDefaults = .standard) -> AktarOtoAyar {
        AktarOtoAyar(telefon: d.object(forKey: telefonAnahtar) as? Bool ?? true,
                     tarayici: d.object(forKey: tarayiciAnahtar) as? Bool ?? true,
                     taniyanmayan: d.object(forKey: taniyanmayanAnahtar) as? Bool ?? false)
    }

    /// Gelen teklif sorulmadan kabul edilsin mi. `istek` (Mac'in istedigi dosya) ve `ekranOto` yalniz telefon icin.
    public func kabulEt(_ kaynak: AktarKaynak, istek: Bool = false, ekranOto: Bool = false) -> Bool {
        switch kaynak {
        case .telefon: telefon || istek || ekranOto
        case .tarayici: tarayici
        case .localSend, .quickShare: taniyanmayan
        }
    }
}
