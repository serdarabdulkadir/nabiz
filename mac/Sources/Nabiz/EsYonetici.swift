// Ince yonetici (docs/protokol.md bolum 26): dinleyici, oturumlar, eslesme (SAS / QR), es listesi ve es nesneleri.
// Bir esin verisi ve davranisi PhoneModel'dedir; her gonderim hedef esin acik anahtariyla yapilir.
import SwiftUI
import SystemConfiguration
import NabizCore

@MainActor @Observable
final class EsYonetici {
    static let shared = EsYonetici()

    private(set) var liste = EsListesi()
    /// Arayuzun okudugu es. Asama A (`enFazla == 1`) boyunca tek nesne; es degisirse ayni nesne yeni ese baglanir.
    private(set) var secili = PhoneModel()
    @ObservationIgnored private var digerleri: [PhoneModel] = []
    private(set) var sas: String?
    private(set) var listenError: String?
    private(set) var lastError: String?
    private(set) var kopmaNedeni: PhoneLinkReason?

    @ObservationIgnored private let store = PeerStore()
    @ObservationIgnored private let server = PeerServer()
    @ObservationIgnored private let discovery = DiscoveryResponder()
    @ObservationIgnored private var sessions: [Int: PeerSession] = [:]   // baglanti kimligi -> oturum (aktif + aday)
    @ObservationIgnored private var openedAts: [Int: Date] = [:]
    @ObservationIgnored private var sasSinces: [Int: Date] = [:]
    /// Gosterilen kodun baglanti numarasi: onay yalniz buna gider.
    @ObservationIgnored private var gosterilenKod: Int?
    /// QR ekrani acikken SAS penceresi 1,5 sn gecikir (bolum 24.2): QR kaniti gelirse hic gosterilmez.
    @ObservationIgnored private var sasErtele: [Int: Task<Void, Never>] = [:]
    /// Es dosyalari okunamadi: liste yalniz bellekte, yazilmaz (kullanici "unut" demedikce).
    @ObservationIgnored private var okunamadi = false
    @ObservationIgnored private var started = false
    @ObservationIgnored private var housekeeping: Task<Void, Never>?

    private var modeller: [PhoneModel] { [secili] + digerleri }

    // MARK: Es sorgulari

    var birincil: Data? { liste.birincilKayit?.anahtar }
    /// Verilen esin nesnesi.
    func oturum(_ es: Data?) -> PhoneModel? { es.flatMap { k in modeller.first { $0.es == k } } }
    func bagli(_ es: Data?) -> Bool { es.map { server.slots.aktifId($0) != nil } ?? false }
    var bagliVar: Bool { server.slots.aktifSayisi > 0 }
    var bagliEsler: [PhoneModel] { modeller.filter { bagli($0.es) } }

    func eslesmis(_ es: Data) -> PairedPhone? {
        liste.kayit(es).map { PairedPhone(key: $0.anahtar, name: $0.ad, model: $0.model) }
    }

    func aktarAnahtari(_ es: Data) -> Data? { server.slots.aktifId(es).flatMap { sessions[$0]?.aktarKeyMaterial } }
    /// Esin aktif baglantisinin adresi; uzak odada nil.
    func adres(_ es: Data) -> String? { server.slots.aktifId(es).flatMap { server.remoteHost(of: $0) } }

    // MARK: Yasam dongusu

    func start() {
        guard !started else { return }
        started = true
        yukle()
        server.onOpen = { [weak self] id, odaEsi in self?.opened(id, odaEsi: odaEsi) }
        server.onData = { [weak self] id, data in self?.received(id, data) }
        server.onClose = { [weak self] id, es in self?.closed(id, es: es) }
        server.onListenState = { [weak self] err in self?.listenError = err }
        let mon = MacStateMonitor.shared
        mon.onChange = { [weak self] k, e, u in self?.bagliEsler.forEach { $0.macDurumu(k, e, u) } }
        mon.start()
        // UserDefaults degisikligi SwiftUI yerlesim gecisi sirasinda gelebilir (@AppStorage yazimi); burada panel
        // kurmak (CallBubble.makePanel) yerlesim kilidine yeniden girip cokertir (2026-12-21). Bir tur ertele.
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { _ in
            DispatchQueue.main.async {
                CallBubbleController.shared.update(); EsYonetici.shared.aiChanged()
                UzakOdaYonetici.shared.guncelle(); Gunluk.shared.ayarDegisti()
            }
        }
        startHousekeeping()
        AIStore.shared.onChange = { [weak self] in self?.aiChanged() }
        server.start(name: Self.computerName(), deviceId: store.deviceId())
        UzakOdaYonetici.shared.guncelle()
        let srv = server
        discovery.start(deviceId: store.deviceId(), name: Self.computerName()) { srv.tcpPort }
    }

    private func yukle() {
        let s = store.yukle(varsayilanIzinler: Self.bugunkuIzinler())
        liste = s.liste
        okunamadi = s.okunamadi
        if s.okunamadi || s.kaynak == .kurtarilamadi { NSLog("Nabiz: es listesi okunamadi ya da bozuk; eslesme yuklenemedi") }
        if s.kaynak == .kurtarilamadi { lastError = String(localized: "Eşleşme kaydı okunamadı. Telefonu yeniden bağla.") }
        secili.es = birincil
    }

    /// Tasinan ese kopyalanan bugunku genel ayarlar (protokol 26.4 ozellik adlari).
    private static func bugunkuIzinler() -> [String: Bool] {
        let d = UserDefaults.standard
        func on(_ key: String, _ def: Bool) -> Bool { d.object(forKey: key) as? Bool ?? def }
        return ["durum": true, "aktar": on(SettingsKey.aktarOn, true), "pano": Gunluk.panoOn, "link": Gunluk.linkOn,
                "medya": Gunluk.medyaIzin,
                "komut": on(SettingsKey.cmdRefresh, true) || on(SettingsKey.cmdLock, false)
                    || on(SettingsKey.cmdWake, true) || on(SettingsKey.cmdSleep, false),
                "dosya": on(SettingsKey.macDosyaOn, false), "ekran": on(SettingsKey.ekranOn, false),
                "kumanda": on(SettingsKey.kumandaOn, true)]
    }

    private func kaydet(zorla: Bool = false) {
        guard !okunamadi || zorla else { return }
        store.kaydet(&liste)
    }

    // MARK: Disaridan cagrilar

    /// QR davet bilgisi (bolum 24.1): cihaz kimligi, gorunen ad, kalici acik anahtar, dinlenen TCP portu.
    var eslesBilgisi: (id: String, ad: String, pk: Data, port: UInt16) {
        (store.deviceId(), Self.computerName(), store.identity().publicKey, server.tcpPort ?? PeerServer.preferredPort)
    }

    /// `baglanti`: kodun gosterildigi baglanti; nil = su an gosterilen kod.
    func confirmSAS(accepted: Bool, baglanti: Int? = nil) {
        guard let cid = baglanti ?? gosterilenKod, cid == gosterilenKod, server.slots.kodOnayiGecerli(cid),
              var s = sessions[cid] else { return }
        let out = s.confirmSAS(accepted: accepted)
        sessions[cid] = s
        apply(out, from: cid)
    }

    /// Eslesmeyi unut: pin silinir (liste, yedek, ayna), yalniz o esin baglantisi kapanir.
    func unut(_ es: Data) {
        guard liste.unut(es) else { return }
        kaydet(zorla: true)
        lastError = nil; kopmaNedeni = nil
        if liste.esler.isEmpty {
            server.closeAll()
        } else {
            // `hs`i gelmemis adayin kabul kumesi unutulan esi hala icerebilir: o da kapanir, yeniden baglanir.
            let adaylar = server.slots.adaylar.filter {
                guard let k = sessions[$0]?.karsiAnahtar else { return true }
                return k.isEmpty || k == es
            }
            if let a = server.slots.aktifId(es) { server.close(a) }
            adaylar.forEach { server.close($0) }
        }
        digerleri.removeAll { $0.es == es }
        if secili.es == es { secili.es = birincil }
        UzakOdaYonetici.shared.guncelle()   // pin yok: oda birakilir
    }

    /// Uzak oda: ilk mesaji `hs` olan sanal akis. Yalniz o odanin esi kabul edilir (bolum 26.6).
    func uzakAkisKabul(_ akis: UzakAkis, es: Data) {
        guard liste.kayit(es) != nil else { akis.kapat(); return }
        server.acceptVirtual(akis, es: es)
    }

    func panelOpenChanged(_ open: Bool) { bagliEsler.forEach { $0.panelOpenChanged(open) } }

    func aiChanged() { bagliEsler.forEach { $0.aiChanged() } }

    // MARK: Gonderim

    /// Tek ese gonderim; o esin aktif oturumu yoksa sessizce duser.
    func gonder(_ message: PeerMessage, es: Data?, id: Int? = nil) {
        guard let es, let aid = server.slots.aktifId(es), var s = sessions[aid] else { return }
        do {
            let frame = try s.send(PeerEnvelope(message, id: id))
            sessions[aid] = s
            server.send(frame, to: aid); oturum(es)?.lastSent = Date()
        } catch {
            server.close(aid)
        }
    }

    /// Bagli her ese (Mac'in kendi durumu: pano, medya, bildirim).
    func yayinla(_ message: PeerMessage) { bagliEsler.forEach { gonder(message, es: $0.es) } }

    // MARK: Baglanti

    private func opened(_ id: Int, odaEsi: Data?) {
        let model = [SystemInfo.modelName(), SystemInfo.chipName()].compactMap { $0 }
        let hello = PeerHello(ad: Self.computerName(), surum: Self.appVersion, cihazId: store.deviceId(), platform: "mac",
                              model: model.isEmpty ? nil : (model.count == 2 ? "\(model[0]) (\(model[1]))" : model[0]))
        // QR ekrani acikken yerel baglantida baska anahtarli telefon yalniz QR kanitiyla kabul edilir (bolum 24.2).
        let ekran = EslesModel.shared.acik && !server.isRemote(id)
        var s = PeerSession(role: .mac, identity: store.identity(), hello: hello, qrKabul: ekran,
                            pinliKume: odaEsi.map { [$0] } ?? liste.kabulKumesi(),
                            yeniEsKabul: liste.yeniEsKabulEdilir(ekranAcik: ekran, yerelAg: !server.isRemote(id)))
        let out = s.start()
        sessions[id] = s
        openedAts[id] = Date()
        if !bagliVar { lastError = nil }
        refreshLink()
        apply(out, from: id)
    }

    /// Aktif baglanti numarasinin es nesnesi (aday ise nil).
    private func esNesnesi(baglanti id: Int) -> PhoneModel? {
        oturum(server.slots.aktif.first { $0.value == id }?.key)
    }

    private func received(_ id: Int, _ data: Data) {
        guard var s = sessions[id] else { return }
        esNesnesi(baglanti: id)?.lastReceived = Date()
        let out = s.receive(data)
        sessions[id] = s
        if s.pinliEslesti { server.pinliIsaretle(id) }
        apply(out, from: id)
    }

    private func unutBaglanti(_ id: Int) {
        sessions[id] = nil; openedAts[id] = nil; sasSinces[id] = nil
        sasErtele.removeValue(forKey: id)?.cancel()
        if gosterilenKod == id { gosterilenKod = nil }
    }

    private func closed(_ id: Int, es: Data?) {
        unutBaglanti(id)
        if let es { oturumBitti(es) }
        refreshLink()
    }

    /// Yalniz biten esin durumu sifirlanir. `yeni`: ayni anda onun yerine kurulan es.
    private func oturumBitti(_ es: Data, yeni: Data? = nil) {
        let digerVar = bagliEsler.contains { $0.es != es && $0.es != yeni }
        oturum(es)?.oturumBitti(es: es)
        MedyaTuslari.shared.oturumBitti(es: es, digerVar: digerVar)
        KameraModel.shared.oturumKapandi(es: es); KumandaAlici.shared.oturumKapandi(es: es); TaraModel.shared.sifirla(es: es)
        UzakGosterge.shared.oturumBitti(es: es)
        KonumModel.shared.sifirla(es: es)
        if !digerVar { MacBildirimIzleyici.shared.durdur() }
    }

    /// Gorunen baglanti durumu: esin aktif oturumu varsa bagli; secili este yoksa adayin el sikisma / SAS asamasi.
    private func refreshLink() {
        let sasta = gosterilenKod.map { sasSinces[$0] != nil && sessions[$0]?.state == .sasBekliyor } ?? false
        for m in modeller {
            if bagli(m.es) { m.link = .bagli }
            else if m === secili, !server.slots.adaylar.isEmpty {
                // SAS gosterilmeden (QR yolu ya da ertelenmis SAS) "baglaniyor" gorunur.
                m.link = sasta ? .sasBekliyor : .elSikisma
            } else {
                m.link = .dinliyor
            }
        }
        if !sasta { sas = nil; SASPrompt.hide() }
    }

    private func showSAS(_ code: String, for id: Int) {
        sas = code; sasSinces[id] = Date(); gosterilenKod = id
        SASPrompt.show(code: code, baglanti: id)
        refreshLink()
    }

    private func apply(_ out: PeerSessionOutput, from id: Int) {
        for f in out.frames { server.send(f, to: id); esNesnesi(baglanti: id)?.lastSent = Date() }
        for e in out.events { handle(e, from: id) }
    }

    private func handle(_ event: PeerSessionEvent, from id: Int) {
        switch event {
        case .sasGerekli(let code, _):
            // Ayni anda tek kod penceresi.
            guard server.kodPenceresiAc(id, kapasiteVar: liste.esler.count < EsListesi.enFazla) else { server.close(id); return }
            guard EslesModel.shared.acik else { showSAS(code, for: id); return }
            sasErtele[id] = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(1500))
                guard !Task.isCancelled, let self, self.sessions[id]?.state == .sasBekliyor else { return }
                self.sasErtele[id] = nil
                self.showSAS(code, for: id)
            }
            refreshLink()
        case .eslesQrKanit(let kanit, let phoneKey):
            // QR eslesme (bolum 24.2): jetonla sabit zamanli dogrulama; SAS gosterilmez.
            sasErtele.removeValue(forKey: id)?.cancel()
            guard var s = sessions[id] else { return }
            let ok = EslesModel.shared.kanitDogrula(kanit, telefonPub: phoneKey, macPub: store.identity().publicKey)
            let out = s.confirmQR(accepted: ok)
            sessions[id] = s
            apply(out, from: id)
        case .kuruldu(let key, let name):
            kuruldu(id, key: key, name: name)
        case .mesaj(let env):
            esNesnesi(baglanti: id)?.mesaj(env)
        case .taahhutsuzTelefon:
            lastError = String(localized: "Telefondaki Nabız'ı güncelle ya da QR ile eşleş.")
        case .bilinmeyenTip:
            guard let m = esNesnesi(baglanti: id) else { return }
            gonder(.error(PeerError(kod: "bilinmeyen_tip")), es: m.es)
        case .kapandi(let err):
            if let text = Self.describe(err) { lastError = text }
            switch err {
            case .anahtarUyusmuyor: kopmaNedeni = .anahtarDegisti
            case .surumUyusmuyor: kopmaNedeni = .surumUyumsuz
            default: break
            }
            if err == .eslesReddedildi {
                // `error esles_red` cercevesi gitsin diye kapatma kisa gecikir.
                EslesModel.shared.reddedildi()
                Task { [weak self] in try? await Task.sleep(for: .milliseconds(300)); self?.server.close(id) }
            } else {
                server.close(id)
            }
        }
    }

    /// Aday dogrulandi: ayni esin eski oturumu kapanir. Tek es sinirinda yeni anahtar eskisinin yerini alir.
    private func kuruldu(_ id: Int, key: Data, name: String) {
        var yeniListe = liste
        let yeniEs = liste.kayit(key) == nil
        if yeniEs {
            let kayit = EsKaydi(anahtar: key, ad: name, eklendi: Int64(Date().timeIntervalSince1970 * 1000),
                                izinler: ["durum": true, "aktar": true])   // 26.4 yeni es varsayilani
            guard yeniListe.ekle(kayit) != .dolu else { server.close(id); return }
        }
        let r = server.promote(id, anahtar: key)
        guard r.promoted else { server.close(id); return }
        if let old = r.replaced { unutBaglanti(old); oturumBitti(key) }
        // Listeden dusen esin (tek es siniri) oturumu kapanir.
        for (k, cid) in server.slots.aktif where yeniListe.kayit(k) == nil {
            server.sessizKapat(cid); unutBaglanti(cid); oturumBitti(k, yeni: key)
        }
        lastError = nil; kopmaNedeni = nil
        sasErtele.removeValue(forKey: id)?.cancel()
        if gosterilenKod == id { gosterilenKod = nil }
        if yeniEs {
            liste = yeniListe
            kaydet()
        }
        let m = baglanacakNesne(key)
        refreshLink()
        if yeniEs { EslesModel.shared.tamamlandi(ad: name) }
        m.oturumKuruldu(ad: name, remote: server.isRemote(id))
        UzakOdaYonetici.shared.guncelle()   // ilk eslesme: oda artik turetilebilir
        MedyaTuslari.shared.oturumAcildi()
        KumandaAlici.shared.oturumAcildi(es: key)
        MacBildirimIzleyici.shared.baslat()
    }

    private func baglanacakNesne(_ es: Data) -> PhoneModel {
        if let m = oturum(es) { return m }
        if secili.es == nil || liste.kayit(secili.es!) == nil { secili.es = es; return secili }
        let m = PhoneModel()
        m.es = es
        digerleri.append(m)
        return m
    }

    /// Dogrulanmis `hello`: ad / model tazelenir, `cihazId` ilk seferde sabitlenir.
    func helloGeldi(_ h: PeerHello, es: Data) {
        guard var k = liste.kayit(es) else { return }
        k.ad = h.ad; k.model = h.model; k.platform = h.platform; k.ozellikler = h.ozellikler
        var yeni = liste
        yeni.ekle(k)
        _ = yeni.cihazIdSabitle(anahtar: es, cihazId: h.cihazId)
        guard yeni.esler != liste.esler else { return }
        liste = yeni
        kaydet()
    }

    // MARK: Zamanlayici

    /// Aday: el sikisma 10 sn, SAS onayi 60 sn zaman asimi. Aktif: ping 15 sn, 45 sn sessizlikte kapat.
    private func startHousekeeping() {
        housekeeping?.cancel()
        housekeeping = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard let self, !Task.isCancelled else { return }
                self.tick()
            }
        }
    }

    private func tick() {
        let now = Date()
        let aktifler = Set(server.slots.aktif.values)
        for (id, s) in Array(sessions) where !aktifler.contains(id) {
            // SAS gosterilmeyen bekleme (QR yolu) da el sikisma zaman asimina tabidir.
            if s.state == .elSikismaBekliyor || (s.state == .sasBekliyor && sasSinces[id] == nil),
               now.timeIntervalSince(openedAts[id] ?? now) > (server.isRemote(id) ? ConnectionSlots.remoteCandidateTimeout : ConnectionSlots.candidateTimeout) {
                lastError = String(localized: "El sıkışma zaman aşımı"); server.close(id)
            } else if s.state == .sasBekliyor, now.timeIntervalSince(sasSinces[id] ?? now) > 60 {
                lastError = String(localized: "Eşleşme onayı zaman aşımı"); server.close(id)
            }
        }
        for m in bagliEsler {
            if now.timeIntervalSince(m.lastReceived) > 45 {
                lastError = String(localized: "Telefondan yanıt yok")
                if let es = m.es, let aid = server.slots.aktifId(es) { server.close(aid) }
                continue
            }
            if now.timeIntervalSince(m.lastPing) >= 15 { m.sendPing() }
        }
    }

    // MARK: Yardimcilar

    private static func computerName() -> String {
        (SCDynamicStoreCopyComputerName(nil, nil) as String?) ?? "Mac"
    }

    private static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.5.0"
    }

    private static func describe(_ e: PeerSessionError) -> String? {
        switch e {
        case .anahtarUyusmuyor: String(localized: "Eşleşme anahtarı değişti. Telefonu QR ile yeniden bağla.")
        case .eslesReddedildi: String(localized: "QR doğrulanamadı. Süresi dolmuş olabilir; yeni QR ile tekrar dene.")
        case .sasReddedildi: nil
        case .surumUyusmuyor: e.surumMetni
        default: String(localized: "Bağlantı kapandı (\(e)).")
        }
    }

    /// Tum eslerin baglanti kopma denetimi icin (AlertCenter).
    var esNesneleri: [PhoneModel] { modeller }
}
