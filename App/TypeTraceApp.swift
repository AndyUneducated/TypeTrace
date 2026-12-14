import SwiftUI

@main
struct TypeTraceApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("TypeTrace", id: WindowID.main) {
            MainWindow()
                .onAppear { AppDelegate.setDockVisible(true) }
                .onDisappear { AppDelegate.setDockVisible(false) }
        }
        .defaultSize(width: 1000, height: 660)

        MenuBarExtra {
            MenuBarPanel()
        } label: {
            Image(systemName: "character.cursor.ibeam")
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

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

struct MenuBarPanel: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            Text("TypeTrace").font(Theme.Typography.cardTitle).foregroundStyle(.secondary)
            Button("Open TypeTrace") { openWindow(id: WindowID.main) }
            Divider()
            Button("Quit") { NSApp.terminate(nil) }
        }
        .padding(Theme.Spacing.l)
        .frame(width: 260, alignment: .leading)
    }
}
