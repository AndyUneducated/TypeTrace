import SwiftUI

/// The one container style used for every grouped block of content.
struct Card<Content: View>: View {
    var title: LocalizedStringKey?
    @ViewBuilder var content: Content

    init(_ title: LocalizedStringKey? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            if let title {
                Text(title)
                    .font(Theme.Typography.cardTitle)
                    .foregroundStyle(.secondary)
            }
            content
        }
        .padding(Theme.Spacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.Palette.cardFill, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                .strokeBorder(Theme.Palette.hairline)
        )
    }
}

/// A labelled figure: small caption above a rounded number.
struct Metric: View {
    let label: LocalizedStringKey
    let value: String
    var estimated = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            Text(label)
                .font(Theme.Typography.caption)
                .foregroundStyle(.secondary)
            Text(estimated ? "≈ \(value)" : value)
                .font(Theme.Typography.figure)
                .foregroundStyle(estimated ? .secondary : .primary)
        }
    }
}
