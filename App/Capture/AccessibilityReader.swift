import ApplicationServices
import Foundation
import TypeTraceKit

/// Reads the text of the focused element through the Accessibility API.
/// Confined to the capture queue.
final class AccessibilityReader {
    struct Reading {
        var snapshot: FieldSnapshot
        /// Why the precise layer could not be used, for the diagnostics page.
        var reason: Reason
    }

    enum Reason: String, Sendable {
        case exact, terminal, noFocus, notText, tooLarge, noValue, secure
    }

    /// Terminals expose their whole scrollback as the field value, so command
    /// output would look like typing. They always use the estimate.
    static let terminals: Set<String> = [
        "com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "net.kovidgoyal.kitty",
        "com.github.wez.wezterm", "io.alacritty", "org.alacritty", "com.mitchellh.ghostty", "co.zeit.hyper",
    ]

    static let maxCharacters = 65_536
    private static let textRoles: Set<String> = [
        kAXTextFieldRole as String, kAXTextAreaRole as String, kAXComboBoxRole as String,
    ]

    private var lastElement: AXUIElement?
    private var elementCounter = 0
    private var preparedPIDs: Set<pid_t> = []

    func read(pid: pid_t, bundleID: String, forceChromium: Bool) -> Reading {
        if AccessibilityReader.terminals.contains(bundleID) {
            return Reading(snapshot: .unavailable, reason: .terminal)
        }
        let app = AXUIElementCreateApplication(pid)
        // Bound every call: a hung app must never stall the capture queue.
        AXUIElementSetMessagingTimeout(app, 0.1)
        if preparedPIDs.insert(pid).inserted {
            // Electron apps build their accessibility tree only when asked. Harmless elsewhere.
            AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            if forceChromium {
                AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
            }
        }

        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else {
            return Reading(snapshot: .unavailable, reason: .noFocus)
        }
        let element = focused as! AXUIElement
        AXUIElementSetMessagingTimeout(element, 0.1)

        if string(element, kAXSubroleAttribute) == (kAXSecureTextFieldSubrole as String) {
            return Reading(snapshot: .secure, reason: .secure)
        }
        guard let role = string(element, kAXRoleAttribute), AccessibilityReader.textRoles.contains(role) else {
            return Reading(snapshot: .unavailable, reason: .notText)
        }
        var count: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXNumberOfCharactersAttribute as CFString, &count) == .success,
           let n = count as? Int, n > AccessibilityReader.maxCharacters {
            return Reading(snapshot: .unavailable, reason: .tooLarge)
        }
        guard let text = string(element, kAXValueAttribute) else {
            return Reading(snapshot: .unavailable, reason: .noValue)
        }
        if text.utf16.count > AccessibilityReader.maxCharacters {
            return Reading(snapshot: .unavailable, reason: .tooLarge)
        }

        if let last = lastElement, CFEqual(last, element) {
            // Same element as last time: keep its id so the engine can diff.
        } else {
            lastElement = element
            elementCounter += 1
        }
        return Reading(snapshot: .text(elementID: "\(pid)-\(elementCounter)", text: text), reason: .exact)
    }

    func forget(pid: pid_t) {
        preparedPIDs.remove(pid)
    }

    private func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }
}
