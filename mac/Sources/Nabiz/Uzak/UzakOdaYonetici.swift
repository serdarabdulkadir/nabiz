// Uzak oda yoneticisi (docs/protokol.md bolum 17, 26.6): es basina ayri oda. "Uzaktan erisim" acikken oda kimligini
// turetir, UzakOdaBaglanti'yi acik tutur ve sanal akislari o odanin esiyle PeerServer / Aktar'a yonlendirir.
import Foundation
import Network
import NabizCore

@MainActor
final class UzakOdaYonetici {
    static let shared = UzakOdaYonetici()

    private struct Oda {
        let imza: String
        let baglanti: UzakOdaBaglanti
        let hub: UzakOdaHub
        var cevrimici = false
    }

    private let store = PeerStore()
    private var odalar: [Data: Oda] = [:]
    private var monitor: NWPathMonitor?
    private var sonYol: Set<String> = []
    /// Oda rolesine bagli mi (arayuz / tanilama): secili esin odasi.
    var cevrimici: Bool { PhoneModel.shared.es.flatMap { odalar[$0]?.cevrimici } ?? false }

    static var etkin: Bool { UserDefaults.standard.object(forKey: SettingsKey.uzakErisim) as? Bool ?? true }

    /// Idempotent: ayar, eslesme ya da kimlik degisince cagrilir.
    func guncelle() {
        let esler = Self.etkin ? EsYonetici.shared.liste.kabulKumesi() : []
        for es in Array(odalar.keys) where !esler.contains(es) { kapat(es) }
        for es in esler { kur(es) }
        if odalar.isEmpty { monitor?.cancel(); monitor = nil }
    }

    private func kur(_ es: Data) {
        guard let oda = try? UzakOdaKimlik.macTarafi(kimlik: store.identity(), telefonPub: es),
              let ws = BulutOdaLink.hostWS(site: BulutOda.siteURL, oda: oda.odaId) else { kapat(es); return }
        let imza = ws.absoluteString + "|" + oda.hostToken   // yalniz bellekte; belirtec degisirse yeniden baglan
        if odalar[es]?.imza == imza { return }
        kapat(es)
        let h = UzakOdaHub()
        let b = UzakOdaBaglanti(url: ws, protokol: BulutOdaLink.hostProtokol(token: oda.hostToken))
        h.gonder = { [weak b] data, tamam in b?.send(data, tamam: tamam) }
        h.onYeni = { [weak self] akis, tur in self?.yeniAkis(akis, tur, es: es) }
        b.onIkili = { [weak self, weak b] d in MainActor.assumeIsolated { if let o = self?.odalar[es], o.baglanti === b { o.hub.ikili(d) } } }
        b.onMetin = { [weak self, weak b] s in MainActor.assumeIsolated { if let o = self?.odalar[es], o.baglanti === b { o.hub.metin(s) } } }
        b.onDurum = { [weak self, weak b] on in
            MainActor.assumeIsolated {
                guard let self, let o = self.odalar[es], o.baglanti === b else { return }
                self.odalar[es]?.cevrimici = on
                if !on { o.hub.koptu() }
            }
        }
        odalar[es] = Oda(imza: imza, baglanti: b, hub: h)
        b.start()
        if monitor == nil { yolIzle() }
    }

    private func kapat(_ es: Data) {
        guard let o = odalar.removeValue(forKey: es) else { return }
        o.baglanti.stop()
        o.hub.koptu()
    }

    func durdur() {
        monitor?.cancel(); monitor = nil
        for es in Array(odalar.keys) { kapat(es) }
    }

    private func yeniAkis(_ akis: UzakAkis, _ tur: UzakTur, es: Data) {
        switch tur {
        case .nabiz: EsYonetici.shared.uzakAkisKabul(akis, es: es)
        case .aktar: AktarModel.shared.uzakAktarKabul(akis, es: es)
        }
    }

    /// Ag degisince (Wi-Fi <-> mobil, adres degisimi) geri cekilme sifirlanir.
    private func yolIzle() {
        let m = NWPathMonitor()
        sonYol = []
        m.pathUpdateHandler = { [weak self] path in
            let imza = Set(path.availableInterfaces.map(\.name)).union([path.status == .satisfied ? "+" : "-"])
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.monitor === m else { return }
                    let degisti = !self.sonYol.isEmpty && self.sonYol != imza
                    self.sonYol = imza
                    if degisti, path.status == .satisfied { self.odalar.values.forEach { $0.baglanti.sifirla() } }
                }
            }
        }
        monitor = m
        m.start(queue: DispatchQueue(label: "nabiz.uzak.yol"))
    }
}
