import Foundation

// Aktar dinleyici portu: hazir olana dek kisa bekleme ve teklif / yanita eklenecek port kurali (docs/protokol.md bolum 13).

public enum AktarPort {
    /// Port hazir olana dek (en cok `timeout`) `aralik`'ta bir yoklar; hazir olmazsa nil.
    public static func bekle(timeout: Duration = .seconds(2), aralik: Duration = .milliseconds(50),
                             _ oku: @Sendable () -> UInt16?) async -> UInt16? {
        let clock = ContinuousClock()
        let son = clock.now.advanced(by: timeout)
        while true {
            if let p = oku() { return p }
            if clock.now >= son || Task.isCancelled { return nil }
            try? await Task.sleep(for: aralik)
        }
    }

    /// Sabit (tercih edilen) port kullaniliyorsa teklife port yazilmaz; baska portsa yazilir.
    public static func ekPort(_ port: UInt16, tercih: UInt16) -> Int? { port == tercih ? nil : Int(port) }
}
