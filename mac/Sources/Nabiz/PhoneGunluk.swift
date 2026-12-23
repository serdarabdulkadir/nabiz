// Telefon sekmesi: "Telefonu bul" ve "Simdi caliyor" karolari (docs/protokol.md 18.4, 18.5).
import SwiftUI
import AppKit
import NabizCore

struct PhoneGunlukTiles: View {
    var phone: PhoneModel

    var body: some View {
        VStack(spacing: 8) {
            if let m = phone.media { NowPlayingTile(media: m, phone: phone) }
            findTile
        }
    }

    private var findTile: some View {
        HStack {
            Image(systemName: phone.finding ? "bell.and.waves.left.and.right.fill" : "bell.and.waves.left.and.right")
                .foregroundStyle(phone.finding ? Palette.warning : Palette.textSecondary)
            Text(phone.finding ? String(localized: "Telefon çalıyor") : String(localized: "Telefonu bul")).font(.system(size: 13, weight: .medium))
            Spacer()
            MiniPill(title: phone.finding ? String(localized: "Durdur") : String(localized: "Bul")) {
                if phone.finding { phone.stopFinding() } else { phone.findPhone() }
            }
        }
        .padding(.vertical, 14).padding(.horizontal, Space.lg)
        .glassTile()
    }
}

private struct NowPlayingTile: View {
    let media: MedyaDurum
    var phone: PhoneModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TileTitle(text: String(localized: "Şimdi çalıyor"))
            HStack(spacing: 10) {
                cover
                VStack(alignment: .leading, spacing: 2) {
                    Text(media.baslik ?? media.uygulama ?? Format.missing).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text([media.sanatci, media.uygulama].compactMap { $0 }.joined(separator: " · "))
                        .font(.system(size: 13)).foregroundStyle(Palette.textSecondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 6) {
                key("speaker.minus", String(localized: "Sesi azalt"), .sesEksi)
                key("backward.fill", String(localized: "Önceki"), .onceki)
                key(media.caliyor == true ? "pause.fill" : "play.fill", media.caliyor == true ? String(localized: "Duraklat") : String(localized: "Oynat"),
                    media.caliyor == true ? .duraklat : .oynat)
                key("forward.fill", String(localized: "Sonraki"), .sonraki)
                key("speaker.plus", String(localized: "Sesi artır"), .sesArti)
            }
        }
        .padding(.vertical, 14).padding(.horizontal, Space.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassTile()
    }

    @ViewBuilder
    private var cover: some View {
        if let d = media.kapakVerisi, let img = NSImage(data: d) {
            Image(nsImage: img).resizable().scaledToFill().frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        } else {
            Image(systemName: "music.note").font(.system(size: 18)).foregroundStyle(Palette.textSecondary)
                .frame(width: 44, height: 44).fillBox(radius: 8)
        }
    }

    private func key(_ symbol: String, _ label: String, _ k: MedyaKomut) -> some View {
        Button { phone.sendGunluk(.medyaKomut(k)) } label: {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold))
                .frame(maxWidth: .infinity).padding(.vertical, 7)
                .glassCapsule(interactive: true)
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel(label)
    }
}

/// Aktar sekmesi: link alani (18.2).
struct LinkGonderAlani: View {
    @State private var metin = ""

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "link").foregroundStyle(Palette.textSecondary)
            TextField("Linki telefonda aç", text: $metin).textFieldStyle(.plain).onSubmit(gonder)
            MiniPill(title: String(localized: "Aç"), action: gonder)
        }
        .padding(.vertical, 14).padding(.horizontal, Space.lg)
        .glassTile()
    }

    private func gonder() {
        if Gunluk.shared.linkGonder(metin) { metin = "" }
    }
}
