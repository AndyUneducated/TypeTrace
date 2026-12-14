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
        let inputObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
            object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshInputSource() }
        }
        observers = [appObserver, inputObserver]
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
