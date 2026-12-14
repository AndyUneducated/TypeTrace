import SwiftUI
import TypeTraceKit

struct AppsView: View {
    @Environment(AppState.self) private var state
    @Environment(\.locale) private var locale
    @State private var apps: [AppTotal] = []
    @State private var edits = 0

    private struct Key: Equatable { var range: TimeRange; var revision: Int; var edits: Int }

    var body: some View {
        Page(title: "Apps") {
            RangeBar()
            Card {
                let total = max(1, apps.reduce(0) { $0 + $1.chars })
                HStack {
                    Text("App").frame(maxWidth: .infinity, alignment: .leading)
                    Text("Category").frame(width: 130, alignment: .leading)
                    Text("Characters").frame(width: 190, alignment: .trailing)
                    Text("Typing time").frame(width: 90, alignment: .trailing)
                    Text("Speed").frame(width: 60, alignment: .trailing)
                    Text("Corrected").frame(width: 80, alignment: .trailing)
                }
                .font(Theme.Typography.caption).foregroundStyle(.secondary)
                Divider()
                ForEach(apps) { app in
                    HStack {
                        HStack(spacing: Theme.Spacing.s) {
                            AppIcon(bundleID: app.bundleID)
                            Text(app.displayName).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Menu {
                            ForEach(AppCategory.allCases, id: \.self) { category in
                                Button {
                                    try? state.store.setAppCategory(bundleID: app.bundleID, category: category)
                                    edits += 1
                                } label: { Text(category.title) }
                            }
                        } label: {
                            HStack(spacing: Theme.Spacing.xs) {
                                Circle().fill(app.category.color).frame(width: 8, height: 8)
                                Text(app.category.title)
                            }
                        }
                        .menuStyle(.borderlessButton)
                        .frame(width: 130, alignment: .leading)
                        HStack(spacing: Theme.Spacing.s) {
                            ProportionBar(fraction: Double(app.chars) / Double(max(1, apps.first?.chars ?? 1)), color: app.category.color)
                                .frame(width: 70)
                            Text(Format.number(app.chars, locale: locale)).frame(width: 64, alignment: .trailing)
                            Text(Format.percent(Double(app.chars) / Double(total), locale: locale))
                                .foregroundStyle(.secondary).frame(width: 40, alignment: .trailing)
                        }
                        .frame(width: 190, alignment: .trailing)
                        Text(Format.duration(ms: app.activeMs, locale: locale)).frame(width: 90, alignment: .trailing)
                        Text(Format.number(Format.speed(chars: app.chars, activeMs: app.activeMs), locale: locale))
                            .frame(width: 60, alignment: .trailing)
                        Text(Format.percent(app.keystrokes > 0 ? Double(app.backspaces) / Double(app.keystrokes) : 0, locale: locale))
                            .frame(width: 80, alignment: .trailing)
                    }
                    .font(.system(size: 13)).monospacedDigit()
                    .padding(.vertical, 2)
                }
                if apps.isEmpty {
                    Text("No typing in this period").font(Theme.Typography.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 120)
                }
            }
            Text("Categories are guessed from the app; choose another from the menu and TypeTrace remembers it.")
                .font(Theme.Typography.caption).foregroundStyle(.tertiary)
        }
        .task(id: Key(range: state.range, revision: state.revision, edits: edits)) {
            apps = (try? state.store.apps(from: state.range.from, to: state.range.to)) ?? []
        }
    }
}

/// The app's real icon when it is installed, a neutral glyph otherwise.
struct AppIcon: View {
    let bundleID: String

    var body: some View {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 20, height: 20)
        } else {
            Image(systemName: "app.dashed").frame(width: 20, height: 20).foregroundStyle(.secondary)
        }
    }
}
