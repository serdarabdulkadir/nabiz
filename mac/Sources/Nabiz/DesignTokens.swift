// Gorsel dil: koseler, renkler, hareket ve ortak hap secici. Ayrinti: docs/tasarim.md "Gorsel dil".
import SwiftUI
import AppKit

/// Eşmerkezli köşe ölçeği: dış yarıçap = iç yarıçap + padding. Hepsi `.continuous`.
/// Kaynak: docs/tasarim-sistemi.html "Boşluk, köşe, hareket".
enum Radius {
    static let panel: CGFloat = 34    // panel = karo 22 + panel padding 12
    static let tile: CGFloat = 22     // panel karolari
    static let group: CGFloat = 18    // panelde satir gruplari
    static let card: CGFloat = 16     // ayarlarda kart kaplari
    static let control: CGFloat = 12  // simge zemini, alan
    static let row: CGFloat = 10      // kart ici ogeler (kart 16 - 6)
}

/// 4 tabanli bosluk olcegi.
enum Space {
    static let xs: CGFloat = 4
    static let sm: CGFloat = 8      // karo arasi
    static let md: CGFloat = 12     // panel ic boslugu
    static let lg: CGFloat = 16     // kart ic boslugu (en az)
    static let xl: CGFloat = 20
    static let xxl: CGFloat = 24    // bolum arasi
    static let xxxl: CGFloat = 32
}

extension Color {
    /// Iki temali renk: sistem gorunumu (ya da .preferredColorScheme) degisince kendiliginden doner.
    init(light: UInt32, dark: UInt32, lightAlpha: Double = 1, darkAlpha: Double = 1) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua, .accessibilityHighContrastDarkAqua,
                                                     .accessibilityHighContrastAqua]).map {
                $0 == .darkAqua || $0 == .accessibilityHighContrastDarkAqua } ?? false
            let hex = isDark ? dark : light
            return NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: isDark ? darkAlpha : lightAlpha)
        })
    }
}

/// Renk tokenlari (koyu birincil, acik tam karsilik). Renk yalniz anlam icin; tek vurgu zumrut.
enum Palette {
    static let background = Color(light: 0xF2F5F6, dark: 0x0B0F11)
    static let surface = Color(light: 0xFFFFFF, dark: 0x13191C)
    static let surfaceRaised = Color(light: 0xE8EDEF, dark: 0x1B2226)
    static let separator = Color(light: 0xD5DDE0, dark: 0x29333A)
    static let text = Color(light: 0x0D1416, dark: 0xEEF3F4)
    static let textSecondary = Color(light: 0x4E5B61, dark: 0x9CA8AD)
    static let textTertiary = Color(light: 0x5E6B72, dark: 0x808D94)
    static let accent = Color(light: 0x217A50, dark: 0x3EA26B)
    static let onAccent = Color(light: 0xFFFFFF, dark: 0x03170C)
    static let accentSoft = Color(light: 0xDCEBE2, dark: 0x173326)
    /// Basari (sarj, tamamlandi, baglandi): HER ZAMAN simge + metinle birlikte.
    static let success = Color(light: 0x1D63C4, dark: 0x7CB7FF)
    static let warning = Color(light: 0x8A5300, dark: 0xF6BC4E)
    static let critical = Color(light: 0xC02A35, dark: 0xFF8A80)
    static let track = Color(light: 0x0D1416, dark: 0xEEF3F4, lightAlpha: 0.10, darkAlpha: 0.12)
    static let selection = Color(light: 0x0D1416, dark: 0xEEF3F4, lightAlpha: 0.08, darkAlpha: 0.14)

    // Eski adlar (cagiranlar degismeden yeni tokenlara baglanir).
    static let fill = surfaceRaised.opacity(0.7)        // kutu / kart ici dolgu
    static let fillSubtle = surfaceRaised.opacity(0.5)
    static let stroke = separator
    static let charging = success

    /// Halka/deger rengi: kritik, uyari, normalde vurgu (zumrut).
    static func tint(critical: Bool, warning: Bool) -> Color {
        critical ? Self.critical : (warning ? Self.warning : Self.accent)
    }
}

/// Yazi stilleri: arayuz SF Pro, rakamlar SF Rounded + esit genislikli rakam. En kucuk metin 13.
enum NabizFont {
    static let display = Font.system(size: 34, weight: .bold)
    static let title = Font.system(size: 22, weight: .bold)
    static let headline = Font.system(size: 17, weight: .semibold)
    static let rowTitle = Font.system(size: 16, weight: .medium)
    static let body = Font.system(size: 15)
    static let control = Font.system(size: 14, weight: .medium)
    static let controlSelected = Font.system(size: 14, weight: .bold)
    static let caption = Font.system(size: 13).monospacedDigit()
    static let label = Font.system(size: 13, weight: .semibold)
    static let numLarge = Font.system(size: 28, weight: .bold, design: .rounded).monospacedDigit()
    static let ringValue = Font.system(size: 15, weight: .bold, design: .rounded).monospacedDigit()
    static let code = Font.system(size: 36, weight: .bold, design: .rounded).monospacedDigit()
}

enum Thresholds {
    /// CPU / bellek / disk uyari esigi (kritik esikler ayri, mevcut mantikta kalir).
    static let warning = 0.75
}

enum Motion {
    static let springResponse = 0.35
    static let springDamping = 0.82
    static let spring = Animation.spring(response: springResponse, dampingFraction: springDamping)
    static let ring = Animation.smooth(duration: 0.5)
    /// Az hareket: yalniz opaklik, 0,2 sn.
    static let reduced = Animation.easeInOut(duration: 0.2)
    static func spring(reduceMotion: Bool) -> Animation { reduceMotion ? reduced : spring }
}

extension View {
    func roundedDigits(size: CGFloat, weight: Font.Weight = .semibold) -> some View {
        self.font(.system(size: size, weight: weight, design: .rounded)).monospacedDigit()
    }

    func fillBox(radius: CGFloat) -> some View {
        self.background(Palette.fill, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }

    /// Karo basligi / etiket: 13 semibold, ikincil metin.
    func tileLabel() -> some View {
        self.font(NabizFont.label).foregroundStyle(Palette.textSecondary)
    }
}

// MARK: Yonlu gecis

/// Yeni icerik hareket yonunden gelir (kayma + opaklik + hafif blur), eskisi ters yone gider.
/// Az hareket aciksa yalniz opaklik.
struct DirectionalShift: ViewModifier {
    var offset: CGFloat
    var active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func body(content: Content) -> some View {
        content
            .offset(x: active && !reduceMotion ? offset : 0)
            .opacity(active ? 0 : 1)
            .blur(radius: active && !reduceMotion ? 4 : 0)
    }
}

extension AnyTransition {
    /// forward = true: yeni icerik sagdan gelir, eskisi sola gider.
    static func directional(forward: Bool, distance: CGFloat = 16) -> AnyTransition {
        let s: CGFloat = forward ? 1 : -1
        return .asymmetric(
            insertion: .modifier(active: DirectionalShift(offset: distance * s, active: true),
                                 identity: DirectionalShift(offset: 0, active: false)),
            removal: .modifier(active: DirectionalShift(offset: -distance * s, active: true),
                               identity: DirectionalShift(offset: 0, active: false)))
    }
}

// MARK: Hap secici

/// Tek cam kapsul icinde secili kapsul secenekler arasinda kayar (matchedGeometryEffect).
/// Cam ustune cam yok: secili kapsul cam degil, `Palette.selection` dolgusu + ust parlak cizgi.
struct SlidingPillPicker<T: Hashable>: View {
    let options: [T]
    let selection: T
    let title: (T) -> String
    var fontSize: CGFloat? = nil
    var horizontalPadding: CGFloat = 10
    var verticalPadding: CGFloat = 0
    var fill = true
    var minHeight: CGFloat = 0
    /// false: cam karo icinde (cam ustune cam yok) duz iz dolgusu.
    var glass = true
    let onSelect: (T) -> Void

    @Namespace private var ns
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { o in
                let on = o == selection
                Button { onSelect(o) } label: {
                    Text(title(o))
                        .font(fontSize.map { .system(size: $0, weight: on ? .bold : .medium) }
                              ?? (on ? NabizFont.controlSelected : NabizFont.control))
                        .foregroundStyle(on ? Palette.text : Palette.textSecondary)
                        .lineLimit(1)
                        .frame(maxWidth: fill ? .infinity : nil, minHeight: minHeight)
                        .padding(.horizontal, horizontalPadding)
                        .padding(.vertical, verticalPadding)
                        .background {
                            if on {
                                Capsule(style: .continuous).fill(Palette.selection)
                                    .overlay(alignment: .top) {
                                        Capsule(style: .continuous).strokeBorder(Glass.rimTop, lineWidth: 0.5)
                                            .mask(LinearGradient(colors: [.white, .clear], startPoint: .top, endPoint: .center))
                                    }
                                    .matchedGeometryEffect(id: "pill", in: ns)
                            }
                        }
                        .contentShape(Capsule(style: .continuous))
                }
                .buttonStyle(PillPressStyle())
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .modifier(PillTrack(glass: glass))
        .animation(Motion.spring(reduceMotion: reduceMotion), value: selection)
        .sensoryFeedback(.selection, trigger: selection)
    }
}

private struct PillTrack: ViewModifier {
    let glass: Bool
    func body(content: Content) -> some View {
        if glass {
            content.glassCapsule()
        } else {
            content.background(Palette.track.opacity(0.6), in: Capsule(style: .continuous))
        }
    }
}

struct PillPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
