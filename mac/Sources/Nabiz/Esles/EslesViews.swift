// QR eslesme ve kurulum arayuzu (docs/protokol.md bolum 24.3) + baglanti teshis satiri (24.4).
// Tasarim: docs/tasarim-sistemi.html tokenlari (Palette, Space, Radius, NabizFont, Motion, glassTile).
import SwiftUI
import AppKit
import Network
import ServiceManagement

// MARK: Pencere

struct EslesPencereView: View {
    let mod: EslesPenceresi.Mod
    let bitti: () -> Void
    var esles = EslesModel.shared

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.lg) {
                    baslik
                    AdimKarti(numara: mod == .hosgeldin ? 1 : nil, baslik: String(localized: "Telefonunu bağla")) { QRKart() }
                    if mod == .hosgeldin {
                        AdimKarti(numara: 2, baslik: String(localized: "Girişte başlat")) { GiristeBaslatSatiri() }
                    }
                }
                .padding(.horizontal, Space.xxl).padding(.top, Space.xxxl).padding(.bottom, Space.lg)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            altCubuk
        }
        .frame(minWidth: EslesPenceresi.minSize.width, minHeight: EslesPenceresi.minSize.height)
        .background(Palette.background)
        .tint(Palette.accent)
    }

    private var baslik: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(mod == .hosgeldin ? String(localized: "Nabız'a hoş geldin") : String(localized: "Yeni telefon bağla"))
                .font(NabizFont.title).foregroundStyle(Palette.text)
            Text(mod == .hosgeldin
                 ? String(localized: "Telefonunu bir kez bağla; sonra Mac ve telefon birbirini kendiliğinden bulur.")
                 : String(localized: "Telefonda Nabız'ı aç ve bu QR'ı okut."))
                .font(NabizFont.body).foregroundStyle(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var bagli: Bool { if case .bagli = esles.durum { true } else { false } }

    private var altCubuk: some View {
        HStack(spacing: Space.sm) {
            if mod == .hosgeldin && !bagli {
                Button("Daha sonra") { bitti() }
                    .buttonStyle(CapsuleButtonStyle(minHeight: 44))
                    .keyboardShortcut(.cancelAction)
                    .help("Ayarlar > Telefon'dan istediğin zaman bağlayabilirsin.")
            }
            Spacer(minLength: 0)
            Button(mod == .hosgeldin || bagli ? String(localized: "Bitti") : String(localized: "Kapat")) { bitti() }
                .buttonStyle(CapsuleButtonStyle(prominent: bagli || mod == .hosgeldin, minHeight: 44))
                .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, Space.xxl).padding(.vertical, Space.lg)
        .background(Palette.surface.opacity(0.6))
        .overlay(alignment: .top) { Rectangle().fill(Palette.separator).frame(height: 1) }
    }
}

private struct AdimKarti<Content: View>: View {
    let numara: Int?
    let baslik: String
    @ViewBuilder var icerik: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            HStack(spacing: Space.sm) {
                if let numara {
                    Text("\(numara)").roundedDigits(size: 13, weight: .bold).foregroundStyle(Palette.onAccent)
                        .frame(width: 24, height: 24).background(Palette.accent, in: Circle())
                        .accessibilityHidden(true)
                }
                Text(baslik).font(NabizFont.headline).foregroundStyle(Palette.text)
                    .accessibilityLabel(numara.map { String(localized: "Adım \($0): \(baslik)") } ?? baslik)
                    .accessibilityAddTraits(.isHeader)
            }
            icerik
        }
        .padding(Space.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassTile(cornerRadius: Radius.card)
    }
}

// MARK: QR karti (pencere ve ayarlar ortak)

struct QRKart: View {
    var esles = EslesModel.shared
    var phone = PhoneModel.shared
    @State private var indirAcik = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            durumGorunumu
                .frame(maxWidth: .infinity)
                .animation(Motion.spring(reduceMotion: reduceMotion), value: esles.durum)
            if let p = phone.paired, !bagli {
                Label("Bu, mevcut telefonun (\(p.name)) yerini alır.", systemImage: "arrow.triangle.2.circlepath")
                    .font(.system(size: 13)).foregroundStyle(Palette.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let u = esles.uyari, !bagli {
                Label(u, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 13)).foregroundStyle(Palette.critical)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !bagli { indirBolumu }
        }
    }

    private var bagli: Bool { if case .bagli = esles.durum { true } else { false } }

    @ViewBuilder private var durumGorunumu: some View {
        switch esles.durum {
        case .kapali, .hazirlaniyor:
            VStack(spacing: Space.sm) {
                ProgressView().controlSize(.small)
                Text("QR hazırlanıyor…").font(.system(size: 13)).foregroundStyle(Palette.textSecondary)
            }
            .frame(height: 248)
            .accessibilityElement(children: .combine)
        case .agYok:
            VStack(spacing: Space.sm) {
                Image(systemName: "wifi.slash").font(.system(size: 28)).foregroundStyle(Palette.warning)
                    .frame(width: 56, height: 56).background(Palette.selection, in: Circle())
                    .accessibilityHidden(true)
                Text("Mac bir ağa bağlı değil").font(NabizFont.headline)
                Text("Mac'i telefonla aynı Wi-Fi'a bağla; QR kendiliğinden çıkar.")
                    .font(.system(size: 13)).foregroundStyle(Palette.textSecondary).multilineTextAlignment(.center)
            }
            .frame(minHeight: 248)
            .accessibilityElement(children: .combine)
        case .bekliyor, .baglaniyor:
            VStack(spacing: Space.md) {
                QRResim(resim: esles.qr, boyut: 208, etiket: String(localized: "Eşleşme QR kodu. Telefonda Nabız, Mac'i bağla ile okut."))
                Text("Telefonda Nabız → Mac'i bağla").font(NabizFont.rowTitle).foregroundStyle(Palette.text)
                BeklemeSatiri(baglaniyor: esles.durum == .baglaniyor)
            }
        case .bagli(let ad):
            VStack(spacing: Space.sm) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 48)).foregroundStyle(Palette.accent)
                    .accessibilityHidden(true)
                Text("\(ad) bağlandı").font(NabizFont.headline).foregroundStyle(Palette.text)
                Text("Artık iki cihaz birbirini kendiliğinden bulur.")
                    .font(.system(size: 13)).foregroundStyle(Palette.textSecondary).multilineTextAlignment(.center)
            }
            .frame(minHeight: 248)
            .transition(reduceMotion ? .opacity : .scale(scale: 0.9).combined(with: .opacity))
            .accessibilityElement(children: .combine)
        }
    }

    private var indirBolumu: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            Button {
                indirAcik.toggle()
            } label: {
                Label("Telefonda Nabız yok mu?", systemImage: indirAcik ? "chevron.down" : "chevron.right")
                    .font(.system(size: 13, weight: .medium))
                    .frame(minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(Palette.textSecondary)
            .accessibilityHint(String(localized: "Android uygulamasının indirme QR'ını gösterir"))
            if indirAcik {
                HStack(alignment: .center, spacing: Space.lg) {
                    QRResim(resim: esles.indirQR, boyut: 112, etiket: String(localized: "Android uygulaması indirme QR kodu"))
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text("Telefonun kamerasıyla okut, Nabız'ı indirip kur.")
                            .font(.system(size: 13)).foregroundStyle(Palette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if let url = URL(string: EslesModel.indirmeURL) {
                            Link("Bağlantıyı aç", destination: url).font(.system(size: 13, weight: .medium))
                        }
                    }
                }
                .transition(.opacity)
            }
        }
    }
}

private struct QRResim: View {
    let resim: NSImage?
    let boyut: CGFloat
    let etiket: String

    var body: some View {
        Group {
            if let resim {
                Image(nsImage: resim).interpolation(.none).resizable().scaledToFit()
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .frame(width: boyut, height: boyut)
        .padding(boyut * 0.06)
        // QR her temada koyu-uzeri-beyaz olmali (okunabilirlik); beyaz zemin bilincli.
        .background(Color.white, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
        .accessibilityElement()
        .accessibilityLabel(etiket)
        .accessibilityAddTraits(.isImage)
    }
}

/// Bekleme: yavas nefes alan nokta (az hareket: sabit).
private struct BeklemeSatiri: View {
    let baglaniyor: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var nefes = false

    var body: some View {
        HStack(spacing: Space.sm) {
            if baglaniyor {
                ProgressView().controlSize(.small)
            } else {
                Circle().fill(Palette.accent).frame(width: 8, height: 8)
                    .opacity(reduceMotion ? 1 : (nefes ? 1 : 0.35))
                    .onAppear {
                        guard !reduceMotion else { return }
                        withAnimation(.easeInOut(duration: 1.2).repeatForever(autoreverses: true)) { nefes = true }
                    }
                    .accessibilityHidden(true)
            }
            Text(baglaniyor ? String(localized: "Telefon bağlanıyor…") : String(localized: "Telefon bekleniyor"))
                .font(.system(size: 13)).foregroundStyle(Palette.textSecondary)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct GiristeBaslatSatiri: View {
    @State private var acik = SMAppService.mainApp.status == .enabled
    @State private var hata: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Toggle(isOn: $acik) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Mac açılınca Nabız kendiliğinden başlasın").font(NabizFont.body).foregroundStyle(Palette.text)
                    Text("Telefon bağlantısı ve menü çubuğu hep hazır olur.")
                        .font(.system(size: 13)).foregroundStyle(Palette.textSecondary)
                }
            }
            .toggleStyle(.switch)
            .frame(minHeight: 44)
            if let hata { Text(hata).font(.system(size: 13)).foregroundStyle(Palette.critical) }
        }
        .onAppear {
            // Varsayilan ACIK (bolum 24.3): kullanici daha once karar vermediyse bir kez acilir.
            guard !UserDefaults.standard.bool(forKey: SettingsKey.girisBaslatAyarlandi) else { return }
            UserDefaults.standard.set(true, forKey: SettingsKey.girisBaslatAyarlandi)
            if !acik { acik = true }
        }
        .onChange(of: acik) { _, on in
            UserDefaults.standard.set(true, forKey: SettingsKey.girisBaslatAyarlandi)
            do {
                if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                hata = nil
            } catch {
                hata = String(localized: "Girişte başlat ayarlanamadı: \(error.localizedDescription)")
                acik = SMAppService.mainApp.status == .enabled
            }
        }
    }
}

// MARK: Baglanti teshisi (24.4)

/// Mac'in ag yolu (Wi-Fi / Ethernet) ayakta mi.
@MainActor @Observable
final class AgIzleyici {
    static let shared = AgIzleyici()
    private(set) var agVar = true
    @ObservationIgnored private let monitor = NWPathMonitor()

    private init() {
        monitor.pathUpdateHandler = { path in
            let ayakta = path.status == .satisfied
            Task { @MainActor in AgIzleyici.shared.agVar = ayakta }
        }
        monitor.start(queue: DispatchQueue(label: "nabiz.ag-izleyici"))
    }
}

/// Telefon sekmesinin basinda tek satir: durum + gerekirse tek cozum dugmesi.
struct BaglantiTeshisSatiri: View {
    var phone: PhoneModel
    var ag = AgIzleyici.shared
    @AppStorage(SettingsKey.uzakErisim) private var uzakErisim = true

    private enum Ton { case iyi, bekle, sorun }
    private struct Teshis {
        var metin: String
        var ton: Ton
        var dugme: (baslik: String, eylem: @MainActor () -> Void)?
    }

    var body: some View {
        let t = teshis
        HStack(spacing: Space.sm) {
            Group {
                switch t.ton {
                case .iyi: Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.accent)
                case .bekle: ProgressView().controlSize(.mini)
                case .sorun: Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Palette.warning)
                }
            }
            .frame(width: 16, height: 16)
            .accessibilityHidden(true)
            Text(t.metin).font(.system(size: 13, weight: .medium))
                .foregroundStyle(t.ton == .sorun ? Palette.text : Palette.textSecondary)
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: Space.xs)
            if let d = t.dugme {
                Button(d.baslik) { d.eylem() }
                    .buttonStyle(CapsuleButtonStyle(prominent: true, minHeight: 28))
            }
        }
        .padding(.horizontal, Space.md).padding(.vertical, Space.sm)
        .frame(minHeight: 44)
        .glassTile(cornerRadius: Radius.group)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Bağlantı durumu: \(t.metin)")
    }

    private var teshis: Teshis {
        switch phone.link {
        case .bagli:
            let ms = phone.latencyMs.map { " · \($0) ms" } ?? ""
            return Teshis(metin: (phone.remote ? String(localized: "Bağlı · Uzak") : String(localized: "Bağlı · Yerel")) + ms, ton: .iyi)
        case .elSikisma, .sasBekliyor:
            return Teshis(metin: String(localized: "Bağlanıyor…"), ton: .bekle)
        case .dinliyor:
            break
        }
        if let e = phone.listenError { return Teshis(metin: String(localized: "Bağlantı yok · Dinleme başlatılamadı (\(e))"), ton: .sorun) }
        if !ag.agVar { return Teshis(metin: String(localized: "Bağlantı yok · Mac bir ağa bağlı değil"), ton: .sorun) }
        switch phone.kopmaNedeni {
        case .anahtarDegisti:
            return Teshis(metin: String(localized: "Bağlantı yok · Eşleşme anahtarı değişti"), ton: .sorun,
                          dugme: (String(localized: "Yeniden bağla (QR)"), { EslesPenceresi.show(.yeniTelefon) }))
        case .surumUyumsuz:
            return Teshis(metin: String(localized: "Bağlantı yok · Sürüm uyumsuz"), ton: .sorun,
                          dugme: (String(localized: "Güncelle"), { if let u = URL(string: EslesModel.indirmeURL) { NSWorkspace.shared.open(u) } }))
        case nil: break
        }
        guard phone.paired != nil else {
            return Teshis(metin: String(localized: "Telefon bağlı değil"), ton: .sorun,
                          dugme: (String(localized: "Telefon bağla (QR)"), { EslesPenceresi.show(.yeniTelefon) }))
        }
        if !uzakErisim {
            return Teshis(metin: String(localized: "Bağlantı yok · Telefon aynı ağda değil, uzaktan erişim kapalı"), ton: .sorun,
                          dugme: (String(localized: "Uzaktan erişimi aç"), { UserDefaults.standard.set(true, forKey: SettingsKey.uzakErisim) }))
        }
        if let seen = phone.lastSeen {
            return Teshis(metin: String(localized: "Bağlantı yok · Telefon görünmüyor (son görülme \(seen.formatted(date: .omitted, time: .shortened)))"), ton: .sorun)
        }
        return Teshis(metin: String(localized: "Bağlantı yok · Telefon bekleniyor"), ton: .sorun)
    }
}
