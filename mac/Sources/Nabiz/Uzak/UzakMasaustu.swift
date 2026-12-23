// Uzak masaustu izleyicisi (acil-uzak/izle.html'in yerel karsiligi): Windows'taki NabizUzak host'una role uzerinden baglanir.
// Saf kisim (kod, sifre, cerceve, tus eslemesi, ag) NabizCore/AcilUzak*.swift. Kod yalniz bellekte; diske / loga yazilmaz.
// Ses: UzakSes.swift (AVAudioEngine); kontrol tur 2 {"t":"ses"}, host mikrofonu tur 5 {"t":"mik"} (acil-uzak/PROTOKOL.md).
// Kare: arka planda JPEG cozulur, en son kare kazanir; cizilince host'a onay ("a"), atlanan kare icin de onay (izle.html ile ayni).
import SwiftUI
import AppKit
import os
import NabizCore

private struct CizilecekKare: @unchecked Sendable { let goruntu: CGImage? }

@MainActor
@Observable
final class UzakMasaustuModel {
    static let shared = UzakMasaustuModel()

    private(set) var durum: AcilUzakDurum = .bagliDegil
    /// Host'un bilgi metni (tur 3), ornegin "Uzak bilgisayar kapandi".
    private(set) var bilgi: String?
    private(set) var fps = 0
    private(set) var kareVar = false
    /// Uzak ekranin gercek boyutu (kare basligi).
    private(set) var uzakBoyut: CGSize?
    var cmdCtrl = true
    /// Sesli konusma acik (gelen ses caliyor).
    private(set) var sesAcik = false
    private(set) var mikAcik = false
    /// Mikrofon kullanilabilir mi (izin / aygit); degilse yalniz dinlenir.
    private(set) var mikVar = false
    /// Host mikrofonu: nil = bilinmiyor (henuz tur 5 gelmedi ya da eski host).
    private(set) var karsiMik: String?
    /// Ses uyarisi (izin yok, aygit acilamadi); durum cubugunda.
    private(set) var sesUyari: String?

    @ObservationIgnored private let ses: UzakSes
    /// Mikrofon dokunma bloğundan erisilen gecerli istemci.
    @ObservationIgnored private let sesHedef: OSAllocatedUnfairLock<AcilUzakIstemci?>
    @ObservationIgnored private var istemci: AcilUzakIstemci?
    @ObservationIgnored weak var ekran: UzakEkranView?
    @ObservationIgnored private var cozuluyor = false
    @ObservationIgnored private var bekleyen: Data?
    @ObservationIgnored private var kareSay = 0
    @ObservationIgnored private var fpsZaman: Timer?

    init() {
        let h = OSAllocatedUnfairLock<AcilUzakIstemci?>(initialState: nil)
        sesHedef = h
        ses = UzakSes { pcm in h.withLock { $0 }?.gonderSes(pcm) }
    }

    var oturumVar: Bool { istemci != nil }
    /// Girdi yalniz host varken gider (izle.html `aktif`).
    var aktif: Bool { durum == .bagli }

    /// Kod hataliysa hata metni doner.
    func baglan(_ metin: String) -> String? {
        let kod: AcilUzakKod
        do { kod = try AcilUzakKod(metin) } catch AcilUzakKodHata.anahtar { return String(localized: "Kod hatalı (anahtar)") } catch { return String(localized: "Kod hatalı") }
        istemci?.durdur()
        sifirla()
        let i = AcilUzakIstemci(kod: kod)
        // Zayif yakalama: istemci -> kapanis -> istemci dongusu olmasin.
        i.onDurum = { [weak i] d in
            guard let i else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { UzakMasaustuModel.shared.durumGeldi(d, i) } }
        }
        i.onBilgi = { [weak i] s in
            guard let i else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { UzakMasaustuModel.shared.bilgiGeldi(s, i) } }
        }
        i.onKare = { [weak i] w, h, jpeg in
            guard let i else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { UzakMasaustuModel.shared.kareGeldi(w, h, jpeg, i) } }
        }
        let ses = self.ses
        i.onSes = { pcm in ses.cal(pcm) }
        i.onMik = { [weak i] acik, hata in
            guard let i else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { UzakMasaustuModel.shared.mikGeldi(acik, hata, i) } }
        }
        istemci = i
        sesHedef.withLock { $0 = i }
        durum = .baglaniyor
        fpsZaman = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            MainActor.assumeIsolated {
                let m = UzakMasaustuModel.shared
                if m.fps != m.kareSay { m.fps = m.kareSay }
                m.kareSay = 0
            }
        }
        i.baslat()
        return nil
    }

    /// Host'a "kes" yollar ve oturumu kapatir.
    func kes() {
        guard let i = istemci else { return }
        sesKapat()
        i.kes()
        istemci = nil
        sesHedef.withLock { $0 = nil }
        fpsZaman?.invalidate(); fpsZaman = nil
        durum = .kesildi
    }

    /// Pencere kapanirken: kes + giris ekranina don.
    func kapat() {
        kes()
        sifirla()
        durum = .bagliDegil
    }

    func gonder(_ g: AcilUzakGirdi) {
        guard aktif else { return }
        istemci?.gonder(g)
    }

    // MARK: Ses

    func sesDegistir() {
        if sesAcik { sesKapat(); return }
        guard aktif else { sesUyari = String(localized: "Sesli konuşma için önce bağlan"); return }
        Task { @MainActor in
            let izin = await UzakSes.izinIste()
            self.sesAc(mikrofonIzni: izin)
        }
    }

    private func sesAc(mikrofonIzni: Bool) {
        guard aktif, !sesAcik, let i = istemci else { return }
        sesUyari = nil
        switch ses.baslat(mikrofonIzni: mikrofonIzni) {
        case .hata:
            sesUyari = String(localized: "Ses aygıtı açılamadı")
            return
        case .mikIzniYok:
            sesUyari = String(localized: "Mikrofon izni yok (Sistem Ayarları > Gizlilik ve Güvenlik > Mikrofon); yalnız dinleniyor")
            mikVar = false
        case .mikAcilamadi:
            sesUyari = String(localized: "Mikrofon açılamadı; yalnız dinleniyor")
            mikVar = false
        case .tamam:
            mikVar = true
        }
        mikAcik = mikVar
        ses.mikrofon(mikAcik)
        sesAcik = true
        i.sesDurumu(acik: true, mik: mikAcik)
    }

    func mikDegistir() {
        guard sesAcik, mikVar else { return }
        mikAcik.toggle()
        ses.mikrofon(mikAcik)
        istemci?.sesDurumu(acik: true, mik: mikAcik)
    }

    func sesKapat() {
        guard sesAcik else { return }
        ses.durdur()
        sesAcik = false; mikAcik = false
        istemci?.sesDurumu(acik: false, mik: false)
    }

    private func mikGeldi(_ acik: Bool, _ hata: String?, _ i: AcilUzakIstemci) {
        guard i === istemci else { return }
        karsiMik = acik ? String(localized: "açık") : (hata != nil ? String(localized: "açılamadı") : String(localized: "kapalı"))
    }

    private func sifirla() {
        karsiMik = nil; sesUyari = nil
        bilgi = nil; fps = 0; kareSay = 0; kareVar = false; uzakBoyut = nil
        cozuluyor = false; bekleyen = nil
        ekran?.goster(nil)
    }

    private func durumGeldi(_ d: AcilUzakDurum, _ i: AcilUzakIstemci) {
        guard i === istemci else { return }
        if d == .bagli { bilgi = nil }
        if d == .hostYok || d == .koptu { karsiMik = nil }
        durum = d
    }

    private func bilgiGeldi(_ s: String, _ i: AcilUzakIstemci) {
        guard i === istemci else { return }
        bilgi = s
    }

    private func kareGeldi(_ w: Int, _ h: Int, _ jpeg: Data, _ i: AcilUzakIstemci) {
        guard i === istemci else { return }
        if durum != .bagli { durum = .bagli }
        let b = CGSize(width: w, height: h)
        if uzakBoyut != b { uzakBoyut = b }
        if cozuluyor {
            if bekleyen != nil { i.gonder(.onay) } // atlanan kare
            bekleyen = jpeg
            return
        }
        ciz(jpeg, i)
    }

    private func ciz(_ jpeg: Data, _ i: AcilUzakIstemci) {
        cozuluyor = true
        DispatchQueue.global(qos: .userInteractive).async {
            let k = CizilecekKare(goruntu: AcilUzakKare.coz(jpeg))
            DispatchQueue.main.async {
                MainActor.assumeIsolated { UzakMasaustuModel.shared.cizildi(k, i) }
            }
        }
    }

    private func cizildi(_ k: CizilecekKare, _ i: AcilUzakIstemci) {
        guard i === istemci else { return }
        if let g = k.goruntu {
            ekran?.goster(g)
            kareSay += 1
            if !kareVar { kareVar = true }
        }
        i.gonder(.onay)
        cozuluyor = false
        if let b = bekleyen { bekleyen = nil; ciz(b, i) }
    }
}

// MARK: Pencere

/// Cmd+W uygulama menusu olmasa da pencereyi kapatir (uzaga gitmez).
private final class UzakPencereNS: NSWindow {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if super.performKeyEquivalent(with: event) { return true }
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           event.charactersIgnoringModifiers?.lowercased() == "w" {
            performClose(nil)
            return true
        }
        return false
    }
}

@MainActor
final class UzakMasaustuPencere {
    static let shared = UzakMasaustuPencere()
    private var pencere: NSWindow?

    private var kapanisGozlemi: NSObjectProtocol?
    private var tamEkranGozlemi: NSObjectProtocol?
    static let normalDavranis: NSWindow.CollectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]

    func goster() {
        if let w = pencere { w.makeKeyAndOrderFront(nil); NSApp.activate(); return }
        let w = UzakPencereNS(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 700),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        w.title = String(localized: "Uzak masaüstü")
        w.isReleasedWhenClosed = false
        // Onceki tam ekran / boyut geri yuklenmesin: her acilista yeni pencere, normal boyutta.
        w.isRestorable = false
        // Menu cubugu uygulamasi: pencere kullanicinin su anki Space'inde acilsin (on uygulama tam ekranda olsa da).
        w.collectionBehavior = UzakMasaustuPencere.normalDavranis
        w.contentMinSize = NSSize(width: 560, height: 360)
        let host = NSHostingView(rootView: UzakMasaustuView(model: UzakMasaustuModel.shared).preferredColorScheme(.dark))
        // Icerik pencere boyutuna hic karismaz (baglaninca cubuk/ekran en kucuk boyutu pencereyi uzatiyordu);
        // en kucuk boyut contentMinSize ile sabit.
        host.sizingOptions = []
        w.contentView = host
        if let s = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame {
            let boy = NSSize(width: min(1100, s.width * 0.9), height: min(700, s.height * 0.9))
            let cer = w.frameRect(forContentRect: NSRect(origin: .zero, size: boy))
            w.setFrame(NSRect(x: s.midX - cer.width / 2, y: s.midY - cer.height / 2, width: cer.width, height: cer.height), display: false)
        } else {
            w.center()
        }
        // Tam ekrandan cikinca yeniden "aktif Space'e gel" davranisi.
        tamEkranGozlemi = NotificationCenter.default.addObserver(forName: NSWindow.didExitFullScreenNotification, object: w, queue: .main) { _ in
            MainActor.assumeIsolated { UzakMasaustuPencere.shared.pencere?.collectionBehavior = UzakMasaustuPencere.normalDavranis }
        }
        kapanisGozlemi = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { _ in
            MainActor.assumeIsolated {
                UzakMasaustuModel.shared.kapat()
                UzakMasaustuPencere.shared.birak()
            }
        }
        pencere = w
        w.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    private func birak() {
        for g in [kapanisGozlemi, tamEkranGozlemi].compactMap({ $0 }) { NotificationCenter.default.removeObserver(g) }
        kapanisGozlemi = nil; tamEkranGozlemi = nil
        pencere = nil
    }

    /// Tam ekran yalniz istenince: o an birincil tam ekran davranisina gecilir.
    func tamEkran() {
        guard let w = pencere else { return }
        if !w.styleMask.contains(.fullScreen) { w.collectionBehavior = [.fullScreenPrimary] }
        w.toggleFullScreen(nil)
    }
    func kapat() { pencere?.performClose(nil) }
}

// MARK: Gorunum

struct UzakMasaustuView: View {
    @Bindable var model: UzakMasaustuModel
    @State private var kod = ""
    @State private var hata: String?
    @State private var metin = ""

    var body: some View {
        Group {
            if model.oturumVar || model.durum == .kesildi {
                VStack(spacing: 0) {
                    ustCubuk
                    ZStack {
                        UzakEkranTemsil(model: model)
                            .accessibilityLabel("Uzak ekran")
                            .accessibilityHint(String(localized: "Tıklayınca klavye ve fare uzak bilgisayara gider"))
                        if !model.kareVar { bekleme }
                    }
                }
            } else {
                kodGirisi
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
    }

    // MARK: Kod girisi

    private var kodGirisi: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            Text("Uzak masaüstü").font(NabizFont.title).foregroundStyle(Palette.text)
            Text("Windows'taki NabizUzak penceresinin verdiği bağlantı kodunu yapıştır. Kod yalnız bu oturumda bellekte tutulur.")
                .font(NabizFont.body).foregroundStyle(Palette.textSecondary).fixedSize(horizontal: false, vertical: true)
            TextField("Bağlantı kodu", text: $kod)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 13, design: .monospaced))
                .autocorrectionDisabled()
                .onSubmit(baglan)
                .accessibilityLabel("Bağlantı kodu")
            if let hata {
                Label(hata, systemImage: "exclamationmark.triangle.fill")
                    .font(NabizFont.caption).foregroundStyle(Palette.critical)
            }
            HStack(spacing: Space.sm) {
                Button { if let s = NSPasteboard.general.string(forType: .string) { kod = s.trimmingCharacters(in: .whitespacesAndNewlines); hata = nil } } label: {
                    Label("Panodan yapıştır", systemImage: "doc.on.clipboard")
                }
                .buttonStyle(CapsuleButtonStyle(minHeight: 36))
                Spacer(minLength: 0)
                Button("Bağlan", action: baglan)
                    .buttonStyle(CapsuleButtonStyle(prominent: true, minHeight: 36))
                    .disabled(kod.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(Space.xxl)
        .frame(width: 480)
        .glassTile()
        .padding(Space.xxl)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        .background(Palette.background)
    }

    private func baglan() {
        hata = model.baglan(kod)
        if hata == nil { kod = "" } // kod istemcide bellekte kalir; alanda tutulmaz
    }

    // MARK: Ust cubuk

    /// Genis pencerede tek satir; dar pencerede iki satir.
    private var ustCubuk: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Space.sm) { durumBolumu; Spacer(minLength: Space.sm); sesBolumu; girdiBolumu; sagBolum }
            VStack(spacing: 6) {
                HStack(spacing: Space.sm) { durumBolumu; Spacer(minLength: Space.sm); sagBolum }
                HStack(spacing: Space.sm) { sesBolumu; Spacer(minLength: Space.sm); girdiBolumu }
            }
        }
        .padding(.horizontal, Space.md).padding(.vertical, 6)
        .modifier(UzakCubukZemin())
    }

    private var durumBolumu: some View {
        HStack(spacing: Space.sm) {
            Circle().fill(durumRengi).frame(width: 8, height: 8).accessibilityHidden(true)
            Text(durumMetni).font(NabizFont.caption).foregroundStyle(Palette.text).lineLimit(1).truncationMode(.tail)
            if let u = model.sesUyari {
                Label(u, systemImage: "exclamationmark.triangle.fill").font(NabizFont.caption).foregroundStyle(Palette.warning)
                    .lineLimit(1).truncationMode(.tail).help(u)
            }
        }
        .layoutPriority(1)
    }

    @ViewBuilder
    private var sesBolumu: some View {
        if model.durum != .kesildi {
            Button { model.sesDegistir() } label: {
                Label(model.sesAcik ? String(localized: "Sesli konuşmayı bitir") : String(localized: "Sesli konuşma"), systemImage: model.sesAcik ? "phone.down.fill" : "phone.fill")
            }
            .buttonStyle(CapsuleButtonStyle(prominent: model.sesAcik, minHeight: 28))
            .disabled(!model.aktif && !model.sesAcik)
            .help("Karşı tarafla sesli konuş (kulaklık önerilir)")
            Button { model.mikDegistir() } label: {
                Label(model.mikAcik ? String(localized: "Mikrofonum: açık") : String(localized: "Mikrofonum: kapalı"), systemImage: model.mikAcik ? "mic.fill" : "mic.slash.fill")
            }
            .buttonStyle(CapsuleButtonStyle(minHeight: 28))
            .disabled(!model.sesAcik || !model.mikVar)
            .accessibilityLabel(model.mikAcik ? String(localized: "Mikrofonumu kapat") : String(localized: "Mikrofonumu aç"))
            Text("Karşı mikrofon: \(model.karsiMik ?? "?")")
                .font(NabizFont.caption).foregroundStyle(model.karsiMik == String(localized: "açık") ? Palette.accent : Palette.textSecondary)
                .lineLimit(1).fixedSize()
                .help("Uzak bilgisayardaki kişinin mikrofonu (NabizUzak penceresinde M + Enter ile açılır)")
        }
    }

    @ViewBuilder
    private var girdiBolumu: some View {
        if model.durum == .kesildi {
            Button("Yeni bağlantı") { model.kapat() }
                .buttonStyle(CapsuleButtonStyle(minHeight: 28))
        } else {
            TextField("Gönderilecek metin", text: $metin)
                .textFieldStyle(.roundedBorder).frame(width: 160)
                .onSubmit(metinGonder)
                .accessibilityLabel("Gönderilecek metin")
            Button("Metin gönder", action: metinGonder)
                .buttonStyle(CapsuleButtonStyle(minHeight: 28)).disabled(metin.isEmpty || !model.aktif)
            Button("Alt+Tab") { model.gonder(.altTab); odakla() }
                .buttonStyle(CapsuleButtonStyle(minHeight: 28)).disabled(!model.aktif)
                .help("Uzak bilgisayarda pencere değiştir")
            Button("Win") { model.gonder(.win); odakla() }
                .buttonStyle(CapsuleButtonStyle(minHeight: 28)).disabled(!model.aktif)
                .help("Başlat menüsü")
            Toggle("Cmd → Ctrl", isOn: $model.cmdCtrl)
                .toggleStyle(.switch).controlSize(.mini).font(NabizFont.caption).fixedSize()
                .help("Açıkken Cmd tuşu uzakta Ctrl olarak basılır (Cmd+C, Cmd+V)")
        }
    }

    @ViewBuilder
    private var sagBolum: some View {
        Button { UzakMasaustuPencere.shared.tamEkran() } label: {
            Image(systemName: "arrow.up.left.and.arrow.down.right").frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle()).accessibilityLabel("Tam ekran").help("Tam ekran")
        if model.durum != .kesildi {
            Button { model.kes(); UzakMasaustuPencere.shared.kapat() } label: {
                Text("Kes").font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
                    .padding(.horizontal, Space.lg).frame(minHeight: 30)
                    .background(Color(red: 0.75, green: 0.09, blue: 0.11), in: Capsule(style: .continuous))
                    .contentShape(Capsule(style: .continuous))
            }
            .buttonStyle(PressableStyle())
            .accessibilityLabel("Bağlantıyı kes")
            .help("Uzak bilgisayardaki NabizUzak'ı kapatır ve pencereyi kapatır")
        }
    }

    @ViewBuilder
    private var bekleme: some View {
        VStack(spacing: Space.md) {
            if model.durum != .kesildi { ProgressView().controlSize(.large) }
            Text(durumMetni).font(NabizFont.body).foregroundStyle(.white).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Space.xxl).frame(maxWidth: 460)
        .allowsHitTesting(false)
    }

    private var durumMetni: String {
        if let b = model.bilgi { return b }
        switch model.durum {
        case .bagliDegil: return String(localized: "Bağlı değil")
        case .baglaniyor: return String(localized: "Bağlanıyor…")
        case .roleBagli: return String(localized: "Röleye bağlı, uzak bilgisayar bekleniyor")
        case .bagli:
            let boyut = model.uzakBoyut.map { " · \(Int($0.width))×\(Int($0.height))" } ?? ""
            return String(localized: "Bağlı · \(model.fps) fps\(boyut)")
        case .hostYok: return String(localized: "Host yok (Windows tarafı kapalı ya da yeniden bağlanıyor)")
        case .koptu: return String(localized: "Koptu, yeniden bağlanıyor…")
        case .kesildi: return String(localized: "Bağlantı kesildi")
        }
    }

    private var durumRengi: Color {
        switch model.durum {
        case .bagli: Palette.accent
        case .koptu, .kesildi, .bagliDegil: Palette.critical
        default: Palette.warning
        }
    }

    private func metinGonder() {
        guard !metin.isEmpty, model.aktif else { return }
        model.gonder(.metin(metin))
        metin = ""
        odakla()
    }

    private func odakla() {
        guard let e = model.ekran else { return }
        e.window?.makeFirstResponder(e)
    }
}

/// Ince ust cubuk: macOS 26'da Liquid Glass, altinda .regularMaterial.
private struct UzakCubukZemin: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            content.glassEffect(.regular, in: .rect)
        } else {
            content.background(.regularMaterial)
                .overlay(alignment: .bottom) { Rectangle().fill(Glass.rim).frame(height: 1) }
        }
    }
}

private struct UzakEkranTemsil: NSViewRepresentable {
    let model: UzakMasaustuModel
    func makeNSView(context: Context) -> UzakEkranView {
        let v = UzakEkranView()
        v.model = model
        model.ekran = v
        return v
    }
    func updateNSView(_ nsView: UzakEkranView, context: Context) {}
}

// MARK: Ekran ve girdi

/// Uzak ekran: kare oran korunarak sigar (resizeAspect). Odaktayken klavye / fare uzaga gider.
final class UzakEkranView: NSView {
    weak var model: UzakMasaustuModel?
    private let katman = CALayer()
    private var goruntuBoyu: CGSize?
    private var izleme: NSTrackingArea?

    private var bekleyenHareket: CGPoint?
    private var sonHareket: CFTimeInterval = 0
    private var hareketPlanli = false
    private var bekleyenTeker: Double = 0
    private var tekerPlanli = false
    private var sonTekrar: CFTimeInterval = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        katman.contentsGravity = .resizeAspect
        katman.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull()]
        layer?.addSublayer(katman)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) kullanilmaz") }

    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        katman.frame = bounds
        CATransaction.commit()
    }

    func goster(_ g: CGImage?) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        katman.contents = g
        CATransaction.commit()
        goruntuBoyu = g.map { CGSize(width: $0.width, height: $0.height) }
    }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let izleme { removeTrackingArea(izleme) }
        let t = NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(t)
        izleme = t
    }

    /// Pencere noktasi -> goruntuye gore 0-1 (ust sol koken).
    private func konum(_ e: NSEvent) -> CGPoint {
        let p = convert(e.locationInWindow, from: nil)
        let r = AcilUzakKare.sigdir(goruntu: goruntuBoyu ?? bounds.size, alan: bounds)
        guard r.width > 0, r.height > 0 else { return .zero }
        let x = (p.x - r.minX) / r.width, y = 1 - (p.y - r.minY) / r.height
        return CGPoint(x: min(1, max(0, x)), y: min(1, max(0, y)))
    }

    // MARK: Fare

    private func hareket(_ e: NSEvent) {
        bekleyenHareket = konum(e)
        guard !hareketPlanli else { return }
        let gecen = CACurrentMediaTime() - sonHareket
        if gecen >= AcilUzakSabit.hareketAraligi { hareketGonder(); return }
        hareketPlanli = true
        DispatchQueue.main.asyncAfter(deadline: .now() + AcilUzakSabit.hareketAraligi - gecen) { [weak self] in
            MainActor.assumeIsolated {
                self?.hareketPlanli = false
                self?.hareketGonder()
            }
        }
    }

    private func hareketGonder() {
        guard let p = bekleyenHareket else { return }
        bekleyenHareket = nil
        sonHareket = CACurrentMediaTime()
        model?.gonder(.hareket(x: p.x, y: p.y))
    }

    private func dugme(_ e: NSEvent, _ b: Int, basili: Bool) {
        if basili { window?.makeFirstResponder(self) }
        guard model?.aktif == true else { return }
        bekleyenHareket = nil
        let p = konum(e)
        model?.gonder(.dugme(basili: basili, dugme: b, x: p.x, y: p.y))
    }

    override func mouseMoved(with event: NSEvent) { hareket(event) }
    override func mouseDragged(with event: NSEvent) { hareket(event) }
    override func rightMouseDragged(with event: NSEvent) { hareket(event) }
    override func otherMouseDragged(with event: NSEvent) { hareket(event) }
    override func mouseDown(with event: NSEvent) { dugme(event, 0, basili: true) }
    override func mouseUp(with event: NSEvent) { dugme(event, 0, basili: false) }
    override func rightMouseDown(with event: NSEvent) { dugme(event, 2, basili: true) }
    override func rightMouseUp(with event: NSEvent) { dugme(event, 2, basili: false) }
    override func otherMouseDown(with event: NSEvent) { if event.buttonNumber == 2 { dugme(event, 1, basili: true) } }
    override func otherMouseUp(with event: NSEvent) { if event.buttonNumber == 2 { dugme(event, 1, basili: false) } }

    override func scrollWheel(with event: NSEvent) {
        // Tarayici deltaY: arti = asagi. Hassas olmayan (tekerlek) satir birimi: x40 (izle.html deltaMode 1).
        var dy = -Double(event.scrollingDeltaY)
        if !event.hasPreciseScrollingDeltas { dy *= 40 }
        bekleyenTeker += dy
        guard !tekerPlanli else { return }
        tekerPlanli = true
        DispatchQueue.main.asyncAfter(deadline: .now() + AcilUzakSabit.tekerAraligi) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.tekerPlanli = false
                let d = self.bekleyenTeker
                self.bekleyenTeker = 0
                if abs(d) >= 1 { self.model?.gonder(.teker(dy: d)) }
            }
        }
    }

    // MARK: Klavye

    override func keyDown(with event: NSEvent) {
        guard let model, model.aktif else { return }
        if event.isARepeat {
            let n = CACurrentMediaTime()
            if n - sonTekrar < AcilUzakSabit.tekrarAraligi { return }
            sonTekrar = n
        }
        let f = event.modifierFlags
        guard let g = AcilUzakTus.olay(keyCode: event.keyCode, karakterler: event.characters,
                                       ctrl: f.contains(.control), alt: f.contains(.option), shift: f.contains(.shift),
                                       cmd: f.contains(.command), cmdCtrl: model.cmdCtrl) else { return }
        model.gonder(g)
    }

    override func keyUp(with event: NSEvent) {}
    override func flagsChanged(with event: NSEvent) {}

    /// Cmd'li tuslar once buraya gelir. Cmd+W (pencereyi kapat) ve Cmd+Q yerelde kalir; digerleri uzaga.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.type == .keyDown, window?.firstResponder === self else { return super.performKeyEquivalent(with: event) }
        let f = event.modifierFlags
        if f.contains(.command), let c = event.charactersIgnoringModifiers?.lowercased(), c == "w" || c == "q" {
            return super.performKeyEquivalent(with: event)
        }
        keyDown(with: event)
        return true
    }
}
