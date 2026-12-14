import SwiftUI
import TypeTraceKit

@main
struct TypeTraceApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var state = AppState.shared

    var body: some Scene {
        Window("TypeTrace", id: WindowID.main) {
            MainWindow()
                .environment(state)
                .environment(\.locale, state.locale)
                .onAppear { AppDelegate.setDockVisible(true) }
                .onDisappear { AppDelegate.setDockVisible(false) }
        }
        .defaultSize(width: 1040, height: 720)
        .windowStyle(.hiddenTitleBar)

        MenuBarExtra {
            MenuBarPanel()
                .environment(state)
                .environment(\.locale, state.locale)
        } label: {
            MenuBarLabel().environment(state)
        }
        .menuBarExtraStyle(.window)
    }
}

enum WindowID {
    static let main = "main"
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// TypeTrace lives in the menu bar; it only shows in the Dock while its window is open.
    @MainActor static func setDockVisible(_ visible: Bool) {
        NSApp.setActivationPolicy(visible ? .regular : .accessory)
        if visible { NSApp.activate(ignoringOtherApps: true) }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let i = CommandLine.arguments.firstIndex(of: "--screenshots"), CommandLine.arguments.count > i + 1 {
            let directory = CommandLine.arguments[i + 1]
            Task { @MainActor in
                await Screenshotter.run(state: AppState.shared, directory: directory)
                NSApp.terminate(nil)
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

/// Today's count next to the icon in the menu bar.
struct MenuBarLabel: View {
    @Environment(AppState.self) private var state
    @State private var chars = 0

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: state.paused ? "pause.circle" : "character.cursor.ibeam")
            Text(chars.formatted(.number.notation(.compactName)))
        }
        .task(id: state.revision) {
            chars = ((try? state.store.totals(from: Day.start(), to: Day.start() + 86400)) ?? .init()).chars.total
        }
    }
}

struct MenuBarPanel: View {
    @Environment(AppState.self) private var state
    @Environment(\.locale) private var locale
    @Environment(\.openWindow) private var openWindow
    @State private var today = Store.Totals()

    var body: some View {
        @Bindable var state = state
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            Text("Today").font(Theme.Typography.cardTitle).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.s) {
                Text(Format.number(today.chars.total, locale: locale))
                    .font(.system(size: 34, weight: .semibold, design: .rounded).monospacedDigit())
                Text("characters").font(Theme.Typography.caption).foregroundStyle(.secondary)
            }
            HStack(spacing: Theme.Spacing.l) {
                Metric(label: "Typing time", value: Format.duration(ms: today.activeMs, locale: locale))
                Metric(label: "Corrections", value: Format.number(today.backspaces, locale: locale))
            }
            if !state.inputMonitoringGranted {
                Label("Input Monitoring is off", systemImage: "exclamationmark.triangle")
                    .font(Theme.Typography.caption).foregroundStyle(Theme.Palette.secondary)
            }
            Divider()
            Toggle("Pause recording", isOn: $state.paused)
            HStack {
                Button("Open TypeTrace") {
                    openWindow(id: WindowID.main)
                    NSApp.activate(ignoringOtherApps: true)
                }
                .buttonStyle(.borderedProminent)
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
        }
        .padding(Theme.Spacing.l)
        .frame(width: 280, alignment: .leading)
        .task(id: state.revision) {
            today = (try? state.store.totals(from: Day.start(), to: Day.start() + 86400)) ?? .init()
        }
    }
}
