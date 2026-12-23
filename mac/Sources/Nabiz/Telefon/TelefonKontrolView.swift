// Telefon sekmesi: telefon kontrolu karosu (docs/protokol.md bolum 21): Kilitle, Uyandir, zil modu.
import SwiftUI
import NabizCore

struct TelefonKontrolTile: View {
    var phone: PhoneModel

    var body: some View {
        let st = phone.telState
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.sm) {
                TileTitle(text: String(localized: "Telefon kontrolü"))
                Spacer(minLength: Space.sm)
                Label(durumMetni(st), systemImage: st?.kilitli == true ? "lock.fill" : "lock.open")
                    .font(.system(size: 13))
                    .foregroundStyle(st?.kilitli == true ? Palette.textSecondary : Palette.warning)
            }
            HStack(spacing: Space.sm) {
                MiniPill(title: String(localized: "Kilitle"), symbol: "lock", enabled: st?.kilitli != true) { phone.telefonKomutu(.kilitle) }
                MiniPill(title: String(localized: "Uyandır"), symbol: "sun.max", enabled: st?.ekranAcik != true) { phone.telefonKomutu(.uyandir) }
                Spacer(minLength: 0)
            }
            SlidingPillPicker(options: TelZilModu.allCases, selection: st?.zilModu ?? .sesli, title: \.baslik,
                              fontSize: 13, horizontalPadding: 0, verticalPadding: 5, glass: false) { phone.telefonKomutu($0.eylem) }
            if let not = sonucNotu { Text(not).font(.system(size: 13)).foregroundStyle(Palette.warning).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(.vertical, 14).padding(.horizontal, Space.lg)
        .glassTile()
    }

    private func durumMetni(_ st: TelState?) -> String {
        guard let st else { return Format.missing }
        if st.kilitli { return String(localized: "Kilitli") }
        return st.ekranAcik ? String(localized: "Açık") : String(localized: "Ekran kapalı")
    }

    private var sonucNotu: String? {
        guard let r = phone.telSonuc else { return nil }
        switch r.sonuc {
        case .tamam: return nil
        case .izin_yok: return TelKontrol.izinYokNotu
        case .kapali: return String(localized: "Telefonda bu komut kapalı.")
        case .hata: return String(localized: "Telefon komutu uygulayamadı.")
        }
    }
}
