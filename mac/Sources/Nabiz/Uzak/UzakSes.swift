// Uzak masaustu sesli konusma: AVAudioEngine. Mikrofon -> (ses isleme / yanki giderme) -> 16 kHz mono int16 -> 60 ms paket;
// gelen PCM -> titresim tamponu (~80 ms on tampon, ~120 ms ust sinir) -> AVAudioSourceNode. Saf kisim NabizCore/AcilUzakSes.swift.
// Mikrofon izni yoksa cokmez: yalniz dinleme acilir, uyari doner. Ses diske yazilmaz.
import AVFoundation
import os
import NabizCore

final class UzakSes: @unchecked Sendable {
    enum Sonuc { case tamam, mikIzniYok, mikAcilamadi, hata }

    private var motor: AVAudioEngine?
    private var kaynak: AVAudioSourceNode?
    /// Gelen ses kuyrugu: ag kuyrugundan yazilir, ses is parcacigindan okunur.
    private let tampon = OSAllocatedUnfairLock(initialState: AcilUzakTitresimTamponu())
    /// Mikrofon acik mi (dokunma bloğu okur).
    private let mikAcik = OSAllocatedUnfairLock(initialState: false)
    private let gonder: @Sendable (Data) -> Void

    init(gonder: @escaping @Sendable (Data) -> Void) { self.gonder = gonder }

    var calisiyor: Bool { motor != nil }

    /// Ana is parcacigindan. Mikrofon izni sorulmus olmali (`UzakSes.izinIste`).
    func baslat(mikrofonIzni: Bool) -> Sonuc {
        guard motor == nil else { return .tamam }
        let m = AVAudioEngine()
        tampon.withLock { $0.sifirla() }
        var sonuc = Sonuc.tamam

        if mikrofonIzni {
            let giris = m.inputNode
            // Yanki giderme + gurultu bastirma; desteklenmezse duz mikrofon.
            try? giris.setVoiceProcessingEnabled(true)
            let bicim = giris.outputFormat(forBus: 0)
            if bicim.sampleRate > 0, bicim.channelCount > 0,
               let hedef = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: AcilUzakSabit.sesHizi, channels: 1, interleaved: false),
               let cevirici = AVAudioConverter(from: bicim, to: hedef) {
                let isleyici = MikIsleyici(cevirici: cevirici, hedef: hedef, acik: mikAcik, gonder: gonder)
                giris.installTap(onBus: 0, bufferSize: 1024, format: bicim) { buf, _ in isleyici.isle(buf) }
            } else {
                sonuc = .mikAcilamadi
            }
        } else {
            sonuc = .mikIzniYok
        }

        guard let cikisBicim = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: AcilUzakSabit.sesHizi, channels: 1, interleaved: false)
        else { return .hata }
        let tampon = self.tampon
        let k = AVAudioSourceNode(format: cikisBicim) { _, _, kare, liste -> OSStatus in
            let abl = UnsafeMutableAudioBufferListPointer(liste)
            guard let ch = abl.first?.mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            let n = Int(kare)
            tampon.withLock { t in t.oku(n) { i, v in ch[i] = Float(v) / 32768 } }
            for b in abl.dropFirst() { b.mData.map { memcpy($0, ch, n * MemoryLayout<Float>.size) } }
            return noErr
        }
        m.attach(k)
        m.connect(k, to: m.mainMixerNode, format: cikisBicim)
        m.prepare()
        do { try m.start() } catch {
            if mikrofonIzni { m.inputNode.removeTap(onBus: 0) }
            return .hata
        }
        motor = m
        kaynak = k
        return sonuc
    }

    func durdur() {
        guard let m = motor else { return }
        mikAcik.withLock { $0 = false }
        m.inputNode.removeTap(onBus: 0)
        m.stop()
        if let k = kaynak { m.detach(k) }
        motor = nil; kaynak = nil
        tampon.withLock { $0.sifirla() }
    }

    func mikrofon(_ acik: Bool) { mikAcik.withLock { $0 = acik } }

    /// Ag kuyrugundan: gelen PCM.
    func cal(_ pcm: Data) { tampon.withLock { $0.ekle(pcm) } }

    /// Izin: verilmis / sorulup verildi -> true. Reddedilmisse false (cokmez).
    static func izinIste() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
    }
}

/// Dokunma bloğu (ses is parcacigi, sirali): ceviri + 60 ms paketleme.
private final class MikIsleyici: @unchecked Sendable {
    private let cevirici: AVAudioConverter
    private let hedef: AVAudioFormat
    private let acik: OSAllocatedUnfairLock<Bool>
    private let gonder: @Sendable (Data) -> Void
    private var paketleyici = AcilUzakSesPaketleyici()

    init(cevirici: AVAudioConverter, hedef: AVAudioFormat, acik: OSAllocatedUnfairLock<Bool>, gonder: @escaping @Sendable (Data) -> Void) {
        self.cevirici = cevirici; self.hedef = hedef; self.acik = acik; self.gonder = gonder
    }

    func isle(_ buf: AVAudioPCMBuffer) {
        guard acik.withLock({ $0 }) else { paketleyici.sifirla(); return }
        let oran = hedef.sampleRate / buf.format.sampleRate
        let kapasite = AVAudioFrameCount(Double(buf.frameLength) * oran) + 32
        guard let cikti = AVAudioPCMBuffer(pcmFormat: hedef, frameCapacity: kapasite) else { return }
        var verildi = false
        var hata: NSError?
        _ = cevirici.convert(to: cikti, error: &hata) { _, durum in
            if verildi { durum.pointee = .noDataNow; return nil }
            verildi = true
            durum.pointee = .haveData
            return buf
        }
        guard hata == nil, cikti.frameLength > 0, let ch = cikti.floatChannelData?[0] else { return }
        let pcm = AcilUzakSesPaketleyici.int16(UnsafeBufferPointer(start: ch, count: Int(cikti.frameLength)))
        for p in paketleyici.ekle(pcm) { gonder(p) }
    }
}
