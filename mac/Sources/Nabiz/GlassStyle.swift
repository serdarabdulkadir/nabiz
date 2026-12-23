// Liquid Glass (macOS 26+) ile .regularMaterial yedegi. Kaynak: docs/tasarim-sistemi.html "Cam tokenlari".
// Kural: cam ustune cam yok; tek cam katman, icinde secili kapsul. "Saydamligi azalt" aciksa duz yedek.
import SwiftUI

/// Cam tokenlari. rim / rimTop yalniz yedekte (macOS 26 camı kenarini kendisi cizer).
enum Glass {
    static let fill = Color(light: 0xFFFFFF, dark: 0x182024, lightAlpha: 0.60, darkAlpha: 0.52)
    static let solid = Color(light: 0xF7F9FA, dark: 0x1A2226)
    static let rim = Color(light: 0x0D1416, dark: 0xFFFFFF, lightAlpha: 0.08, darkAlpha: 0.10)
    static let rimTop = Color(light: 0xFFFFFF, dark: 0xFFFFFF, lightAlpha: 0.90, darkAlpha: 0.22)
    static let tint = Palette.accent.opacity(0.06)
}

struct GlassGroup<Content: View>: View {
    private let spacing: CGFloat
    private let content: Content

    init(spacing: CGFloat = Space.sm, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    var body: some View {
        if #available(macOS 26, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
    }
}

extension EnvironmentValues {
    /// true: gorunum zaten bir cam yuzeyin (panel) icinde; karolar cam degil duz yuzey cizilir (cam ustune cam yok).
    @Entry var camIcinde = false
}

/// Tek cam yuzey: tum karolar, kartlar ve kapsuller bunu kullanir.
/// Panel camının icinde (`camIcinde`) duz `surfaceRaised` yuzey olur.
struct GlassSurface<S: InsettableShape>: ViewModifier {
    let shape: S
    var interactive = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.camIcinde) private var camIcinde

    func body(content: Content) -> some View {
        if camIcinde {
            content
                .background(Palette.surfaceRaised.opacity(0.72), in: shape)
                .overlay(shape.strokeBorder(Palette.separator.opacity(0.45), lineWidth: 0.5))
        } else if reduceTransparency {
            content
                .background(Glass.solid, in: shape)
                .overlay(shape.strokeBorder(Glass.rim, lineWidth: 1))
        } else if #available(macOS 26, *) {
            content.glassEffect(interactive ? .regular.tint(Glass.tint).interactive() : .regular.tint(Glass.tint), in: shape)
        } else {
            content
                .background(.regularMaterial, in: shape)
                .background(Glass.tint, in: shape)
                .overlay(shape.strokeBorder(Glass.rim, lineWidth: 1))
                .overlay(
                    shape.strokeBorder(Glass.rimTop, lineWidth: 1)
                        .mask(LinearGradient(colors: [.white, .clear], startPoint: .top, endPoint: .init(x: 0.5, y: 0.12)))
                )
        }
    }
}

/// Panel karosu / kart: icerik + ic bosluk + cam. `GlassCard { ... }` tek bilesen.
struct GlassCard<Content: View>: View {
    var radius: CGFloat = Radius.tile
    var padding: CGFloat = Space.md
    var alignment: Alignment = .leading
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: alignment)
            .glassTile(cornerRadius: radius)
    }
}

extension View {
    func glassTile(cornerRadius: CGFloat = Radius.tile) -> some View {
        self.modifier(GlassSurface(shape: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)))
    }

    func glassCapsule(interactive: Bool = false) -> some View {
        self.modifier(GlassSurface(shape: Capsule(style: .continuous), interactive: interactive))
    }
}

struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.7 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Kapsul dugme: birincil (vurgu dolgu + onAccent metin, ekranda tek) ya da ikincil (secim dolgusu).
/// Ikisi ayni yukseklikte. Cam ustune cam olmasin diye cam karo icinde de duz dolgu kullanir.
struct CapsuleButtonStyle: ButtonStyle {
    var prominent = false
    var minHeight: CGFloat = 32
    var expand = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .lineLimit(1)
            .foregroundStyle(prominent ? Palette.onAccent : Palette.text)
            .padding(.horizontal, Space.lg)
            .frame(maxWidth: expand ? .infinity : nil, minHeight: minHeight)
            .background(prominent ? Palette.accent : Palette.selection, in: Capsule(style: .continuous))
            .contentShape(Capsule(style: .continuous))
            .opacity(isEnabled ? 1 : 0.45)
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
