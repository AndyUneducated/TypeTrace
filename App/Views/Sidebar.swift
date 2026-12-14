import SwiftUI

enum Route: String, CaseIterable, Identifiable {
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

    static let primary: [Route] = [.today, .trends, .workload, .apps, .keyboard, .content, .reports]
}

struct MainWindow: View {
    @Environment(AppState.self) private var state
    @State private var page: Route

    private let startUnlocked: Bool
    private let reportTab: ReportsView.Tab

    init(initial: Route = .today, unlocked: Bool = false, reportTab: ReportsView.Tab = .summary) {
        _page = State(initialValue: initial)
        startUnlocked = unlocked
        self.reportTab = reportTab
    }

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(selection: $page)
            Divider().ignoresSafeArea()
            Group {
                switch page {
                case .today: TodayView()
                case .trends: TrendsView()
                case .workload: WorkloadView()
                case .apps: AppsView()
                case .keyboard: KeyboardView()
                case .content: ContentView(startUnlocked: startUnlocked)
                case .reports: ReportsView(initialTab: reportTab)
                case .settings: SettingsView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 900, minHeight: 580)
        .onChange(of: state.requestedRoute) { _, route in
            if let route {
                page = route
                state.requestedRoute = nil
            }
        }
        .background(Theme.Palette.pageFill)
        .toggleStyle(.switch)
        .ignoresSafeArea(.container, edges: .top)
    }
}

/// The navigation column. Custom-drawn so it looks identical in every context.
struct Sidebar: View {
    @Binding var selection: Route

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: Theme.Spacing.s) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 26, height: 26)
                Text(verbatim: "TypeTrace").font(.system(size: 14, weight: .semibold))
            }
            .padding(.horizontal, Theme.Spacing.s)
            .padding(.bottom, Theme.Spacing.l)
            ForEach(Route.primary) { route in row(route) }
            Spacer()
            row(.settings)
        }
        .padding(.horizontal, Theme.Spacing.m)
        .padding(.top, 52)
        .padding(.bottom, Theme.Spacing.l)
        .frame(width: 196)
        .frame(maxHeight: .infinity)
        .background(Theme.Palette.sidebarFill)
    }

    private func row(_ route: Route) -> some View {
        let selected = selection == route
        return Button {
            selection = route
        } label: {
            HStack(spacing: Theme.Spacing.m) {
                Image(systemName: route.symbol)
                    .frame(width: 18)
                    .foregroundStyle(selected ? Theme.Palette.accent : .secondary)
                Text(route.title)
                    .foregroundStyle(selected ? .primary : .secondary)
                Spacer()
            }
            .font(.system(size: 13, weight: selected ? .semibold : .regular))
            .padding(.horizontal, Theme.Spacing.s)
            .padding(.vertical, 7)
            .background(selected ? Theme.Palette.accent.opacity(0.14) : .clear,
                        in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
