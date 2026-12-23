import Testing
import SwiftUI
@testable import NabizCore

private let spring = PanelSpring(response: 0.35, damping: 0.82)

@Test func panelYayiSwiftUIYayiylaAyni() {
    // Icerik gecisi SwiftUI yayiyla, yukseklik bizim yayimizla cizilir: egriler ayni olmali.
    let ref = Spring(response: 0.35, dampingRatio: 0.82)
    for t in stride(from: 0.0, through: 1.2, by: 0.05) {
        let ours = spring.value(from: 400, to: 620, velocity: 0, time: t)
        let theirs = ref.value(fromValue: 400.0, toValue: 620.0, initialVelocity: 0.0, time: t)
        #expect(abs(ours - theirs) < 0.5, "t=\(t) ours=\(ours) swiftui=\(theirs)")
    }
}

@Test func panelYayiBaslarVeHedefteDurur() {
    let a = PanelHeightAnimation(spring: spring, from: 600, to: 420, at: 10)
    #expect(a.value(at: 10) == 600)
    #expect(!a.isFinished(at: 10.05))
    // Kucuk asma (damping 0.82 -> yaklasik %1), alt sinirin altina inmez.
    let minV = stride(from: 10.0, through: 11.5, by: 1.0 / 120).map { a.value(at: $0) }.min() ?? 0
    #expect(minV > 420 - 0.03 * 180)
    #expect(a.isFinished(at: 11.5))
    #expect(abs(a.value(at: 11.5) - 420) < PanelHeightAnimation.positionTolerance)
}

@Test func panelYayiYenidenHedeflenceKesintisiz() {
    let a = PanelHeightAnimation(spring: spring, from: 300, to: 700, at: 0)
    let b = a.retargeted(to: 500, at: 0.12)
    #expect(abs(b.value(at: 0.12) - a.value(at: 0.12)) < 1e-9)
    #expect(abs(b.velocity(at: 0.12) - a.velocity(at: 0.12)) < 1e-6)
    #expect(b.isFinished(at: 2))
    #expect(abs(b.value(at: 2) - 500) < PanelHeightAnimation.positionTolerance)
}

@Test func panelAlaniEkranSiniriniAsmaz() {
    #expect(PanelSizing.limit(visibleHeight: 1000) == 850)
    #expect(PanelSizing.limit(visibleHeight: 400) == 300)
    #expect(PanelSizing.viewport(content: 520, limit: 850) == 520)
    #expect(PanelSizing.viewport(content: 1400, limit: 850) == 850)
    #expect(PanelSizing.viewport(content: -3, limit: 850) == 0)
}
