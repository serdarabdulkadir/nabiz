// Ayarlar: solda simgeli kenar cubugu (telefondaki Ayarlar ile ayni grup adlari), sagda grouped Form.
// Ustte arama: ayar adi / aciklamasi suzulur (AyarArama, NabizCore), sonuca tiklayinca o satira gidilir.
import SwiftUI
import ServiceManagement
import NabizCore

enum AyarSayfa: String, CaseIterable, Identifiable, Hashable {
    case genel = "Genel", menuCubugu = "Menü çubuğu", telefon = "Telefon", aktar = "Aktar",
         macTelefonda = "Mac telefonda", gunluk = "Günlük kolaylıklar", kumanda = "Kumanda",
         yedek = "Fotoğraf yedekleme", ai = "AI", uyarilar = "Uyarılar", hakkinda = "Hakkında"
    var id: String { rawValue }
    /// Gosterilen ad (rawValue Turkce kaynak anahtari ve arama kimligi olarak kalir).
    var ad: String {
        switch self {
        case .genel: String(localized: "Genel")
        case .menuCubugu: String(localized: "Menü çubuğu")
        case .telefon: String(localized: "Telefon")
        case .aktar: String(localized: "Aktar")
        case .macTelefonda: String(localized: "Mac telefonda")
        case .gunluk: String(localized: "Günlük kolaylıklar")
        case .kumanda: String(localized: "Kumanda")
        case .yedek: String(localized: "Fotoğraf yedekleme")
        case .ai: "AI"
        case .uyarilar: String(localized: "Uyarılar")
        case .hakkinda: String(localized: "Hakkında")
        }
    }
    var simge: String {
        switch self {
        case .genel: "gearshape"
        case .menuCubugu: "menubar.rectangle"
        case .telefon: "smartphone"
        case .aktar: "arrow.up.arrow.down"
        case .macTelefonda: "laptopcomputer.and.iphone"
        case .gunluk: "doc.on.clipboard"
        case .kumanda: "hand.point.up.left"
        case .yedek: "photo.on.rectangle.angled"
        case .ai: "gauge.with.dots.needle.50percent"
        case .uyarilar: "bell.badge"
        case .hakkinda: "info.circle"
        }
    }
}

/// Secili sayfa, arama metni ve aramadan gidilecek satir.
@MainActor @Observable
final class SettingsNav {
    static let shared = SettingsNav()
    var sayfa: AyarSayfa? = .genel
    var sorgu = ""
    /// Sayfa acilinca kaydirilacak satir (tek seferlik).
    var hedef: String?
    /// Kisa sure vurgulanan satir.
    var vurgu: String?

    func git(_ g: AyarGirdisi) {
        sorgu = ""
        sayfa = AyarSayfa(rawValue: g.sayfa) ?? .genel
        hedef = g.id
        vurgu = g.id
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.6))
            if self.vurgu == g.id { withAnimation(.easeOut(duration: 0.3)) { self.vurgu = nil } }
        }
    }
}

// MARK: Arama dizini (sabit satirlarin ad / aciklama kaynagi)

enum A {
    private static func g(_ id: String, _ s: AyarSayfa, _ baslik: String, _ aciklama: String = "", _ k: [String] = []) -> AyarGirdisi {
        // Ayar araması iki dilde de bulur: gosterilen metnin diger dildeki karsiligi ek anahtar kelime olur.
        let diger = ([baslik, aciklama, s.ad] + k).compactMap(Dil.karsiDil)
        return AyarGirdisi(id: id, sayfa: s.rawValue, baslik: baslik, aciklama: aciklama, kelimeler: k + diger)
    }

    // Genel
    static let girisBaslat = g("girisBaslat", .genel, String(localized: "Girişte başlat"), String(localized: "Mac açılınca Nabız kendiliğinden başlar."), ["login", "oturum"])
    static let yenileme = g("yenileme", .genel, String(localized: "Yenileme hızı"), String(localized: "Panel açıkken ölçüm aralığı."), ["saniye", String(localized: "hız")])
    // Menu cubugu
    static let stil = g("stil", .menuCubugu, String(localized: "Stil"), String(localized: "Menü çubuğunda değerlerin görünümü."), ["halka", String(localized: "çubuk"), "grafik", "metin"])
    static let yuzde = g("yuzde", .menuCubugu, String(localized: "Yüzdeyi göster"), String(localized: "Simgeli stillerde değer simgenin yanında."))
    static let kritik = g("kritik", .menuCubugu, String(localized: "Kritik değerde kırmızı"), String(localized: "Pil %20 altı, disk %90, bellek kritik, CPU %85."))
    static let aiSimge = g("aiSimge", .menuCubugu, String(localized: "AI simgesi"), String(localized: "Menü çubuğundaki AI görünümü."), ["limit"])
    // Telefon
    static let eslesme = g("eslesme", .telefon, String(localized: "Eşleşmiş telefon"), String(localized: "Ad, model ve bağlantı durumu."), [String(localized: "eşleş"), String(localized: "bağlı")])
    static let unut = g("unut", .telefon, String(localized: "Eşleşmeyi unut"), String(localized: "Anahtar silinir; yeniden eşleşmen gerekir."))
    static let yeniTelefon = g("yeniTelefon", .telefon, String(localized: "Yeni telefon bağla (QR)"), String(localized: "Telefonda Nabız'la QR'ı okut; eski telefonun yerini alır."), ["qr", String(localized: "eşleş"), String(localized: "bağla"), "kurulum"])
    static let uzakErisim = g("uzakErisim", .telefon, String(localized: "Uzaktan erişim"), String(localized: "Farklı ağdayken şifreli bulut odasıyla bağlanır."), ["cloudflare", "bulut", "uzak"])
    static let uzakAdres = g("uzakAdres", .telefon, String(localized: "Uzak bağlantı adresi"), String(localized: "Tailscale ile evin dışından bağlan."), ["tailscale", "ip", "adres"])
    static let telBildirim = g("telBildirim", .telefon, String(localized: "Telefon bildirimlerini Mac'te göster"), String(localized: "Yeni bildirimler Mac'te banner olarak çıkar."))
    static let aramaBaloncuk = g("aramaBaloncuk", .telefon, String(localized: "Gelen aramada baloncuk göster"), String(localized: "Arama sürerken yüzen küçük kart."), ["arama", String(localized: "çağrı")])
    static let cmdYenile = g("cmdYenile", .telefon, String(localized: "Yenile"), String(localized: "Telefon anlık ölçüm isteyebilir."), ["komut"])
    static let cmdKilit = g("cmdKilit", .telefon, String(localized: "Ekranı kilitle"), String(localized: "Telefon Mac'in ekranını kilitleyebilir."), ["komut"])
    static let cmdUyut = g("cmdUyut", .telefon, String(localized: "Uyut"), String(localized: "Telefon Mac'i uyutabilir."), ["komut", "uyku"])
    static let cmdUyandir = g("cmdUyandir", .telefon, String(localized: "Ekranı uyandır"), String(localized: "Kapalı ekranı açar; kilidi açmaz."), ["komut"])
    // Aktar
    static let aktarOn = g("aktarOn", .aktar, String(localized: "Aktar'ı aç"), String(localized: "Telefonla dosya gönder ve al."), ["dosya", String(localized: "aktarım")])
    static let aktarKonum = g("aktarKonum", .aktar, String(localized: "Kayıt konumu"), String(localized: "Gelen dosyaların klasörü."), [String(localized: "klasör"), "indirilenler"])
    static let aktarBaloncuk = g("aktarBaloncuk", .aktar, String(localized: "Gelen istekleri baloncukta göster"), String(localized: "Onay isteyenler sağ üstte kartla çıkar."))
    static let aktarOto = g("aktarOto", .aktar, String(localized: "Eşleşmiş telefondan otomatik kabul"), String(localized: "Nabız telefonundan gelenler sormadan kaydedilir."))
    static let tarayiciOn = g("tarayiciOn", .aktar, String(localized: "Tarayıcıdan bağlanmaya izin ver"), String(localized: "Uygulamasız cihazlar QR kodla bağlanır."), ["qr", "browser"])
    static let tarayiciYerel = g("tarayiciYerel", .aktar, String(localized: "Yerel tarayıcı yolunu göster"), String(localized: "Aynı Wi-Fi'da şifresiz sayfa; yalnız güvendiğin ağda aç."), ["wi-fi", "yerel", "http"])
    static let tarayiciOto = g("tarayiciOto", .aktar, String(localized: "İzinli tarayıcıdan sormadan kaydet"), String(localized: "Yeni tarayıcı yine onay ister."))
    static let bilinmeyenOto = g("bilinmeyenOto", .aktar, String(localized: "Tanımadığım cihazlardan da sormadan al"), String(localized: "LocalSend ve Quick Share dahil."))
    static let tarayiciCihaz = g("tarayiciCihaz", .aktar, String(localized: "Tarayıcı cihazları"), String(localized: "İzin verilmiş cihazları unut."), ["qr", "browser"])
    static let localSend = g("localSend", .aktar, String(localized: "LocalSend cihazlarıyla paylaş"), String(localized: "Kapalıyken keşif ve sunucu çalışmaz."))
    static let sifreli = g("sifreli", .aktar, String(localized: "Yalnız şifreli bağlantı kabul et"), String(localized: "LocalSend'den şifresiz (http) istekler reddedilir."), ["https", "localsend"])
    static let quickShare = g("quickShare", .aktar, String(localized: "Quick Share ile alma"), String(localized: "Android Paylaş menüsünden, Nabız olmadan al."), ["android", String(localized: "paylaş")])
    // Mac telefonda
    static let macBildirim = g("macBildirim", .macTelefonda, String(localized: "Mac bildirimlerini telefona gönder"), String(localized: "Tam Disk Erişimi gerekir."), [String(localized: "bildirim merkezi")])
    static let macBildirimKilitli = g("macBildirimKilitli", .macTelefonda, String(localized: "Yalnız Mac boştayken ilet"), String(localized: "Ekran kilitliyken ya da 2 dk işlem yokken."))
    static let macDosya = g("macDosya", .macTelefonda, String(localized: "Telefondan Mac dosyalarına erişim"), String(localized: "Seçtiğin klasörde gezinme ve indirme."), [String(localized: "klasör"), "dosya"])
    static let macEkran = g("macEkran", .macTelefonda, String(localized: "Telefondan Mac ekranını görme"), String(localized: "İstenince tek görüntü gönderilir."), [String(localized: "ekran kaydı"), "screen"])
    static let konum = g("konum", .macTelefonda, String(localized: "Telefon nerede"), String(localized: "Telefonun konumu haritada; kaydedilmez."), ["harita", "konum"])
    // Gunluk kolayliklar
    static let pano = g("pano", .gunluk, String(localized: "Ortak pano"), String(localized: "Metin ve resim telefonla paylaşılır."), ["kopyala", "clipboard"])
    static let link = g("link", .gunluk, String(localized: "Linkleri telefonla aç"), String(localized: "http/https bağlantıları iki yönde açılır."), [String(localized: "bağlantı"), "url"])
    static let ekranGonder = g("ekranGonder", .gunluk, String(localized: "Ekran görüntülerini karşıya gönder"), String(localized: "Yenileri telefona otomatik teklif edilir."), ["screenshot"])
    static let ekranOto = g("ekranOto", .gunluk, String(localized: "Gelen ekran görüntülerini sormadan kaydet"), String(localized: "Yalnız otomatik gönderilenler."), ["screenshot"])
    static let medya = g("medya", .gunluk, String(localized: "Telefondan medya kontrolüne izin ver"), "Oynat, duraklat, sonraki, ses.", [String(localized: "müzik")])
    static let medyaTus = g("medyaTus", .gunluk, String(localized: "Medya tuşları çalan cihazı yönetsin"), String(localized: "Ses, oynat ve ileri / geri tuşları medyanın çaldığı cihaza gider."), [String(localized: "müzik"), String(localized: "klavye")])
    // Kumanda
    static let kumanda = g("kumanda", .kumanda, String(localized: "Telefondan kumandaya izin ver"), String(localized: "Fare, tıklama ve yazma."), ["fare", "klavye", String(localized: "erişilebilirlik")])
    static let kumandaUzak = g("kumandaUzak", .kumanda, String(localized: "Uzaktan (internet üzerinden) kumandaya izin ver"), String(localized: "Kapalıyken yalnız aynı ağdaki telefon kumanda eder."), ["uzak", "bulut", "internet"])
    static let tara = g("tara", .kumanda, String(localized: "Taranan belgeyi Önizleme'de aç"), String(localized: "Telefonla taranan PDF kaydedilince açılır."), ["pdf", "tarama"])
    // Fotograf yedekleme
    static let yedekKabul = g("yedekKabul", .yedek, String(localized: "Telefon yedeklerini kabul et"), String(localized: "Açıkken fotoğraf yedeği sormadan kaydedilir."), [String(localized: "fotoğraf")])
    static let yedekKonum = g("yedekKonum", .yedek, String(localized: "Yedek konumu"), String(localized: "YYYY/AA klasörlerine, çekim tarihine göre."), [String(localized: "klasör")])
    static let yedekDurum = g("yedekDurum", .yedek, String(localized: "Yedek durumu"))
    // AI
    static let ai75 = g("ai75", .ai, String(localized: "Limitin %75'ine ulaşınca"), String(localized: "Pencere başına bir kez."), ["bildirim"])
    static let ai90 = g("ai90", .ai, String(localized: "Limitin %90'ına ulaşınca"), String(localized: "Limite çok yaklaşınca."), ["bildirim"])
    static let aiYenilendi = g("aiYenilendi", .ai, String(localized: "Limit yenilenince"), String(localized: "Yüksek kullandığın limit sıfırlanınca."), ["bildirim"])
    static let aiTelefon = g("aiTelefon", .ai, String(localized: "Telefonda göster"), String(localized: "Limitler eşleşmiş telefonda da görünür."))
    // Uyarilar
    static let bildirimIzni = g("bildirimIzni", .uyarilar, String(localized: "Bildirim izni"), String(localized: "Nabız uyarıları için gerekir."), ["izin"])
    static let deneme = g("deneme", .uyarilar, String(localized: "Deneme bildirimi gönder"), "", ["test"])
    // Hakkinda
    static let surum = g("surum", .hakkinda, String(localized: "Sürüm"), "", ["versiyon"])

    static func panelID(_ m: PanelModule) -> String { "panel.\(m.rawValue)" }
    static func barID(_ m: BarModule) -> String { "bar.\(m.rawValue)" }
    static func aiID(_ p: AIProviderID) -> String { "ai.\(p.rawValue)" }
    static func uyariID(_ r: AlertRuleID, _ s: AlertSubject) -> String { "uyari.\(s.rawValue).\(r.rawValue)" }

    static let tum: [AyarGirdisi] = {
        var l: [AyarGirdisi] = [girisBaslat, yenileme]
        l += PanelModule.allCases.map { g(panelID($0), .genel, $0.title, $0.detail, ["panel"]) }
        l += [stil]
        l += BarModule.allCases.map { g(barID($0), .menuCubugu, $0.title, $0.detail, [String(localized: "modül")]) }
        l += [yuzde, kritik, aiSimge,
              eslesme, yeniTelefon, unut, uzakErisim, uzakAdres, telBildirim, aramaBaloncuk, cmdYenile, cmdKilit, cmdUyut, cmdUyandir,
              aktarOn, aktarKonum, aktarBaloncuk, aktarOto, tarayiciOn, tarayiciYerel, tarayiciOto, bilinmeyenOto, tarayiciCihaz,
              localSend, sifreli, quickShare,
              macBildirim, macBildirimKilitli, macDosya, macEkran, konum,
              pano, link, ekranGonder, ekranOto, medya, medyaTus,
              kumanda, kumandaUzak, tara,
              yedekKabul, yedekKonum, yedekDurum]
        l += AIProviderID.allCases.map { g(aiID($0), .ai, $0.name, String(localized: "Kullanım limitleri ve hesaplar."), [String(localized: "sağlayıcı"), "hesap"]) }
        l += [ai75, ai90, aiYenilendi, aiTelefon, bildirimIzni]
        for s in AlertSubject.allCases {
            l += AlertRuleID.allCases.filter { $0.uygulanir(s) }.map {
                g(uyariID($0, s), .uyarilar, $0.ad, s == .mac ? String(localized: "Bu Mac") : String(localized: "Telefon"), [String(localized: "uyarı"), String(localized: "eşik")])
            }
        }
        l += [deneme, surum]
        return l
    }()
}

// MARK: Pencere kok gorunumu

struct SettingsView: View {
    @Bindable private var nav = SettingsNav.shared

    var body: some View {
        let sonuclar = AyarArama.suz(A.tum, sorgu: nav.sorgu)
        let sayfalar: [AyarSayfa] = nav.sorgu.trimmingCharacters(in: .whitespaces).isEmpty
            ? AyarSayfa.allCases
            : AyarArama.sayfalar(sonuclar).compactMap(AyarSayfa.init(rawValue:))
        NavigationSplitView {
            List(selection: $nav.sayfa) {
                ForEach(sayfalar) { p in
                    Label(p.ad, systemImage: p.simge).tag(p)
                }
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 260)
        } detail: {
            if nav.sorgu.trimmingCharacters(in: .whitespaces).isEmpty {
                AyarSayfaView(sayfa: nav.sayfa ?? .genel).id(nav.sayfa)
            } else {
                AramaSonuclari(sonuclar: sonuclar, sorgu: nav.sorgu)
            }
        }
        .searchable(text: $nav.sorgu, placement: .sidebar, prompt: String(localized: "Ayarlarda ara"))
        .onSubmit(of: .search) { if let ilk = sonuclar.first { nav.git(ilk) } }
        // Arama sirasinda kenar cubugundan sayfa secilirse aramadan cikip o sayfayi goster.
        .onChange(of: nav.sayfa) { _, _ in if nav.hedef == nil, !nav.sorgu.isEmpty { nav.sorgu = "" } }
        .frame(minWidth: 680, minHeight: 460)
        .tint(Palette.accent)
    }
}

private struct AramaSonuclari: View {
    let sonuclar: [AyarGirdisi]
    let sorgu: String
    private var nav = SettingsNav.shared

    init(sonuclar: [AyarGirdisi], sorgu: String) { self.sonuclar = sonuclar; self.sorgu = sorgu }

    var body: some View {
        if sonuclar.isEmpty {
            ContentUnavailableView.search(text: sorgu)
        } else {
            Form {
                ForEach(AyarArama.sayfalar(sonuclar), id: \.self) { s in
                    Section(AyarSayfa(rawValue: s)?.ad ?? s) {
                        ForEach(sonuclar.filter { $0.sayfa == s }) { g in
                            Button { nav.git(g) } label: {
                                HStack(spacing: Space.md) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(g.baslik).font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.text)
                                        if !g.aciklama.isEmpty {
                                            Text(g.aciklama).font(.system(size: 13)).foregroundStyle(Palette.textSecondary).lineLimit(1)
                                        }
                                    }
                                    Spacer(minLength: Space.sm)
                                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(Palette.textTertiary).accessibilityHidden(true)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(String(localized: "Arama"))
        }
    }
}

private struct AyarSayfaView: View {
    let sayfa: AyarSayfa
    private var nav = SettingsNav.shared

    init(sayfa: AyarSayfa) { self.sayfa = sayfa }

    var body: some View {
        ScrollViewReader { proxy in
            Form {
                switch sayfa {
                case .genel: GeneralSettings()
                case .menuCubugu: BarSettings()
                case .telefon: PhoneSettings()
                case .aktar: AktarSettings()
                case .macTelefonda: MacTelefondaSettings()
                case .gunluk: GunlukSettings()
                case .kumanda: KumandaSettings()
                case .yedek: YedekSettings()
                case .ai: AISettings()
                case .uyarilar: NotificationSettings()
                case .hakkinda: AboutSettings()
                }
            }
            .formStyle(.grouped)
            .navigationTitle(sayfa.ad)
            .onAppear { kaydir(proxy) }
            .onChange(of: nav.hedef) { _, _ in kaydir(proxy) }
        }
    }

    private func kaydir(_ proxy: ScrollViewProxy) {
        guard let h = nav.hedef else { return }
        DispatchQueue.main.async {
            withAnimation(Motion.spring) { proxy.scrollTo(h, anchor: .center) }
            nav.hedef = nil
        }
    }
}

// MARK: Ortak parcalar

private struct Footnote: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 13)).foregroundStyle(Palette.textSecondary).fixedSize(horizontal: false, vertical: true)
    }
}

/// Aramadan gelinince satiri bulmak icin kimlik + kisa vurgu.
private struct HedefIsareti: ViewModifier {
    let id: String?
    var nav = SettingsNav.shared
    func body(content: Content) -> some View {
        if let id {
            content
                .id(id)
                .background(
                    RoundedRectangle(cornerRadius: Radius.row, style: .continuous)
                        .fill(Palette.accentSoft)
                        .padding(-Space.xs)
                        .opacity(nav.vurgu == id ? 1 : 0)
                )
        } else {
            content
        }
    }
}

/// Form satiri: simge, ad, kisa aciklama, sagda denetim.
private struct Row<Trailing: View>: View {
    var symbol: String? = nil
    let title: String
    var subtitle: String? = nil
    var hedef: String? = nil
    @ViewBuilder var trailing: Trailing

    init(symbol: String? = nil, title: String, subtitle: String? = nil, hedef: String? = nil,
         @ViewBuilder trailing: () -> Trailing) {
        self.symbol = symbol; self.title = title; self.subtitle = subtitle; self.hedef = hedef; self.trailing = trailing()
    }

    /// Dizindeki girdiden ad / aciklama / kimlik; aciklama gerekirse degistirilir (ornek: klasor yolu).
    init(_ g: AyarGirdisi, symbol: String? = nil, subtitle: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.init(symbol: symbol, title: g.baslik, subtitle: subtitle ?? (g.aciklama.isEmpty ? nil : g.aciklama),
                  hedef: g.id, trailing: trailing)
    }

    var body: some View {
        HStack(spacing: Space.md) {
            if let symbol {
                Image(systemName: symbol).font(.system(size: 15)).foregroundStyle(Palette.textSecondary)
                    .frame(width: 22).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.text)
                if let subtitle {
                    Text(subtitle).font(.system(size: 13)).foregroundStyle(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing.fixedSize()
        }
        .frame(minHeight: 28)
        .accessibilityElement(children: .combine)
        .modifier(HedefIsareti(id: hedef))
    }
}

/// AppStorage anahtari disaridan verilen anahtar satiri.
private struct ToggleRow: View {
    let g: AyarGirdisi?
    var symbol: String?
    let title: String
    var subtitle: String?
    @AppStorage private var on: Bool

    init(_ g: AyarGirdisi, symbol: String? = nil, key: String, defaultOn: Bool) {
        self.g = g; self.symbol = symbol; self.title = g.baslik; self.subtitle = nil
        _on = AppStorage(wrappedValue: defaultOn, key)
    }

    init(symbol: String? = nil, title: String, subtitle: String? = nil, hedef: String? = nil, key: String, defaultOn: Bool) {
        self.g = hedef.map { AyarGirdisi(id: $0, sayfa: "", baslik: title, aciklama: subtitle ?? "") }
        self.symbol = symbol; self.title = title; self.subtitle = subtitle
        _on = AppStorage(wrappedValue: defaultOn, key)
    }

    var body: some View {
        Group {
            if let g {
                Row(g, symbol: symbol) { toggle }
            } else {
                Row(symbol: symbol, title: title, subtitle: subtitle) { toggle }
            }
        }
    }

    private var toggle: some View {
        Toggle(title, isOn: $on).labelsHidden().toggleStyle(.switch).controlSize(.small)
    }
}

// MARK: Genel

private struct GeneralSettings: View {
    @AppStorage(SettingsKey.refresh) private var refresh = 2.0
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var error: String?

    var body: some View {
        Section {
            Row(A.girisBaslat, symbol: "power") {
                Toggle(A.girisBaslat.baslik, isOn: $launchAtLogin).labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
            Row(A.yenileme, symbol: "timer") {
                Picker(A.yenileme.baslik, selection: $refresh) {
                    Text("1 sn").tag(1.0)
                    Text("2 sn").tag(2.0)
                    Text("5 sn").tag(5.0)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 150)
            }
            if let error { Text(error).font(.system(size: 13)).foregroundStyle(Palette.critical) }
        } footer: {
            Footnote(text: String(localized: "Panel kapalıyken menü çubuğu 5 saniyede bir güncellenir."))
        }
        .onChange(of: launchAtLogin) { _, on in
            do {
                if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                error = nil
            } catch {
                self.error = error.localizedDescription
                launchAtLogin = SMAppService.mainApp.status == .enabled
            }
        }
        .onChange(of: refresh) { _, _ in MonitorModel.shared.restart() }
        Section {
            Row(symbol: "globe", title: String(localized: "Dil"), subtitle: String(localized: "Değişiklik Nabız yeniden başlatılınca geçerli olur.")) {
                DilSecici()
            }
        }
        Section("Panel bölümleri") {
            ForEach(PanelModule.allCases) { m in
                ToggleRow(symbol: m.symbol, title: m.title, subtitle: m.detail, hedef: A.panelID(m), key: m.key, defaultOn: true)
            }
        }
    }
}

// MARK: Menu cubugu

private struct BarSettings: View {
    @AppStorage(MenuBarKey.style) private var style: MenuBarStyle = .metin
    private var prefs = BarPrefs()
    private let columns = [GridItem(.adaptive(minimum: 200), spacing: Space.md)]

    var body: some View {
        let count = BarModule.allCases.filter { prefs.isOn($0) }.count
        Section {
            LazyVGrid(columns: columns, spacing: Space.md) {
                ForEach(MenuBarStyle.allCases) { s in
                    StyleCard(style: s, selected: style == s) { style = s }
                }
            }
            .padding(.vertical, Space.xs)
            .modifier(HedefIsareti(id: A.stil.id))
        } header: {
            Text(A.stil.baslik)
        } footer: {
            Footnote(text: String(localized: "Önizlemeler şu anki değerlerle çizilir."))
        }
        Section {
            ForEach(BarModule.allCases) { m in
                ToggleRow(symbol: m.symbol, title: m.title, subtitle: m.detail, hedef: A.barID(m), key: m.key, defaultOn: m.defaultOn)
            }
        } header: {
            Text("Modüller")
        } footer: {
            if count > 4 {
                Text("En çok 4 modül önerilir; fazlası menü çubuğunda sığmayabilir.")
                    .font(.system(size: 13)).foregroundStyle(Palette.warning)
            } else {
                Footnote(text: String(localized: "En çok 4 modül önerilir."))
            }
        }
        Section {
            ToggleRow(A.yuzde, key: MenuBarKey.showPercent, defaultOn: true)
            ToggleRow(A.kritik, key: MenuBarKey.critical, defaultOn: true)
        }
        Section {
            AIBarStylePicker().modifier(HedefIsareti(id: A.aiSimge.id))
        } header: {
            Text(A.aiSimge.baslik)
        }
    }
}

/// AI simgesi / sütunu seçimi: 5 önizlemeli kart (Yalnız yüzde + AI Limit Tracker'ın 4 simge stili).
private struct AIBarStylePicker: View {
    @AppStorage(MenuBarKey.aiStyle) private var style: AIBarStyle = .column
    var store = AIStore.shared
    private let columns = [GridItem(.adaptive(minimum: 200), spacing: Space.md)]

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            LazyVGrid(columns: columns, spacing: Space.md) {
                ForEach(AIBarStyle.allCases) { s in card(s) }
            }
            if !store.hasEnabled {
                Footnote(text: String(localized: "Önizleme için AI sayfasından bir sağlayıcı aç ve bağla."))
            }
        }
        .padding(.vertical, Space.xs)
    }

    private func card(_ s: AIBarStyle) -> some View {
        let selected = style == s
        return Button { style = s } label: {
            VStack(alignment: .leading, spacing: Space.sm) {
                HStack(spacing: 6) { preview(s).fixedSize(); Spacer(minLength: 0) }
                    .padding(.horizontal, Space.sm).frame(height: 26)
                    .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                HStack(spacing: 6) {
                    Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                        .foregroundStyle(selected ? Palette.accent : Palette.textSecondary)
                    Text(s.title).font(.system(size: 13, weight: .bold)).foregroundStyle(Palette.text)
                }
                Text(s.detail).font(.system(size: 13)).foregroundStyle(Palette.textSecondary)
                    .lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(10)
            .background(Palette.fillSubtle, in: RoundedRectangle(cornerRadius: Radius.row, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.row, style: .continuous)
                .strokeBorder(selected ? Palette.accent : Palette.stroke, lineWidth: selected ? 2 : 1))
            .contentShape(RoundedRectangle(cornerRadius: Radius.row, style: .continuous))
        }
        .buttonStyle(PressableStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// Güncel verilerle önizleme; veri yoksa "--" (uydurma değer yok).
    @ViewBuilder
    private func preview(_ s: AIBarStyle) -> some View {
        if s == .column {
            HStack(spacing: 3) {
                Text("AI").opacity(0.75)
                Text(store.barPercent.map { Format.percent(Int($0.rounded())) } ?? Format.missing)
            }
            .font(.system(size: 13, weight: .medium)).monospacedDigit().foregroundStyle(Color.white)
        } else {
            let entries = store.menuEntries(style: s)
            if entries.isEmpty {
                Text(Format.missing).font(.system(size: 13, weight: .medium)).foregroundStyle(Color.white.opacity(0.7))
            } else {
                Image(nsImage: AIMenuIcon.image(entries, style: s, label: .white))
            }
        }
    }
}

private struct StyleCard: View {
    let style: MenuBarStyle
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: Space.sm) {
                strip
                HStack(spacing: 6) {
                    Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                        .foregroundStyle(selected ? Palette.accent : Palette.textSecondary)
                    Text(style.title).font(.system(size: 13, weight: .bold)).foregroundStyle(Palette.text)
                }
                Text(style.detail)
                    .font(.system(size: 13)).foregroundStyle(Palette.textSecondary)
                    .lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(10)
            .background(Palette.fillSubtle, in: RoundedRectangle(cornerRadius: Radius.row, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Radius.row, style: .continuous)
                    .strokeBorder(selected ? Palette.accent : Palette.stroke, lineWidth: selected ? 2 : 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: Radius.row, style: .continuous))
        }
        .buttonStyle(PressableStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// Gercek menu cubugunu taklit eden koyu serit: Wi-Fi, stil onizlemesi, saat.
    private var strip: some View {
        HStack(spacing: 6) {
            Image(systemName: "wifi").font(.system(size: 13, weight: .medium)).foregroundStyle(Color.white.opacity(0.85))
            // Cok modul acikken onizleme karta sigmazsa orantili kuculur (tasma yok).
            ViewThatFits(in: .horizontal) {
                LiveBarArt(style: style).fixedSize()
                LiveBarArt(style: style).fixedSize().scaleEffect(0.8).frame(height: 20)
                LiveBarArt(style: style).fixedSize().scaleEffect(0.65).frame(height: 18)
            }
            .frame(minWidth: 0, maxWidth: .infinity)
            .clipped()
            Text("12:41").font(.system(size: 13, weight: .medium)).foregroundStyle(Color.white.opacity(0.85))
        }
        .padding(.horizontal, Space.sm)
        .frame(height: 26)
        .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .accessibilityHidden(true)
    }
}

// MARK: Uyarilar

private extension AlertRuleID {
    var symbol: String {
        switch self {
        case .pilDusuk: "battery.25percent"
        case .pilDoldu: "battery.100percent.bolt"
        case .diskDolu: "internaldrive"
        case .cpuYuksek: "cpu"
        case .bellekKritik: "memorychip"
        case .sicak: "thermometer.high"
        case .macSicak: "thermometer.sun"
        case .baglantiKoptu: "wifi.slash"
        }
    }
    var unit: String { (self == .sicak || self == .macSicak) ? "°C" : (self == .baglantiKoptu ? String(localized: " dk") : "%") }
    func detail(esik: Int, sure: Int) -> String {
        switch self {
        case .pilDusuk: String(localized: "\(Dil.yuzde(esik)) ve altında, şarjda değilken.")
        case .pilDoldu: String(localized: "Şarjdayken \(Dil.yuzde(esik)) ve üstünde.")
        case .diskDolu: String(localized: "Doluluk \(Dil.yuzde(esik)) ve üstünde.")
        case .cpuYuksek: String(localized: "\(Dil.yuzde(esik)) ve üstü, \(sure) dakika kesintisiz.")
        case .bellekKritik: String(localized: "Bellek baskısı kritik olunca.")
        case .sicak: String(localized: "Pil sıcaklığı \(esik)°C ve üstünde.")
        case .macSicak: String(localized: "En yüksek sıcaklık \(esik)°C ve üstünde.")
        case .baglantiKoptu: String(localized: "\(esik) dakikadır görülmediğinde.")
        }
    }
}

private struct AlertRuleRows: View {
    let rule: AlertRuleID
    let subject: AlertSubject
    @AppStorage private var on: Bool
    @AppStorage private var esik: Int
    @AppStorage private var sure: Int

    init(rule: AlertRuleID, subject: AlertSubject) {
        self.rule = rule; self.subject = subject
        let p = AlertKey(rule, subject).prefix
        _on = AppStorage(wrappedValue: rule.varsayilanAcik(subject), "\(p).on")
        _esik = AppStorage(wrappedValue: rule.esikVarsayilan, "\(p).esik")
        _sure = AppStorage(wrappedValue: rule.sureVarsayilan, "\(p).sureDk")
    }

    var body: some View {
        Row(symbol: rule.symbol, title: rule.ad, subtitle: rule.detail(esik: esik, sure: sure), hedef: A.uyariID(rule, subject)) {
            Toggle(rule.ad, isOn: $on).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }
        if on, let range = rule.esikAraligi {
            Row(title: rule == .baglantiKoptu ? String(localized: "Süre") : String(localized: "Eşik")) {
                Stepper(value: $esik, in: range) { Text("\(esik)\(rule.unit)").font(.system(size: 13)).monospacedDigit() }
            }
            .padding(.leading, 34)
        }
        if on, let range = rule.sureAraligi {
            Row(title: String(localized: "Süre")) {
                Stepper(value: $sure, in: range) { Text("\(sure) dk").font(.system(size: 13)).monospacedDigit() }
            }
            .padding(.leading, 34)
        }
    }
}

private struct NotificationSettings: View {
    var center = AlertCenter.shared

    private var izinVar: Bool {
        switch center.authorization {
        case .authorized, .provisional, .ephemeral: true
        default: false
        }
    }

    var body: some View {
        Section {
            Row(A.bildirimIzni, symbol: "bell") {
                IzinRozeti(verildi: izinVar) { Izinler.shared.ac(.bildirim) }
            }
        }
        .task { await center.refreshAuthorization(requestIfNeeded: false) }
        ForEach(AlertSubject.allCases, id: \.self) { s in
            Section(s == .mac ? String(localized: "Bu Mac") : String(localized: "Telefon")) {
                ForEach(AlertRuleID.allCases.filter { $0.uygulanir(s) }, id: \.rawValue) { r in
                    AlertRuleRows(rule: r, subject: s)
                }
            }
        }
        Section {
            Row(A.deneme, symbol: "paperplane") { Button("Gönder") { center.sendTest() } }
        } footer: {
            Footnote(text: String(localized: "Her uyarı bir kez bildirilir, en erken 30 dakika sonra yeniden. Telefon kuralları yalnız bağlıyken çalışır."))
        }
    }
}

// MARK: AI

private struct AISettings: View {
    var store = AIStore.shared
    var login = ToolLogin.shared

    var body: some View {
        ForEach(AIProviderID.allCases) { id in providerSection(id) }
        Section {
            ToggleRow(A.ai75, symbol: "gauge.with.dots.needle.67percent", key: SettingsKey.aiNotify75, defaultOn: true)
            ToggleRow(A.ai90, symbol: "exclamationmark.triangle", key: SettingsKey.aiNotify90, defaultOn: true)
            ToggleRow(A.aiYenilendi, symbol: "arrow.counterclockwise.circle", key: SettingsKey.aiNotifyReset, defaultOn: true)
        } header: {
            Text("Bildirimler")
        }
        Section {
            ToggleRow(A.aiTelefon, symbol: "smartphone", key: SettingsKey.aiShowOnPhone, defaultOn: true)
        } footer: {
            Footnote(text: String(localized: "Limitler bu Mac'te, aracın kendi oturumundan okunur; token Mac'ten çıkmaz ve yenilenmez. Claude Code oturumu Anahtar Zinciri'ndeyse macOS bir kez izin ister."))
        }
    }

    /// Sağlayıcı + altında hesap listesi ve "Hesap ekle".
    private func providerSection(_ id: AIProviderID) -> some View {
        let enabled = store.enabledSet.contains(id)
        let accounts = store.accounts(for: id)
        return Section {
            localRow(id)
            if enabled {
                ForEach(accounts.filter { !$0.isLocal || accounts.count > 1 }) { account in
                    accountRow(account)
                }
                Row(title: String(localized: "Hesap ekle"), subtitle: String(localized: "\(id.webHost) girişi ayrı pencerede açılır.")) {
                    Button("Hesap ekle") { store.addAccount(id) }
                }
            }
        }
    }

    private func localRow(_ id: AIProviderID) -> some View {
        let local = AIAccount.local(id)
        let u = store.usage(of: local)
        let on = Binding(get: { store.enabledSet.contains(id) }, set: { store.setEnabled(id, $0) })
        let status: String = {
            if login.running.contains(id) { return String(localized: "Tarayıcıda giriş bekleniyor…") }
            if let i = u.issue { return i.text }
            if u.isConnected { return String(localized: "Bağlı") + (u.plan.map { " · \($0)" } ?? "") }
            return store.enabledSet.contains(id) ? String(localized: "Okunuyor…") : String(localized: "Kapalı")
        }()
        return Row(title: id.name, subtitle: status, hedef: A.aiID(id)) {
            HStack(spacing: Space.sm) {
                if store.enabledSet.contains(id), u.issue?.action == .consent {
                    Button("İzin ver") { store.grantConsent(id) }
                } else if store.enabledSet.contains(id), !u.isConnected || u.issue?.action == .login {
                    Button("Giriş yap") { store.login(local) }.disabled(login.running.contains(id))
                    if ToolLogin.isAvailable(id) { Button("Pencerede") { store.webLogin(local) } }
                }
                Toggle(id.name, isOn: on).labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
        }
    }

    private func accountRow(_ account: AIAccount) -> some View {
        let u = store.usage(of: account)
        let status = u.issue?.text ?? (u.isConnected ? String(localized: "Bağlı") + (u.plan.map { " · \($0)" } ?? "") : String(localized: "Okunuyor…"))
        return Row(title: account.isLocal ? String(localized: "Bu Mac · \(store.label(account))") : store.label(account),
                   subtitle: [account.email, status].compactMap { $0 }.joined(separator: " · ")) {
            HStack(spacing: Space.sm) {
                if u.issue?.action == .consent { Button("İzin ver") { store.grantConsent(account.provider) } }
                if u.issue?.action == .login { Button("Giriş yap") { store.webLogin(account) } }
                Button("Adlandır") {
                    if let name = AISettings.promptName(current: account.customName) { store.rename(account, to: name) }
                }
                if !account.isLocal { Button("Kaldır", role: .destructive) { store.remove(account) } }
            }
        }
        .padding(.leading, 34)
    }

    @MainActor
    static func promptName(current: String?) -> String? {
        let alert = NSAlert()
        alert.messageText = String(localized: "Hesap adı")
        alert.informativeText = String(localized: "Kartta ve bildirimlerde bu ad görünür. Boş bırakırsan sıra numarası kullanılır.")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.stringValue = current ?? ""
        alert.accessoryView = field
        alert.addButton(withTitle: String(localized: "Kaydet"))
        alert.addButton(withTitle: String(localized: "Vazgeç"))
        return alert.runModal() == .alertFirstButtonReturn ? field.stringValue : nil
    }
}

// MARK: Telefon

private struct PhoneSettings: View {
    var phone = PhoneModel.shared

    var body: some View {
        Section("Eşleşme") {
            if let p = phone.paired {
                Row(A.eslesme, symbol: "smartphone",
                    subtitle: [p.model ?? phone.phoneModel, phone.isConnected ? String(localized: "Bağlı") : String(localized: "Bağlı değil")].compactMap { $0 }.joined(separator: " · ")) {
                    Text(p.name).font(.system(size: 13)).foregroundStyle(Palette.textSecondary)
                }
                Row(A.yeniTelefon, symbol: "qrcode") {
                    Button("QR göster") { EslesPenceresi.show(.yeniTelefon) }
                }
                Row(A.unut, symbol: "trash") {
                    Button("Unut", role: .destructive) { phone.forget() }
                }
            } else {
                Row(symbol: "smartphone", title: String(localized: "Eşleşmiş telefon yok"),
                    subtitle: String(localized: "Telefonda Nabız'ı aç ve QR'ı okut; aynı Wi-Fi'da olun."), hedef: A.eslesme.id) { EmptyView() }
                Row(A.yeniTelefon, symbol: "qrcode") {
                    Button("QR göster") { EslesPenceresi.show(.yeniTelefon) }.buttonStyle(.borderedProminent)
                }
            }
        }
        Section("Uzaktan") {
            ToggleRow(A.uzakErisim, symbol: "globe", key: SettingsKey.uzakErisim, defaultOn: true)
            RemoteAccessRows()
        }
        Section {
            ToggleRow(A.telBildirim, symbol: "bell", key: SettingsKey.phoneNotifMac, defaultOn: true)
            ToggleRow(A.aramaBaloncuk, symbol: "phone.bubble", key: SettingsKey.phoneCallBubble, defaultOn: true)
        } header: {
            Text("Bildirimler ve aramalar")
        } footer: {
            Footnote(text: String(localized: "Paylaşım telefonda Ayarlar > Mac ile paylaş bölümünden açılır."))
        }
        Section {
            ToggleRow(A.cmdYenile, symbol: "arrow.clockwise", key: SettingsKey.cmdRefresh, defaultOn: true)
            ToggleRow(A.cmdKilit, symbol: "lock", key: SettingsKey.cmdLock, defaultOn: false)
            ToggleRow(A.cmdUyut, symbol: "moon", key: SettingsKey.cmdSleep, defaultOn: false)
            ToggleRow(A.cmdUyandir, symbol: "sun.max", key: SettingsKey.cmdWake, defaultOn: true)
        } header: {
            Text("Telefondan komutlar")
        } footer: {
            Footnote(text: String(localized: "Kapalı komutlar telefona \"kapalı\" yanıtı döner."))
        }
    }
}

private struct RemoteAccessRows: View {
    @State private var info = NetworkAddresses.Info()
    @State private var copied = false

    var body: some View {
        Group {
            if let ts = info.tailscaleIP {
                let addr = "\(ts):\(PeerServer.preferredPort)"
                Row(A.uzakAdres, symbol: "network", subtitle: String(localized: "Telefonda \"Uzak adres\" alanına yaz.")) {
                    HStack(spacing: Space.sm) {
                        Text(addr).font(.system(size: 13)).foregroundStyle(Palette.textSecondary).textSelection(.enabled).monospacedDigit()
                        Button(copied ? String(localized: "Kopyalandı") : String(localized: "Kopyala")) {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(addr, forType: .string)
                            copied = true
                        }
                    }
                }
            } else {
                Row(A.uzakAdres, symbol: "network", subtitle: String(localized: "Tailscale'i Mac'e ve telefona kur, aynı hesapla gir.")) {
                    Link("tailscale.com", destination: URL(string: "https://tailscale.com/download")!)
                }
            }
            if let ip = info.localIP {
                Row(symbol: "wifi", title: String(localized: "Yerel adres")) {
                    Text("\(ip):\(PeerServer.preferredPort)").font(.system(size: 13)).foregroundStyle(Palette.textSecondary)
                        .textSelection(.enabled).monospacedDigit()
                }
            }
        }
        .task { info = await NetworkAddresses.load() }
    }
}

// MARK: Aktar

private struct BrowserDevicesRows: View {
    var model = BrowserModel.shared

    var body: some View {
        let allowed = model.clients.filter { $0.state == .allowed }
        Row(A.tarayiciCihaz, symbol: "safari",
            subtitle: allowed.isEmpty ? String(localized: "İzinli cihaz yok.") : String(localized: "Unutulan cihaz yeniden izin ister.")) {
            if !allowed.isEmpty { Button("Tümünü unut") { model.forgetAll() } }
        }
        ForEach(allowed) { c in
            Row(symbol: c.glyph, title: c.name, subtitle: c.host) {
                Button("Unut") { model.forget(c.id) }
            }
            .padding(.leading, 34)
        }
    }
}

private struct AktarSettings: View {
    @AppStorage(SettingsKey.aktarFolder) private var folder = ""

    private var shownFolder: String {
        let path = folder.isEmpty ? AktarModel.defaultFolder.path : folder
        return (path as NSString).abbreviatingWithTildeInPath
    }

    var body: some View {
        Section {
            ToggleRow(A.aktarOn, symbol: "arrow.up.arrow.down", key: SettingsKey.aktarOn, defaultOn: true)
            Row(A.aktarKonum, symbol: "folder", subtitle: shownFolder) {
                HStack(spacing: Space.sm) {
                    if !folder.isEmpty { Button("Varsayılan") { folder = "" } }
                    Button("Seç") { AktarModel.shared.pickFolder() }
                }
            }
            ToggleRow(A.aktarBaloncuk, symbol: "bubble.left.and.bubble.right", key: SettingsKey.aktarBubble, defaultOn: true)
            ToggleRow(A.aktarOto, symbol: "checkmark.circle", key: SettingsKey.aktarAuto, defaultOn: true)
        } footer: {
            Footnote(text: String(localized: "Aynı adlı dosyaya (2) eklenir; dosyalar aynen, değişme tarihiyle kaydedilir."))
        }
        Section("Tarayıcı") {
            ToggleRow(A.tarayiciOn, symbol: "safari", key: SettingsKey.browserOn, defaultOn: true)
            ToggleRow(A.tarayiciYerel, symbol: "wifi", key: SettingsKey.browserYerel, defaultOn: false)
            ToggleRow(A.tarayiciOto, symbol: "checkmark.shield", key: SettingsKey.browserAuto, defaultOn: true)
            BrowserDevicesRows()
        }
        Section {
            ToggleRow(A.localSend, symbol: "dot.radiowaves.left.and.right", key: SettingsKey.localSendOn, defaultOn: true)
            ToggleRow(A.sifreli, symbol: "lock.shield", key: SettingsKey.localSendSifreliYalniz, defaultOn: true)
            ToggleRow(A.quickShare, symbol: "square.and.arrow.down.on.square", key: SettingsKey.quickShareOn, defaultOn: true)
            ToggleRow(A.bilinmeyenOto, symbol: "questionmark.circle", key: SettingsKey.aktarAutoUnknown, defaultOn: false)
        } header: {
            Text("LocalSend ve Quick Share")
        } footer: {
            Footnote(text: String(localized: "\"LocalSend · şifresiz\" cihazlarla ağ içinde şifresiz iletilir. Quick Share görünürlüğü Herkes: aynı Wi-Fi'daki Android cihazlar bu Mac'i görür; her paylaşım telefondaki 4 haneli PIN ile sorulur. Yalnız alma."))
        }
    }
}

// MARK: Mac telefonda (docs/protokol.md bolum 23): hepsi varsayilan KAPALI; her birinde izin durumu.

private struct MacTelefondaSettings: View {
    @AppStorage(SettingsKey.macBildirimOn) private var bildirimOn = false
    @AppStorage(SettingsKey.macDosyaOn) private var dosyaOn = false
    @AppStorage(SettingsKey.macDosyaKok) private var kokYolu = ""
    @AppStorage(SettingsKey.ekranOn) private var ekranOn = false
    var izleyici = MacBildirimIzleyici.shared
    var ekran = EkranPaylasim.shared

    var body: some View {
        Section {
            ToggleRow(A.macBildirim, symbol: "bell.badge", key: SettingsKey.macBildirimOn, defaultOn: false)
            if bildirimOn {
                IzinDurumSatiri(ad: String(localized: "Tam Disk Erişimi"), verildi: izleyici.tamDiskErisimi) { izleyici.tamDiskErisimiAc() }
                ToggleRow(A.macBildirimKilitli, key: SettingsKey.macBildirimKilitli, defaultOn: true)
                MacBildirimUygulamaListesi()
            }
        } header: {
            Text("Bildirimler")
        }
        .onAppear { izleyici.erisimiDenetle(); ekran.izinDenetle() }
        .onChange(of: bildirimOn) { _, on in if on { izleyici.baslat() } }
        Section {
            ToggleRow(A.macDosya, symbol: "folder", key: SettingsKey.macDosyaOn, defaultOn: false)
            if dosyaOn {
                Row(title: String(localized: "Klasör"), subtitle: (MacDosyaSunucu.shared.kok.path as NSString).abbreviatingWithTildeInPath) {
                    Button("Değiştir…") { MacDosyaSunucu.shared.kokSec(); kokYolu = UserDefaults.standard.string(forKey: SettingsKey.macDosyaKok) ?? "" }
                }
                .padding(.leading, 34)
                .id(kokYolu)
            }
        } header: {
            Text("Dosyalar")
        } footer: {
            Footnote(text: String(localized: "Gizli dosyalar ve Kitaplık görünmez."))
        }
        Section {
            ToggleRow(A.macEkran, symbol: "rectangle.on.rectangle", key: SettingsKey.ekranOn, defaultOn: false)
            if ekranOn {
                IzinDurumSatiri(ad: String(localized: "Ekran Kaydı"), verildi: ekran.izin) { ekran.izinIste() }
            }
            ToggleRow(A.konum, symbol: "location", key: SettingsKey.konumOn, defaultOn: false)
        } header: {
            Text("Ekran ve konum")
        } footer: {
            Footnote(text: String(localized: "Konum için telefonda Mac ile paylaş > Konum açık olmalı."))
        }
        .onChange(of: ekranOn) { _, on in if on { Izinler.shared.birKezIste(.ekranKaydi, verildi: ekran.izin) } }
    }
}

// MARK: Gunluk kolayliklar

private struct GunlukSettings: View {
    var body: some View {
        Section {
            ToggleRow(A.pano, symbol: "doc.on.clipboard", key: SettingsKey.panoOn, defaultOn: true)
            ToggleRow(A.link, symbol: "link", key: SettingsKey.linkOn, defaultOn: true)
        } footer: {
            Footnote(text: String(localized: "Parola yöneticisi içerikleri gönderilmez."))
        }
        Section("Ekran görüntüleri") {
            ToggleRow(A.ekranGonder, symbol: "camera.viewfinder", key: SettingsKey.ekranGonder, defaultOn: false)
            ToggleRow(A.ekranOto, symbol: "checkmark.circle", key: SettingsKey.ekranOto, defaultOn: true)
        }
        Section("Medya") {
            ToggleRow(A.medya, symbol: "playpause", key: SettingsKey.medyaIzin, defaultOn: true)
            ToggleRow(A.medyaTus, symbol: "keyboard", key: SettingsKey.medyaTus, defaultOn: true)
            MedyaTusIzinSatiri()
        }
    }
}

// MARK: Kumanda

private struct KumandaSettings: View {
    var body: some View {
        Section {
            ToggleRow(A.kumanda, symbol: "hand.point.up.left", key: SettingsKey.kumandaOn, defaultOn: false)
            ToggleRow(A.kumandaUzak, symbol: "globe", key: SettingsKey.kumandaUzak, defaultOn: false)
            KumandaIzinSatiri()
        } footer: {
            Footnote(text: String(localized: "Mac kilitliyken kumanda yok sayılır. Kumanda sürerken ekranın üstünde gösterge çıkar; Kes ile bu bağlantı için kapatılır."))
        }
        Section("Tarama") {
            ToggleRow(A.tara, symbol: "doc.viewfinder", key: SettingsKey.taraOnizleme, defaultOn: true)
        }
    }
}

// MARK: Fotograf yedekleme

private struct YedekSettings: View {
    @AppStorage(SettingsKey.yedekKlasor) private var folder = ""
    private var yedek = YedekModel.shared

    private var shownFolder: String {
        let path = folder.isEmpty ? YedekAyar.defaultFolder.path : folder
        return (path as NSString).abbreviatingWithTildeInPath
    }

    var body: some View {
        Section {
            ToggleRow(A.yedekKabul, symbol: "photo.on.rectangle.angled", key: SettingsKey.yedekKabul, defaultOn: false)
            Row(A.yedekKonum, symbol: "folder", subtitle: shownFolder) {
                HStack(spacing: Space.sm) {
                    if !folder.isEmpty { Button("Varsayılan") { folder = "" } }
                    Button("Seç") { yedek.pickFolder() }
                }
            }
            Row(A.yedekDurum, symbol: "clock.arrow.circlepath", subtitle: yedek.ozet) { EmptyView() }
        } footer: {
            Footnote(text: String(localized: "YYYY/AA klasörlerine, çekim tarihine göre aynen kaydedilir; aynı ad ve boyuttaki dosya atlanır. Yedeklemeyi telefonda Ayarlar > Fotoğraf yedekleme'den aç."))
        }
    }
}

// MARK: Hakkinda

private struct AboutSettings: View {
    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? String(localized: "geliştirme")
    }

    var body: some View {
        Section {
            Row(A.surum, symbol: "info.circle") {
                Text(version).font(.system(size: 13)).foregroundStyle(Palette.textSecondary).monospacedDigit()
            }
        } footer: {
            Footnote(text: String(localized: "Nabız, Mac'in ve eşleşmiş telefonun anlık durumunu gösterir."))
        }
    }
}
