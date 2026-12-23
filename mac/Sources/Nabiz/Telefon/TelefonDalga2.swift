// Dalga 2 modelleri: telefon dosyalari (19.1), foto yedekleme (19.2), SMS (19.3). Protokol: docs/protokol.md bolum 19.
// Dosya listesi, kucuk resimler ve mesajlar yalniz bellektedir; diske yazilmaz, gunluge basilmaz.
import SwiftUI
import AppKit
import NabizCore

extension SettingsKey {
    static let yedekKabul = "yedek.kabul"     // telefon yedeklerini kabul et, varsayilan KAPALI
    static let yedekKlasor = "yedek.folder"   // yedek konumu (yol); yoksa ~/Pictures/Nabız Yedek
}

// MARK: Yedek ayari

enum YedekAyar {
    nonisolated static var defaultFolder: URL {
        FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first!
            .appendingPathComponent("Nabız Yedek", isDirectory: true)
    }

    nonisolated static var klasor: URL {
        if let p = UserDefaults.standard.string(forKey: SettingsKey.yedekKlasor), !p.isEmpty {
            return URL(fileURLWithPath: p, isDirectory: true)
        }
        return defaultFolder
    }

    nonisolated static var kabul: Bool { UserDefaults.standard.bool(forKey: SettingsKey.yedekKabul) }
}

@MainActor @Observable
final class YedekModel {
    static let shared = YedekModel()
    /// Telefonun son `yedek.durum` bildirimi (yalniz bellek).
    private(set) var durum: YedekDurum?
    /// Bu oturumda son yedek dosyasinin alindigi an.
    private(set) var sonAlinan: Date?

    /// Yedek yalniz birincil esle.
    func durumGeldi(_ d: YedekDurum, es: Data) { if es == EsYonetici.shared.birincil { durum = d } }
    func alindi() { sonAlinan = Date() }
    func sifirla(es: Data) {
        let b = EsYonetici.shared.birincil
        if b == nil || b == es { durum = nil; sonAlinan = nil }
    }

    func pickFolder() {
        let p = NSOpenPanel()
        p.canChooseFiles = false
        p.canChooseDirectories = true
        p.canCreateDirectories = true
        p.allowsMultipleSelection = false
        p.prompt = String(localized: "Seç")
        p.directoryURL = YedekAyar.klasor.deletingLastPathComponent()
        NSApp.activate(ignoringOtherApps: true)
        p.begin { resp in
            guard resp == .OK, let u = p.url else { return }
            UserDefaults.standard.set(u.path, forKey: SettingsKey.yedekKlasor)
        }
    }

    /// "Son yedek: 5 dk once · 12 bekliyor" benzeri tek satir.
    var ozet: String {
        guard let d = durum else { return String(localized: "Telefondan durum bilgisi gelmedi.") }
        var parts: [String] = []
        if let son = d.son {
            let f = RelativeDateTimeFormatter(); f.locale = Dil.locale; f.unitsStyle = .short
            parts.append(String(localized: "Son yedek: \(f.localizedString(for: Date(timeIntervalSince1970: TimeInterval(son)), relativeTo: Date()))"))
        } else { parts.append(String(localized: "Henüz yedek yok")) }
        if d.calisiyor { parts.append(String(localized: "çalışıyor")) }
        if d.bekleyen > 0 { parts.append(String(localized: "\(d.bekleyen) bekliyor")) }
        return parts.joined(separator: " · ")
    }
}

// MARK: Dosyalar

@MainActor @Observable
final class DosyaModel {
    static let shared = DosyaModel()

    private(set) var yol = ""
    private(set) var ogeler: [DosyaOge] = []
    private(set) var toplam = 0
    private(set) var yukleniyor = false
    private(set) var izinYok = false
    private(set) var bilgi: String?
    private(set) var kucukler: [String: NSImage] = [:]
    var secili: Set<String> = []

    @ObservationIgnored private var kucukIstenen: Set<String> = []
    @ObservationIgnored private var istekAni: Date?
    @ObservationIgnored private var bilgiTask: Task<Void, Never>?

    static let enFazlaOge = 5000
    static let enFazlaKucuk = 400
    static let enFazlaKucukBekleyen = 8
    static let istekPenceresi: TimeInterval = 60

    /// Listelenen es (pencere acilirken sabitlenir); baska esin yaniti yok sayilir.
    @ObservationIgnored private var hedef: Data?
    private var phone: PhoneModel { EsYonetici.shared.oturum(hedef) ?? PhoneModel.shared }

    /// Sekme acildi: ilk yukleme.
    func baslat() {
        guard phone.isConnected, !yukleniyor, ogeler.isEmpty, !izinYok else { return }
        ac(yol)
    }

    func ac(_ yeniYol: String) {
        guard DosyaYolu.gecerli(yeniYol) else { return }
        yol = yeniYol
        hedef = phone.es
        ogeler = []; toplam = 0; secili = []; izinYok = false
        yukleniyor = true
        phone.sendGunluk(.dosyaListe(DosyaListe(yol: yol, ofset: 0, adet: DosyaListe.varsayilanAdet)))
    }

    func yenile() { ac(yol) }
    func yukari() { ac(DosyaYolu.ust(yol)) }

    func sayfaGeldi(_ s: DosyaSayfa, es: Data) {
        guard es == hedef, s.yol == yol, s.ofset == ogeler.count || s.ofset == 0 else { return }
        if s.ofset == 0 { ogeler = [] }
        ogeler.append(contentsOf: s.ogeler)
        toplam = s.toplam
        izinYok = false
        if s.son || s.ogeler.isEmpty || ogeler.count >= min(s.toplam, Self.enFazlaOge) {
            yukleniyor = false
        } else {
            phone.sendGunluk(.dosyaListe(DosyaListe(yol: yol, ofset: ogeler.count, adet: DosyaListe.varsayilanAdet)))
        }
    }

    func izinYokGeldi(es: Data) {
        guard es == hedef else { return }
        izinYok = true; yukleniyor = false; ogeler = []; toplam = 0
    }

    func yolGecersizGeldi(es: Data) {
        guard es == hedef else { return }
        yukleniyor = false; bilgiGoster(String(localized: "Telefon bu yolu reddetti"))
    }

    // Kucuk resimler: yalniz bellekte, en cok 400 adet.
    func kucukIste(_ oge: DosyaOge) {
        guard !oge.klasor, let t = oge.tur, t.hasPrefix("image/") || t.hasPrefix("video/") else { return }
        let y = DosyaYolu.birlestir(yol, oge.ad)
        guard DosyaYolu.gecerli(y), kucukler[y] == nil, !kucukIstenen.contains(y),
              kucukIstenen.count < Self.enFazlaKucukBekleyen, phone.isConnected else { return }
        kucukIstenen.insert(y)
        phone.sendGunluk(.dosyaKucuk(DosyaKucuk(yol: y)))
    }

    func kucukGeldi(_ k: DosyaKucuk, es: Data) {
        guard es == hedef else { return }
        kucukIstenen.remove(k.yol)
        guard let b64 = k.jpeg, b64.utf8.count <= DosyaKucuk.enFazlaJpegBayt * 2,
              let data = Data(base64Encoded: b64), data.count <= DosyaKucuk.enFazlaJpegBayt,
              let img = NSImage(data: data) else { return }
        if kucukler.count >= Self.enFazlaKucuk { kucukler = [:] }
        kucukler[k.yol] = img
    }

    func kucuk(_ oge: DosyaOge) -> NSImage? { kucukler[DosyaYolu.birlestir(yol, oge.ad)] }

    /// Seciliyi indir: `dosya.iste`; telefonun `oto:"istek"` teklifi sormadan kabul edilir.
    func indir() {
        let yollar = ogeler.filter { secili.contains($0.ad) }.map { DosyaYolu.birlestir(yol, $0.ad) }.filter(DosyaYolu.gecerli)
        guard !yollar.isEmpty else { return }
        guard yollar.count <= DosyaYolu.enFazlaIstek else { bilgiGoster(String(localized: "En çok \(DosyaYolu.enFazlaIstek) öğe seçilebilir")); return }
        guard AktarModel.shared.enabled else { bilgiGoster(String(localized: "Aktar kapalı. Ayarlar > Telefon bölümünden aç.")); return }
        istekAni = Date()
        phone.sendGunluk(.dosyaIste(yollar: yollar))
        bilgiGoster(String(localized: "\(yollar.count) öğe isteniyor…"))
    }

    /// Mac'in yakin zamanda `dosya.iste` yollayip yollamadigi (gelen `oto:"istek"` teklifi icin).
    func istekBeklenen(es: Data) -> Bool {
        guard es == hedef, let a = istekAni else { return false }
        return Date().timeIntervalSince(a) < Self.istekPenceresi
    }

    func sifirla(es: Data) {
        guard es == (hedef ?? PhoneModel.shared.es) else { return }
        hedef = nil
        yol = ""; ogeler = []; toplam = 0; yukleniyor = false; izinYok = false
        kucukler = [:]; kucukIstenen = []; secili = []; istekAni = nil
    }

    private func bilgiGoster(_ t: String) {
        bilgi = t
        bilgiTask?.cancel()
        bilgiTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            self?.bilgi = nil
        }
    }
}

// MARK: SMS

@MainActor @Observable
final class SmsModel {
    static let shared = SmsModel()

    private(set) var konusmalar: [SmsKonusma] = []
    private(set) var konusmaToplam = 0
    private(set) var yukleniyor = false
    private(set) var izinYok = false
    private(set) var yuklendi = false
    /// kid -> mesajlar, en yeni once (telefondan geldigi sirada).
    private(set) var mesajlar: [String: [SmsMesaj]] = [:]
    private(set) var mesajSon: [String: Bool] = [:]
    var seciliKid: String?
    /// Yeni konusma (listede olmayan numara) icin yazma hedefi.
    var yeniNumara = ""

    @ObservationIgnored private var bekleyen: [String: (kid: String?, mid: String)] = [:]
    @ObservationIgnored private var sayac = 0

    static let enFazlaKonusma = 200
    static let sayfaAdedi = SmsSinir.konusmaAdedi

    /// Konusmalari gosterilen es; baska esin yaniti listeye girmez.
    @ObservationIgnored private var hedef: Data?
    private var phone: PhoneModel { EsYonetici.shared.oturum(hedef) ?? PhoneModel.shared }

    func baslat() {
        guard phone.isConnected, !yukleniyor, !yuklendi, !izinYok else { return }
        konusmaIste(0)
    }

    func yenile() { yuklendi = false; konusmalar = []; konusmaToplam = 0; izinYok = false; konusmaIste(0) }

    private func konusmaIste(_ ofset: Int) {
        yukleniyor = true
        hedef = phone.es
        phone.sendGunluk(.smsKonusmalar(SmsKonusmalarIstek(ofset: ofset, adet: Self.sayfaAdedi)))
    }

    func konusmaSayfaGeldi(_ s: SmsKonusmaSayfa, es: Data) {
        guard es == hedef else { return }
        izinYok = false
        if s.ofset == 0 { konusmalar = [] }
        guard s.ofset == konusmalar.count else { yukleniyor = false; return }
        konusmalar.append(contentsOf: s.konusmalar.map { var k = $0; k.son = SmsSinir.onizleme(k.son); return k })
        konusmaToplam = s.toplam
        if s.son || s.konusmalar.isEmpty || konusmalar.count >= min(s.toplam, Self.enFazlaKonusma) {
            yukleniyor = false; yuklendi = true
        } else {
            konusmaIste(konusmalar.count)
        }
    }

    func sec(_ kid: String) {
        seciliKid = kid
        yeniNumara = ""
        if let i = konusmalar.firstIndex(where: { $0.kid == kid }), konusmalar[i].okunmamis > 0 { konusmalar[i].okunmamis = 0 }
        if mesajlar[kid] == nil { mesajIste(kid, once: nil) }
    }

    func eskiMesajlar(_ kid: String) {
        guard mesajSon[kid] != true, let eski = mesajlar[kid]?.last else { return }
        mesajIste(kid, once: eski.zaman)
    }

    private func mesajIste(_ kid: String, once: Int64?) {
        phone.sendGunluk(.smsMesajlar(SmsMesajlarIstek(kid: kid, once: once, adet: 50)))
    }

    func mesajSayfaGeldi(_ s: SmsMesajSayfa, es: Data) {
        guard es == hedef else { return }
        var l = mesajlar[s.kid] ?? []
        let var_ = Set(l.map(\.mid))
        l.append(contentsOf: s.mesajlar.filter { !var_.contains($0.mid) })
        l.sort { $0.zaman > $1.zaman }
        mesajlar[s.kid] = l
        mesajSon[s.kid] = s.son || s.mesajlar.isEmpty
    }

    func gelen(_ g: SmsGelen, es: Data) {
        var m = g.mesaj
        m.gelen = true
        if hedef == nil, es == PhoneModel.shared.es { hedef = es }
        // Baska esin mesaji: yalniz bildirim, gosterilen listeye girmez.
        guard es == hedef else {
            AlertCenter.shared.smsNotification(kid: g.kid, numara: g.numara, ad: g.kisiAdi, metin: m.metin, es: es)
            return
        }
        izinYok = false
        if var l = mesajlar[g.kid] {
            if !l.contains(where: { $0.mid == m.mid }) { l.insert(m, at: 0); mesajlar[g.kid] = l }
        }
        let okundu = PhoneWindowState.shared.section == .mesajlar && seciliKid == g.kid && NSApp.isActive
        if let i = konusmalar.firstIndex(where: { $0.kid == g.kid }) {
            var k = konusmalar.remove(at: i)
            k.son = SmsSinir.onizleme(m.metin); k.zaman = m.zaman
            if let ad = g.kisiAdi, !ad.isEmpty { k.kisiAdi = ad }
            if !okundu { k.okunmamis += 1 }
            konusmalar.insert(k, at: 0)
        } else {
            konusmalar.insert(SmsKonusma(kid: g.kid, numara: g.numara, kisiAdi: g.kisiAdi, son: SmsSinir.onizleme(m.metin),
                                         zaman: m.zaman, okunmamis: okundu ? 0 : 1), at: 0)
        }
        AlertCenter.shared.smsNotification(kid: g.kid, numara: g.numara, ad: g.kisiAdi, metin: m.metin, es: es)
    }

    /// Gonder; `kid` varsa o konusmaya yerel "bekliyor" balonu eklenir.
    @discardableResult
    func gonder(numara: String, kid: String?, metin: String, es: Data? = nil) -> Bool {
        let t = metin.trimmingCharacters(in: .whitespacesAndNewlines)
        let alici = es ?? phone.es
        guard EsYonetici.shared.bagli(alici), !numara.isEmpty, SmsSinir.gonderilebilir(t) else { return false }
        sayac += 1
        let istek = "mac-\(Int(Date().timeIntervalSince1970))-\(sayac)"
        // Baska ese (bildirimden yanit): gosterilen listeye dokunmadan yalniz ona gider.
        if let hedef, alici != hedef {
            EsYonetici.shared.gonder(.smsGonder(SmsGonder(istekId: istek, numara: numara, metin: t)), es: alici)
            return true
        }
        hedef = alici
        let yerel = "yerel-\(istek)"
        bekleyen[istek] = (kid, yerel)
        if let kid {
            var l = mesajlar[kid] ?? []
            l.insert(SmsMesaj(mid: yerel, gelen: false, metin: t, zaman: Int64(Date().timeIntervalSince1970), durum: .bekliyor), at: 0)
            mesajlar[kid] = l
            if let i = konusmalar.firstIndex(where: { $0.kid == kid }) {
                konusmalar[i].son = SmsSinir.onizleme(t); konusmalar[i].zaman = Int64(Date().timeIntervalSince1970)
            }
        }
        phone.sendGunluk(.smsGonder(SmsGonder(istekId: istek, numara: numara, metin: t)))
        return true
    }

    func sonucGeldi(_ s: SmsSonuc, es: Data) {
        guard es == hedef, let b = bekleyen.removeValue(forKey: s.istekId) else { return }
        guard let kid = b.kid, var l = mesajlar[kid], let i = l.firstIndex(where: { $0.mid == b.mid }) else {
            // Yeni numaraya gonderildi: konusma listesi yenilensin.
            if s.durum == .gonderildi { yenile() }
            return
        }
        l[i].durum = s.durum == .gonderildi ? .gonderildi : .basarisiz
        if let mid = s.mid, !l.contains(where: { $0.mid == mid }) { l[i].mid = mid }
        mesajlar[kid] = l
    }

    func izinYokGeldi(es: Data) {
        guard es == hedef else { return }
        izinYok = true; yukleniyor = false; konusmalar = []; mesajlar = [:]; mesajSon = [:]
    }

    func sifirla(es: Data) {
        guard es == (hedef ?? PhoneModel.shared.es) else { return }
        hedef = nil
        konusmalar = []; konusmaToplam = 0; yukleniyor = false; izinYok = false; yuklendi = false
        mesajlar = [:]; mesajSon = [:]; seciliKid = nil; yeniNumara = ""; bekleyen = [:]
    }
}
