import Foundation

// Acil uzak sesli konusma: saf kisim (paketleme, titresim tamponu, role hiz siniri). Ses aygiti yok.
// Bicim: PCM 16 kHz mono int16 LE (acil-uzak/PROTOKOL.md "Ses").

/// Role misafir basina 64 mesaj/sn: son 1 sn'de 56 mesaj varsa atilabilir olan gonderilmez (izle.html `kota`).
public struct AcilUzakKota: Sendable {
    private var zamanlar: [TimeInterval] = []
    public let sinir: Int

    public init(sinir: Int = AcilUzakSabit.kotaSiniri) { self.sinir = sinir }

    /// Gonderilecekse kaydeder ve true doner. Atilmaz mesajlar her zaman gider (ama sayilir).
    public mutating func izin(atilabilir: Bool, simdi: TimeInterval) -> Bool {
        if let i = zamanlar.firstIndex(where: { simdi - $0 <= 1 }) { zamanlar.removeFirst(i) } else { zamanlar.removeAll() }
        if atilabilir && zamanlar.count >= sinir { return false }
        zamanlar.append(simdi)
        return true
    }

    public var sayi: Int { zamanlar.count }
}

/// Giden ses: rastgele boyda int16 LE parcalari 1920 baytlik (60 ms) paketlere boler.
public struct AcilUzakSesPaketleyici: Sendable {
    private var birikim = Data()
    public let paketBayt: Int

    public init(paketBayt: Int = AcilUzakSabit.sesPaketBayt) { self.paketBayt = paketBayt }

    public mutating func ekle(_ pcm: Data) -> [Data] {
        birikim.append(pcm)
        var cikti: [Data] = []
        while birikim.count >= paketBayt {
            cikti.append(Data(birikim.prefix(paketBayt)))
            birikim = Data(birikim.dropFirst(paketBayt))
        }
        return cikti
    }

    public mutating func sifirla() { birikim = Data() }

    /// Float [-1, 1] -> int16 LE (izle.html ile ayni olcek).
    public static func int16(_ f: UnsafeBufferPointer<Float>) -> Data {
        var d = Data(count: f.count * 2)
        d.withUnsafeMutableBytes { (h: UnsafeMutableRawBufferPointer) in
            for (i, v) in f.enumerated() {
                let c = max(-1, min(1, v.isFinite ? v : 0))
                let o = Int16(c < 0 ? c * 32768 : c * 32767)
                h.storeBytes(of: o.littleEndian, toByteOffset: i * 2, as: Int16.self)
            }
        }
        return d
    }
}

/// Gelen ses titresim tamponu: bosken ~80 ms dolana dek sessizlik verir; ~120 ms ustu birikirse yeni paket atilir
/// (gecikme buyumez). Kilitli kullanim cagirana ait (ses is parcacigi).
public struct AcilUzakTitresimTamponu: Sendable {
    private var ornekler: [Int16] = []
    private var bas = 0
    private var doluyor = true
    public let onTampon: Int
    public let maks: Int
    public private(set) var atilan = 0

    /// Degerler ornek sayisi (bayt / 2).
    public init(onTampon: Int = AcilUzakSabit.onTamponBayt / 2, maks: Int = AcilUzakSabit.titresimMaksBayt / 2) {
        self.onTampon = onTampon
        self.maks = maks
    }

    public var bekleyen: Int { ornekler.count - bas }

    public mutating func ekle(_ pcm: Data) {
        let n = pcm.count / 2
        guard n > 0 else { return }
        if bekleyen + n > maks { atilan += 1; return }
        if bas > 4096 { ornekler.removeFirst(bas); bas = 0 }
        pcm.withUnsafeBytes { (h: UnsafeRawBufferPointer) in
            for i in 0..<n { ornekler.append(Int16(littleEndian: h.loadUnaligned(fromByteOffset: i * 2, as: Int16.self))) }
        }
        if doluyor && bekleyen >= onTampon { doluyor = false }
    }

    /// `adet` ornek yazar (eksikse sessizlik); tampon bosalirsa yeniden on tampon bekler.
    public mutating func oku(_ adet: Int, _ yaz: (Int, Int16) -> Void) {
        var i = 0
        if !doluyor {
            while i < adet && bas < ornekler.count { yaz(i, ornekler[bas]); bas += 1; i += 1 }
            if bas >= ornekler.count { ornekler.removeAll(keepingCapacity: true); bas = 0; if i < adet { doluyor = true } }
        }
        while i < adet { yaz(i, 0); i += 1 }
    }

    public mutating func sifirla() { ornekler.removeAll(); bas = 0; doluyor = true }
}
