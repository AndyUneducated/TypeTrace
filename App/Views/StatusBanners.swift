import SwiftUI

/// Everything the user may need to act on before or while capturing, in priority order.
struct StatusBanners: View {
    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var state = state
        VStack(spacing: Theme.Spacing.m) {
            if let error = state.storeError {
                Banner(symbol: "exclamationmark.triangle", title: "Data cannot be saved",
                       message: "TypeTrace could not open its database, so nothing is being kept.",
                       tint: Theme.Palette.secondary) {
                    Text(error).font(Theme.Typography.caption).lineLimit(2).frame(maxWidth: 220)
                }
            }
            if !state.inputMonitoringGranted {
                Banner(symbol: "keyboard", title: "Allow Input Monitoring",
                       message: "TypeTrace needs this to count key presses. Turn it on for TypeTrace in System Settings; no keys are sent anywhere.") {
                    Button("Open Settings") { state.requestInputMonitoring() }
                        .buttonStyle(.borderedProminent)
                }
            } else if state.preciseEnabled && !state.accessibilityGranted {
                Banner(symbol: "character.cursor.ibeam", title: "Allow Accessibility for exact counts",
                       message: "With Accessibility, TypeTrace reads what actually reached the screen, so Chinese characters are counted exactly. Without it, counts are estimates.") {
                    VStack(alignment: .trailing, spacing: Theme.Spacing.s) {
                        Button("Allow") { state.requestAccessibility() }.buttonStyle(.borderedProminent)
                        Button("Use estimates") { state.preciseEnabled = false }.buttonStyle(.link)
                    }
                }
            }
            if state.paused {
                Banner(symbol: "pause.circle", title: "Recording is paused",
                       message: "Nothing is being counted until you resume.", tint: .secondary) {
                    Button("Resume") { state.paused = false }
                }
            } else if state.secureInputActive && state.inputMonitoringGranted {
                Banner(symbol: "lock", title: "Paused by a password field",
                       message: "macOS hides typing from every app while a password field is active. Counting resumes on its own.",
                       tint: .secondary) { EmptyView() }
            }
        }
    }
}
