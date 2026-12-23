// Panel > Aktar: tarayici baglantisi (QR + adres, "Cihaz ekle" sayfasinda), izin satirlari ve etkinlik satiri.
import SwiftUI
import AppKit
import UniformTypeIdentifiers
import NabizCore

/// "Cihaz ekle" sayfasi: Tarayicidan baglan dugmesi ya da acik oturumun QR karosu.
struct BrowserConnectView: View {
    var model = BrowserModel.shared
    /// QR'da yerel ag (ayni Wi-Fi) adresi mi gosterilsin; varsayilan bulut oda.
    @State private var localShown = false

    var body: some View {
        Group {
            if model.active { sessionTile } else { connectTile }
        }
        .animation(Motion.spring, value: model.linkURL)
        .animation(Motion.spring, value: model.cloudURL)
    }

    private var connectTile: some View {
        Button { model.startSession() } label: {
            HStack(spacing: 10) {
                Image(systemName: "qrcode").font(.system(size: 20)).frame(width: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Tarayıcıdan bağlan").font(.system(size: 13, weight: .semibold))
                    Text("Uygulaması olmayan iPhone, Windows, Linux; başka ağda da").font(.system(size: 13)).foregroundStyle(Palette.textSecondary)
                }
                Spacer(minLength: 4)
                if model.starting { ProgressView().controlSize(.small) }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .glassTile()
    }

    private var sessionTile: some View {
        let local = (localShown || model.cloudURL == nil) && model.linkURL != nil
        let url = (local ? model.linkURL : model.cloudURL) ?? ""
        return VStack(spacing: 10) {
            if model.cloudURL != nil, model.linkURL != nil {
                HStack(spacing: 6) {
                    Button { localShown = false } label: { BrowserChip(text: String(localized: "İnternet üzerinden"), strong: !local) }
                    Button { localShown = true } label: { BrowserChip(text: String(localized: "Aynı Wi-Fi'da"), strong: local) }
                }
                .buttonStyle(PressableStyle())
            }
            if let img = BrowserModel.qrImage(url) {
                Image(nsImage: img).interpolation(.none).resizable().scaledToFit()
                    .frame(width: 150, height: 150).padding(10)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: Radius.row, style: .continuous))
            }
            if local {
                Label("Yalnız güvendiğin ağda: bu ağdaki biri sayfayı değiştirebilir.", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.warning)
                    .multilineTextAlignment(.center)
            }
            Text(local ? String(localized: "Telefon bu Mac ile aynı Wi-Fi'da olmalı. Kodu kamerayla okut ya da adresi tarayıcıya yaz.")
                       : String(localized: "Kodu telefonun kamerasıyla okut. Telefon mobil veride ya da başka bir ağda olsa da çalışır; dosyalar uçtan uca şifreli gider."))
                .font(.system(size: 13)).foregroundStyle(Palette.textSecondary).multilineTextAlignment(.center)
            if !local {
                HStack(spacing: 6) {
                    Circle().fill(model.cloudOnline ? Palette.charging : Palette.warning).frame(width: 7, height: 7)
                    Text(model.cloudOnline ? String(localized: "Bulut oda açık") : String(localized: "Bulut odaya bağlanılıyor…")).font(.system(size: 13)).foregroundStyle(Palette.textSecondary)
                }
            }
            Text(url).font(.system(size: 13, design: .monospaced)).foregroundStyle(Palette.textSecondary)
                .textSelection(.enabled).multilineTextAlignment(.center).lineLimit(3)
            HStack(spacing: 8) {
                Button { model.copyLink(url) } label: { BrowserChip(text: String(localized: "Adresi kopyala"), strong: false) }
                Button { model.stopSession() } label: { BrowserChip(text: String(localized: "Bağlantıyı kes"), strong: false) }
            }
            .buttonStyle(PressableStyle())
            Text("Oturum 15 dk işlem yapılmazsa kapanır.").font(.system(size: 13)).foregroundStyle(Palette.textTertiary)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 14).padding(.horizontal, 12)
        .glassTile()
    }
}

/// Izin bekleyen tarayicilar; hangi sayfada olunursa olsun Aktar sekmesinin ustunde gorunur.
struct BrowserPermitRows: View {
    var model = BrowserModel.shared

    var body: some View {
        if model.enabled {
            ForEach(model.clients.filter { $0.state == .pending }) { c in row(c) }
        }
    }

    private func row(_ c: BrowserClientInfo) -> some View {
        HStack(spacing: 10) {
            Image(systemName: c.glyph).font(.system(size: 18)).frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text("Bu tarayıcıya izin ver?").font(.system(size: 13, weight: .medium)).lineLimit(1)
                Text("\(c.name)\(c.host.map { " · \($0)" } ?? "")").font(.system(size: 13)).foregroundStyle(Palette.textSecondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            HStack(spacing: 6) {
                Button { model.respondClient(c.id, allow: false) } label: { BrowserChip(text: String(localized: "Reddet"), strong: false) }
                Button { model.respondClient(c.id, allow: true) } label: { BrowserChip(text: String(localized: "İzin ver"), strong: true) }
            }
            .buttonStyle(PressableStyle())
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .glassTile()
    }
}

struct BrowserChip: View {
    let text: String
    let strong: Bool

    var body: some View {
        Text(text).font(.system(size: 13, weight: .semibold))
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(strong ? Palette.selection : Color.clear, in: Capsule())
            .glassCapsule(interactive: true)
    }
}

struct BrowserActivityRow: View {
    let activity: BrowserActivity
    let model: BrowserModel

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: activity.yon == .giden ? "arrow.up.doc" : "arrow.down.doc")
                .font(.system(size: 17)).foregroundStyle(Palette.textSecondary).frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 3) {
                Text(activity.baslik).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
                Text(subtitle).font(.system(size: 13)).foregroundStyle(subtitleColor).lineLimit(1).monospacedDigit()
                if activity.durum == .suruyor { bar }
            }
            Spacer(minLength: 4)
            trailing
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .contentShape(Rectangle())
        .onTapGesture { if activity.durum == .bitti, activity.yon == .gelen { model.reveal(activity) } }
    }

    private var subtitle: String {
        let size = Format.bytes(UInt64(max(0, activity.toplam)))
        switch activity.durum {
        case .onayBekliyor: return String(localized: "\(activity.cihaz) göndermek istiyor · \(size)")
        case .yanitBekleniyor, .baglaniyor: return String(localized: "\(activity.cihaz) tarayıcıda indirmeyi bekliyor · \(size)")
        case .suruyor:
            let rate = activity.hiz > 0 ? " · \(AktarFormat.speed(activity.hiz))" : ""
            return "\(Format.bytes(UInt64(max(0, activity.bayt)))) / \(size)\(rate)"
        case .kesildi: return String(localized: "Bağlantı koptu")
        case .bitti: return activity.yon == .gelen ? String(localized: "Bitti · \(size) · Finder'da göster") : String(localized: "Tarayıcıya indirildi · \(size)")
        case .hata(let m): return m
        }
    }

    private var subtitleColor: Color {
        if case .hata = activity.durum { return Palette.critical }
        return .secondary
    }

    private var bar: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.track)
                Capsule().fill(Palette.accent).frame(width: g.size.width * activity.oran)
                    .animation(Motion.ring, value: activity.oran)
            }
        }
        .frame(height: 4)
    }

    @ViewBuilder private var trailing: some View {
        switch activity.durum {
        case .onayBekliyor:
            HStack(spacing: 6) {
                Button { model.respondOffer(activity.id, accept: false) } label: { chip(String(localized: "Reddet"), strong: false) }
                Button { model.respondOffer(activity.id, accept: true) } label: { chip(String(localized: "Kabul et"), strong: true) }
            }
            .buttonStyle(PressableStyle())
        case .yanitBekleniyor, .baglaniyor, .suruyor, .kesildi:
            Button { model.cancel(activity.id) } label: {
                Image(systemName: "xmark.circle.fill").font(.system(size: 16)).foregroundStyle(Palette.textSecondary)
            }
            .buttonStyle(PressableStyle())
            .accessibilityLabel("İptal")
        case .bitti:
            Image(systemName: "checkmark.circle.fill").font(.system(size: 16)).foregroundStyle(Palette.charging)
        case .hata:
            Button { model.remove(activity.id) } label: {
                Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.textSecondary)
            }
            .buttonStyle(PressableStyle())
            .accessibilityLabel("Kaldır")
        }
    }

    private func chip(_ text: String, strong: Bool) -> some View {
        Text(text).font(.system(size: 13, weight: .semibold))
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(strong ? Palette.selection : Color.clear, in: Capsule())
            .glassCapsule(interactive: true)
    }
}
