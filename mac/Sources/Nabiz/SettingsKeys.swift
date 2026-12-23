import Foundation

enum SettingsKey {
    static let refresh = "refreshSeconds"
    static let cmdRefresh = "cmd.refresh"   // varsayilan acik
    static let cmdLock = "cmd.lock"         // varsayilan kapali
    static let cmdWake = "cmd.wake"         // varsayilan acik
    static let cmdSleep = "cmd.sleep"       // varsayilan kapali
    static let phoneNotifMac = "phone.notifMac"     // telefon bildirimini Mac'te goster, varsayilan acik
    static let phoneCallBubble = "phone.callBubble" // gelen aramada baloncuk, varsayilan acik
    static let aiEnabled = "ai.enabledProviders"    // acik AI saglayicilari (yoksa bu Mac'te bulunanlar)
    static let aiNotify75 = "ai.notify75"           // varsayilan acik
    static let aiNotify90 = "ai.notify90"           // varsayilan acik
    static let aiNotifyReset = "ai.notifyReset"     // varsayilan acik
    static let uzakErisim = "uzak.on"               // Uzaktan erisim (bulut oda uzerinden), varsayilan ACIK
    static let aiShowOnPhone = "ai.showOnPhone"     // AI limitlerini telefonda goster, varsayilan acik
    static let hosgeldinGoruldu = "esles.hosgeldinGoruldu"   // hos geldin penceresi bir kez (bolum 24.3)
    static let girisBaslatAyarlandi = "esles.girisBaslatAyarlandi"   // girişte başlat varsayilani (ACIK) bir kez uygulandi
}

/// Panel bolumleri (Mac'e ozel ek olcumler); hepsi varsayilan acik.
enum PanelModule: String, CaseIterable, Identifiable {
    case history, processes, sensors, devices, phoneNotifs, phoneCalls, ai
    var id: String { rawValue }
    var key: String { "panel.\(rawValue)" }
    var title: String {
        switch self {
        case .history: String(localized: "Son 10 dk grafiği")
        case .processes: String(localized: "Süreçler")
        case .sensors: String(localized: "Sensörler (sıcaklık, fan, güç)")
        case .devices: String(localized: "Bluetooth cihazları")
        case .phoneNotifs: String(localized: "Telefon bildirimleri")
        case .phoneCalls: String(localized: "Telefon aramaları")
        case .ai: String(localized: "AI limitleri")
        }
    }
    var detail: String {
        switch self {
        case .history: String(localized: "CPU, bellek ve ağın son 10 dakikası.")
        case .processes: String(localized: "En çok CPU kullanan 5 süreç; yalnız panel açıkken ölçülür.")
        case .sensors: String(localized: "En yüksek ve ortalama sıcaklık, fan hızı, güç; ayrıntı açılır liste.")
        case .devices: String(localized: "Bağlı klavye, fare ve kulaklıkların pil yüzdesi.")
        case .phoneNotifs: String(localized: "Telefon sekmesinde son bildirimler; telefonda izin açıksa.")
        case .phoneCalls: String(localized: "Telefon sekmesinde son aramalar ve Ara düğmesi; telefonda izin açıksa.")
        case .ai: String(localized: "Panelde AI sekmesi: Claude, Codex ve Cursor kullanım limitleri (en az bir sağlayıcı açıksa).")
        }
    }
    var symbol: String {
        switch self {
        case .history: "chart.xyaxis.line"
        case .processes: "list.number"
        case .sensors: "thermometer.medium"
        case .devices: "headphones"
        case .phoneNotifs: "bell"
        case .phoneCalls: "phone"
        case .ai: "gauge.with.dots.needle.50percent"
        }
    }
    var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
}

enum BarModule: String, CaseIterable, Identifiable {
    case cpu, ram, disk, battery, network, gpu, temperature, power, phone, ai
    var id: String { rawValue }
    var key: String { "bar.\(rawValue)" }
    var title: String {
        switch self {
        case .cpu: "CPU"
        case .ram: "RAM"
        case .disk: String(localized: "Disk")
        case .battery: String(localized: "Pil")
        case .network: String(localized: "Ağ")
        case .gpu: "GPU"
        case .temperature: String(localized: "Sıcaklık")
        case .power: String(localized: "Güç")
        case .phone: String(localized: "Telefon pili")
        case .ai: "AI"
        }
    }
    var defaultOn: Bool { self == .cpu || self == .ram || self == .ai }
}

enum MenuBarKey {
    static let style = "menubar.style"
    static let showPercent = "menubar.showPercent"   // varsayilan acik
    static let critical = "menubar.critical"         // varsayilan acik
    static let aiStyle = "ai.barStyle"               // AIBarStyle, varsayilan column
}

/// Menu cubugu gorunumu. Ham deger @AppStorage "menubar.style" anahtarinda saklanir.
enum MenuBarStyle: String, CaseIterable, Identifiable {
    case metin, ikiSatir, halkalar, barlar, grafik, tekSimge
    var id: String { rawValue }
    var title: String {
        switch self {
        case .metin: String(localized: "Metin")
        case .ikiSatir: String(localized: "İki satır")
        case .halkalar: String(localized: "Halkalar")
        case .barlar: String(localized: "Çubuklar")
        case .grafik: String(localized: "Grafik")
        case .tekSimge: String(localized: "Tek simge")
        }
    }
    var detail: String {
        switch self {
        case .metin: String(localized: "Tek satırda kısa etiketler ve değerler. Örnek: C 29% · R 61%.")
        case .ikiSatir: String(localized: "Üstte küçük etiket, altta değer. Modüller yan yana dizilir.")
        case .halkalar: String(localized: "Her modül için ince bir halka; ortasında harfi durur.")
        case .barlar: String(localized: "Her modül için dikey ince bir çubuk ve harfi.")
        case .grafik: String(localized: "CPU'nun son örnekleri küçük bir grafikte, yanında değer.")
        case .tekSimge: String(localized: "Nabız simgesi ve en kritik modülün değeri.")
        }
    }
}

extension BarModule {
    var symbol: String {
        switch self {
        case .cpu: "cpu"
        case .ram: "memorychip"
        case .disk: "internaldrive"
        case .battery: "battery.75percent"
        case .network: "arrow.up.arrow.down"
        case .gpu: "display"
        case .temperature: "thermometer.medium"
        case .power: "bolt"
        case .phone: "smartphone"
        case .ai: "gauge.with.dots.needle.50percent"
        }
    }
    var detail: String {
        switch self {
        case .cpu: String(localized: "Toplam işlemci kullanımı.")
        case .ram: String(localized: "Kullanılan bellek; basınç kritikse kırmızı.")
        case .disk: String(localized: "Başlangıç diskinin doluluğu.")
        case .battery: String(localized: "Mac pili. Masaüstü Mac'te görünmez.")
        case .network: String(localized: "İndirme ve yükleme hızı.")
        case .gpu: String(localized: "Grafik işlemci kullanımı.")
        case .temperature: String(localized: "En yüksek Mac sıcaklığı (CPU/GPU/SoC); 95 °C ve üstü kırmızı. Okunamazsa --.")
        case .power: String(localized: "Sistem güç tüketimi (watt). Okunamazsa --.")
        case .phone: String(localized: "Eşleşmiş telefonun pil yüzdesi.")
        case .ai: String(localized: "AI limitleri; stil ve seçilen hesap Menü Çubuğu sekmesinde. En az bir sağlayıcı bağlıysa görünür.")
        }
    }
}
