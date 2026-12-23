// Kimlik anahtari + es listesi (pin) + cihaz kimligi. Keychain YOK (ORBIO'da donma yapti):
// ~/Library/Application Support/Nabiz/ altinda 0600 dosyalar. Belirtim: docs/protokol.md bolum 4, 6 ve 26.
import Foundation
import NabizCore

/// Arayuzun gordugu eslesmis telefon (es listesindeki kayittan uretilir).
struct PairedPhone: Equatable {
    var key: Data          // telefonun X9.63 acik anahtari (65 bayt)
    var name: String
    var model: String?
}

struct PeerStore {
    private let dir: URL

    init(directory: URL? = nil) {
        dir = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Nabiz", isDirectory: true)
        // Her acilista dizin izni 0700'e zorlanir (eski surum / elle degisiklik).
        if FileManager.default.fileExists(atPath: dir.path) {
            try? GizliDosya.dizinHazirla(dir)
            for ad in ["identity.key", "device-id"] { GizliDosya.izinleriDuzelt(dosya: dir.appendingPathComponent(ad)) }
        }
    }

    private var identityURL: URL { dir.appendingPathComponent("identity.key") }
    private var deviceIdURL: URL { dir.appendingPathComponent("device-id") }
    /// `esler.json` + yedek + eski surum aynasi `paired.json`.
    private var depo: EsDeposu { EsDeposu(dizin: dir) }

    /// Kalici P-256 kimligi; yoksa uretilip yazilir.
    func identity() -> PeerIdentity {
        if let raw = try? Data(contentsOf: identityURL), let id = try? PeerIdentity(rawPrivateKey: raw) { return id }
        let id = PeerIdentity()
        write(id.rawPrivateKey, to: identityURL)
        return id
    }

    func deviceId() -> String {
        if let s = try? String(contentsOf: deviceIdURL, encoding: .utf8), !s.isEmpty { return s }
        let s = UUID().uuidString
        write(Data(s.utf8), to: deviceIdURL)
        return s
    }

    /// Es listesini yukler; eski `paired.json` varsa tasir (kural 1-3).
    func yukle(varsayilanIzinler: [String: Bool]) -> EsYuklemeSonucu {
        depo.yukle(varsayilanIzinler: varsayilanIzinler)
    }

    func kaydet(_ liste: inout EsListesi) {
        // Bozuk kopyanin uzerine yazmadan once `.bozuk` adiyla bir kopyasi saklanir (elle kurtarma).
        let fm = FileManager.default
        for url in [depo.anaURL, depo.yedekURL, depo.aynaURL] {
            guard let veri = try? Data(contentsOf: url) else { continue }
            let bozuk = url == depo.aynaURL ? EsPinKopyasi.oku(veri) == .bozuk : EsKopya.oku(veri) == .bozuk
            guard bozuk else { continue }
            let hedef = url.appendingPathExtension("bozuk")
            try? fm.removeItem(at: hedef)
            try? fm.copyItem(at: url, to: hedef)
        }
        do { try depo.kaydet(&liste) }
        catch { NSLog("Nabiz: es listesi yazilamadi (%@)", String(describing: error)) }
    }

    /// Dizin 0700, gecici dosya O_CREAT|O_EXCL 0600, sonra atomik rename (NabizCore GizliDosya, birim testli).
    private func write(_ data: Data, to url: URL) {
        do { try GizliDosya.yaz(data, to: url) }
        catch { NSLog("Nabiz: %@ yazilamadi (%@)", url.lastPathComponent, String(describing: error)) }
    }
}
