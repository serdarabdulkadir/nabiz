// Telefon kamerasi Mac'te (docs/protokol.md bolum 22.1): kontrol mesajlari, ayri veri akisi (Aktar dinleyicisinde
// `kamera.baglan` ile ayrilir), H.264 -> AVSampleBufferDisplayLayer (VideoToolbox ile cozer), pencere ve panel karosu.
import AppKit
import AVFoundation
import CoreMedia
import SwiftUI
import NabizCore

// MARK: Goruntu katmani + cozucu

/// Katman AppKit'te olusur; renderer is parcacigi guvenlidir, akis kuyrugundan beslenir.
final class KameraEkran: @unchecked Sendable {
    nonisolated(unsafe) let layer: AVSampleBufferDisplayLayer
    nonisolated(unsafe) private let renderer: AVSampleBufferVideoRenderer
    private var bicim: CMVideoFormatDescription?   // yalniz akis kuyrugunda

    @MainActor init() {
        let l = AVSampleBufferDisplayLayer()
        l.videoGravity = .resizeAspect
        layer = l
        renderer = l.sampleBufferRenderer
    }

    func temizle() { renderer.flush(removingDisplayedImage: true, completionHandler: nil) }

    /// Katmani alana yerlestirir: saat yonunde `derece` dondurur (90/270'te en-boy yer degisir), `ayna` ise yatay aynalar.
    @MainActor func yerlestir(_ alan: CGRect, yon: KameraYon) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        layer.setAffineTransform(.identity)
        layer.bounds = CGRect(x: 0, y: 0, width: yon.yanYatik ? alan.height : alan.width, height: yon.yanYatik ? alan.width : alan.height)
        layer.position = CGPoint(x: alan.midX, y: alan.midY)
        // Katman koordinatlari y-yukari: pozitif aci saat yonunun tersi.
        var t = CGAffineTransform(rotationAngle: -CGFloat(yon.derece) * .pi / 180)
        if yon.ayna { t = t.concatenating(CGAffineTransform(scaleX: -1, y: 1)) }
        layer.setAffineTransform(t)
        CATransaction.commit()
    }

    /// Annex-B erisim birimi: SPS/PPS gelince bicim kurulur, digerleri AVCC ornegi olarak gosterilir.
    func besle(ptsUs: UInt64, au: Data) {
        let nals = H264AnnexB.nalBirimleri(au)
        if let sps = nals.first(where: { H264AnnexB.tur($0) == 7 }), let pps = nals.first(where: { H264AnnexB.tur($0) == 8 }) {
            bicim = Self.bicim(sps: [UInt8](sps), pps: [UInt8](pps)) ?? bicim
        }
        guard let bicim else { return }   // ilk anahtar kareyi bekle
        let avcc = H264AnnexB.avcc(nals)
        guard !avcc.isEmpty else { return }
        var bb: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: avcc.count,
                                                 blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0,
                                                 dataLength: avcc.count, flags: 0, blockBufferOut: &bb) == noErr, let bb else { return }
        let ok = avcc.withUnsafeBytes { CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: bb, offsetIntoDestination: 0, dataLength: avcc.count) }
        guard ok == noErr else { return }
        var zaman = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMTime(value: Int64(ptsUs), timescale: 1_000_000),
                                       decodeTimeStamp: .invalid)
        var boy = avcc.count
        var sb: CMSampleBuffer?
        guard CMSampleBufferCreateReady(allocator: kCFAllocatorDefault, dataBuffer: bb, formatDescription: bicim, sampleCount: 1,
                                        sampleTimingEntryCount: 1, sampleTimingArray: &zaman, sampleSizeEntryCount: 1,
                                        sampleSizeArray: &boy, sampleBufferOut: &sb) == noErr, let sb else { return }
        if let ekler = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: true), CFArrayGetCount(ekler) > 0 {
            let d = unsafeBitCast(CFArrayGetValueAtIndex(ekler, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(d, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                                 Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        let r = renderer
        if r.status == .failed { r.flush() }
        r.enqueue(sb)
    }

    private static func bicim(sps: [UInt8], pps: [UInt8]) -> CMVideoFormatDescription? {
        var fd: CMFormatDescription?
        let st: OSStatus = sps.withUnsafeBufferPointer { s in
            pps.withUnsafeBufferPointer { p in
                let ptrs = [s.baseAddress!, p.baseAddress!]
                let sizes = [sps.count, pps.count]
                return CMVideoFormatDescriptionCreateFromH264ParameterSets(
                    allocator: kCFAllocatorDefault, parameterSetCount: 2, parameterSetPointers: ptrs,
                    parameterSetSizes: sizes, nalUnitHeaderLength: 4, formatDescriptionOut: &fd)
            }
        }
        return st == noErr ? fd : nil
    }
}

// MARK: Veri akisi

/// Aktar dinleyicisinden devralinan kamera baglantisi. Durum yalniz `queue` uzerinde.
final class KameraAkis: @unchecked Sendable {
    private let tasima: AktarTasima
    private let queue: DispatchQueue
    private var buffer: PeerFrameBuffer
    private var pending: [Data]
    private var cipher: KameraCipher?
    private var kapali = false
    private var aliyor = false
    private var ekran: KameraEkran?

    init(tasima: AktarTasima, queue: DispatchQueue, buffer: PeerFrameBuffer, pending: [Data]) {
        self.tasima = tasima; self.queue = queue; self.buffer = buffer; self.pending = pending
    }

    func baslat(oturum: String) {
        Task { @MainActor [self] in
            let y = KameraModel.shared.akisYetki(oturum: oturum, akis: self)
            let ekran = KameraModel.shared.ekran
            queue.async { self.yetkili(y, oturum: oturum, ekran: ekran) }
        }
    }

    private func yetkili(_ km: Data?, oturum: String, ekran: KameraEkran) {
        guard !kapali else { return }
        guard let km, let k = try? KameraCrypto.deriveKeys(sessionKeyMaterial: km, oturum: oturum) else { kapatKuyrukta(); return }
        cipher = KameraCipher(role: .mac, keys: k)
        self.ekran = ekran
        isle()
        al()
    }

    private func al() {
        guard !kapali, !aliyor else { return }
        aliyor = true
        tasima.al { [self] data, bitti, hata in
            queue.async {
                self.aliyor = false
                if let data, !data.isEmpty {
                    do { self.pending += try self.buffer.append(data) } catch { self.kapatKuyrukta(); return }
                    self.isle()
                }
                if bitti || hata { self.kapatKuyrukta(); return }
                self.al()
            }
        }
    }

    private func isle() {
        while !kapali, cipher != nil, !pending.isEmpty {
            let p = pending.removeFirst()
            guard let acik = try? cipher!.open(p), let f = try? KameraFraming.decode(acik) else { kapatKuyrukta(); return }
            switch f {
            case .video(let pts, _, let au): ekran?.besle(ptsUs: pts, au: au)
            case .kontrol(let j):
                if let y = KameraYon.coz(j) { Task { @MainActor in KameraModel.shared.yonGeldi(y) }; continue }
                guard let o = try? JSONSerialization.jsonObject(with: j) as? [String: Any], o["t"] as? String == "cozunurluk",
                      let w = o["w"] as? Int, let h = o["h"] as? Int, w > 0, h > 0 else { continue }
                Task { @MainActor in KameraModel.shared.cozunurlukGeldi(w: w, h: h) }
            }
        }
    }

    /// Tasima koptu (Aktar baglantisi bildirir).
    func tasimaKoptu() { queue.async { self.kapatKuyrukta() } }
    func kapat() { queue.async { self.kapatKuyrukta() } }

    private func kapatKuyrukta() {
        guard !kapali else { return }
        kapali = true
        pending = []
        tasima.iptal()
        Task { @MainActor [self] in KameraModel.shared.akisKapandi(self) }
    }
}

// MARK: Model

@MainActor @Observable
final class KameraModel {
    static let shared = KameraModel()

    enum Asama: Equatable { case kapali, aciliyor, bekliyor, acik, hata(String) }

    private(set) var asama = Asama.kapali
    var lens = KameraLens.arka
    var boy = 1080
    var fps = 30
    var zoom = 1.0
    var fener = false
    /// Gorunen oran (yon uygulanmis).
    private(set) var oran: CGSize = CGSize(width: 16, height: 9)
    /// Telefonun bildirdigi yon (veri kanali `yon` kontrol mesaji, bolum 22.1).
    private(set) var yon = KameraYon()
    @ObservationIgnored private var kaynak = CGSize(width: 16, height: 9)
    private(set) var fotoNotu: String?
    let ekran = KameraEkran()
    @ObservationIgnored private var akis: KameraAkis?
    @ObservationIgnored private var zamanAsimi: Task<Void, Never>?
    @ObservationIgnored private var fotoAni: Date?
    /// Kameranin acildigi es (pencere acilirken sabitlenir); baska esin yaniti yok sayilir.
    private var hedef: Data?
    private var peer: PhoneModel { EsYonetici.shared.oturum(hedef) ?? PhoneModel.shared }

    var bagli: Bool { peer.link == .bagli }
    var uzak: Bool { peer.remote }

    private func yolla(_ m: PeerMessage) { EsYonetici.shared.gonder(m, es: hedef) }

    func ac() {
        if asama == .kapali || !EsYonetici.shared.bagli(hedef) { hedef = PhoneModel.shared.es }
        guard bagli else { asama = .hata(String(localized: "Telefon bağlı değil.")); return }
        var a = KameraAc(lens: lens, boy: boy, fps: fps)
        if uzak { a = a.uzakSinirli(); boy = a.boy; fps = a.fps }
        asama = .aciliyor
        yolla(.kameraAc(a))
        zamanAsimi?.cancel()
        zamanAsimi = Task { [weak self] in
            try? await Task.sleep(for: .seconds(15))
            guard let self, !Task.isCancelled, self.asama == .aciliyor || self.asama == .bekliyor else { return }
            self.yerelKapat(); self.asama = .hata(String(localized: "Telefon yanıt vermedi. Telefonda Nabız açık mı?"))
        }
    }

    func kapat() {
        if asama != .kapali, bagli { yolla(.kameraKapat) }
        yerelKapat()
        asama = .kapali
    }

    private func yerelKapat() {
        zamanAsimi?.cancel(); zamanAsimi = nil
        akis?.kapat(); akis = nil
        ekran.temizle()
    }

    /// Ayar degisti: acikken telefona aninda; cozunurluk / fps icin kamera yeniden acilir.
    func ayarla(lens: KameraLens? = nil, zoom: Double? = nil, fener: Bool? = nil, odak: KameraOdak? = nil) {
        if let lens { self.lens = lens }
        if let zoom { self.zoom = zoom }
        if let fener { self.fener = fener }
        guard asama == .acik || asama == .bekliyor else { return }
        yolla(.kameraAyar(KameraAyar(lens: lens, zoom: zoom, fener: fener, odak: odak)))
    }

    func bicimDegistir(boy: Int? = nil, fps: Int? = nil) {
        if let boy { self.boy = boy }
        if let fps { self.fps = fps }
        guard asama != .kapali else { return }
        yerelKapat()
        ac()
    }

    func foto() {
        guard asama == .acik else { return }
        fotoAni = Date()
        fotoNotu = String(localized: "Fotoğraf çekiliyor…")
        yolla(.kameraFoto(istekId: UUID().uuidString))
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            if self?.fotoNotu == String(localized: "Fotoğraf çekiliyor…") { self?.fotoNotu = nil }
        }
    }

    /// `kamera.foto` yanitinin `oto:"istek"` teklifi 2 dk icinde gelirse sormadan kabul.
    func fotoBekleniyor(_ t: AktarTeklif, es: Data) -> Bool {
        guard es == hedef, let a = fotoAni, Date().timeIntervalSince(a) < 120 else { return false }
        guard t.dosyalar.allSatisfy({ $0.tur.hasPrefix("image/") }) else { return false }
        fotoAni = nil
        fotoNotu = String(localized: "Fotoğraf Aktar klasörüne kaydediliyor")
        return true
    }

    // MARK: Telefondan

    func durumGeldi(_ d: KameraDurum, es: Data) {
        if asama == .kapali { hedef = es }
        guard es == hedef else { return }
        if d.acik {
            if let l = d.lens { lens = l }
            if let b = d.boy { boy = b }
            if let f = d.fps { fps = f }
            if asama == .aciliyor || asama == .kapali { asama = .bekliyor }
            KameraPencere.shared.goster()
        } else {
            yerelKapat()
            switch d.hata {
            case .izin_yok?: asama = .hata(String(localized: "Telefonda kamera izni yok. Telefonda Nabız'a kamera izni verip tekrar dene."))
            case .mesgul?: asama = .hata(String(localized: "Kamera telefonda başka bir uygulama tarafından kullanılıyor."))
            case .desteklenmiyor?: asama = .hata(String(localized: "Bu telefon bu ayarı desteklemiyor. 720p ya da 30 fps dene."))
            case nil: asama = .kapali
            }
        }
    }

    func uzakKapatti(es: Data) {
        guard es == hedef else { return }
        yerelKapat(); asama = .kapali
    }

    func oturumKapandi(es: Data) {
        guard es == hedef, asama != .kapali else { return }
        yerelKapat()
        asama = .hata(String(localized: "Telefon bağlantısı koptu."))
    }

    func akisYetki(oturum: String, akis yeni: KameraAkis) -> Data? {
        guard asama == .aciliyor || asama == .bekliyor || asama == .acik, let km = hedef.flatMap({ EsYonetici.shared.aktarAnahtari($0) }) else { return nil }
        akis?.kapat()   // ayni anda tek akis
        akis = yeni
        zamanAsimi?.cancel()
        asama = .acik
        return km
    }

    func akisKapandi(_ a: KameraAkis) {
        guard akis === a else { return }
        akis = nil
        if asama == .acik { asama = .hata(String(localized: "Görüntü akışı kesildi.")) }
    }

    func cozunurlukGeldi(w: Int, h: Int) {
        kaynak = CGSize(width: w, height: h)
        oranYenile()
    }

    func yonGeldi(_ y: KameraYon) {
        guard y != yon else { return }
        yon = y
        oranYenile()
    }

    private func oranYenile() {
        let g = yon.gorunen(w: kaynak.width, h: kaynak.height)
        oran = CGSize(width: g.w, height: g.h)
        KameraPencere.shared.oranGuncelle(oran)
    }
}

// MARK: Pencere

@MainActor
final class KameraPencere {
    static let shared = KameraPencere()
    private var pencere: NSWindow?

    func goster() {
        if let w = pencere { w.makeKeyAndOrderFront(nil); NSApp.activate(); return }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 405),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.title = String(localized: "Telefon kamerası")
        w.titlebarAppearsTransparent = true
        w.isReleasedWhenClosed = false
        w.collectionBehavior.insert(.fullScreenPrimary)
        w.contentMinSize = NSSize(width: 400, height: 300)
        w.contentView = NSHostingView(rootView: KameraPencereView(model: KameraModel.shared))
        // Ekran sinirina gore: gorunur alanin en cok %70'i.
        if let s = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame {
            let g = min(720, s.width * 0.7)
            w.setContentSize(NSSize(width: g, height: max(300, g * 9 / 16)))
        }
        w.center()
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { _ in
            MainActor.assumeIsolated { KameraModel.shared.kapat() }
        }
        pencere = w
        w.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func oranGuncelle(_ o: CGSize) { pencere?.contentAspectRatio = o }

    var ondeMi: Bool { pencere?.level == .floating }
    func ondeTut(_ on: Bool) { pencere?.level = on ? .floating : .normal }
    func tamEkran() { pencere?.toggleFullScreen(nil) }
}

private struct KameraKatmani: NSViewRepresentable {
    let ekran: KameraEkran
    var yon = KameraYon()
    func makeNSView(context: Context) -> NSView {
        let v = KatmanView()
        v.wantsLayer = true
        v.layer?.backgroundColor = NSColor.black.cgColor
        v.ekran = ekran
        v.yon = yon
        v.layer?.addSublayer(ekran.layer)
        return v
    }
    func updateNSView(_ nsView: NSView, context: Context) {
        guard let v = nsView as? KatmanView, v.yon != yon else { return }
        v.yon = yon
        v.needsLayout = true
    }

    final class KatmanView: NSView {
        var ekran: KameraEkran?
        var yon = KameraYon()
        override func layout() { super.layout(); ekran?.yerlestir(bounds, yon: yon) }
    }
}

struct KameraPencereView: View {
    @Bindable var model: KameraModel
    @State private var onde = false
    @State private var zoomTaslak = 1.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .bottom) {
            KameraKatmani(ekran: model.ekran, yon: model.yon)
                .accessibilityLabel("Telefon kamerası görüntüsü")
                .accessibilityHint(String(localized: "Odaklamak için tıkla"))
            GeometryReader { g in
                Color.clear.contentShape(Rectangle())
                    .onTapGesture(coordinateSpace: .local) { p in odakla(p, g.size) }
            }
            durumKatmani
            aracCubugu.padding(Space.md)
        }
        .frame(minWidth: 400, minHeight: 300)
        .background(Color.black)
        .animation(reduceMotion ? Motion.reduced : Motion.spring, value: model.asama)
        .onAppear { zoomTaslak = model.zoom }
    }

    @ViewBuilder
    private var durumKatmani: some View {
        let icerik: (String, String?, Bool)? = switch model.asama {
        case .acik: nil
        case .aciliyor, .bekliyor: (String(localized: "Telefon kamerası açılıyor…"), nil, true)
        case .kapali: (String(localized: "Kamera kapalı"), String(localized: "Kamerayı aç"), false)
        case .hata(let m): (m, String(localized: "Tekrar dene"), false)
        }
        if let (metin, eylem, yukleniyor) = icerik {
            VStack(spacing: Space.md) {
                if yukleniyor { ProgressView().controlSize(.large) }
                else { Image(systemName: "video.slash").font(.system(size: 32)).foregroundStyle(.white.opacity(0.8)).accessibilityHidden(true) }
                Text(metin).font(NabizFont.body).foregroundStyle(.white).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                if let eylem {
                    Button(eylem) { model.ac() }.buttonStyle(CapsuleButtonStyle(minHeight: 44))
                        .disabled(!model.bagli)
                }
            }
            .padding(Space.xxl)
            .frame(maxWidth: 420)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var aracCubugu: some View {
        let acik = model.asama == .acik
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: Space.sm) { dugmeler(acik); zoomAlani(acik).frame(width: 140); fotoDugmesi(acik) }
            VStack(spacing: Space.sm) {
                HStack(spacing: Space.sm) { dugmeler(acik) }
                HStack(spacing: Space.sm) { zoomAlani(acik); fotoDugmesi(acik) }
            }
        }
        .padding(.horizontal, Space.md).padding(.vertical, Space.sm)
        .glassTile()
        .overlay(alignment: .top) {
            if let n = model.fotoNotu {
                Text(n).font(NabizFont.caption).padding(.horizontal, Space.md).padding(.vertical, 6)
                    .glassCapsule().offset(y: -40)
            }
        }
    }

    @ViewBuilder
    private func dugmeler(_ acik: Bool) -> some View {
        arac("arrow.triangle.2.circlepath.camera", model.lens == .arka ? String(localized: "Ön kameraya geç") : String(localized: "Arka kameraya geç"), acik) {
            model.ayarla(lens: model.lens == .arka ? .on : .arka)
        }
        Menu {
            Picker("Çözünürlük", selection: Binding(get: { model.boy }, set: { model.bicimDegistir(boy: $0) })) {
                Text("720p").tag(720)
                Text("1080p").tag(1080).disabled(model.uzak)
            }
            Picker("Kare hızı", selection: Binding(get: { model.fps }, set: { model.bicimDegistir(fps: $0) })) {
                Text("30 fps").tag(30)
                Text("60 fps").tag(60).disabled(model.uzak)
            }
        } label: {
            Text("\(model.boy)p · \(model.fps)").font(NabizFont.control).monospacedDigit()
        }
        .menuStyle(.borderlessButton).fixedSize()
        .frame(minHeight: 44)
        .accessibilityLabel("Çözünürlük ve kare hızı, \(model.boy)p \(model.fps) fps")
        .help(model.uzak ? String(localized: "Uzak bağlantıda en çok 720p / 30 fps") : String(localized: "Çözünürlük ve kare hızı"))
        arac(model.fener ? "flashlight.on.fill" : "flashlight.off.fill", model.fener ? String(localized: "Feneri kapat") : String(localized: "Feneri aç"), acik && model.lens == .arka) {
            model.ayarla(fener: !model.fener)
        }
        arac(onde ? "pin.fill" : "pin", onde ? String(localized: "Her zaman önde: açık") : String(localized: "Her zaman önde tut"), true) {
            onde.toggle(); KameraPencere.shared.ondeTut(onde)
        }
        arac("arrow.up.left.and.arrow.down.right", String(localized: "Tam ekran"), true) { KameraPencere.shared.tamEkran() }
    }

    private func zoomAlani(_ acik: Bool) -> some View {
        HStack(spacing: Space.xs) {
            Image(systemName: "minus.magnifyingglass").accessibilityHidden(true)
            Slider(value: $zoomTaslak, in: 1...5) { e in if !e { model.ayarla(zoom: (zoomTaslak * 10).rounded() / 10) } }
                .accessibilityLabel("Yakınlaştır")
                .accessibilityValue(String(format: "%.1f kat", zoomTaslak))
            Image(systemName: "plus.magnifyingglass").accessibilityHidden(true)
        }
        .disabled(!acik)
    }

    private func fotoDugmesi(_ acik: Bool) -> some View {
        Button { model.foto() } label: {
            Label("Fotoğraf çek", systemImage: "camera.fill").font(NabizFont.control).lineLimit(1)
        }
        .buttonStyle(CapsuleButtonStyle(minHeight: 44))
        .disabled(!acik)
        .keyboardShortcut(.space, modifiers: [])
    }

    private func arac(_ simge: String, _ etiket: String, _ etkin: Bool, _ eylem: @escaping () -> Void) -> some View {
        Button(action: eylem) {
            Image(systemName: simge).font(.system(size: 16, weight: .medium)).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .disabled(!etkin)
        .opacity(etkin ? 1 : 0.4)
        .accessibilityLabel(etiket)
        .help(etiket)
    }

    /// Goruntu orana gore ortalanir (resizeAspect); tik noktasi goruntuye gore 0-1'e cevrilir.
    private func odakla(_ p: CGPoint, _ alan: CGSize) {
        guard model.asama == .acik, alan.width > 0, alan.height > 0, model.oran.width > 0 else { return }
        let o = model.oran.width / model.oran.height
        var w = alan.width, h = alan.width / o
        if h > alan.height { h = alan.height; w = h * o }
        let x0 = (alan.width - w) / 2, y0 = (alan.height - h) / 2
        guard p.x >= x0, p.x <= x0 + w, p.y >= y0, p.y <= y0 + h else { return }
        let s = model.yon.sensore(u: (p.x - x0) / w, v: (p.y - y0) / h)
        model.ayarla(odak: KameraOdak(x: s.x, y: s.y))
    }
}

// MARK: Panel karosu (Telefon sekmesi)

struct KameraTaramaTile: View {
    var phone: PhoneModel
    var kamera = KameraModel.shared
    var tara = TaraModel.shared
    var kumanda = KumandaAlici.shared

    var body: some View {
        let bagli = phone.link == .bagli
        VStack(alignment: .leading, spacing: Space.sm) {
            TileTitle(text: String(localized: "Kamera ve tarama"))
            HStack(spacing: Space.sm) {
                MiniPill(title: String(localized: "Kamera"), symbol: "video", enabled: bagli) {
                    KameraPencere.shared.goster()
                    if kamera.asama != .acik { kamera.ac() }
                }
                .accessibilityHint(String(localized: "Telefon kamerasını Mac'te bir pencerede açar"))
                MiniPill(title: tara.bekliyor ? String(localized: "Tarama bekleniyor") : String(localized: "Telefonla tara"), symbol: "doc.viewfinder", enabled: bagli) { tara.iste() }
                    .accessibilityHint(String(localized: "Telefonda belge tarayıcıyı açması için bildirim gönderir"))
                Spacer(minLength: 0)
            }
            if tara.bekliyor {
                Text("Telefondaki bildirime dokunup belgeyi tara. PDF Aktar klasörüne gelir.")
                    .font(.system(size: 13)).foregroundStyle(Palette.textSecondary).fixedSize(horizontal: false, vertical: true)
            }
            Text("Zoom/Meet'te kamera olarak kullanmak için OBS sanal kamerasıyla pencereyi paylaşın.")
                .font(.system(size: 13)).foregroundStyle(Palette.textTertiary).fixedSize(horizontal: false, vertical: true)
            if kumanda.ayarAcik && !kumanda.erisilebilirlik {
                HStack(spacing: Space.sm) {
                    Text("Telefon kumandası için Erişilebilirlik izni gerekli.")
                        .font(.system(size: 13)).foregroundStyle(Palette.warning).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    MiniPill(title: String(localized: "İzin ver"), symbol: "hand.raised", enabled: true) { kumanda.izinIste() }
                }
            }
        }
        .padding(.vertical, 14).padding(.horizontal, Space.lg)
        .glassTile()
    }
}
