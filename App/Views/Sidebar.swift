import SwiftUI

enum Page: String, CaseIterable, Identifiable {
    case today, trends, workload, apps, keyboard, content, reports, settings

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .today: "Today"
        case .trends: "Trends"
        case .workload: "Workload"
        case .apps: "Apps"
        case .keyboard: "Keyboard"
        case .content: "Content"
        case .reports: "Reports"
        case .settings: "Settings"
        }
    }

    var symbol: String {
        switch self {
        case .today: "sun.max"
        case .trends: "chart.line.uptrend.xyaxis"
        case .workload: "briefcase"
        case .apps: "square.grid.2x2"
        case .keyboard: "keyboard"
        case .content: "lock.doc"
        case .reports: "doc.text.image"
        case .settings: "gearshape"
        }
    }

    static let primary: [Page] = [.today, .trends, .workload, .apps, .keyboard, .content, .reports]
}

struct MainWindow: View {
    @State private var page: Page? = .today

    var body: some View {
        NavigationSplitView {
            List(selection: $page) {
                Section {
                    ForEach(Page.primary) { page in
                        Label(page.title, systemImage: page.symbol).tag(page)
                    }
                }
                Section {
                    Label(Page.settings.title, systemImage: Page.settings.symbol).tag(Page.settings)
                }
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 240)
        } detail: {
            PagePlaceholder(page: page ?? .today)
        }
        .frame(minWidth: 860, minHeight: 560)
    }
}

/// Stand-in until each page is built in its milestone.
struct PagePlaceholder: View {
    let page: Page

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.l) {
                Text(page.title).font(Theme.Typography.pageTitle)
                Card {
                    Label("Coming soon", systemImage: page.symbol)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(Theme.Spacing.xl)
        }
        .background(Theme.Palette.pageFill)
    }
}
