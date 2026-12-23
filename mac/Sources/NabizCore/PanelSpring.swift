// Panel yuksekligi icin tek yay: pencere cercevesi, cam sekil ve icerik alani ayni degerden cizilir.
// Formul SwiftUI Spring(response:dampingFraction:) ile aynidir (kutle 1, sertlik (2pi/response)^2).
// Kaynak: docs/tasarim.md "Animasyon egrisi" (0.35 / 0.82).
import Foundation

public struct PanelSpring: Sendable, Equatable {
    public var response: Double
    public var damping: Double

    public init(response: Double = 0.35, damping: Double = 0.82) {
        self.response = max(0.01, response)
        self.damping = max(0, damping)
    }

    private var omega: Double { 2 * Double.pi / response }

    /// `from` -> `to`, baslangic hizi `velocity` (birim/sn), `time` saniye sonra deger.
    public func value(from: Double, to: Double, velocity: Double, time t: Double) -> Double {
        to + offset(a: from - to, v0: velocity, t: max(0, t)).x
    }

    public func velocity(from: Double, to: Double, velocity: Double, time t: Double) -> Double {
        offset(a: from - to, v0: velocity, t: max(0, t)).v
    }

    /// Hedefe uzaklik ve hiz: x(0) = a, x'(0) = v0.
    private func offset(a: Double, v0: Double, t: Double) -> (x: Double, v: Double) {
        let w = omega, z = damping
        if z < 1 {
            let wd = w * (1 - z * z).squareRoot()
            let b = (v0 + z * w * a) / wd
            let e = exp(-z * w * t)
            let c = cos(wd * t), s = sin(wd * t)
            let x = e * (a * c + b * s)
            let v = e * ((b * wd - z * w * a) * c - (a * wd + z * w * b) * s)
            return (x, v)
        }
        // Kritik (ve ustu kritik yaklasik olarak kritik) sonumleme.
        let b = v0 + w * a
        let e = exp(-w * t)
        return (e * (a + b * t), e * (b - w * (a + b * t)))
    }
}

/// Suren bir yukseklik gecisi. Hedef degisirse o anki deger ve hizdan kesintisiz devam eder.
public struct PanelHeightAnimation: Sendable, Equatable {
    public let spring: PanelSpring
    public let from: Double
    public let target: Double
    public let initialVelocity: Double
    public let start: Double

    /// Hedefe bu kadar yakin ve bu kadar yavassa biter (pt, pt/sn).
    public static let positionTolerance = 0.25
    public static let velocityTolerance = 2.0

    public init(spring: PanelSpring, from: Double, to: Double, velocity: Double = 0, at start: Double) {
        self.spring = spring
        self.from = from
        self.target = to
        self.initialVelocity = velocity
        self.start = start
    }

    public func value(at now: Double) -> Double {
        spring.value(from: from, to: target, velocity: initialVelocity, time: now - start)
    }

    public func velocity(at now: Double) -> Double {
        spring.velocity(from: from, to: target, velocity: initialVelocity, time: now - start)
    }

    public func isFinished(at now: Double) -> Bool {
        abs(value(at: now) - target) < Self.positionTolerance && abs(velocity(at: now)) < Self.velocityTolerance
    }

    public func retargeted(to newTarget: Double, at now: Double) -> PanelHeightAnimation {
        PanelHeightAnimation(spring: spring, from: value(at: now), to: newTarget, velocity: velocity(at: now), at: now)
    }
}

public enum PanelSizing {
    /// Icerik alaninin ust siniri: ekranin gorunur yuksekligi - 150, en az 300.
    public static func limit(visibleHeight: Double) -> Double { max(300, visibleHeight - 150) }

    /// Secili sekmenin dogal yuksekligi sinirdan buyukse alan sinirda kalir (icerik kaydirilir).
    public static func viewport(content: Double, limit: Double) -> Double { max(0, min(content, limit)) }
}
