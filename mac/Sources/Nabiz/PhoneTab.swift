// Panel > Telefon sekmesi: bos durum, SAS onayi, bagli telefon karolari (CPU yok).
import SwiftUI
import NabizCore

struct PhoneTab: View {
    var phone: PhoneModel

    var body: some View {
        VStack(spacing: 8) {
            BaglantiTeshisSatiri(phone: phone)   // bolum 24.4
            switch phone.link {
            case .bagli: PhoneStats(phone: phone)
            case .sasBekliyor: SASCard(phone: phone)
            case .dinliyor, .elSikisma: PhoneEmpty(phone: phone)
            }
        }
    }
}

private struct PhoneEmpty: View {
    var phone: PhoneModel

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "smartphone").font(.system(size: 28)).foregroundStyle(Palette.accent)
                .frame(width: 56, height: 56).background(Palette.accentSoft, in: Circle())
            Text("Telefon bağlı değil").font(NabizFont.headline)
            Text(phone.paired == nil
                 ? String(localized: "Telefonda Nabız'ı aç ve Mac'te gösterilen QR'ı okut.")
                 : String(localized: "Telefonda Nabız uygulamasını aç. İki cihazın aynı Wi-Fi ağında olması yeterli."))
                .font(.system(size: 13)).foregroundStyle(Palette.textSecondary).multilineTextAlignment(.center)
            if let p = phone.paired {
                Text("Eşleşmiş telefon: \(p.name)").font(.system(size: 13)).foregroundStyle(Palette.textSecondary)
            }
            // Ayrintili neden ve cozum ust satirda (BaglantiTeshisSatiri); burada yalniz son hata metni.
            if let e = phone.lastError, phone.listenError == nil {
                Label(e, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 13)).foregroundStyle(Palette.critical)
                    .multilineTextAlignment(.center)
            }
            if phone.paired == nil {
                Button { EslesPenceresi.show(.yeniTelefon) } label: { Label("Telefon bağla (QR)", systemImage: "qrcode") }
                    .buttonStyle(CapsuleButtonStyle(prominent: true, minHeight: 36))
                    .padding(.top, Space.xs)
            }
        }
        .frame(maxWidth: .infinity).padding(.vertical, 30).padding(.horizontal, 12)
        .glassTile()
    }

}

private struct SASCard: View {
    var phone: PhoneModel

    var body: some View {
        VStack(spacing: 12) {
            Text("Eşleşme kodu").font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.textSecondary)
            Text(phone.sas ?? "------")
                .font(NabizFont.code)
                .kerning(6)
                .foregroundStyle(Palette.text)
                .accessibilityLabel("Eşleşme kodu \((phone.sas ?? "").map(String.init).joined(separator: " "))")
                .textSelection(.enabled)
            Text("Telefondaki kodla aynıysa onayla.").font(.system(size: 13)).foregroundStyle(Palette.textSecondary)
            HStack(spacing: Space.sm) {
                Button { phone.confirmSAS(accepted: false) } label: { Text("Reddet").frame(maxWidth: .infinity) }
                    .buttonStyle(CapsuleButtonStyle(minHeight: 36, expand: true))
                Button { phone.confirmSAS(accepted: true) } label: { Text("Onayla").frame(maxWidth: .infinity) }
                    .buttonStyle(CapsuleButtonStyle(prominent: true, minHeight: 36, expand: true))
            }
        }
        .frame(maxWidth: .infinity).padding(.vertical, 24).padding(.horizontal, 12)
        .glassTile()
    }

}

private struct PhoneStats: View {
    @AppStorage(SettingsKey.konumOn) private var konumOn = false
    var phone: PhoneModel

    var body: some View {
        let s = phone.snapshot
        VStack(spacing: 8) {
            HStack {
                // Gecikme ve yerel / uzak bilgisi ustteki teshis satirinda (bolum 24.4).
                Text([phone.phoneName, phone.phoneModel].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 13)).foregroundStyle(Palette.textSecondary).lineLimit(1)
                Spacer()
                if let seen = phone.lastSeen {
                    Text("Son görülme: \(Text(seen, style: .time))").font(.system(size: 13)).foregroundStyle(Palette.textSecondary).monospacedDigit()
                }
            }
            .padding(.horizontal, 6)
            GlassGroup {
                VStack(spacing: 8) {
                    HStack(spacing: 8) { batteryTile(s); memTile(s) }
                    HStack(spacing: 8) { diskTile(s); netTile(s) }
                }
            }
            VStack(spacing: 6) {
                StatRow(label: String(localized: "Termal durum"), value: thermalText(s?.thermal), critical: s?.thermal == "critical")
                if let b = s?.battery, b.health != nil || b.cycles != nil {
                    StatRow(label: String(localized: "Pil sağlığı / döngü"), value: "\(Format.percent(b.health)) · \(b.cycles.map(String.init) ?? Format.missing)")
                }
            }
            .padding(.vertical, 14).padding(.horizontal, Space.lg)
            .glassTile()
            PhoneGunlukTiles(phone: phone)
            TelefonKontrolTile(phone: phone)
            KameraTaramaTile(phone: phone)
            if konumOn { TelefonNeredeTile(phone: phone) }
            PhoneExtras(phone: phone)
        }
    }

    private func batteryTile(_ s: Snapshot?) -> some View {
        let b = s?.battery
        var detail: [String] = []
        if let b, b.charging { detail.append(String(localized: "Şarj oluyor")) }
        if let t = b?.temp { detail.append(String(format: "%.1f°C", t)) }
        return RingTile(title: String(localized: "Pil"), fraction: b.map { Double($0.level) / 100 }, value: Format.percent(b?.level),
                        detail: detail.isEmpty ? nil : detail.joined(separator: " · "),
                        critical: b.map { $0.level <= 20 && !$0.charging } ?? false, bolt: b?.charging ?? false)
    }

    private func memTile(_ s: Snapshot?) -> some View {
        let frac = s?.mem.map { $0.total > 0 ? Double($0.used) / Double($0.total) : 0 }
        return RingTile(title: String(localized: "Bellek"), fraction: frac, value: Format.percent(fraction: frac),
                        detail: s?.mem.map { "\(Format.bytes($0.used)) / \(Format.bytes($0.total))" },
                        critical: s?.mem?.pressure == "critical",
                        warning: (frac ?? 0) >= Thresholds.warning)
    }

    private func diskTile(_ s: Snapshot?) -> some View {
        let frac = s?.disk.map { $0.total > 0 ? Double($0.used) / Double($0.total) : 0 }
        return RingTile(title: String(localized: "Depolama"), fraction: frac, value: Format.percent(fraction: frac),
                        detail: s?.disk.map { String(localized: "\(Format.bytes($0.total - $0.used, base: 1000)) boş") },
                        critical: (frac ?? 0) >= 0.9, warning: (frac ?? 0) >= Thresholds.warning)
    }

    private func netTile(_ s: Snapshot?) -> some View {
        VStack(spacing: Space.sm) {
            VStack(spacing: 4) {
                Text("↓ \(Format.speed(s?.net?.down))")
                Text("↑ \(Format.speed(s?.net?.up))")
            }
            .font(NabizFont.ringValue)
            .foregroundStyle(Palette.text)
            .lineLimit(1).minimumScaleFactor(0.7)
            .frame(height: 58)
            VStack(spacing: 2) {
                TileTitle(text: String(localized: "Ağ"))
                Text(" ").font(NabizFont.caption)
            }
        }
        .padding(.top, 14).padding(.horizontal, Space.md).padding(.bottom, Space.md)
        .frame(maxWidth: .infinity)
        .glassTile()
        .accessibilityElement(children: .combine)
    }

    private func thermalText(_ t: String?) -> String {
        switch t {
        case "normal": String(localized: "Normal")
        case "warn": String(localized: "Yüksek")
        case "critical": String(localized: "Kritik")
        default: Format.missing
        }
    }
}

// MARK: Bildirimler ve aramalar (yalniz ilgili telefon izni aciksa)

private struct PhoneExtras: View {
    var phone: PhoneModel

    var body: some View {
        let perm = phone.perm
        let notifs = PanelModule.phoneNotifs.isOn
        let calls = PanelModule.phoneCalls.isOn
        let showNotifs = notifs && perm.bildirimler
        let showCalls = calls && (perm.aramaGecmisi || perm.cagriYonetimi)
        if showNotifs { NotificationsTile(phone: phone) }
        if showCalls { CallsTile(phone: phone) }
        if (notifs || calls) && !perm.anyOn {
            Text("Bildirim ve aramalar için telefonda Ayarlar > Mac ile paylaş")
                .font(.system(size: 13)).foregroundStyle(Palette.textSecondary).multilineTextAlignment(.center)
                .frame(maxWidth: .infinity).padding(.horizontal, 6)
        }
    }
}

private struct NotificationsTile: View {
    var phone: PhoneModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TileTitle(text: String(localized: "Bildirimler"))
                Spacer()
                MiniPill(title: String(localized: "Tümü")) { PhoneWindow.show(.bildirimler) }
            }
            if phone.notifications.isEmpty {
                Text("Bildirim yok").font(.system(size: 13)).foregroundStyle(Palette.textSecondary)
            } else {
                ForEach(phone.notifications.prefix(3)) { n in NotificationLine(phone: phone, n: n) }
            }
        }
        .padding(.vertical, 14).padding(.horizontal, Space.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassTile()
    }
}

private struct NotificationLine: View {
    var phone: PhoneModel
    let n: PhoneNotification
    @State private var hover = false

    var body: some View {
        HStack(spacing: 8) {
            NotifIcon(phone: phone, paket: n.paket, size: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(PhoneFormat.notifTitle(n)).font(.system(size: 13, weight: .medium)).lineLimit(1)
                if let m = n.metin, !m.isEmpty {
                    Text(m).font(.system(size: 13)).foregroundStyle(Palette.textSecondary).lineLimit(1)
                }
            }
            Spacer(minLength: 6)
            if hover && n.kapatilabilir {
                Button { phone.dismiss(n.anahtar) } label: {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)).foregroundStyle(Palette.textSecondary)
                        .frame(width: 18, height: 18).background(Palette.fill, in: Circle()).contentShape(Circle())
                }
                .buttonStyle(PressableStyle()).accessibilityLabel("Kapat")
            } else {
                PhoneFormat.when(n.zaman).font(.system(size: 13)).foregroundStyle(Palette.textSecondary).monospacedDigit()
            }
        }
        .frame(minHeight: 22)
        .contentShape(Rectangle())
        .onHover { hover = $0 }
    }
}

private struct CallsTile: View {
    var phone: PhoneModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TileTitle(text: String(localized: "Aramalar"))
                Spacer()
                if phone.perm.cagriYonetimi {
                    MiniPill(title: String(localized: "Ara"), symbol: "phone") { PhoneWindow.show(.aramalar, keypad: true) }
                }
            }
            if !phone.perm.aramaGecmisi {
                Text("Arama geçmişi kapalı").font(.system(size: 13)).foregroundStyle(Palette.textSecondary)
            } else {
                let recent = Array((phone.callLog ?? []).sorted { $0.zaman > $1.zaman }.prefix(3))
                if recent.isEmpty {
                    Text(phone.callLog == nil ? String(localized: "Yükleniyor…") : String(localized: "Arama kaydı yok")).font(.system(size: 13)).foregroundStyle(Palette.textSecondary)
                } else {
                    ForEach(Array(recent.enumerated()), id: \.element.stableId) { _, e in CallLine(phone: phone, e: e) }
                }
            }
        }
        .padding(.vertical, 14).padding(.horizontal, Space.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassTile()
    }
}

private struct CallLine: View {
    var phone: PhoneModel
    let e: CallLogEntry

    var body: some View {
        let missed = e.yon == .cevapsiz
        Button { phone.dial(e.numara) } label: {
            HStack(spacing: 8) {
                Image(systemName: PhoneFormat.callSymbol(e.yon)).font(.system(size: 10))
                    .foregroundStyle(missed ? Palette.critical : Palette.textSecondary).frame(width: 20)
                Text(PhoneFormat.callName(e, phone)).font(.system(size: 13, weight: .medium)).lineLimit(1)
                    .foregroundStyle(missed ? Palette.critical : Palette.text)
                Spacer(minLength: 6)
                PhoneFormat.when(e.zaman).font(.system(size: 13)).foregroundStyle(Palette.textSecondary).monospacedDigit()
            }
            .frame(minHeight: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .disabled(!phone.perm.cagriYonetimi)
        .help(phone.perm.cagriYonetimi ? String(localized: "Geri ara") : "")
    }
}
