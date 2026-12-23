import Foundation
import CryptoKit

// Tarayicidan aktar: parca birlestirme (yukleme) ve parca sunma (indirme). Ag yok; yalniz dosya sistemi.
// Yukleme AktarDosyaYazici'yi kullanir: .nabizpart'a akisla yazar, SHA-256 dogrular, benzersiz adla tasir,
// degisme tarihini uygular. Belirtim: docs/protokol.md bolum 14.

public enum BrowserParca: Sendable, Equatable {
    case tamam(alinan: UInt64)
    /// Daha once alinmis parca (yeniden gonderim): hicbir sey yazilmadi.
    case tekrar(alinan: UInt64)
    /// Sira disi: beklenen parca no.
    case sira(beklenen: Int)
    case gecersiz
}

/// Tek dosyanin Mac'e yuklenmesi (tarayici -> Mac).
public final class BrowserUpload: @unchecked Sendable {
    public let fid: UInt32
    public let boyut: UInt64
    private let key: SymmetricKey
    private let writer: AktarDosyaYazici
    private var next = 0
    /// Sira disi gelen (dogrulanmis, cozulmus) parcalar; `next` gelince sirayla diske yazilir.
    private var ahead: [Int: Data] = [:]

    /// Tarayici en cok 4 parcayi ayni anda yollar (boru hatti); `next`'ten bu kadar ilerisi tamponlanir, otesi 409.
    public static let reorderWindow = 8

    public var alinan: UInt64 { writer.yazilan }
    public var partURL: URL { writer.partURL }
    public var parcaSayisi: Int { BrowserSource.parcaSayisi(boyut: boyut) }
    /// Sira disi tamponda bekleyen acik metin bayti (hub genel tavani icin).
    public var tampondaki: Int { ahead.values.reduce(0) { $0 + $1.count } }

    public init(fid: UInt32, aid: String, ad: String, boyut: Int64, degisme: Int64?, klasor: URL, encKey: SymmetricKey) throws {
        self.fid = fid
        self.boyut = UInt64(max(0, boyut))
        self.key = encKey
        let part = klasor.appendingPathComponent(AktarAd.partAdi(aid: aid, fid: Int(fid), ad: ad))
        try? FileManager.default.removeItem(at: part)
        writer = try AktarDosyaYazici(partURL: part, ad: ad, boyut: boyut, degisme: degisme, fid: Int(fid), devamEt: 0)
    }

    /// `body` = sifreli parca (sifreli metin || etiket). Son parca disindakiler tam 1 MiB olmali.
    /// Sira disi parca (`next` < n < `next` + `reorderWindow`) `tamponIzni` varsa dogrulanip bellekte bekletilir,
    /// eksik parca gelince sirayla yazilir; yoksa / pencere disindaysa `.sira` (409, tarayici bekleyip yeniden dener).
    public func put(n: Int, body: Data, tamponIzni: Bool = true) -> BrowserParca {
        guard n >= 0, n < max(parcaSayisi, 1) else { return .gecersiz }
        if n < next || ahead[n] != nil { return .tekrar(alinan: writer.yazilan) }
        if n > next, !(tamponIzni && n < next + Self.reorderWindow) { return .sira(beklenen: next) }
        guard let plain = try? BrowserCrypto.openChunk(body, key: key, dir: .up, fid: fid, n: UInt32(n)) else { return .gecersiz }
        let ofset = UInt64(n) * UInt64(BrowserCrypto.chunkSize)
        let beklenen = min(UInt64(BrowserCrypto.chunkSize), boyut - min(boyut, ofset))
        guard UInt64(plain.count) == beklenen else { return .gecersiz }
        if n > next {
            ahead[n] = plain
            return .tamam(alinan: writer.yazilan)
        }
        do {
            try writer.yaz(ofset: ofset, bayt: plain)
            next += 1
            while let d = ahead.removeValue(forKey: next) {
                try writer.yaz(ofset: UInt64(next) * UInt64(BrowserCrypto.chunkSize), bayt: d)
                next += 1
            }
        } catch { return .gecersiz }
        return .tamam(alinan: writer.yazilan)
    }

    public func bitir(sha256: String, klasor: URL) -> AktarBitis? {
        guard ahead.isEmpty else { return .eksik }
        return try? writer.bitir(sha256: sha256, hedefKlasor: klasor)
    }

    public func kapat(sil: Bool) { ahead = [:]; writer.kapat(sil: sil) }
}

/// Mac'ten tarayiciya sunulan tek dosya.
public struct BrowserSource: Sendable {
    public let url: URL
    public let boyut: UInt64

    public init(url: URL, boyut: UInt64) { self.url = url; self.boyut = boyut }

    public static func parcaSayisi(boyut: UInt64) -> Int {
        Int((boyut + UInt64(BrowserCrypto.chunkSize) - 1) / UInt64(BrowserCrypto.chunkSize))
    }

    public var parcaSayisi: Int { Self.parcaSayisi(boyut: boyut) }

    /// n. parcayi diskten okur ve sifreler. Dosya degismis / kisalmissa nil.
    public func sifreliParca(n: Int, fid: UInt32, key: SymmetricKey) -> Data? {
        guard n >= 0, n < parcaSayisi else { return nil }
        let ofset = UInt64(n) * UInt64(BrowserCrypto.chunkSize)
        let uzunluk = Int(min(UInt64(BrowserCrypto.chunkSize), boyut - ofset))
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        do {
            try h.seek(toOffset: ofset)
            guard let d = try h.read(upToCount: uzunluk), d.count == uzunluk else { return nil }
            return try BrowserCrypto.sealChunk(d, key: key, dir: .down, fid: fid, n: UInt32(n))
        } catch { return nil }
    }
}
