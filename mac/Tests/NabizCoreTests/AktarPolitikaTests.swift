import Testing
import Foundation
@testable import NabizCore

private struct K { let id: Int; let etkin: Bool }

@Suite("Aktar: liste kisaltma ve onaysiz kabul") struct AktarPolitikaTests {
    private func liste(_ desen: String) -> [K] {
        // "a" aktif, "b" biten; sira korunur
        desen.enumerated().map { K(id: $0.offset, etkin: $0.element == "a") }
    }

    @Test func kisaltIlkUcBitenVeAktifler() {
        let r = AktarListe.kisalt(liste("bbbbba"), etkin: \.etkin, tumu: false)
        #expect(r.gorunen.map(\.id) == [5, 0, 1, 2])   // aktif uste, sonra 3 biten
        #expect(r.bitenSayisi == 5 && r.gizlenen == 2)
    }

    @Test func aktifler3ULimitineSayilmaz() {
        let r = AktarListe.kisalt(liste("aaaabbbb"), etkin: \.etkin, tumu: false)
        #expect(r.gorunen.count == 7 && r.gizlenen == 1)
        #expect(r.gorunen.prefix(4).allSatisfy { $0.etkin })
    }

    @Test func tumunuGosterHepsiniAcar() {
        let r = AktarListe.kisalt(liste("bbbbba"), etkin: \.etkin, tumu: true)
        #expect(r.gorunen.count == 6 && r.gizlenen == 0 && r.bitenSayisi == 5)
    }

    @Test func azKayitGizlemez() {
        let r = AktarListe.kisalt(liste("bb"), etkin: \.etkin, tumu: false)
        #expect(r.gorunen.count == 2 && r.gizlenen == 0)
        #expect(AktarListe.kisalt([K](), etkin: \.etkin, tumu: false).gorunen.isEmpty)
    }

    @Test func temizleYalnizAktifleriBirakir() {
        let kalan = AktarListe.temizle(liste("bab" + "ab"), etkin: \.etkin)
        #expect(kalan.map(\.id) == [1, 3])
        #expect(AktarListe.temizle(liste("bbb"), etkin: \.etkin).isEmpty)
    }

    @Test func otoKabulKararTablosu() {
        let varsayilan = AktarOtoAyar()
        #expect(varsayilan.kabulEt(.telefon))
        #expect(varsayilan.kabulEt(.tarayici))
        #expect(!varsayilan.kabulEt(.localSend))
        #expect(!varsayilan.kabulEt(.quickShare))

        let acik = AktarOtoAyar(telefon: true, tarayici: true, taniyanmayan: true)
        #expect(acik.kabulEt(.localSend) && acik.kabulEt(.quickShare))

        let kapali = AktarOtoAyar(telefon: false, tarayici: false, taniyanmayan: false)
        #expect(!kapali.kabulEt(.telefon) && !kapali.kabulEt(.tarayici))
        #expect(kapali.kabulEt(.telefon, istek: true))        // Mac'in istedigi dosya
        #expect(kapali.kabulEt(.telefon, ekranOto: true))     // ekran goruntusu otomatigi
        #expect(!kapali.kabulEt(.localSend, istek: true, ekranOto: true))   // yalniz telefon icin
        #expect(!AktarOtoAyar(telefon: true, tarayici: true, taniyanmayan: false).kabulEt(.quickShare))
    }

    @Test func ayarOkumaYeniVarsayilanVeEskiAnahtarYoksayilir() {
        let d = UserDefaults(suiteName: "aktar-politika-\(UUID().uuidString)")!
        // Eski varsayilanla (KAPALI) kaydedilmis eski anahtarlar yeni varsayilani bozmaz
        d.set(false, forKey: "aktar.autoAccept")
        d.set(false, forKey: "browser.autoAccept")
        #expect(AktarOtoAyar.oku(d) == AktarOtoAyar(telefon: true, tarayici: true, taniyanmayan: false))
        // Kullanici yeni anahtari bilerek degistirirse o gecerli
        d.set(false, forKey: AktarOtoAyar.telefonAnahtar)
        d.set(true, forKey: AktarOtoAyar.taniyanmayanAnahtar)
        let o = AktarOtoAyar.oku(d)
        #expect(!o.telefon && o.tarayici && o.taniyanmayan)
    }
}
