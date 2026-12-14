import SwiftUI

/// The single source of visual constants. Views never hard-code spacing, radii,
/// fonts or colours; they take them from here so every page looks the same.
enum Theme {
    enum Spacing {
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 20
        static let xl: CGFloat = 32
    }

    enum Radius {
        static let card: CGFloat = 14
        static let control: CGFloat = 8
    }

    enum Palette {
        static let accent = Color.accentColor
        /// Second series in charts and "deleted / corrected" quantities.
        static let secondary = Color(red: 0.96, green: 0.55, blue: 0.36)
        static let positive = Color(red: 0.24, green: 0.70, blue: 0.52)
        static let cardFill = Color(nsColor: .controlBackgroundColor)
        static let pageFill = Color(nsColor: .windowBackgroundColor)
        static let sidebarFill = Color.primary.opacity(0.035)
        static let hairline = Color.primary.opacity(0.08)
        /// Ordered palette for categorical charts (apps, categories).
        static let series: [Color] = [
            accent,
            Color(red: 0.25, green: 0.68, blue: 0.80),
            positive,
            Color(red: 0.95, green: 0.72, blue: 0.30),
            secondary,
            Color(red: 0.78, green: 0.47, blue: 0.82),
            Color.gray,
        ]
    }

    enum Typography {
        /// The one big number at the top of each page.
        static let hero = Font.system(size: 56, weight: .semibold, design: .rounded).monospacedDigit()
        static let figure = Font.system(size: 22, weight: .semibold, design: .rounded).monospacedDigit()
        static let pageTitle = Font.system(size: 22, weight: .semibold)
        static let cardTitle = Font.system(size: 13, weight: .medium)
        static let caption = Font.system(size: 12)
    }
}
