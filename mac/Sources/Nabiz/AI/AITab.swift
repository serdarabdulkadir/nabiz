// Panel > AI sekmesi: her hesap ayrı kart (Nabız glassTile içinde). Kart düzeni AI Limit Tracker'ın kartından uyarlandı
// (c) 2026 Bahadır Nuroğlu, MIT (mac/THIRD_PARTY.md): solda logo + ad + plan + hesap etiketi + tempo rozeti, sağda iki 270° halka.
import SwiftUI
import NabizCore

extension AIProviderID {
    var logo: BrandLogo {
        switch self {
        case .claude: .claude
        case .codex: .openai
        case .cursor: .cursor
        }
    }
}

struct AITab: View {
    var store = AIStore.shared

    var body: some View {
        VStack(spacing: 8) {
            ForEach(store.cards) { account in AIProviderCard(account: account, store: store) }
            HStack {
                if let t = store.dataUpdated {
                    Text("Güncellendi: \(Text(t, style: .time))").font(.system(size: 13)).foregroundStyle(Palette.textSecondary).monospacedDigit()
                }
                Spacer()
                MiniPill(title: store.isRefreshing ? String(localized: "Yenileniyor…") : String(localized: "Yenile"), symbol: "arrow.clockwise", enabled: !store.isRefreshing) {
                    store.refresh(manual: true)
                }
            }
            .padding(.horizontal, 6)
        }
    }
}

/// Seviyeye göre halka rengi (tasarım sistemi: tek vurgu, renk yalnız anlam): normal vurgu, yüksek uyarı, kritik.
private extension AILimit {
    var gaugeColors: [Color] {
        switch level() {
        case 2: [Palette.critical, Palette.critical]
        case 1: [Palette.warning, Palette.warning]
        default: [Palette.accent, Palette.accent]
        }
    }
}

private enum AICountdown {
    /// 24 saat içindeyse saat ("açılış 15:20"), değilse "3 g sonra açılır".
    static func opens(_ date: Date) -> String {
        date.timeIntervalSinceNow < 86_400
            ? String(localized: "açılış \(date.formatted(date: .omitted, time: .shortened))")
            : String(localized: "\(AIText.short(date.timeIntervalSinceNow)) sonra açılır")
    }
}

private struct AIProviderCard: View {
    let account: AIAccount
    var store: AIStore
    @State private var expanded = false

    private static let notice = Palette.warning

    var body: some View {
        let id = account.provider
        let u = store.usage(of: account)
        let front = AIFront.limits(u.limits, history: store.history)
        let multi = store.accounts(for: id).count > 1
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(alignment: .center, spacing: 9) {
                        BrandLogoShape(logo: id.logo).fill(Palette.text).frame(width: 24, height: 24)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(id.name).font(.system(size: 15, weight: .bold))
                            if let sub = subtitle(u) { Text(sub).font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.textSecondary) }
                            if multi {
                                Text(store.label(account))
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .lineLimit(1).fixedSize()
                                    .padding(.horizontal, 5).padding(.vertical, 3)
                                    .background(Palette.fill, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                                    .padding(.top, 3)
                            }
                        }
                    }
                    if let chip = chip(u) { chipView(chip).opacity(u.isStale() ? 0.45 : 1) }
                }
                Spacer(minLength: 4)
                if !front.isEmpty {
                    HStack(spacing: 8) { ForEach(front) { AIRingGauge(limit: $0) } }
                        .opacity(u.isStale() ? 0.45 : 1)
                } else if u.issue == nil {
                    emptyState(u)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            if let issue = u.issue { hint(issue) }
            if expanded && !u.limits.isEmpty {
                VStack(spacing: 8) { ForEach(u.limits) { AIMiniLimitRow(limit: $0) } }.padding(.top, 2)
            }
        }
        .padding(.vertical, 14).padding(.horizontal, Space.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassTile()
        .contentShape(RoundedRectangle(cornerRadius: Radius.tile, style: .continuous))
        .onTapGesture { if !u.limits.isEmpty { withAnimation(Motion.spring) { expanded.toggle() } } }
        .help(u.limits.isEmpty ? "" : (expanded ? String(localized: "Gizle") : String(localized: "Tüm limitler")))
    }

    /// Plan (büyük harf); eski veride "· 12 dk önce".
    private func subtitle(_ u: AIProviderUsage) -> String? {
        var parts: [String] = []
        if let plan = u.plan { parts.append(plan.uppercased()) }
        if u.isStale(), let at = u.updatedAt { parts.append(String(localized: "\(AIText.countdown(Date().timeIntervalSince(at))) önce")) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private struct Chip { let text: String; let color: Color }

    /// Doldu (kırmızı) > "Bu hızla X'te tükenir" (mor; %90+ kırmızı) > not.
    private func chip(_ u: AIProviderUsage) -> Chip? {
        if let full = u.limits.filter({ $0.percent() >= 100 }).min(by: { ($0.resetsAt ?? .distantFuture) < ($1.resetsAt ?? .distantFuture) }) {
            return Chip(text: String(localized: "Doldu") + (full.resetsAt.map { " · \(AICountdown.opens($0))" } ?? ""), color: Palette.critical)
        }
        guard let (limit, eta) = u.limits.compactMap({ l in l.timeToFull().map { (l, $0) } }).min(by: { $0.1 < $1.1 }) else {
            return u.note.map { Chip(text: $0, color: Palette.text) }
        }
        return Chip(text: String(localized: "Bu hızla \(AIText.within(eta)) tükenir"), color: limit.percent() >= 90 ? Palette.critical : Self.notice)
    }

    private func chipView(_ chip: Chip) -> some View {
        Text(chip.text)
            .font(.system(size: 10.5, weight: .semibold)).foregroundStyle(chip.color)
            .lineLimit(1).minimumScaleFactor(0.8)
            .padding(.horizontal, 5).padding(.vertical, 3)
            .background(chip.color.opacity(0.13), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }

    @ViewBuilder
    private func emptyState(_ u: AIProviderUsage) -> some View {
        if case .ok = u.state {
            VStack(alignment: .trailing, spacing: 3) {
                Image(systemName: "checkmark.circle").font(.system(size: 18))
                Text("Henüz kullanılmadı").font(.system(size: 13, weight: .semibold))
                Text("Tüm limitler boş").font(.system(size: 13.5)).foregroundStyle(Palette.textSecondary)
            }
            .multilineTextAlignment(.trailing)
        } else {
            Text("Yükleniyor…").font(.system(size: 13)).foregroundStyle(Palette.textSecondary)
        }
    }

    /// Sebep cümlesi + tek düzeltme düğmesi.
    private func hint(_ issue: AIIssue) -> some View {
        HStack(spacing: 7) {
            Circle().fill(issue.action == nil ? Palette.textSecondary : Palette.warning).frame(width: 7, height: 7)
            Text(issue.text).font(.system(size: 13, weight: .medium)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            if let title = issue.actionTitle, let action = issue.action {
                MiniPill(title: title) { store.perform(action, for: account) }
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 7)
        .background(Palette.fill, in: RoundedRectangle(cornerRadius: Radius.row, style: .continuous))
    }
}

/// 270° halka: ortada yüzde, altında limit adı ve sıfırlanmaya kalan süre.
private struct AIRingGauge: View {
    let limit: AILimit
    private let size: CGFloat = 46
    private let line: CGFloat = 6

    var body: some View {
        let p = limit.percent()
        let fraction = min(max(p / 100, 0), 1)
        VStack(spacing: 1) {
            ZStack {
                Group {
                    Circle().trim(from: 0, to: 0.75).stroke(Palette.track, style: StrokeStyle(lineWidth: line, lineCap: .round))
                    Circle().trim(from: 0, to: 0.75 * max(fraction, 0.012))
                        .stroke(LinearGradient(colors: limit.gaugeColors, startPoint: .bottomLeading, endPoint: .topTrailing),
                                style: StrokeStyle(lineWidth: line, lineCap: .round))
                        .animation(.spring(response: 0.5, dampingFraction: 0.75), value: fraction)
                }
                .rotationEffect(.degrees(135))   // sol alttan başlar, saat yönünde dolar
                .padding(line / 2)
                Text(Dil.yuzde(Int(p.rounded())))
                    .font(.system(size: p.rounded() >= 100 ? 10.5 : 12.5, weight: .semibold, design: .rounded))
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                    .frame(maxWidth: size - line * 2 - 4)
                    .contentTransition(.numericText())
            }
            .frame(width: size, height: size)
            Text(limit.short ?? limit.label).font(.system(size: 13.5, weight: .medium)).lineLimit(1)
            // İkinci satır her halkada dolu: yan yana halkalar aynı hizada kalsın
            Text(limit.didReset() ? String(localized: "yenilendi") : limit.resetsAt.map { AIText.countdown($0.timeIntervalSinceNow) } ?? limit.caption ?? " ")
                .font(.system(size: 10)).foregroundStyle(Palette.textSecondary).lineLimit(1)
        }
        .frame(width: 62)
    }
}

/// Açılan listedeki tek limit: ad + yüzde, ince çubuk, sıfırlanma süresi.
private struct AIMiniLimitRow: View {
    let limit: AILimit

    var body: some View {
        let p = limit.percent()
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(limit.label).font(.system(size: 13, weight: .medium)).lineLimit(1)
                Spacer()
                Text(Dil.yuzde(Int(p.rounded()))).font(.system(size: 13, weight: .semibold)).monospacedDigit()
            }
            GeometryReader { geo in
                Capsule().fill(Palette.track)
                    .overlay(alignment: .leading) {
                        Capsule()
                            .fill(LinearGradient(colors: limit.gaugeColors, startPoint: .leading, endPoint: .trailing))
                            .frame(width: geo.size.width * CGFloat(min(1, max(0, p / 100))))
                    }
            }
            .frame(height: 5)
            if limit.didReset() {
                Text("Yenilendi, yeni veri bekleniyor").font(.system(size: 13)).foregroundStyle(Palette.textSecondary)
            } else if let reset = limit.resetsAt {
                Text("\(AIText.countdown(reset.timeIntervalSinceNow)) sonra sıfırlanır").font(.system(size: 13)).foregroundStyle(Palette.textSecondary)
            }
        }
    }
}
