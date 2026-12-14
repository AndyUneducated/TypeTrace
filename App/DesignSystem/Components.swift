import SwiftUI

/// The standard page scaffold: title, optional subtitle, scrolling column of cards.
struct Page<Content: View>: View {
    let title: LocalizedStringKey
    var subtitle: String?
    @ViewBuilder var content: Content

    init(title: LocalizedStringKey, subtitle: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.content = content()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.l) {
                HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.m) {
                    Text(title).font(Theme.Typography.pageTitle)
                    if let subtitle {
                        Text(subtitle).font(Theme.Typography.cardTitle).foregroundStyle(.secondary)
                    }
                }
                content
            }
            .padding(Theme.Spacing.xl)
            .frame(maxWidth: 1100, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.Palette.pageFill)
    }
}

/// A thin horizontal bar showing a share of the largest value.
struct ProportionBar: View {
    let fraction: Double
    var color: Color = Theme.Palette.accent

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.Palette.hairline)
                Capsule().fill(color).frame(width: max(4, geo.size.width * min(1, max(0, fraction))))
            }
        }
        .frame(height: 6)
    }
}

/// "+12% vs yesterday" pill. Neutral colours: more typing is not "good" or "bad".
struct ChangeBadge: View {
    @Environment(\.locale) private var locale
    let current: Int
    let reference: Int
    let label: LocalizedStringKey

    var body: some View {
        if reference > 0 {
            let change = Double(current - reference) / Double(reference)
            HStack(spacing: Theme.Spacing.xs) {
                Image(systemName: change >= 0 ? "arrow.up.right" : "arrow.down.right")
                Text(Format.percent(abs(change), locale: locale)).monospacedDigit()
                Text(label)
            }
            .font(Theme.Typography.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, Theme.Spacing.m)
            .padding(.vertical, Theme.Spacing.xs + 2)
            .background(Theme.Palette.hairline, in: Capsule())
        }
    }
}

/// Explains how much of a figure is estimated rather than read from the screen.
struct EstimateNote: View {
    @Environment(\.locale) private var locale
    let estimated: Int
    let total: Int

    var body: some View {
        HStack(spacing: Theme.Spacing.xs) {
            Image(systemName: "circle.dotted")
            Text(Format.percent(total > 0 ? Double(estimated) / Double(total) : 0, locale: locale)).monospacedDigit()
            Text("estimated from key presses")
        }
        .font(Theme.Typography.caption)
        .foregroundStyle(.secondary)
        .help("Characters TypeTrace could not read from the screen are estimated from the keys you pressed.")
    }
}

private struct EmptyState: ViewModifier {
    let isEmpty: Bool
    let message: LocalizedStringKey

    func body(content: Content) -> some View {
        content
            .opacity(isEmpty ? 0.25 : 1)
            .overlay {
                if isEmpty {
                    Text(message).font(Theme.Typography.caption).foregroundStyle(.secondary)
                }
            }
    }
}

extension View {
    /// Dims the content and shows a short message when there is no data yet.
    func emptyState(_ isEmpty: Bool, _ message: LocalizedStringKey) -> some View {
        modifier(EmptyState(isEmpty: isEmpty, message: message))
    }
}

/// A tinted notice with an optional action, used for permissions and status.
struct Banner<Actions: View>: View {
    let symbol: String
    let title: LocalizedStringKey
    let message: LocalizedStringKey
    var tint: Color = Theme.Palette.accent
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.m) {
            Image(systemName: symbol)
                .font(.system(size: 20))
                .foregroundStyle(tint)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(message).font(Theme.Typography.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: Theme.Spacing.m)
            actions
        }
        .padding(Theme.Spacing.l)
        .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(tint.opacity(0.25)))
    }
}
