// Ayarlar penceresindeki arama: saf suzme ve siralama (arayuz yalniz sonucu cizer).
import Foundation

/// Aranabilir tek ayar: hangi sayfada, adi, kisa aciklamasi, ek anahtar kelimeler.
public struct AyarGirdisi: Hashable, Identifiable, Sendable {
    public let id: String
    public let sayfa: String
    public let baslik: String
    public let aciklama: String
    public let kelimeler: [String]

    public init(id: String, sayfa: String, baslik: String, aciklama: String = "", kelimeler: [String] = []) {
        self.id = id; self.sayfa = sayfa; self.baslik = baslik; self.aciklama = aciklama; self.kelimeler = kelimeler
    }
}

public enum AyarArama {
    /// Turkce duyarsiz karsilastirma bicimi: kucuk harf, I/ı/İ -> i, aksanlar (ş, ğ, ü, ö, ç) atilir, bosluk sadelesir.
    public static func normalize(_ s: String) -> String {
        let tr = Locale(identifier: "tr_TR")
        let kucuk = s.replacingOccurrences(of: "I", with: "ı").replacingOccurrences(of: "İ", with: "i").lowercased(with: tr)
        let duz = kucuk.replacingOccurrences(of: "ı", with: "i")
            .folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: tr)
        return duz.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// Sorgudaki her kelime ad, aciklama, sayfa ya da anahtar kelimelerden birinde gecmeli (VE).
    /// Siralama: ad sorguyla basliyor > ad tum kelimeleri iceriyor > digerleri; esitlikte verilen sira korunur.
    /// Bos sorgu bos liste dondurur (arayuz o zaman sayfalari gosterir).
    public static func suz(_ girdiler: [AyarGirdisi], sorgu: String) -> [AyarGirdisi] {
        let q = normalize(sorgu)
        let kelimeler = q.split(separator: " ").map(String.init)
        guard !kelimeler.isEmpty else { return [] }
        var sonuc: [(puan: Int, sira: Int, g: AyarGirdisi)] = []
        for (i, g) in girdiler.enumerated() {
            let ad = normalize(g.baslik)
            let tumu = [ad, normalize(g.aciklama), normalize(g.sayfa)] + g.kelimeler.map(normalize)
            let metin = tumu.joined(separator: " ")
            guard kelimeler.allSatisfy({ metin.contains($0) }) else { continue }
            let puan: Int
            if ad.hasPrefix(q) { puan = 0 }
            else if kelimeler.allSatisfy({ ad.contains($0) }) { puan = 1 }
            else { puan = 2 }
            sonuc.append((puan, i, g))
        }
        return sonuc.sorted { ($0.puan, $0.sira) < ($1.puan, $1.sira) }.map(\.g)
    }

    /// Sonuclarin dagildigi sayfalar, ilk gorulme sirasiyla (kenar cubugu suzmesi icin).
    public static func sayfalar(_ sonuclar: [AyarGirdisi]) -> [String] {
        var gorulen = Set<String>()
        return sonuclar.compactMap { gorulen.insert($0.sayfa).inserted ? $0.sayfa : nil }
    }
}
