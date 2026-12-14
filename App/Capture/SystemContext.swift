import AppKit
import Carbon
import TypeTraceKit

/// The frontmost app and the current input source, cached so the event-tap
/// thread can read them without touching main-thread-only APIs.
final class SystemContext: @unchecked Sendable {
    struct Snapshot: Sendable {
        var bundleID = "unknown"
        var appName = ""
        var pid: pid_t = 0
        var inputSource = InputSource.unknown
    }

    private let lock = NSLock()
    private var value = Snapshot()
    private var observers: [NSObjectProtocol] = []
    private var refreshQueued = false
    private let relay = NotificationRelay()
    /// Called (on the main thread) whenever another app comes to the front.
    private let onAppChange: @Sendable () -> Void

    init(onAppChange: @escaping @Sendable () -> Void) {
        self.onAppChange = onAppChange
    }

    var current: Snapshot { lock.withLock { value } }

    @MainActor func start() {
        refreshApp()
        refreshInputSource()
        let appObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshApp()
                self?.onAppChange()
            }
        }
        // Distributed notifications are held back while an app is in the background
        // unless it asks for immediate delivery, and TypeTrace is almost always in
        // the background. Without this the input source would lag by whole sessions.
        DistributedNotificationCenter.default().addObserver(
            relay, selector: #selector(NotificationRelay.fire),
            name: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
            object: nil, suspensionBehavior: .deliverImmediately)
        relay.handler = { [weak self] in
            MainActor.assumeIsolated {
                self?.refreshInputSource()
                // The system can still report the previous source for a moment.
                for delay in [0.1, 0.4] {
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { self?.refreshInputSource() }
                }
            }
        }
        observers = [appObserver]
    }

    /// Called for every key (any thread): re-reads the input source on the main
    /// thread, at most one read queued at a time. A safety net for switches whose
    /// notification was missed or arrived with stale data.
    func noteKey() {
        let schedule = lock.withLock { () -> Bool in
            if refreshQueued { return false }
            refreshQueued = true
            return true
        }
        guard schedule else { return }
        DispatchQueue.main.async {
            self.lock.withLock { self.refreshQueued = false }
            self.refreshInputSource()
        }
    }

    @MainActor private func refreshApp() {
        guard let app = NSWorkspace.shared.frontmostApplication else { return }
        lock.withLock {
            value.bundleID = app.bundleIdentifier ?? "unknown"
            value.appName = app.localizedName ?? ""
            value.pid = app.processIdentifier
        }
    }

    @MainActor private func refreshInputSource() {
        let source = SystemContext.readInputSource()
        lock.withLock { value.inputSource = source }
    }

    @MainActor static func readInputSource() -> InputSource {
        guard let src = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else { return .unknown }
        func property(_ key: CFString) -> AnyObject? {
            guard let pointer = TISGetInputSourceProperty(src, key) else { return nil }
            return Unmanaged<AnyObject>.fromOpaque(pointer).takeUnretainedValue()
        }
        let id = property(kTISPropertyInputSourceID) as? String ?? "unknown"
        let type = property(kTISPropertyInputSourceType) as? String
        let languages = property(kTISPropertyInputSourceLanguages) as? [String] ?? []
        return InputSource(id: id, kind: kind(id: id, isKeyboardLayout: type == (kTISTypeKeyboardLayout as String),
                                              language: languages.first ?? ""))
    }

    /// The input source right now, read from the system's own preference.
    ///
    /// The Text Input Sources API and its change notification are unreliable in a
    /// background app: both can keep reporting the previous source long after a
    /// switch. The preference `AppleSelectedInputSources` is written by the system
    /// at the moment of switching and can be read from any thread, so it is the
    /// source of truth; the cached API value only supplies details when it agrees.
    func liveInputSource() -> InputSource {
        let cached = current.inputSource
        let domain = "com.apple.HIToolbox" as CFString
        CFPreferencesAppSynchronize(domain)
        guard let list = CFPreferencesCopyAppValue("AppleSelectedInputSources" as CFString, domain) as? [[String: Any]] else {
            return cached
        }
        return SystemContext.inputSource(fromPreference: list, cached: cached) ?? cached
    }

    /// Pure: picks the active keyboard source out of the preference list.
    static func inputSource(fromPreference list: [[String: Any]], cached: InputSource) -> InputSource? {
        for entry in list.reversed() {
            switch entry["InputSourceKind"] as? String {
            case "Keyboard Layout":
                let name = (entry["KeyboardLayout Name"] as? String ?? "layout").filter { $0.isLetter || $0.isNumber }
                // Keep the API's id when it is this same layout, so ids stay stable.
                let cachedName = (cached.id.split(separator: ".").last ?? "").filter { $0.isLetter || $0.isNumber }
                if cached.kind == .latin && cachedName == name { return cached }
                return InputSource(id: "com.apple.keylayout.\(name)", kind: .latin)
            case "Input Mode", "Keyboard Input Method":
                guard let id = (entry["Input Mode"] ?? entry["Bundle ID"]) as? String else { continue }
                if id == cached.id { return cached }
                // An input method we have no details for composes text; assume pinyin for
                // Chinese ones (by far the most common) and a generic composer otherwise.
                let guess = kind(id: id, isKeyboardLayout: false, language: "")
                let lower = id.lowercased()
                let chinese = ["scim", "tcim", "chinese", ".zh", "hans", "hant"].contains(where: lower.contains)
                return InputSource(id: id, kind: guess != .latin ? guess : (chinese ? .pinyin : .otherComposing))
            default:
                continue   // e.g. the dictation / handwriting helper entry
            }
        }
        return nil
    }

    /// Classifies an input source. Pure, so it can be reasoned about on its own.
    static func kind(id: String, isKeyboardLayout: Bool, language: String) -> InputKind {
        if isKeyboardLayout { return .latin }
        let lower = id.lowercased()
        let nonPinyin = ["wubi", "shuangpin", "cangjie", "zhuyin", "stroke", "sucheng", "wbx", "wbh"]
        if nonPinyin.contains(where: lower.contains) { return .otherComposing }
        let pinyin = ["pinyin", "itabc", "sogou", "wetype", "baidu", "rime", "squirrel", "qq"]
        if pinyin.contains(where: lower.contains) { return .pinyin }
        if language.hasPrefix("zh") { return .pinyin }
        if ["ja", "ko", "vi", "th", "hi"].contains(where: language.hasPrefix) { return .otherComposing }
        return .latin
    }
}

/// Selector target for notification APIs that have no closure form.
final class NotificationRelay: NSObject {
    var handler: (() -> Void)?
    @objc func fire() { handler?() }
}
