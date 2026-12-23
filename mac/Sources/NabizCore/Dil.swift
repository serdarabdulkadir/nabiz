// Arayuz dili: sayi / tarih bicimi ve yuzde yazimi buna baglanir.
// Kaynak dil Turkcedir. Cevirilen tablo (en.lproj) yoksa (testler, `swift run`) Turkce kalir;
// cihaz dili Turkce degilse paketli uygulama Ingilizce gosterir.
import Foundation

public enum Dil {
    /// Paketteki "dil.kod" anahtari en'de "en", tr'de "tr" doner; tablo yokken anahtarin kendisi gelir.
    public static var ingilizce: Bool { String(localized: "dil.kod") == "en" }

    /// Sayi ve tarih bicimi icin yerel ayar (Turkce: 1,5 ve %45; Ingilizce: 1.5 ve 45%).
    public static var locale: Locale { Locale(identifier: ingilizce ? "en_US" : "tr_TR") }

    /// Paketli uygulamada dil tablosu var mi (testlerde ve `swift run`da yok).
    public static var tabloVar: Bool { String(localized: "dil.kod") != "dil.kod" }

    /// Yuzde yazimi: Turkce "%45", Ingilizce "45%".
    public static func yuzde(_ n: Int) -> String { ingilizce ? "\(n)%" : "%\(n)" }

    /// Paketteki Ingilizce tablo (anahtar = Turkce metin); tablo yoksa bos.
    private static let ingilizceTablo: [String: String] = {
        guard let yol = Bundle.main.path(forResource: "Localizable", ofType: "strings", inDirectory: nil, forLocalization: "en"),
              let d = NSDictionary(contentsOfFile: yol) as? [String: String] else { return [:] }
        return d
    }()
    private static let tersTablo: [String: String] = {
        var t: [String: String] = [:]
        for (k, v) in ingilizceTablo where t[v] == nil { t[v] = k }
        return t
    }()

    /// Gosterilen metnin diger dildeki karsiligi (ayar aramasi icin); bulunamazsa nil.
    public static func karsiDil(_ gosterilen: String) -> String? {
        let r = ingilizce ? tersTablo[gosterilen] : ingilizceTablo[gosterilen]
        return (r == nil || r == gosterilen) ? nil : r
    }
}
