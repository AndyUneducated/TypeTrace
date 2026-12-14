import SwiftUI

struct SettingsView: View {
    @Environment(AppState.self) private var state
    @Environment(\.locale) private var locale
    @State private var diagnostics: [CaptureController.Diagnostic] = []

    var body: some View {
        @Bindable var state = state
        Page(title: "Settings") {
            Card("General") {
                SettingRow("Launch at login", "Start counting as soon as you log in.") {
                    Toggle("", isOn: $state.launchAtLogin).labelsHidden()
                }
                Divider()
                SettingRow("Language", "Follows macOS unless you choose otherwise.") {
                    Picker("", selection: $state.language) {
                        Text("System").tag(AppState.Language.system)
                        Text(verbatim: "English").tag(AppState.Language.en)
                        Text(verbatim: "简体中文").tag(AppState.Language.zhHans)
                    }
                    .labelsHidden()
                    .frame(width: 160)
                }
                Divider()
                SettingRow("Pause recording", "Stop counting until you turn this off.") {
                    Toggle("", isOn: $state.paused).labelsHidden()
                }
            }
            Card("Work hours") {
                SettingRow("Working day", "Typing outside these hours is shown as after-hours on the Workload page.") {
                    HStack(spacing: Theme.Spacing.s) {
                        Picker("", selection: $state.workStartHour) {
                            ForEach(0..<24, id: \.self) { Text(verbatim: "\($0):00").tag($0) }
                        }
                        .labelsHidden().frame(width: 84)
                        Text(verbatim: "–")
                        Picker("", selection: $state.workEndHour) {
                            ForEach(1..<25, id: \.self) { Text(verbatim: "\($0):00").tag($0) }
                        }
                        .labelsHidden().frame(width: 84)
                    }
                }
            }
            Card("Capture") {
                SettingRow("Exact counts (Accessibility)",
                           "Read what reached the screen instead of estimating from key presses.") {
                    Toggle("", isOn: $state.preciseEnabled).labelsHidden()
                }
                Divider()
                SettingRow("Record typed text",
                           "Keep the text you type, encrypted on this Mac. Off by default; pasted text and passwords are never kept.") {
                    Toggle("", isOn: $state.recordContent).labelsHidden()
                }
                .disabled(!state.preciseEnabled || !state.accessibilityGranted)
                Divider()
                SettingRow("Exact counts in Chrome-based browsers",
                           "Asks Chromium apps to expose their text. May slightly change how their windows behave.") {
                    Toggle("", isOn: $state.forceChromium).labelsHidden()
                }
                .disabled(!state.preciseEnabled)
            }
            DataSettings()
            Card("Permissions") {
                PermissionRow(name: "Input Monitoring", granted: state.inputMonitoringGranted) {
                    state.requestInputMonitoring()
                }
                Divider()
                PermissionRow(name: "Accessibility", granted: state.accessibilityGranted) {
                    state.requestAccessibility()
                    state.open(Permissions.accessibilitySettingsURL)
                }
            }
            Card("Capture diagnostics") {
                Text("Which layer is in effect for each app you typed in since launch.")
                    .font(Theme.Typography.caption).foregroundStyle(.secondary)
                if diagnostics.isEmpty {
                    Text("Type somewhere to see it here.").font(Theme.Typography.caption).foregroundStyle(.tertiary)
                }
                ForEach(diagnostics) { item in
                    HStack {
                        Text(item.appName.isEmpty ? item.bundleID : item.appName)
                        Spacer()
                        Label(item.reason.label, systemImage: item.reason == .exact ? "checkmark.circle.fill" : "circle.dotted")
                            .foregroundStyle(item.reason == .exact ? Theme.Palette.positive : .secondary)
                    }
                    .font(Theme.Typography.caption)
                }
            }
        }
        .task(id: state.revision) { diagnostics = state.diagnostics() }
    }
}

extension AccessibilityReader.Reason {
    var label: LocalizedStringKey {
        switch self {
        case .exact: "Exact"
        case .terminal: "Estimate · terminal"
        case .noFocus: "Estimate · app exposes no focus"
        case .notText: "Estimate · not a text field"
        case .tooLarge: "Estimate · document too large"
        case .noValue: "Estimate · text not readable"
        case .secure: "Not recorded · password field"
        }
    }
}

struct SettingRow<Control: View>: View {
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    @ViewBuilder var control: Control

    init(_ title: LocalizedStringKey, _ detail: LocalizedStringKey, @ViewBuilder control: () -> Control) {
        self.title = title
        self.detail = detail
        self.control = control()
    }

    var body: some View {
        HStack(alignment: .center, spacing: Theme.Spacing.l) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(Theme.Typography.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            control
        }
    }
}

struct PermissionRow: View {
    let name: LocalizedStringKey
    let granted: Bool
    let request: () -> Void

    var body: some View {
        HStack {
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.circle")
                .foregroundStyle(granted ? Theme.Palette.positive : Theme.Palette.secondary)
            Text(name)
            Spacer()
            if granted {
                Text("Granted").font(Theme.Typography.caption).foregroundStyle(.secondary)
            } else {
                Button("Open Settings", action: request)
            }
        }
    }
}
