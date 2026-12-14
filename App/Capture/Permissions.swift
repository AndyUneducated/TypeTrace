import ApplicationServices
import Carbon
import CoreGraphics

/// The two system permissions TypeTrace uses, and secure-input status.
enum Permissions {
    static var inputMonitoring: Bool { CGPreflightListenEventAccess() }
    static var accessibility: Bool { AXIsProcessTrusted() }

    /// Shows the system prompt (first time) and adds TypeTrace to the list in System Settings.
    static func requestInputMonitoring() { _ = CGRequestListenEventAccess() }

    static func requestAccessibility() {
        let key = "AXTrustedCheckOptionPrompt" as CFString
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    /// While a password field has secure input on, the system hides all keys from taps.
    static var secureInputActive: Bool { IsSecureEventInputEnabled() }

    static let inputMonitoringSettingsURL = "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"
    static let accessibilitySettingsURL = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
}
