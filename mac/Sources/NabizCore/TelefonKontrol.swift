import Foundation

// Telefon kontrolu (docs/protokol.md bolum 21): mac->tel `tel.cmd`, tel->mac `tel.cmd.result` ve `tel.state`.

public enum TelEylem: String, Codable, Sendable, CaseIterable {
    case kilitle, uyandir, sessiz, titresim, sesli

    /// Zil modu eylemi ise karsilik gelen mod.
    public var zilModu: TelZilModu? {
        switch self {
        case .sessiz: .sessiz
        case .titresim: .titresim
        case .sesli: .sesli
        default: nil
        }
    }
}

/// `tamam` / `izin_yok` (telefonda Ayarlar > Mac ile paylas anahtari ya da sistem izni yok) / `kapali` / `hata`.
public enum TelSonuc: String, Codable, Sendable { case tamam, izin_yok, kapali, hata }

public enum TelZilModu: String, Codable, Sendable, CaseIterable {
    case sesli, titresim, sessiz

    public var baslik: String {
        switch self {
        case .sesli: String(localized: "Sesli")
        case .titresim: String(localized: "Titreşim")
        case .sessiz: String(localized: "Sessiz")
        }
    }

    public var eylem: TelEylem {
        switch self {
        case .sesli: .sesli
        case .titresim: .titresim
        case .sessiz: .sessiz
        }
    }
}

public struct TelState: Codable, Equatable, Sendable {
    public var kilitli: Bool
    public var ekranAcik: Bool
    public var zilModu: TelZilModu
    public init(kilitli: Bool, ekranAcik: Bool, zilModu: TelZilModu) {
        self.kilitli = kilitli; self.ekranAcik = ekranAcik; self.zilModu = zilModu
    }

    private enum CodingKeys: String, CodingKey { case kilitli, ekranAcik, zilModu }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kilitli = try c.decode(Bool.self, forKey: .kilitli)
        ekranAcik = try c.decode(Bool.self, forKey: .ekranAcik)
        // Bilinmeyen mod (ileri surum) olumcul degil: sesli say.
        zilModu = (try? c.decode(TelZilModu.self, forKey: .zilModu)) ?? .sesli
    }
}

public enum TelKontrol {
    /// `izin_yok` sonucunda Mac'te gosterilen not.
    public static let izinYokNotu = String(localized: "Telefonda Ayarlar > Mac ile paylaş > Mac telefonu kilitleyebilsin'i aç.")
}
