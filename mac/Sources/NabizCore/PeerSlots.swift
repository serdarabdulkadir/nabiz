import Foundation

/// Tek oturum kurali (docs/protokol.md bolum 11): en cok 1 aktif + 1 aday baglanti.
/// Yeni baglanti eski oturumu hemen dusurmez; aday dogrulaninca (kuruldu) aktif olur, eskisi kapanir.
public struct ConnectionSlots: Equatable, Sendable {
    /// Adayin el sikisma suresi (sn); dolunca kapatilir. Yerel agda el sikisma milisaniyeler surer.
    public static let candidateTimeout: TimeInterval = 3
    /// Uzak oda (role uzerinden) aday suresi: gecikme daha yuksek.
    public static let remoteCandidateTimeout: TimeInterval = 10

    /// `devral`: aday yeri pinli olmayan (anahtari dogrulanmamis) bir adayda; o kapatilir, yenisi aday olur.
    public enum Decision: Equatable, Sendable { case aday, reddet, devral(Int) }

    public private(set) var active: Int?
    public private(set) var candidate: Int?

    public init() {}

    /// Yeni gelen baglanti: aday yeri bossa aday. Doluysa: mevcut aday pinli anahtarla eslesmisse yenisi
    /// reddedilir; eslesmemisse (yabanci / henuz anahtar yok) yenisi yeri devralir. Boylece yabanci bir baglanti
    /// aday yerini tutup esli telefonu disarida birakamaz.
    public mutating func opened(_ id: Int, candidatePinned: Bool = true) -> Decision {
        guard let old = candidate else { candidate = id; return .aday }
        guard !candidatePinned else { return .reddet }
        candidate = id
        return .devral(old)
    }

    /// Aday dogrulandi. Donus: aktif olduysa `promoted`, ve dusurulmesi gereken eski aktif baglanti.
    public mutating func promote(_ id: Int) -> (promoted: Bool, replaced: Int?) {
        guard candidate == id else { return (false, nil) }
        let old = active
        active = id; candidate = nil
        return (true, old)
    }

    /// Baglanti kapandi. Donus: aktif miydi.
    @discardableResult
    public mutating func closed(_ id: Int) -> Bool {
        if candidate == id { candidate = nil }
        if active == id { active = nil; return true }
        return false
    }
}

/// Coklu es slotlari (docs/protokol.md bolum 26, plan bolum 3): es basina en cok 1 aktif oturum + en cok 4 aday.
/// Yeni oturum yalniz AYNI esin eski oturumunu dusurur; baska esin oturumuna dokunmaz. Pinli ve kod bekleyen aday
/// yeni baglantiyla devralinmaz; ayni anda tek kod penceresi. `ConnectionSlots` tek-es sarmalayicisi olarak kalir.
public struct EsSlotlari: Equatable, Sendable {
    public static let enFazlaAday = 4

    public enum Karar: Equatable, Sendable { case aday, reddet, devral(Int) }

    /// Aday sirasi (eskiden yeniye).
    public private(set) var adaylar: [Int] = []
    public private(set) var aktif: [Data: Int] = [:]
    public private(set) var pinliAdaylar: Set<Int> = []
    /// Kod penceresi: gosterilen kodun baglanti numarasi. Onay bu numaraya baglidir.
    public private(set) var kodBekleyen: Int?

    public init() {}

    public func aktifId(_ anahtar: Data) -> Int? { aktif[anahtar] }
    public var aktifSayisi: Int { aktif.count }

    /// Yeni gelen baglanti. Aday yeri varsa aday; doluysa pinli olmayan ve kod beklemeyen en eski aday devralinir;
    /// yoksa reddedilir (yabanci baglantilar pinli esi disarida birakamaz).
    public mutating func opened(_ id: Int) -> Karar {
        if adaylar.count < Self.enFazlaAday { adaylar.append(id); return .aday }
        guard let eski = adaylar.first(where: { !pinliAdaylar.contains($0) && $0 != kodBekleyen }) else { return .reddet }
        kaldir(eski)
        adaylar.append(id)
        return .devral(eski)
    }

    /// Adayin anahtari geldi ve pinli esle eslesti: artik devralinamaz.
    public mutating func pinliIsaretle(_ id: Int) { if adaylar.contains(id) { pinliAdaylar.insert(id) } }

    /// Kod penceresi ac. Baska bir pencere aciksa false (tek pencere).
    /// `kapasiteVar`: liste dolu degil (`EsListesi.yeniEsKabulEdilir`). Pinli aday zaten taninan bir estir: kod penceresi acmaz.
    public mutating func kodPenceresiAc(_ id: Int, kapasiteVar: Bool = true) -> Bool {
        guard kapasiteVar, adaylar.contains(id), !pinliAdaylar.contains(id), kodBekleyen == nil || kodBekleyen == id else { return false }
        kodBekleyen = id
        return true
    }

    /// Onay yalniz kodun gosterildigi baglanti numarasi icin gecerlidir.
    public func kodOnayiGecerli(_ id: Int) -> Bool { kodBekleyen == id && adaylar.contains(id) }

    /// Aday dogrulandi. `replaced`: ayni esin dusurulecek eski aktif baglantisi.
    public mutating func promote(_ id: Int, anahtar: Data) -> (promoted: Bool, replaced: Int?) {
        guard adaylar.contains(id) else { return (false, nil) }
        kaldir(id)
        let old = aktif[anahtar]
        aktif[anahtar] = id
        return (true, old)
    }

    /// Baglanti kapandi. Donus: aktif bir esin oturumuysa o esin anahtari.
    @discardableResult
    public mutating func closed(_ id: Int) -> Data? {
        kaldir(id)
        if let (k, _) = aktif.first(where: { $0.value == id }) { aktif[k] = nil; return k }
        return nil
    }

    private mutating func kaldir(_ id: Int) {
        adaylar.removeAll { $0 == id }
        pinliAdaylar.remove(id)
        if kodBekleyen == id { kodBekleyen = nil }
    }
}

/// Basarisiz el sikisma siniri (DoS): ayni adresten `pencere` sn icinde `esik`ten fazla basarisiz el sikisma
/// olursa o adres `ceza` sn geri cevrilir. Saf; saat disaridan verilir.
public struct ElSikismaSiniri: Sendable {
    public static let pencere: TimeInterval = 10
    public static let esik = 5
    public static let ceza: TimeInterval = 30

    private var hatalar: [String: [TimeInterval]] = [:]
    private var engel: [String: TimeInterval] = [:]   // adres -> engelin bittigi an

    public init() {}

    /// Adres su an geri cevrilmeli mi.
    public func engelli(_ adres: String, simdi: TimeInterval) -> Bool {
        guard let bitis = engel[adres] else { return false }
        return simdi < bitis
    }

    /// Basarisiz el sikisma kaydi; esik asildiysa adres engellenir.
    public mutating func basarisiz(_ adres: String, simdi: TimeInterval) {
        var l = (hatalar[adres] ?? []).filter { simdi - $0 < Self.pencere }
        l.append(simdi)
        if l.count > Self.esik {
            engel[adres] = simdi + Self.ceza
            hatalar[adres] = nil
        } else {
            hatalar[adres] = l
        }
        // Bellek sinirli kalsin: eski kayitlar atilir.
        if hatalar.count > 256 { hatalar = hatalar.filter { ($0.value.last ?? 0) > simdi - Self.pencere } }
        if engel.count > 256 { engel = engel.filter { $0.value > simdi } }
    }
}
