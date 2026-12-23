import Testing
import Foundation
@testable import NabizCore

// Coklu es, asama A: eski pinin tasinmasi ve verinin yalniz ait oldugu ese gitmesi (protokol bolum 26.5, 26.6).

private func es(_ n: UInt8) -> Data { Data(repeating: n, count: 65) }

@Test func gercekBicimliEskiPairedJsonTasinirVeAynaKalir() throws {
    let dizin = FileManager.default.temporaryDirectory.appendingPathComponent("nabiz-tasima-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dizin, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dizin) }
    // Eski surumun yazdigi bicim (JSONEncoder: anahtar base64, `model` yoksa alan yok).
    let eski = #"{"key":"\#(es(7).base64EncodedString())","name":"Redmi Note 13 Pro","model":"2312DRA50G"}"#
    let depo = EsDeposu(dizin: dizin)
    try Data(eski.utf8).write(to: depo.aynaURL)

    let s = depo.yukle(varsayilanIzinler: ["pano": true, "ekran": false])
    #expect(s.kaynak == .eskiPin && s.liste.birincil == es(7))
    let k = try #require(s.liste.birincilKayit)
    #expect(k.ad == "Redmi Note 13 Pro" && k.model == "2312DRA50G" && k.izin("pano") && !k.izin("ekran"))
    for url in [depo.anaURL, depo.yedekURL, depo.aynaURL] {
        let izin = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        #expect(izin == 0o600)
    }
    // Ayna eski surumun okuyacagi alanlari tasir.
    #expect(EsPinKopyasi.oku(try Data(contentsOf: depo.aynaURL))
        == .gecerli(EskiPin(key: es(7), name: "Redmi Note 13 Pro", model: "2312DRA50G")))
}

@Test func kabulKumesiTekEsSinirindaYalnizBirincil() {
    var l = EsListesi()
    l.ekle(EsKaydi(anahtar: es(1), ad: "A"), sinir: 2)
    l.ekle(EsKaydi(anahtar: es(2), ad: "B"), sinir: 2)
    #expect(l.kabulKumesi(sinir: 1) == [es(1)])
    #expect(l.kabulKumesi(sinir: 8) == [es(1), es(2)])
    #expect(EsListesi().kabulKumesi() == [])
}

@Test func baskaEstenAyniAidReddedilir() {
    #expect(EsYetki.ayniEs(es(1), es(1)))
    #expect(!EsYetki.ayniEs(es(1), es(2)))
    // LocalSend / Quick Share kaydi (essiz) hicbir telefondan mesaj almaz.
    #expect(!EsYetki.ayniEs(nil, es(1)))
}

@Test func birEsOturumuBitinceYalnizOnunErisimDurumuSifirlanir() {
    var d = EsErisimDefteri()
    d.olay(.ekran, es: es(1), simdi: 10)
    d.olay(.dosya, es: es(2), simdi: 11)
    let kesilen = d.kes([.ekran])
    #expect(kesilen.count == 1 && kesilen.first?.es == es(1))
    #expect(d.kesildi(.ekran, es: es(1)) && !d.kesildi(.ekran, es: es(2)))
    let tekrar = d.olay(.ekran, es: es(1), simdi: 12)
    #expect(!tekrar)

    d.oturumBitti(es: es(1))
    #expect(!d.kesildi(.ekran, es: es(1)))
    #expect(d.birlesik == [.dosya: 11])
}
