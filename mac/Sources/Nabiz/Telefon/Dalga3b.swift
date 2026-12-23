// Mac telefonda (docs/protokol.md bolum 23): Mac bildirimleri telefona, Mac dosyalari, Mac ekrani, telefon konumu.
// Protokol ve saf kararlar NabizCore/Dalga3b.swift'te; burada sistem cagrilari, izin akislari ve karolar.
import AppKit
import CoreGraphics
import ImageIO
import MapKit
import QuickLookThumbnailing
import ScreenCaptureKit
import SwiftUI
import UniformTypeIdentifiers
import NabizCore

extension SettingsKey {
    static let macBildirimOn = "macbildirim.on"            // Mac bildirimlerini telefona gonder, KAPALI
    static let macBildirimKilitli = "macbildirim.kilitli"  // Yalniz Mac kilitliyken / bostayken ilet, ACIK
    static let macBildirimKapali = "macbildirim.kapali"    // [bundle id]: telefona gonderilmeyen uygulamalar
    static let macDosyaOn = "macdosya.on"                  // Telefondan Mac dosyalarina erisim, KAPALI
    static let macDosyaKok = "macdosya.kok"                // kok klasor yolu (yoksa ev klasoru)
    static let ekranOn = "ekran.on"                        // Telefondan Mac ekranini gorme, KAPALI
    static let konumOn = "konum.on"                        // Telefon nerede karosu, KAPALI
}

private func ayar(_ k: String, _ v: Bool) -> Bool { UserDefaults.standard.object(forKey: k) as? Bool ?? v }

private func sistemAyarlari(_ s: String) {
    if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(s)") { NSWorkspace.shared.open(u) }
}

/// JPEG kodlama: CGImage'i `en` genislige olcekler (kucultme), verilen kalitede kodlar.
enum JpegKodlayici {
    static func kodla(_ img: CGImage, en: Int, kalite: Double) -> Data? {
        var kaynak = img
        if en < img.width {
            let h = JpegSigdirma.yukseklik(kaynakW: img.width, kaynakH: img.height, en: en)
            guard let ctx = CGContext(data: nil, width: en, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
            ctx.interpolationQuality = .high
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: en, height: h))
            guard let k = ctx.makeImage() else { return nil }
            kaynak = k
        }
        let out = NSMutableData()
        guard let d = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(d, kaynak, [kCGImageDestinationLossyCompressionQuality: kalite] as CFDictionary)
        guard CGImageDestinationFinalize(d) else { return nil }
        return out as Data
    }

    static func boyut(_ img: CGImage, en: Int) -> (Int, Int) {
        let w = min(en, img.width)
        return (w, JpegSigdirma.yukseklik(kaynakW: img.width, kaynakH: img.height, en: w))
    }
}

// MARK: 23.1 Mac bildirimleri

@MainActor @Observable
final class MacBildirimIzleyici {
    static let shared = MacBildirimIzleyici()

    /// nil: henuz denenmedi.
    private(set) var tamDiskErisimi: Bool?
    /// Gorulen uygulamalar (bundle id -> ad), ayar listesi icin; yalniz bellekte.
    private(set) var uygulamalar: [String: String] = [:]
    private(set) var kapali: Set<String> = Set(UserDefaults.standard.stringArray(forKey: SettingsKey.macBildirimKapali) ?? [])

    private var gorev: Task<Void, Never>?
    private var sonRecId: Int64?
    private var sonDegisme: Date?
    private let db = BildirimDB.varsayilanYol()
    private let kopyaKlasor = FileManager.default.temporaryDirectory.appendingPathComponent("nabiz-usernoted", isDirectory: true)

    var acik: Bool { ayar(SettingsKey.macBildirimOn, false) }

    func baslat() {
        BildirimDB.kalintiTemizle(hedef: kopyaKlasor)
        erisimiDenetle()
        guard gorev == nil else { return }
        gorev = Task { [weak self] in
            while !Task.isCancelled {
                await self?.yokla()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    func durdur() {
        gorev?.cancel(); gorev = nil
        sonRecId = nil; sonDegisme = nil
        try? FileManager.default.removeItem(at: kopyaKlasor)
    }

    /// Tam Disk Erisimi yoksa veritabani okunamaz (dosya var ama acilamaz).
    func erisimiDenetle() {
        tamDiskErisimi = Izinler.shared.tamDiskVar(deneme: db)
    }

    func tamDiskErisimiAc() { Izinler.shared.ac(.tamDisk) }

    func uygulamaAcik(_ paket: String) -> Bool { !kapali.contains(paket) }

    func uygulamaAyarla(_ paket: String, acik: Bool) {
        if acik { kapali.remove(paket) } else { kapali.insert(paket) }
        UserDefaults.standard.set(kapali.sorted(), forKey: SettingsKey.macBildirimKapali)
    }

    private func yokla() async {
        guard acik, EsYonetici.shared.bagliVar else { sonDegisme = nil; return }
        let degisme = BildirimDB.degisme(db)
        guard let degisme else { tamDiskErisimi = false; return }
        if degisme == sonDegisme, sonRecId != nil { return }
        let db = db, hedef = kopyaKlasor, sonra = sonRecId
        let sonuc: Result<(Int64, [MacBildirimKaydi]), Error> = await Task.detached(priority: .utility) {
            Result {
                let kopya = try BildirimDB.kopyala(db, hedef: hedef)
                defer { try? FileManager.default.removeItem(at: hedef) }
                guard let sonra else { return (try BildirimDB.enBuyukRecId(kopya), []) }   // ilk acilista eskiler gonderilmez
                let k = try BildirimDB.oku(kopya, sonra: sonra)
                return (k.last?.recId ?? sonra, k)
            }
        }.value
        switch sonuc {
        case .failure: tamDiskErisimi = false
        case .success(let (enSon, kayitlar)):
            tamDiskErisimi = true
            sonDegisme = degisme
            sonRecId = enSon
            for k in kayitlar { gonder(k) }
        }
    }

    private func gonder(_ k: MacBildirimKaydi) {
        let ad = Self.uygulamaAdi(k.paket)
        if k.paket != Bundle.main.bundleIdentifier { uygulamalar[k.paket] = ad ?? k.paket }
        guard MacBildirimKosul.gonder(yalnizKilitliBosta: ayar(SettingsKey.macBildirimKilitli, true),
                                      kilitli: MacStateMonitor.shared.locked, bostaSn: Self.bostaSn()) else { return }
        guard let m = MacBildirimSuzgec.mesaj(k, uygulamaAdi: ad, kapali: kapali, kendiPaket: Bundle.main.bundleIdentifier) else { return }
        EsYonetici.shared.yayinla(.macNotif(m))
    }

    static func bostaSn() -> TimeInterval {
        // "Herhangi bir girdi" olay turu: ~0 (kCGAnyInputEventType).
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    }

    static func uygulamaAdi(_ paket: String) -> String? {
        guard let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: paket) else { return nil }
        let b = Bundle(url: u)
        return (b?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (b?.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? u.deletingPathExtension().lastPathComponent
    }
}

// MARK: 23.2 Mac dosyalari

@MainActor
final class MacDosyaSunucu {
    static let shared = MacDosyaSunucu()

    /// Ayar acik VE kullanici o esin oturumunda gostergeden kesmedi (22.3).
    private func acik(_ es: Data) -> Bool { ayar(SettingsKey.macDosyaOn, false) && !UzakGosterge.shared.kesildi(.dosya, es: es) }

    var kok: URL {
        if let p = UserDefaults.standard.string(forKey: SettingsKey.macDosyaKok), FileManager.default.fileExists(atPath: p) {
            return URL(fileURLWithPath: p, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }

    /// Kok ev klasoruyse `Library` gizli ve erisilemez.
    private var gizliler: Set<String> {
        let ev = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        return kok.standardizedFileURL.path == ev ? ["library"] : []
    }

    func kokSec() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.allowsMultipleSelection = false
        p.prompt = String(localized: "Seç"); p.message = String(localized: "Telefonun göz atabileceği klasörü seç")
        p.directoryURL = kok
        NSApp.activate()
        guard p.runModal() == .OK, let u = p.url else { return }
        UserDefaults.standard.set(u.path, forKey: SettingsKey.macDosyaKok)
    }

    func isle(_ m: PeerMessage, id: Int?, es: Data) {
        let yanit: @MainActor (PeerMessage) -> Void = { EsYonetici.shared.gonder($0, es: es, id: id) }   // yalniz isteyene
        guard acik(es) else { yanit(.error(PeerError(kod: "izin_yok", mesaj: "macdosya"))); return }
        UzakGosterge.shared.olay(.dosya, es: es)
        let kok = kok, gizli = gizliler
        switch m {
        case .macdosyaListe(let istek):
            Task {
                let r = await Task.detached(priority: .userInitiated) { Result { try MacDosyaYolu.liste(kok: kok, istek: istek, gizliKokAdlari: gizli) } }.value
                switch r {
                case .success(let s): yanit(.macdosyaSayfa(s))
                case .failure: yanit(.error(PeerError(kod: "yol_gecersiz")))
                }
            }
        case .macdosyaIste(let yollar):
            Task {
                let urls = await Task.detached(priority: .userInitiated) { MacDosyaYolu.dosyalar(kok: kok, yollar: yollar, gizliKokAdlari: gizli) }.value
                guard !urls.isEmpty else { yanit(.error(PeerError(kod: "yol_gecersiz"))); return }
                AktarModel.shared.send(urls, oto: AktarTeklif.otoIstek, es: es)
            }
        case .macdosyaOnizle(let o):
            guard let u = MacDosyaYolu.cozumle(kok: kok, yol: o.yol, gizliKokAdlari: gizli) else {
                yanit(.error(PeerError(kod: "yol_gecersiz"))); return
            }
            Task {
                if let v = await Self.onizleme(u, istek: o) {
                    yanit(.macdosyaOnizleme(v))
                } else {
                    yanit(.error(PeerError(kod: "desteklenmiyor")))
                }
            }
        case .macdosyaKucuk(let k):
            guard let u = MacDosyaYolu.cozumle(kok: kok, yol: k.yol, gizliKokAdlari: gizli) else {
                yanit(.error(PeerError(kod: "yol_gecersiz"))); return
            }
            Task {
                let jpeg = await Self.kucukResim(u)
                yanit(.macdosyaKucuk(DosyaKucuk(yol: k.yol, jpeg: jpeg?.base64EncodedString())))
            }
        default: break
        }
    }

    /// Buyuk onizleme (23.2 `macdosya.onizle`): gorsel -> ImageIO kucultme; PDF / video / diger -> QuickLook buyuk temsil.
    /// JPEG <= 900 KiB (23.3 sigdirma). Uretilemezse nil (`error desteklenmiyor`).
    static func onizleme(_ u: URL, istek: MacDosyaOnizle) async -> MacDosyaOnizleme? {
        let en = istek.etkinEn
        let tip = UTType(filenameExtension: u.pathExtension)
        let mime = tip?.preferredMIMEType ?? "application/octet-stream"
        var sayfa: Int?
        if tip?.conforms(to: .pdf) == true, let pdf = CGPDFDocument(u as CFURL) { sayfa = pdf.numberOfPages }
        var img: CGImage?
        if tip?.conforms(to: .image) == true {
            img = await Task.detached(priority: .userInitiated) { () -> CGImage? in
                guard let kaynak = CGImageSourceCreateWithURL(u as CFURL, nil) else { return nil }
                let secenek: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: en,
                ]
                return CGImageSourceCreateThumbnailAtIndex(kaynak, 0, secenek as CFDictionary)
            }.value
        }
        if img == nil {
            let istek = QLThumbnailGenerator.Request(fileAt: u, size: CGSize(width: en, height: en), scale: 1, representationTypes: .thumbnail)
            img = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: istek).cgImage
        }
        guard let img else { return nil }
        let kopya = img
        let s = await Task.detached(priority: .userInitiated) {
            JpegSigdirma.sigdir(en: min(en, kopya.width), kalite: 0.8, enKucuk: min(JpegSigdirma.enKucukEn, kopya.width)) {
                JpegKodlayici.kodla(kopya, en: $0, kalite: $1)
            }
        }.value
        guard let s else { return nil }
        let (w, h) = JpegKodlayici.boyut(img, en: s.en)
        return MacDosyaOnizleme(yol: istek.yol, jpeg: s.veri.base64EncodedString(), w: w, h: h, tur: mime, sayfa: sayfa)
    }

    /// QuickLook kucuk resmi: 160 px, <= 32 KiB JPEG; uretilemezse nil.
    static func kucukResim(_ u: URL) async -> Data? {
        let istek = QLThumbnailGenerator.Request(fileAt: u, size: CGSize(width: 160, height: 160), scale: 1, representationTypes: .thumbnail)
        guard let r = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: istek) else { return nil }
        let img = r.cgImage
        return JpegSigdirma.sigdir(en: min(160, img.width), kalite: 0.7, sinir: DosyaKucuk.enFazlaJpegBayt, enKucuk: 48) {
            JpegKodlayici.kodla(img, en: $0, kalite: $1)
        }?.veri
    }
}

// MARK: 23.3 Mac ekrani

@MainActor @Observable
final class EkranPaylasim {
    static let shared = EkranPaylasim()

    var izin: Bool { Izinler.shared.ekranKaydi }
    private var sonIstek: TimeInterval = 0

    /// Ayar acik VE kullanici o esin oturumunda gostergeden kesmedi (22.3).
    private func acik(_ es: Data) -> Bool { ayar(SettingsKey.ekranOn, false) && !UzakGosterge.shared.kesildi(.ekran, es: es) }

    func izinDenetle() { _ = Izinler.shared.ekranKaydiVar() }

    /// Ayar satiri dugmesi (kullanici istedi): sistem istemi, reddedilmisse Sistem Ayarlari.
    func izinIste() { Izinler.shared.ac(.ekranKaydi) }

    func isle(_ istek: EkranIste, id: Int?, es: Data) {
        let yanit: @MainActor (PeerMessage) -> Void = { EsYonetici.shared.gonder($0, es: es, id: id) }   // yalniz isteyene
        guard acik(es) else { yanit(.error(PeerError(kod: "izin_yok", mesaj: "ekran"))); return }
        izinDenetle()
        guard izin else {
            yanit(.error(PeerError(kod: "izin_yok", mesaj: "ekran")))
            // Hic sorulmadiysa bir kez sistem istemi; sorulduysa / reddedildiyse yalniz ayar satiri.
            Izinler.shared.birKezIste(.ekranKaydi, verildi: false)
            return
        }
        let simdi = ProcessInfo.processInfo.systemUptime
        guard simdi - sonIstek >= 1 else { yanit(.error(PeerError(kod: "mesgul"))); return }
        sonIstek = simdi
        UzakGosterge.shared.olay(.ekran, es: es)
        Task {
            do {
                let g = try await Self.yakala(istek)
                yanit(.ekranGoruntu(g))
            } catch EkranHata.cokBuyuk {
                yanit(.error(PeerError(kod: "cok_buyuk")))
            } catch {
                izinDenetle()
                yanit(.error(PeerError(kod: izin ? "hata" : "izin_yok", mesaj: izin ? nil : "ekran")))
            }
        }
    }

    enum EkranHata: Error { case ekranYok, cokBuyuk }

    /// Ana ekrandan tek kare, orani korunarak `en` genislige; 900 KiB'ye sigdirilir.
    static func yakala(_ istek: EkranIste) async throws -> EkranGoruntu {
        let icerik = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let anaId = CGMainDisplayID()
        guard let ekran = icerik.displays.first(where: { $0.displayID == anaId }) ?? icerik.displays.first else { throw EkranHata.ekranYok }
        let filtre = SCContentFilter(display: ekran, excludingWindows: [])
        let ayar = SCStreamConfiguration()
        let pikselW = Int(CGDisplayPixelsWide(ekran.displayID))
        let pikselH = Int(CGDisplayPixelsHigh(ekran.displayID))
        let en = min(istek.etkinEn, max(pikselW, ekran.width))
        ayar.width = en
        ayar.height = JpegSigdirma.yukseklik(kaynakW: max(pikselW, ekran.width), kaynakH: max(pikselH, ekran.height), en: en)
        ayar.showsCursor = true
        let img = try await SCScreenshotManager.captureImage(contentFilter: filtre, configuration: ayar)
        guard let s = JpegSigdirma.sigdir(en: min(en, img.width), kalite: istek.etkinKalite, kodla: { JpegKodlayici.kodla(img, en: $0, kalite: $1) }) else {
            throw EkranHata.cokBuyuk
        }
        let (w, h) = JpegKodlayici.boyut(img, en: s.en)
        return EkranGoruntu(jpeg: s.veri.base64EncodedString(), w: w, h: h, zaman: Int64(Date().timeIntervalSince1970))
    }
}

// MARK: 23.4 Telefon nerede

@MainActor @Observable
final class KonumModel {
    static let shared = KonumModel()

    enum Durum: Equatable { case bos, bekliyor, izinYok, zamanAsimi, hata }

    /// Yalniz bellekte; diske yazilmaz.
    private(set) var konum: TelKonum?
    private(set) var durum: Durum = .bos
    private var zamanlayici: Task<Void, Never>?
    /// Konumu istenen es; baska esin yaniti yok sayilir.
    @ObservationIgnored private var hedef: Data?

    var acik: Bool { ayar(SettingsKey.konumOn, false) }

    func iste() {
        guard PhoneModel.shared.link == .bagli else { return }
        durum = .bekliyor
        hedef = PhoneModel.shared.es
        EsYonetici.shared.gonder(.konumIste, es: hedef)
        zamanlayici?.cancel()
        zamanlayici = Task { [weak self] in
            try? await Task.sleep(for: .seconds(35))
            guard !Task.isCancelled, let self, self.durum == .bekliyor else { return }
            self.durum = .zamanAsimi
        }
    }

    func geldi(_ k: TelKonum, es: Data) {
        guard es == (hedef ?? PhoneModel.shared.es) else { return }
        hedef = es
        zamanlayici?.cancel()
        guard k.gecerli else { durum = .hata; return }
        konum = k; durum = .bos
    }

    func hataGeldi(_ kod: String, es: Data) {
        guard es == hedef, durum == .bekliyor else { return }
        zamanlayici?.cancel()
        durum = kod == "izin_yok" ? .izinYok : kod == "zaman_asimi" ? .zamanAsimi : .hata
    }

    func sifirla(es: Data) {
        guard es == (hedef ?? PhoneModel.shared.es) else { return }
        zamanlayici?.cancel(); konum = nil; durum = .bos; hedef = nil
    }

    func haritalardaAc() {
        guard let k = konum else { return }
        let item = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: k.lat, longitude: k.lon)))
        item.name = EsYonetici.shared.oturum(hedef)?.phoneName ?? String(localized: "Telefon")
        item.openInMaps()
    }
}

/// Telefon sekmesi karosu: harita, dogruluk dairesi, "3 dk once", Yenile / Haritalar'da ac / Telefonu caldir.
struct TelefonNeredeTile: View {
    var phone: PhoneModel
    var model = KonumModel.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let bagli = phone.link == .bagli
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack {
                TileTitle(text: String(localized: "Telefon nerede"))
                Spacer(minLength: 0)
                if model.durum == .bekliyor { ProgressView().controlSize(.small).accessibilityLabel("Konum bekleniyor") }
            }
            if let k = model.konum {
                harita(k)
                TimelineView(.periodic(from: .now, by: 30)) { ctx in
                    Text(Self.altBilgi(k, simdi: ctx.date))
                        .font(.system(size: 13)).foregroundStyle(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text(Self.durumMetni(model.durum, bagli: bagli))
                    .font(.system(size: 13)).foregroundStyle(model.durum == .izinYok ? Palette.warning : Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if model.konum != nil, model.durum != .bos, model.durum != .bekliyor {
                Text(Self.durumMetni(model.durum, bagli: bagli))
                    .font(.system(size: 13)).foregroundStyle(Palette.warning).fixedSize(horizontal: false, vertical: true)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Space.sm) { dugmeler(bagli) ; Spacer(minLength: 0) }
                VStack(alignment: .leading, spacing: Space.sm) { dugmeler(bagli) }
            }
        }
        .padding(.vertical, 14).padding(.horizontal, Space.lg)
        .glassTile()
        .onAppear { if bagli, model.konum == nil, model.durum == .bos { model.iste() } }
    }

    @ViewBuilder private func dugmeler(_ bagli: Bool) -> some View {
        MiniPill(title: model.konum == nil ? String(localized: "Konumu al") : String(localized: "Yenile"), symbol: "location", enabled: bagli && model.durum != .bekliyor) { model.iste() }
            .accessibilityHint(String(localized: "Telefondan güncel konumu ister"))
        if model.konum != nil {
            MiniPill(title: String(localized: "Haritalar'da aç"), symbol: "map", enabled: true) { model.haritalardaAc() }
        }
        MiniPill(title: phone.finding ? String(localized: "Çalıyor") : String(localized: "Telefonu çaldır"), symbol: "speaker.wave.2", enabled: bagli) { phone.findPhone() }
            .accessibilityHint(String(localized: "Telefon sessizde olsa bile ses çalar"))
    }

    private func harita(_ k: TelKonum) -> some View {
        let c = CLLocationCoordinate2D(latitude: k.lat, longitude: k.lon)
        let yaricap = max(150, k.dogruluk * 3)
        let bolge = MKCoordinateRegion(center: c, latitudinalMeters: yaricap * 2, longitudinalMeters: yaricap * 2)
        return Map(initialPosition: .region(bolge), interactionModes: [.zoom, .pan]) {
            MapCircle(center: c, radius: max(5, k.dogruluk))
                .foregroundStyle(Palette.accent.opacity(0.18))
                .stroke(Palette.accent.opacity(0.6), lineWidth: 1)
            Marker(phone.phoneName ?? String(localized: "Telefon"), systemImage: "smartphone", coordinate: c).tint(Palette.accent)
        }
        .id("\(k.lat),\(k.lon),\(k.zaman)")
        .frame(maxWidth: .infinity).frame(height: 150)
        .clipShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .accessibilityLabel("Telefonun konumu haritada, doğruluk yaklaşık \(Int(k.dogruluk.rounded())) metre")
    }

    static func altBilgi(_ k: TelKonum, simdi: Date) -> String {
        var p = [onceMetni(Date(timeIntervalSince1970: TimeInterval(k.zaman)), simdi: simdi), "± \(Int(k.dogruluk.rounded())) m"]
        if let pil = k.pil { p.append(String(localized: "Pil \(Dil.yuzde(pil))")) }
        return p.joined(separator: " · ")
    }

    static func onceMetni(_ t: Date, simdi: Date) -> String {
        let sn = max(0, simdi.timeIntervalSince(t))
        if sn < 60 { return String(localized: "Az önce") }
        if sn < 3600 { return String(localized: "\(Int(sn / 60)) dk önce") }
        if sn < 86_400 { return String(localized: "\(Int(sn / 3600)) sa önce") }
        return String(localized: "\(Int(sn / 86_400)) gün önce")
    }

    static func durumMetni(_ d: KonumModel.Durum, bagli: Bool) -> String {
        guard bagli else { return String(localized: "Telefon bağlı değil.") }
        switch d {
        case .bos: return String(localized: "Telefonun konumunu görmek için \"Konumu al\"a bas.")
        case .bekliyor: return String(localized: "Konum alınıyor…")
        case .izinYok: return String(localized: "Telefonda Ayarlar > Mac ile paylaş > Konum'u aç.")
        case .zamanAsimi: return String(localized: "Telefon konumu zamanında bulamadı. Yeniden dene.")
        case .hata: return String(localized: "Konum alınamadı.")
        }
    }
}

// MARK: Ayarlar satirlari (izin durumu)

/// Tek tip izin durumu: verildiyse "Açık", değilse "İzin gerekli" + "Aç". Eylem Izinler yardımcısına gider.
struct IzinRozeti: View {
    let verildi: Bool?
    let eylem: () -> Void

    var body: some View {
        if verildi == true {
            Label("Açık", systemImage: "checkmark.circle.fill")
                .font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.textSecondary)
                .labelStyle(IzinEtiketStili(renk: Palette.accent))
        } else {
            HStack(spacing: Space.sm) {
                Label("İzin gerekli", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.warning)
                    .labelStyle(IzinEtiketStili(renk: Palette.warning))
                Button("Aç", action: eylem)
            }
        }
    }
}

private struct IzinEtiketStili: LabelStyle {
    let renk: Color
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: Space.xs) {
            configuration.icon.foregroundStyle(renk).accessibilityHidden(true)
            configuration.title
        }
    }
}

/// Ayarlardaki izin satırı: "<ad> izni" + tek tip durum (IzinRozeti). Form satırı olarak kullanılır.
struct IzinDurumSatiri: View {
    let ad: String
    let verildi: Bool?
    let eylem: () -> Void

    var body: some View {
        HStack(spacing: Space.md) {
            Image(systemName: "lock.shield").font(.system(size: 15)).foregroundStyle(Palette.textSecondary)
                .frame(width: 22).accessibilityHidden(true)
            Text("\(ad) izni").font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.text)
                .frame(maxWidth: .infinity, alignment: .leading)
            IzinRozeti(verildi: verildi, eylem: eylem).fixedSize()
        }
        .frame(minHeight: 28)
        .padding(.leading, 34)
        .accessibilityElement(children: .combine)
    }
}

/// Bildirimi gorulen uygulamalarin ac/kapa listesi (yalniz bu oturumda gorulenler).
struct MacBildirimUygulamaListesi: View {
    var izleyici = MacBildirimIzleyici.shared

    var body: some View {
        let liste = izleyici.uygulamalar.sorted { $0.value.localizedStandardCompare($1.value) == .orderedAscending }
        VStack(alignment: .leading, spacing: 0) {
            if liste.isEmpty {
                Text("Bildirim gelen uygulamalar burada listelenir; hepsi varsayılan olarak açık.")
                    .font(.system(size: 13)).foregroundStyle(Palette.textSecondary).fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 34).padding(.vertical, Space.xs)
            }
            ForEach(liste, id: \.key) { paket, ad in
                Toggle(isOn: Binding(get: { izleyici.uygulamaAcik(paket) }, set: { izleyici.uygulamaAyarla(paket, acik: $0) })) {
                    Text(ad).font(.system(size: 13))
                }
                .toggleStyle(.switch).controlSize(.small)
                .padding(.leading, 34).padding(.vertical, Space.xs)
            }
        }
    }
}
