// Telefon penceresi: Dosyalar (19.1) ve Mesajlar (19.3) sekmeleri. Veri DosyaModel / SmsModel'den gelir, yalniz bellektedir.
import SwiftUI
import AppKit
import NabizCore

// MARK: Dosyalar

struct DosyalarPane: View {
    let phone: PhoneModel
    private var model = DosyaModel.shared

    init(phone: PhoneModel) { self.phone = phone }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            PaneTitle(text: String(localized: "Dosyalar")) {
                HStack(spacing: 8) {
                    MiniPill(title: String(localized: "Yenile"), symbol: "arrow.clockwise", enabled: phone.isConnected && !model.izinYok) { model.yenile() }
                    MiniPill(title: model.secili.isEmpty ? String(localized: "İndir") : String(localized: "İndir (\(model.secili.count))"), symbol: "arrow.down.circle",
                             enabled: phone.isConnected && !model.secili.isEmpty) { model.indir() }
                }
            }
            if !phone.isConnected {
                PhoneNote(text: String(localized: "Telefon bağlı değil."))
            } else if model.izinYok {
                PhoneNote(text: String(localized: "Dosyalara göz atmak için telefonda Ayarlar > Mac ile paylaş > Dosyalar'ı aç."))
            } else {
                yolCubugu
                liste
            }
            if let b = model.bilgi {
                Text(b).font(.system(size: 13)).foregroundStyle(Palette.textSecondary)
            }
        }
        .onAppear { model.baslat() }
        .onChange(of: phone.isConnected) { _, on in if on { model.baslat() } }
    }

    private var yolCubugu: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                if !model.yol.isEmpty {
                    Button { model.yukari() } label: { Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold)) }
                        .buttonStyle(PressableStyle()).help("Üst klasör").accessibilityLabel("Üst klasör")
                }
                Button("Telefon") { model.ac("") }.buttonStyle(PressableStyle()).font(.system(size: 13, weight: .medium))
                ForEach(Array(DosyaYolu.kirinti(model.yol).enumerated()), id: \.offset) { _, p in
                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.textSecondary)
                    Button(p.ad) { model.ac(p.yol) }.buttonStyle(PressableStyle()).font(.system(size: 13, weight: .medium)).lineLimit(1)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
        }
        .fillBox(radius: Radius.row)
    }

    @ViewBuilder
    private var liste: some View {
        if model.ogeler.isEmpty {
            PhoneNote(text: model.yukleniyor ? String(localized: "Yükleniyor…") : String(localized: "Bu klasör boş."))
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(model.ogeler.enumerated()), id: \.element.ad) { i, o in
                        if i > 0 { Divider().padding(.leading, 80) }   // metin baslangici: 12 + 20 + 10 + 28 + 10
                        satir(o)
                    }
                }
                .fillBox(radius: Radius.card)
            }
        }
    }

    private func satir(_ o: DosyaOge) -> some View {
        let secili = model.secili.contains(o.ad)
        return HStack(spacing: 10) {
            Image(systemName: secili ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 14)).foregroundStyle(secili ? Palette.accent : Palette.textSecondary).frame(width: 20)
            simge(o)
            Text(o.ad).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 8)
            if let b = o.boyut, !o.klasor {
                Text(ByteCountFormatter.string(fromByteCount: b, countStyle: .file)).font(.system(size: 13)).foregroundStyle(Palette.textSecondary).monospacedDigit()
            }
            Text(Date(timeIntervalSince1970: TimeInterval(o.degisme)), format: .dateTime.day().month().year(.twoDigits))
                .font(.system(size: 13)).foregroundStyle(Palette.textSecondary).monospacedDigit().frame(width: 70, alignment: .trailing)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { if o.klasor { model.ac(DosyaYolu.birlestir(model.yol, o.ad)) } }
        .onTapGesture { if secili { model.secili.remove(o.ad) } else { model.secili.insert(o.ad) } }
        .onAppear { model.kucukIste(o) }
        .accessibilityLabel(o.klasor ? String(localized: "\(o.ad), klasör") : o.ad)
    }

    @ViewBuilder
    private func simge(_ o: DosyaOge) -> some View {
        if let img = model.kucuk(o) {
            Image(nsImage: img).resizable().scaledToFill().frame(width: 28, height: 28)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        } else {
            Image(systemName: o.klasor ? "folder.fill" : tur(o)).font(.system(size: 16))
                .foregroundStyle(o.klasor ? Palette.accent : Palette.textSecondary).frame(width: 28, height: 28)
        }
    }

    private func tur(_ o: DosyaOge) -> String {
        guard let t = o.tur else { return "doc" }
        if t.hasPrefix("image/") { return "photo" }
        if t.hasPrefix("video/") { return "film" }
        if t.hasPrefix("audio/") { return "music.note" }
        return "doc"
    }
}

// MARK: Mesajlar

struct MesajlarPane: View {
    let phone: PhoneModel
    private var model = SmsModel.shared
    @State private var yeni = false
    @State private var taslak = ""

    init(phone: PhoneModel) { self.phone = phone }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            PaneTitle(text: String(localized: "Mesajlar")) {
                HStack(spacing: 8) {
                    MiniPill(title: String(localized: "Yeni"), symbol: "square.and.pencil", enabled: phone.isConnected && !model.izinYok) {
                        yeni = true; model.seciliKid = nil; taslak = ""
                    }
                    MiniPill(title: String(localized: "Yenile"), symbol: "arrow.clockwise", enabled: phone.isConnected && !model.izinYok) { model.yenile() }
                }
            }
            if !phone.isConnected {
                PhoneNote(text: String(localized: "Telefon bağlı değil."))
            } else if model.izinYok {
                PhoneNote(text: String(localized: "Mesajları görmek için telefonda Ayarlar > Mac ile paylaş > SMS'i aç."))
            } else {
                HStack(spacing: 10) {
                    konusmaListesi.frame(width: 230)
                    sohbet.frame(maxWidth: .infinity)
                }
            }
        }
        .onAppear { model.baslat() }
        .onChange(of: phone.isConnected) { _, on in if on { model.baslat() } }
    }

    // Sol: konusmalar
    @ViewBuilder
    private var konusmaListesi: some View {
        if model.konusmalar.isEmpty {
            PhoneNote(text: model.yukleniyor ? String(localized: "Yükleniyor…") : String(localized: "Konuşma yok."))
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(model.konusmalar.enumerated()), id: \.element.kid) { i, k in
                        if i > 0 { Divider().padding(.leading, 52) }
                        konusmaSatiri(k)
                    }
                }
                .fillBox(radius: Radius.card)
            }
        }
    }

    private func konusmaSatiri(_ k: SmsKonusma) -> some View {
        let on = model.seciliKid == k.kid
        return Button { yeni = false; model.sec(k.kid) } label: {
            HStack(spacing: 10) {
                ContactAvatar(record: phone.contact(for: k.numara), name: k.baslik, size: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(k.baslik).font(.system(size: 13, weight: k.okunmamis > 0 ? .bold : .medium)).lineLimit(1)
                    Text(k.son).font(.system(size: 13)).foregroundStyle(Palette.textSecondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 3) {
                    PhoneFormat.when(Int(k.zaman)).font(.system(size: 13)).foregroundStyle(Palette.textSecondary).monospacedDigit()
                    if k.okunmamis > 0 {
                        Text("\(k.okunmamis)").font(.system(size: 13, weight: .bold)).foregroundStyle(Palette.onAccent)
                            .padding(.horizontal, 6).padding(.vertical, 1).frame(minWidth: 20)
                            .background(Palette.accent, in: Capsule())
                    }
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .frame(minHeight: 44)
            .background(on ? Palette.selection : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
    }

    // Sag: balonlar + yazma alani
    @ViewBuilder
    private var sohbet: some View {
        if yeni {
            VStack(spacing: 8) {
                TextField("Numara (+90…)", text: Binding(get: { model.yeniNumara }, set: { model.yeniNumara = $0 }))
                    .textFieldStyle(.plain).font(.system(size: 13))
                    .padding(.horizontal, 12).padding(.vertical, 7).glassCapsule()
                Spacer()
                yazma(numara: model.yeniNumara, kid: nil)
            }
        } else if let kid = model.seciliKid, let k = model.konusmalar.first(where: { $0.kid == kid }) {
            VStack(spacing: 8) {
                HStack {
                    Text(k.baslik).font(.system(size: 13, weight: .semibold))
                    if k.kisiAdi != nil { Text(k.numara).font(.system(size: 13)).foregroundStyle(Palette.textSecondary) }
                    Spacer()
                }
                balonlar(kid)
                yazma(numara: k.numara, kid: kid)
            }
        } else {
            PhoneNote(text: String(localized: "Bir konuşma seç."))
        }
    }

    private func balonlar(_ kid: String) -> some View {
        let liste = Array((model.mesajlar[kid] ?? []).reversed())   // eskiden yeniye
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 6) {
                    if model.mesajSon[kid] != true, !liste.isEmpty {
                        MiniPill(title: String(localized: "Daha eski"), symbol: "chevron.up") { model.eskiMesajlar(kid) }
                    }
                    ForEach(liste) { m in balon(m).id(m.mid) }
                    Color.clear.frame(height: 1).id("son")
                }
                .padding(.vertical, 6)
            }
            .onChange(of: liste.last?.mid) { _, _ in proxy.scrollTo("son", anchor: .bottom) }
            .onAppear { proxy.scrollTo("son", anchor: .bottom) }
        }
        .frame(maxHeight: .infinity)
        .fillBox(radius: Radius.card)
    }

    private func balon(_ m: SmsMesaj) -> some View {
        HStack {
            if !m.gelen { Spacer(minLength: 40) }
            VStack(alignment: m.gelen ? .leading : .trailing, spacing: 2) {
                Text(m.metin).font(.system(size: 13)).textSelection(.enabled)
                    .foregroundStyle(m.gelen ? Palette.text : Palette.onAccent)
                    .padding(.horizontal, 11).padding(.vertical, 7)
                    .background(m.gelen ? Palette.selection : Palette.accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                HStack(spacing: 4) {
                    PhoneFormat.when(Int(m.zaman))
                    if let d = m.durum, !m.gelen { Text(durumMetni(d)) }
                }
                .font(.system(size: 13)).foregroundStyle(m.durum == .basarisiz ? Palette.critical : Palette.textSecondary)
            }
            if m.gelen { Spacer(minLength: 40) }
        }
        .padding(.horizontal, 8)
    }

    private func durumMetni(_ d: SmsDurum) -> String {
        switch d {
        case .gonderildi: String(localized: "· Gönderildi")
        case .basarisiz: String(localized: "· Gönderilemedi")
        case .bekliyor: String(localized: "· Gönderiliyor…")
        }
    }

    private func yazma(numara: String, kid: String?) -> some View {
        let uygun = SmsSinir.gonderilebilir(taslak) && !numara.trimmingCharacters(in: .whitespaces).isEmpty
        return VStack(alignment: .trailing, spacing: 2) {
            HStack(alignment: .bottom, spacing: 8) {
                TextEditor(text: $taslak)
                    .font(.system(size: 13)).scrollContentBackground(.hidden)
                    .frame(minHeight: 32, maxHeight: 84)
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    .fillBox(radius: Radius.row)
                    .onKeyPress(keys: [.return]) { press in
                        if press.modifiers.contains(.shift) { return .ignored }   // Shift+Enter: yeni satir
                        gonder(numara: numara, kid: kid)
                        return .handled
                    }
                MiniPill(title: String(localized: "Gönder"), symbol: "paperplane.fill", enabled: uygun && phone.isConnected) { gonder(numara: numara, kid: kid) }
            }
            if taslak.count > SmsSinir.enFazlaMetin - 200 {
                Text("\(taslak.count)/\(SmsSinir.enFazlaMetin)").font(.system(size: 13)).monospacedDigit()
                    .foregroundStyle(taslak.count > SmsSinir.enFazlaMetin ? Palette.critical : Palette.textSecondary)
            }
        }
    }

    private func gonder(numara: String, kid: String?) {
        let n = numara.trimmingCharacters(in: .whitespaces)
        guard SmsSinir.gonderilebilir(taslak), !n.isEmpty else { return }
        if model.gonder(numara: n, kid: kid, metin: taslak) { taslak = ""; if kid == nil { yeni = false } }
    }
}
