// Aktar veri baglantisi icin uzak oda sanal tasimasi (docs/protokol.md bolum 17.4): AktarConnection TCP yerine
// "cerceve gonder / al" ile calisir. Akis ana kuyruktadir (UzakAkis); tum durum AktarConnection kuyrugunda tutulur.
// AktarConnection cerceveyi PeerFrameBuffer ile ayirir: sanal yuk uzunluk oneki eklenerek verilir, giden cerceveden onek atilir.
// Uzakta Aktar kendini en cok 32 MiB/sn ile sinirlar (role hiz siniri 48 MiB/sn).
import Foundation
import NabizCore

final class AktarSanalTasima: AktarTasima, @unchecked Sendable {
    static let hizSiniri = 32.0 * 1_048_576   // bayt/sn

    private let akis: UzakAkis   // yalniz ana kuyrukta kullanilir
    private let queue: DispatchQueue
    // Asagidakiler yalniz `queue` uzerinde.
    private var gelen: [Data] = []
    private var bekleyen: (@Sendable (Data?, Bool, Bool) -> Void)?
    private var bitti: (@Sendable () -> Void)?
    private var kapali = false
    private var serbest = DispatchTime.now()

    /// Ana is parcacigindan cagrilir; akisin isleyicilerini hemen baglar (ilk mesaj bunun ardindan gelir).
    init(akis: UzakAkis, queue: DispatchQueue) {
        self.akis = akis; self.queue = queue
        akis.onYuk = { [self] yuk in
            guard let f = try? PeerFrame.encode(yuk) else { queue.async { self.uzakKapandi() }; return }
            queue.async { self.geldi(f) }
        }
        akis.onKapandi = { [self] in queue.async { self.uzakKapandi() } }
    }

    var host: String? { nil }

    func baslat(queue: DispatchQueue, bitti: @escaping @Sendable () -> Void) {
        self.queue.async {
            if self.kapali { bitti() } else { self.bitti = bitti }
        }
    }

    func al(_ tamam: @escaping @Sendable (Data?, Bool, Bool) -> Void) {
        queue.async {
            if !self.gelen.isEmpty {
                let d = self.gelen.reduce(into: Data()) { $0.append($1) }
                self.gelen = []
                tamam(d, false, false)
            } else if self.kapali {
                tamam(nil, true, false)
            } else {
                self.bekleyen = tamam
            }
        }
    }

    func gonder(_ data: Data, tamam: (@Sendable (Bool) -> Void)?) {
        queue.async {
            guard !self.kapali, data.count > 4 else { tamam?(false); return }
            let yuk = Data(data.dropFirst(4))
            // Hiz sinirlama: her gonderim bir onceki gonderimin serbest zamanindan once baslamaz.
            let simdi = DispatchTime.now()
            let t = max(simdi, self.serbest)
            self.serbest = t + Double(yuk.count) / Self.hizSiniri
            let isle: @Sendable () -> Void = { [self] in
                guard !kapali else { tamam?(false); return }
                DispatchQueue.main.async { [akis] in
                    guard akis.acik else { tamam?(false); return }
                    akis.gonder(yuk, tamam: tamam)
                }
            }
            if t > simdi { self.queue.asyncAfter(deadline: t, execute: isle) } else { isle() }
        }
    }

    func iptal() {
        queue.async {
            guard !self.kapali else { return }
            self.kapali = true
            self.bitti = nil
            let b = self.bekleyen; self.bekleyen = nil
            b?(nil, true, false)
        }
        DispatchQueue.main.async { [akis] in
            akis.onYuk = nil; akis.onKapandi = nil
            akis.kapat()
        }
    }

    // MARK: Ic (queue)

    private func geldi(_ f: Data) {
        guard !kapali else { return }
        if let b = bekleyen { bekleyen = nil; b(f, false, false) } else { gelen.append(f) }
    }

    private func uzakKapandi() {
        guard !kapali else { return }
        kapali = true
        let b = bitti; bitti = nil
        let w = bekleyen; bekleyen = nil
        w?(nil, true, false)
        b?()
    }
}
