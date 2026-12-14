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
    func applicationDidFinishLaunching(_ notification: Notification) {
        if let i = CommandLine.arguments.firstIndex(of: "--screenshots"), CommandLine.arguments.count > i + 1 {
            let directory = CommandLine.arguments[i + 1]
            Task { @MainActor in
                await Screenshotter.run(state: AppState.shared, directory: directory)
                NSApp.terminate(nil)
            }
            return
        }
        // TypeTrace lives in the menu bar. It shows in the Dock only while one of
        // its own windows is open, so watch windows rather than SwiftUI view lifetimes.
        let center = NotificationCenter.default
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didBecomeMainNotification,
                     NSWindow.willCloseNotification, NSApplication.didUnhideNotification,
                     NSApplication.didHideNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { note in
                let closing = name == NSWindow.willCloseNotification ? note.object as? NSWindow : nil
                MainActor.assumeIsolated { AppDelegate.updateDock(closing: closing) }
            }
        }
        // The first window may already be up before the observers were added.
        DispatchQueue.main.async { AppDelegate.updateDock(closing: nil) }
        // Started at login: stay out of the way, no window.
        let event = NSAppleEventManager.shared().currentAppleEvent
        if event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem {
            AppDelegate.launchedAtLogin = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                for window in NSApp.windows where AppDelegate.isAppWindow(window) { window.close() }
                AppDelegate.launchedAtLogin = false
                AppDelegate.updateDock(closing: nil)
            }
        }
    }

    /// Brings the main window to the front whatever state the app is in: started
    /// hidden or in the background, window ordered out, or no Dock icon yet.
    @MainActor static func showMainWindow() {
        // Next run-loop turn, so a window SwiftUI is just creating exists by then.
        DispatchQueue.main.async {
            NSApp.unhide(nil)
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
            for window in NSApp.windows where isAppWindow(window) {
                if window.isMiniaturized { window.deminiaturize(nil) }
                window.makeKeyAndOrderFront(nil)
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MainActor.assumeIsolated { AppDelegate.showMainWindow() }
        return true
    }

    @MainActor static func isAppWindow(_ window: NSWindow) -> Bool {
        window.level == .normal && window.canBecomeMain && !(window is NSPanel)
    }

    /// True for the first moments after a login launch, while the window SwiftUI
    /// opens by default is being closed again: no Dock icon, no stealing focus.
    @MainActor static var launchedAtLogin = false

    @MainActor static func updateDock(closing: NSWindow?) {
        if launchedAtLogin { return }
        let hasWindow = NSApp.windows.contains {
            $0 !== closing && isAppWindow($0) && ($0.isVisible || $0.isMiniaturized)
        }
        let policy: NSApplication.ActivationPolicy = hasWindow ? .regular : .accessory
        guard NSApp.activationPolicy() != policy else { return }
        NSApp.setActivationPolicy(policy)
        if hasWindow { NSApp.activate(ignoringOtherApps: true) }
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
                    AppDelegate.showMainWindow()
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
