// Panel > Aktar sekmesi (sade): ustte tek cihaz sirasi (telefon + tarayicilar + LocalSend), ortada birakma alani ve
// "Dosya sec", altta aktif + son 3 aktarim (tek satir). "Cihaz ekle" alt sayfasi: QR, Quick Share, LocalSend, uzak erisim.
// Panelin geneline birakma PanelView'de (telefona gider).
import SwiftUI
import AppKit
import UniformTypeIdentifiers
import NabizCore

struct AktarTab: View {
    var model = AktarModel.shared
    var phone = PhoneModel.shared
    var browser = BrowserModel.shared
    var localSend = LocalSendModel.shared
    @State private var ekle = false

    var body: some View {
        VStack(spacing: 8) {
            BrowserPermitRows()
            if ekle {
                CihazEkleSayfasi { ekle = false }.transition(.opacity)
            } else {
                ana.transition(.opacity)
            }
        }
        .animation(Motion.spring, value: ekle)
        .animation(Motion.spring, value: model.records.count)
        .animation(Motion.spring, value: browser.activity.count)
        .animation(Motion.spring, value: browser.clients)
        .animation(Motion.spring, value: model.showAll)
        .animation(.easeOut(duration: 0.2), value: model.notice)
    }

    // MARK: Ana gorunum

    private var tarayicilar: [BrowserClientInfo] { browser.enabled ? browser.clients.filter { $0.state == .allowed } : [] }
    private var lsCihazlar: [LsDevice] { localSend.enabled ? localSend.visibleDevices : [] }
    private var cihazVar: Bool { phone.isConnected || !tarayicilar.isEmpty || !lsCihazlar.isEmpty }

    /// Tek satirlik uyari: once anlik bildirim, yoksa eslesmis telefon bagli degilse.
    private var uyari: String? {
        if let n = model.notice ?? (browser.enabled ? browser.notice : nil) { return n }
        if cihazVar, phone.paired != nil, !phone.isConnected { return String(localized: "Telefon bağlı değil") }
        return nil
    }

    @ViewBuilder private var ana: some View {
        if cihazVar { cihazSirasi } else { bosDurum }
        if let u = uyari {
            Text(u).font(.system(size: 13)).foregroundStyle(Palette.warning).lineLimit(1)
                .frame(maxWidth: .infinity).transition(.opacity)
        }
        if phone.isConnected {
            BirakmaAlani(hedefAdi: phone.phoneName ?? phone.paired?.name ?? String(localized: "Telefon"), model: model)
            LinkGonderAlani()
        }
        AktarimListesi(model: model, browser: browser)
    }

    private var cihazSirasi: some View {
        VStack(spacing: 0) {
            HStack {
                TileTitle(text: String(localized: "Cihazlar"))
                Spacer()
                MiniPill(title: String(localized: "Cihaz ekle"), symbol: "plus") { ekle = true }
            }
            .padding(.horizontal, 14).padding(.top, 10)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 14) {
                    if phone.isConnected { telefonAvatari }
                    ForEach(tarayicilar) { c in tarayiciAvatari(c) }
                    ForEach(lsCihazlar) { d in localSendAvatari(d) }
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .glassTile()
        .animation(Motion.spring, value: lsCihazlar.map(\.id))
    }

    private var bosDurum: some View {
        VStack(spacing: 10) {
            Image(systemName: "arrow.up.arrow.down.circle").font(.system(size: 28)).foregroundStyle(Palette.textSecondary)
            Text(phone.paired != nil ? String(localized: "Telefon bağlı değil") : String(localized: "Bağlı cihaz yok")).font(NabizFont.headline)
            Button("Cihaz ekle") { ekle = true }
                .buttonStyle(CapsuleButtonStyle(prominent: true))
        }
        .frame(maxWidth: .infinity).padding(.vertical, 22).padding(.horizontal, 12)
        .glassTile()
    }

    private var telefonAvatari: some View {
        // Yalniz telefon kanali kayitlari (LocalSend / Quick Share kendi avatarinda ya da avatarsiz).
        let kendi = model.records.filter { !$0.localSend && !$0.quickShare }
        let active = kendi.first { $0.durum == .suruyor }
        let bekleyen = active == nil && kendi.contains { $0.durum == .onayBekliyor || $0.durum == .yanitBekleniyor || $0.durum == .baglaniyor }
        let durum = active.map { $0.yon == .giden ? String(localized: "Gönderiyor") : String(localized: "Alıyor") } ?? (bekleyen ? String(localized: "Bekliyor") : String(localized: "Bağlı"))
        let ad = phone.phoneName ?? phone.paired?.name ?? String(localized: "Telefon")
        return CihazAvatar(symbol: "smartphone", ad: ad, durum: durum, fraction: active?.oran, bekliyor: bekleyen,
                           erisim: String(localized: "\(ad) için dosya seç"), sec: { model.pickFiles() }, gonder: { model.send($0) })
    }

    private func tarayiciAvatari(_ c: BrowserClientInfo) -> some View {
        let sending = browser.activity.first { $0.cid == c.id && $0.yon == .giden && $0.durum == .suruyor }
        return CihazAvatar(symbol: c.glyph, ad: c.name, durum: sending == nil ? String(localized: "Tarayıcı") : String(localized: "Gönderiyor"), fraction: sending?.oran,
                           erisim: String(localized: "\(c.name) için dosya seç"), sec: { browser.pickFiles(for: c.id) }, gonder: { browser.send($0, to: c.id) })
            .contextMenu {
                Button("Bağlantıyı kes") { browser.disconnect(c.id) }
                Button("Unut", role: .destructive) { browser.forget(c.id) }
            }
            .help("Sağ tık: bağlantıyı kes ya da unut")
    }

    private func localSendAvatari(_ d: LsDevice) -> some View {
        let sending = model.records.first { $0.localSend && $0.yon == .giden && $0.cihaz == d.alias && $0.durum == .suruyor }
        let durum = sending != nil ? String(localized: "Gönderiyor") : (d.info.protocol == "https" ? LsText.typeLabel : String(localized: "Şifresiz"))
        return CihazAvatar(symbol: LsText.glyph(d.info.deviceType), ad: d.alias, durum: durum, fraction: sending?.oran,
                           erisim: String(localized: "\(d.alias) için dosya seç"), sec: { localSend.pickFiles(for: d.id) }, gonder: { localSend.send($0, to: d.id) })
            .help(LsText.subtitle(d.info.protocol))
    }
}

/// Cihaz sirasi ogesi: 64 pt avatar (ilerleme / bekleme halkasi), ad ve tek kelimelik durum.
/// Tikla = dosya sec ve bu cihaza gonder; uzerine birak = gonder.
private struct CihazAvatar: View {
    let symbol: String
    let ad: String
    let durum: String
    var fraction: Double?
    var bekliyor = false
    let erisim: String
    let sec: () -> Void
    let gonder: ([URL]) -> Void
    @State private var targeted = false

    var body: some View {
        VStack(spacing: 4) {
            Button(action: sec) {
                AktarAvatar(symbol: symbol, fraction: fraction, bekliyor: bekliyor)
                    .overlay(Circle().strokeBorder(Palette.accent, lineWidth: targeted ? 2 : 0))
            }
            .buttonStyle(PressableStyle())
            .accessibilityLabel(erisim)
            Text(ad).font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.text).lineLimit(1).frame(maxWidth: 76)
            Text(durum).font(.system(size: 13)).foregroundStyle(Palette.textSecondary).lineLimit(1).frame(maxWidth: 76)
        }
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter(\.isFileURL)
            guard !files.isEmpty else { return false }
            gonder(files)
            return true
        } isTargeted: { targeted = $0 }
    }
}

/// Ortadaki tek birakma alani + birincil "Dosya sec"; varsayilan hedef eslesmis telefon.
private struct BirakmaAlani: View {
    let hedefAdi: String
    let model: AktarModel
    @State private var targeted = false

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "arrow.down.doc").font(.system(size: 26))
                .foregroundStyle(targeted ? Palette.accent : Palette.textSecondary)
            VStack(spacing: 2) {
                Text("Dosyaları buraya bırak").font(NabizFont.rowTitle)
                Text("Varsayılan: \(hedefAdi)").font(.system(size: 13)).foregroundStyle(Palette.textSecondary).lineLimit(1)
            }
            Button("Dosya seç") { model.pickFiles() }
                .buttonStyle(CapsuleButtonStyle(prominent: true))
        }
        .frame(maxWidth: .infinity).padding(.vertical, 22).padding(.horizontal, 12)
        .background {
            RoundedRectangle(cornerRadius: Radius.tile - 8, style: .continuous)
                .strokeBorder(targeted ? Palette.accent : Palette.separator, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                .padding(8)
        }
        .glassTile()
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter(\.isFileURL)
            guard !files.isEmpty else { return false }
            model.send(files)
            return true
        } isTargeted: { targeted = $0 }
        .animation(.easeOut(duration: 0.15), value: targeted)
    }
}

// MARK: Aktarim listesi

/// Telefon / LocalSend / Quick Share kayitlari ile tarayici etkinligi tek listede.
private enum AktarSatir: Identifiable {
    case kayit(AktarKayit)
    case tarayici(BrowserActivity)

    var id: String {
        switch self {
        case .kayit(let r): "k-\(r.id)"
        case .tarayici(let a): "t-\(a.id)"
        }
    }

    var durum: AktarDurum {
        switch self {
        case .kayit(let r): r.durum
        case .tarayici(let a): a.durum
        }
    }
}

/// Aktif aktarimlar + son 3 tek satir; "Tumu" ayrintili satirlari (eski gorunum) ve "Temizle"yi acar.
/// Onay bekleyen teklifler her zaman ayrintili (gonderen + Kabul et / Reddet).
private struct AktarimListesi: View {
    let model: AktarModel
    let browser: BrowserModel

    var body: some View {
        let satirlar = model.records.map(AktarSatir.kayit) + (browser.enabled ? browser.activity.map(AktarSatir.tarayici) : [])
        if !satirlar.isEmpty {
            let list = AktarListe.kisalt(satirlar, etkin: { $0.durum.etkin }, tumu: model.showAll)
            HStack(spacing: 12) {
                TileTitle(text: String(localized: "Aktarımlar"))
                Spacer()
                if model.showAll && list.bitenSayisi > 0 {
                    Button("Temizle") { model.clearFinished(); browser.clearFinished() }
                        .buttonStyle(.plain).font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.textSecondary)
                        .accessibilityLabel("Biten aktarımları temizle")
                }
                if list.bitenSayisi > 0 || model.showAll {
                    Button(model.showAll ? String(localized: "Daha az") : String(localized: "Tümü")) { model.showAll.toggle() }
                        .buttonStyle(.plain).font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.accent)
                }
            }
            .padding(.horizontal, 6).padding(.top, 2)
            VStack(spacing: 0) {
                ForEach(Array(list.gorunen.enumerated()), id: \.element.id) { i, s in
                    if i > 0 { Rectangle().fill(Palette.separator).frame(height: 1).padding(.leading, model.showAll ? 52 : 40) }
                    satir(s)
                }
            }
            .padding(.vertical, 4)
            .glassTile()
        }
    }

    @ViewBuilder private func satir(_ s: AktarSatir) -> some View {
        let ayrintili = model.showAll || s.durum == .onayBekliyor
        switch s {
        case .kayit(let r):
            if ayrintili { AktarRow(record: r, model: model) } else {
                KisaSatir(giden: r.yon == .giden, baslik: r.baslik, durum: r.durum, oran: r.oran,
                          ac: { model.reveal(r) }, iptal: { model.cancel(r.id) }, kaldir: { model.remove(r.id) })
            }
        case .tarayici(let a):
            if ayrintili { BrowserActivityRow(activity: a, model: browser) } else {
                KisaSatir(giden: a.yon == .giden, baslik: a.baslik, durum: a.durum, oran: a.oran,
                          ac: { if a.yon == .gelen { browser.reveal(a) } }, iptal: { browser.cancel(a.id) }, kaldir: { browser.remove(a.id) })
            }
        }
    }
}

/// Tek satirlik aktarim: yon oku, ad, kisa durum ve tek eylem; surerken altta ince ilerleme cizgisi.
private struct KisaSatir: View {
    let giden: Bool
    let baslik: String
    let durum: AktarDurum
    let oran: Double
    let ac: () -> Void
    let iptal: () -> Void
    let kaldir: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: giden ? "arrow.up" : "arrow.down").font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Palette.textSecondary).frame(width: 18)
                .accessibilityLabel(giden ? String(localized: "Giden") : String(localized: "Gelen"))
            Text(baslik).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 4)
            Text(kisa).font(.system(size: 13)).foregroundStyle(renk).lineLimit(1).monospacedDigit()
                .help(ipucu)
            eylem
        }
        .padding(.horizontal, 12).frame(minHeight: 34)
        .overlay(alignment: .bottom) {
            if durum == .suruyor || durum == .kesildi {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Palette.track)
                        Capsule().fill(Palette.accent).frame(width: g.size.width * oran).animation(Motion.ring, value: oran)
                    }
                }
                .frame(height: 2).padding(.leading, 40).padding(.trailing, 12)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { if durum == .bitti { ac() } }
    }

    private var kisa: String {
        switch durum {
        case .onayBekliyor, .yanitBekleniyor, .baglaniyor: String(localized: "Bekliyor")
        case .suruyor: Dil.yuzde(Int(oran * 100))
        case .kesildi: String(localized: "Koptu")
        case .bitti: String(localized: "Bitti")
        case .hata: String(localized: "Hata")
        }
    }

    private var ipucu: String {
        switch durum {
        case .hata(let m): m
        case .bitti: String(localized: "Finder'da göster")
        default: ""
        }
    }

    private var renk: Color {
        if case .hata = durum { return Palette.critical }
        return Palette.textSecondary
    }

    @ViewBuilder private var eylem: some View {
        switch durum {
        case .onayBekliyor, .yanitBekleniyor, .baglaniyor, .suruyor, .kesildi:
            Button(action: iptal) {
                Image(systemName: "xmark.circle.fill").font(.system(size: 16)).foregroundStyle(Palette.textSecondary)
            }
            .buttonStyle(PressableStyle())
            .accessibilityLabel("İptal")
        case .bitti:
            Image(systemName: "checkmark.circle.fill").font(.system(size: 16)).foregroundStyle(Palette.charging)
                .accessibilityLabel("Bitti")
        case .hata:
            Button(action: kaldir) {
                Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.textSecondary)
            }
            .buttonStyle(PressableStyle())
            .accessibilityLabel("Kaldır")
        }
    }
}

// MARK: Cihaz ekle

/// "Cihaz ekle" alt sayfasi: tarayici QR'i, Quick Share / LocalSend / uzak erisim durumu ve aciklamalari.
private struct CihazEkleSayfasi: View {
    let kapat: () -> Void
    var phone = PhoneModel.shared
    var browser = BrowserModel.shared
    var localSend = LocalSendModel.shared

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Button(action: kapat) {
                    Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold))
                        .frame(width: 28, height: 28).background(Palette.selection, in: Circle())
                }
                .buttonStyle(PressableStyle())
                .accessibilityLabel("Geri")
                Text("Cihaz ekle").font(NabizFont.headline)
                Spacer()
            }
            .padding(.horizontal, 6)
            if browser.enabled { BrowserConnectView() }
            VStack(spacing: 0) {
                satir("smartphone", String(localized: "Nabız telefon"), phone.isConnected ? String(localized: "Bağlı") : String(localized: "Bağlı değil"),
                      phone.isConnected ? nil : String(localized: "Telefonda Nabız uygulamasını aç, aynı Wi-Fi ağında olduğundan emin ol."))
                ayrac
                satir("square.and.arrow.down", String(localized: "Quick Share ile al"), QuickShareModel.shared.enabled ? String(localized: "Açık") : String(localized: "Kapalı"),
                      String(localized: "Android'de Paylaş > Quick Share menüsünden bu Mac'i seç; her paylaşım telefondaki 4 haneli PIN ile sorulur. Yalnız alma, aynı Wi-Fi."))
                ayrac
                satir("antenna.radiowaves.left.and.right", "LocalSend", localSend.enabled ? String(localized: "\(localSend.visibleDevices.count) cihaz") : String(localized: "Kapalı"),
                      String(localized: "LocalSend açık cihazlar aynı Wi-Fi'da kendiliğinden görünür. \"Şifresiz\" cihazlarla dosyalar ağ içinde şifresiz gider."),
                      yenile: localSend.enabled ? { localSend.refresh() } : nil)
                ayrac
                satir("globe", String(localized: "Uzak erişim"), uzakDurum,
                      String(localized: "Telefon başka ağdayken şifreli bulut odasıyla bağlanır. Ayarlar > Telefon."))
            }
            .padding(.vertical, 4)
            .glassTile()
        }
    }

    private var uzakDurum: String {
        guard UzakOdaYonetici.etkin else { return String(localized: "Kapalı") }
        guard phone.paired != nil else { return String(localized: "Eşleşme yok") }
        return UzakOdaYonetici.shared.cevrimici ? String(localized: "Açık") : String(localized: "Bağlanıyor")
    }

    private var ayrac: some View { Rectangle().fill(Palette.separator).frame(height: 1).padding(.leading, 52) }

    private func satir(_ symbol: String, _ baslik: String, _ durum: String, _ not: String?, yenile: (() -> Void)? = nil) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).font(.system(size: 17)).foregroundStyle(Palette.textSecondary).frame(width: 30, height: 20)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(baslik).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 4)
                    Text(durum).font(.system(size: 13)).foregroundStyle(Palette.textSecondary).lineLimit(1)
                    if let yenile { MiniPill(title: String(localized: "Yenile"), action: yenile) }
                }
                if let not {
                    Text(not).font(.system(size: 13)).foregroundStyle(Palette.textSecondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
    }
}

enum AktarFormat {
    static func speed(_ bytesPerSecond: Double) -> String { String(localized: "\(Format.bytes(UInt64(max(0, bytesPerSecond))))/sn") }
}

/// 64 pt cihaz avatari: ic daire (surfaceRaised) + gonderirken / alirken cevresinde vurgu ilerleme halkasi.
/// `bekliyor`: onay bekliyor / baglaniyor; halka izinde donen yay (docs/protokol.md bolum 22.0).
struct AktarAvatar: View {
    let symbol: String
    let fraction: Double?
    var bekliyor = false

    var body: some View {
        ZStack {
            Circle().fill(Palette.surfaceRaised).padding(7)
            Image(systemName: symbol).font(.system(size: 24, weight: .regular)).foregroundStyle(Palette.text)
            AktarHalka(fraction: fraction, bekliyor: bekliyor, lineWidth: 4)
                .opacity(fraction == nil && !bekliyor ? 0 : 1)
        }
        .frame(width: 64, height: 64)
        .accessibilityValue(bekliyor ? String(localized: "Onay bekleniyor") : (fraction.map { Dil.yuzde(Int($0 * 100)) } ?? ""))
    }
}

/// Aktar ilerleme halkasi. Beklerken ~60 derece vurgu yay 1,6 sn/tur doner (uclari solar); bekleme bitince yay
/// o anki acisindan ilerleme degerine yay animasyonuyla gecer. Reduce motion: donme yok, 1,2 sn nefes.
struct AktarHalka: View {
    let fraction: Double?
    let bekliyor: Bool
    var lineWidth: CGFloat = 4
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var t0 = Date()
    @State private var donus: Double = -90   // ilerleme yayinin baslangic acisi (derece)
    @State private var uzunluk: Double = 0   // ilerleme yayinin uzunlugu (0-1)
    @State private var nefes = false

    static let yay = 1.0 / 6.0
    static let tur: Double = 1.6

    var body: some View {
        ZStack {
            Circle().stroke(Palette.track, lineWidth: lineWidth)
            if bekliyor {
                if reduceMotion {
                    arc(from: -90).opacity(nefes ? 1 : 0.4)
                        .onAppear { withAnimation(.easeInOut(duration: 1.2).repeatForever(autoreverses: true)) { nefes = true } }
                        .onDisappear { nefes = false }
                } else {
                    TimelineView(.animation) { ctx in arc(from: aci(ctx.date)) }
                }
            } else {
                Circle().trim(from: 0, to: max(0.02, uzunluk))
                    .stroke(Palette.accent, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(donus))
            }
        }
        .onAppear { uzunluk = fraction ?? 0 }
        .onChange(of: bekliyor) { _, yeni in
            if yeni { t0 = Date(); return }
            // Kesintisiz gecis: yayin o anki konumundan ilerlemeye.
            let su = reduceMotion ? -90 : aci(Date())
            var t = Transaction(); t.disablesAnimations = true
            withTransaction(t) { donus = su; uzunluk = Self.yay }
            let hedef = -90 + 360 * ((su + 90) / 360).rounded(.up)
            withAnimation(reduceMotion ? Motion.reduced : Motion.spring) { donus = hedef; uzunluk = fraction ?? 0 }
        }
        .onChange(of: fraction) { _, f in
            guard !bekliyor else { return }
            withAnimation(reduceMotion ? nil : Motion.ring) { uzunluk = f ?? 0 }
        }
    }

    private func aci(_ d: Date) -> Double {
        let g = d.timeIntervalSince(t0).truncatingRemainder(dividingBy: Self.tur) / Self.tur
        return -90 + g * 360
    }

    /// Uclari solan ~60 derece yay; `from` yayin bas acisi.
    private func arc(from a: Double) -> some View {
        Circle().trim(from: 0, to: Self.yay)
            .stroke(AngularGradient(gradient: Gradient(colors: [Palette.accent.opacity(0), Palette.accent, Palette.accent.opacity(0)]),
                                    center: .center, startAngle: .degrees(0), endAngle: .degrees(60)),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
            .rotationEffect(.degrees(a))
    }
}

private struct AktarRow: View {
    let record: AktarKayit
    let model: AktarModel

    var body: some View {
        HStack(spacing: 10) {
            icon.frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 3) {
                Text(record.baslik).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
                Text(subtitle).font(.system(size: 13)).foregroundStyle(subtitleColor).lineLimit(1).monospacedDigit()
                if showsBar { bar }
            }
            Spacer(minLength: 4)
            trailing
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .contentShape(Rectangle())
        .onTapGesture { if record.durum == .bitti { model.reveal(record) } }
    }

    @ViewBuilder private var icon: some View {
        if record.dosyalar.count == 1 {
            let ext = (record.dosyalar[0].ad as NSString).pathExtension
            Image(nsImage: NSWorkspace.shared.icon(for: UTType(filenameExtension: ext) ?? .data)).resizable().scaledToFit()
        } else {
            Image(systemName: "doc.on.doc").font(.system(size: 18)).foregroundStyle(Palette.textSecondary)
        }
    }

    private var arrow: String { record.yon == .giden ? "↑" : "↓" }

    private var subtitle: String {
        let size = Format.bytes(UInt64(max(0, record.toplam)))
        switch record.durum {
        case .onayBekliyor: return String(localized: "\(record.cihaz) göndermek istiyor · \(size)")
        case .yanitBekleniyor: return String(localized: "Telefonun yanıtı bekleniyor · \(size)")
        case .baglaniyor: return String(localized: "Bağlanıyor · \(size)")
        case .suruyor:
            let rate = record.hiz > 0 ? " · \(AktarFormat.speed(record.hiz))" : ""
            return "\(arrow) \(Format.bytes(UInt64(max(0, record.bayt)))) / \(size)\(rate)"
        case .kesildi: return String(localized: "Bağlantı koptu, yeniden deneniyor")
        case .bitti: return String(localized: "Bitti · \(size) · Finder'da göster")
        case .hata(let m): return m
        }
    }

    private var subtitleColor: Color {
        if case .hata = record.durum { return Palette.critical }
        return Palette.textSecondary
    }

    private var showsBar: Bool { record.durum == .suruyor || record.durum == .kesildi }

    private var bar: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.track)
                Capsule().fill(Palette.accent).frame(width: g.size.width * record.oran)
                    .animation(Motion.ring, value: record.oran)
            }
        }
        .frame(height: 4)
    }

    @ViewBuilder private var trailing: some View {
        switch record.durum {
        case .onayBekliyor:
            HStack(spacing: 6) {
                Button("Reddet") { model.respond(record.id, accept: false) }
                    .buttonStyle(CapsuleButtonStyle(minHeight: 28))
                Button("Kabul et") { model.respond(record.id, accept: true) }
                    .buttonStyle(CapsuleButtonStyle(prominent: true, minHeight: 28))
            }
        case .yanitBekleniyor, .baglaniyor, .suruyor, .kesildi:
            Button { model.cancel(record.id) } label: {
                Image(systemName: "xmark.circle.fill").font(.system(size: 16)).foregroundStyle(Palette.textSecondary)
            }
            .buttonStyle(PressableStyle())
            .accessibilityLabel("İptal")
        case .bitti:
            Image(systemName: "checkmark.circle.fill").font(.system(size: 16)).foregroundStyle(Palette.charging)
        case .hata:
            Button { model.remove(record.id) } label: {
                Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.textSecondary)
            }
            .buttonStyle(PressableStyle())
            .accessibilityLabel("Kaldır")
        }
    }

}

