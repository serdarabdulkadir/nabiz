import Foundation

// docs/protokol.md bolum 26.2: iki bilgisayar arasinda kimin dinleyecegi. Saf kural, ag yok.
public enum CihazSirasi {
    /// `benim` ile `karsi` cihazId'leri kucuk harfe cevrilip ASCII (bayt) siraya gore karsilastirilir;
    /// kucuk olan dinler. Esitse (kendi kendine baglanti) `false`: cagiran baglantiyi kapatir.
    public static func benDinlerim(benim: String, karsi: String) -> Bool {
        // Yalniz A-Z kucultulur, UTF-8 baytlari karsilastirilir: Kotlin ile ASCII disinda da ayni sonuc.
        kucuk(benim).lexicographicallyPrecedes(kucuk(karsi))
    }

    private static func kucuk(_ s: String) -> [UInt8] {
        s.utf8.map { (65...90).contains($0) ? $0 + 32 : $0 }
    }
}
