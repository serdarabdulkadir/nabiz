// Coklu es yonlendirme kurallari (docs/protokol.md bolum 26; plan bolum 3): veri yalniz ait oldugu ese. Saf mantik.
import Foundation

extension EsListesi {
    /// El sikismada taninan anahtarlar. Tek es siniri varken yalniz birincil baglanir (plan bolum 6, geri donus).
    public func kabulKumesi(sinir: Int = EsListesi.enFazla) -> Set<Data> {
        if sinir <= 1 { return Set(birincilKayit.map { [$0.anahtar] } ?? []) }
        return Set(esler.prefix(sinir).map(\.anahtar))
    }
}

public enum EsYetki {
    /// Aktar kaydina (aid) ya da o esin uzak odasina ait mesaj yalniz ayni esten kabul edilir (26.5, 26.6).
    /// Esi olmayan kayit (LocalSend / Quick Share) hicbir eslesmis cihazdan mesaj almaz.
    public static func ayniEs(_ kayitEs: Data?, _ gelenEs: Data) -> Bool { kayitEs == gelenEs }
}

/// Uzaktan erisim defteri (22.3): es basina son olay ve "Kes". Bir esin oturumu bitince yalniz onunki silinir.
public struct EsErisimDefteri: Sendable {
    private var sonOlay: [Data: [UzakErisimTuru: TimeInterval]] = [:]
    private var kesilen: [Data: Set<UzakErisimTuru>] = [:]

    public init() {}

    public func kesildi(_ tur: UzakErisimTuru, es: Data) -> Bool { kesilen[es]?.contains(tur) ?? false }

    /// false: bu es icin kesilmis, sayilmaz.
    @discardableResult
    public mutating func olay(_ tur: UzakErisimTuru, es: Data, simdi: TimeInterval) -> Bool {
        guard !kesildi(tur, es: es) else { return false }
        sonOlay[es, default: [:]][tur] = simdi
        return true
    }

    /// Gorunen turleri kullanan eslerin o erisimleri kesilir. Donus: kesilen (es, tur) ciftleri.
    public mutating func kes(_ gorunur: [UzakErisimTuru]) -> [(es: Data, tur: UzakErisimTuru)] {
        var out: [(es: Data, tur: UzakErisimTuru)] = []
        for (es, turler) in sonOlay {
            for t in gorunur where turler[t] != nil { out.append((es, t)) }
        }
        for c in out {
            kesilen[c.es, default: []].insert(c.tur)
            sonOlay[c.es]?[c.tur] = nil
        }
        return out
    }

    public mutating func oturumBitti(es: Data) { sonOlay[es] = nil; kesilen[es] = nil }

    /// Gosterge icin tur basina en yeni olay.
    public var birlesik: [UzakErisimTuru: TimeInterval] {
        sonOlay.values.reduce(into: [:]) { out, m in out.merge(m) { max($0, $1) } }
    }
}
