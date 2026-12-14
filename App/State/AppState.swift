import AppKit
import Observation
import ServiceManagement
import SwiftUI
import TypeTraceKit

/// The app's single source of truth for the UI: settings, permission status
/// and a revision counter that ticks whenever new data has been written.
@MainActor
@Observable
final class AppState {
    enum Language: String, CaseIterable, Identifiable {
        case system, en, zhHans = "zh-Hans"
        var id: String { rawValue }
    }

    static let shared = AppState()
    /// `--demo` shows deterministic sample data and captures nothing.
    static let isDemo = CommandLine.arguments.contains("--demo")

    let store: Store
    @ObservationIgnored private var controller: CaptureController?
    @ObservationIgnored private var statusTimer: Timer?
    @ObservationIgnored private let defaults = UserDefaults.standard

    /// Today's local day number; changes at midnight so "today" views reload.
    private(set) var todayNumber = Series.dayNumber(Date())
    /// Bumped after every write; views re-query when it changes.
    private(set) var revision = 0
    private(set) var inputMonitoringGranted = false
    private(set) var accessibilityGranted = false
    private(set) var secureInputActive = false
    private(set) var isCapturing = false
    private(set) var storeError: String?

    var preciseEnabled: Bool { didSet { save("preciseEnabled", preciseEnabled); pushOptions() } }
    var recordContent: Bool { didSet { save("recordContent", recordContent); pushOptions() } }
    var paused: Bool { didSet { save("paused", paused); pushOptions() } }
    var forceChromium: Bool { didSet { save("forceChromium", forceChromium); pushOptions() } }
    var workStartHour: Int { didSet { defaults.set(workStartHour, forKey: "workStartHour") } }
    var workEndHour: Int { didSet { defaults.set(workEndHour, forKey: "workEndHour") } }
    var retention: Retention { didSet { defaults.set(retention.rawValue, forKey: "retentionDays"); applyRetention() } }
    @ObservationIgnored var cachedCipher: ContentCipher?
    /// Set by a page that wants the window to show another page.
    var requestedRoute: Route?
    /// The period the analysis pages are showing.
    var range = TimeRange()
    var language: Language { didSet { defaults.set(language.rawValue, forKey: "language") } }
    var launchAtLogin: Bool {
        didSet {
            guard launchAtLogin != oldValue else { return }
            guard launchAtLogin != (SMAppService.mainApp.status == .enabled) else { return }
            do {
                if launchAtLogin { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                NSLog("TypeTrace: launch at login failed: \(error)")
                Task { @MainActor in self.launchAtLogin = SMAppService.mainApp.status == .enabled }
            }
        }
    }

    var locale: Locale {
        switch language {
        case .system: .autoupdatingCurrent
        case .en: Locale(identifier: "en")
        case .zhHans: Locale(identifier: "zh-Hans")
        }
    }

    /// A translated string for use where SwiftUI cannot localise for us
    /// (chart legends, generated images). Honours the in-app language override.
    func text(_ key: String) -> String {
        let bundle: Bundle
        switch language {
        case .system: bundle = .main
        case .en, .zhHans:
            bundle = Bundle.main.path(forResource: language.rawValue, ofType: "lproj").flatMap(Bundle.init(path:)) ?? .main
        }
        return bundle.localizedString(forKey: key, value: key, table: nil)
    }

    init() {
        defaults.register(defaults: ["preciseEnabled": true, "workStartHour": 9, "workEndHour": 18])
        defaults.register(defaults: ["retentionDays": 90])
        retention = Retention(rawValue: defaults.integer(forKey: "retentionDays")) ?? .days90
        workStartHour = defaults.integer(forKey: "workStartHour")
        workEndHour = defaults.integer(forKey: "workEndHour")
        preciseEnabled = defaults.bool(forKey: "preciseEnabled")
        recordContent = defaults.bool(forKey: "recordContent")
        paused = defaults.bool(forKey: "paused")
        forceChromium = defaults.bool(forKey: "forceChromium")
        language = Language(rawValue: defaults.string(forKey: "language") ?? "") ?? .system
        launchAtLogin = SMAppService.mainApp.status == .enabled

        let deviceID: String
        if let existing = defaults.string(forKey: "deviceID") {
            deviceID = existing
        } else {
            deviceID = UUID().uuidString
            defaults.set(deviceID, forKey: "deviceID")
        }

        if AppState.isDemo {
            store = try! Store(path: nil, deviceID: "demo")
            try? DemoData.seed(store)
            if let cipher = contentCipher() { try? DemoData.seedTexts(store, cipher: cipher) }
            inputMonitoringGranted = true
            accessibilityGranted = true
            return
        }
        do {
            store = try Store(path: AppState.databasePath(), deviceID: deviceID)
        } catch {
            // Keep the app usable; nothing is persisted until the problem is fixed.
            storeError = String(describing: error)
            store = try! Store(path: nil, deviceID: deviceID)
        }

        let controller = CaptureController(store: store) { [weak self] in
            Task { @MainActor in self?.revision += 1 }
        }
        self.controller = controller
        controller.start(options: options)
        applyRetention()
        if !defaults.bool(forKey: "didRequestPermissions") {
            // First launch: bring up both system prompts so nothing has to be hunted for.
            defaults.set(true, forKey: "didRequestPermissions")
            if !Permissions.inputMonitoring { Permissions.requestInputMonitoring() }
            if preciseEnabled && !Permissions.accessibility { Permissions.requestAccessibility() }
        }
        refreshStatus()
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil,
                                               queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.prepareToQuit() }
        }
        statusTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshStatus() }
        }
    }

    static func databasePath() throws -> String {
        let dir = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                              appropriateFor: nil, create: true)
            .appendingPathComponent("TypeTrace", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        return dir.appendingPathComponent("typetrace.sqlite").path
    }

    nonisolated static func tracePath() throws -> String {
        try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("TypeTrace/trace.log").path
    }

    private var options: CaptureController.Options {
        .init(precise: preciseEnabled, recordContent: recordContent, paused: paused, forceChromium: forceChromium,
              trace: defaults.bool(forKey: "traceEnabled"))
    }

    private func save(_ key: String, _ value: Bool) { defaults.set(value, forKey: key) }

    private func pushOptions() { controller?.apply(options) }

    private func refreshStatus() {
        let day = Series.dayNumber(Date())
        if day != todayNumber {
            todayNumber = day
            applyRetention()
        }
        if AppState.isDemo { return }
        inputMonitoringGranted = Permissions.inputMonitoring
        let accessibility = Permissions.accessibility
        if accessibility != accessibilityGranted {
            accessibilityGranted = accessibility
            controller?.refreshFocusObserver()
            pushOptions()   // lets the engine pick the right layer straight away
        }
        let loginEnabled = SMAppService.mainApp.status == .enabled
        if loginEnabled != launchAtLogin { launchAtLogin = loginEnabled }
        secureInputActive = Permissions.secureInputActive
        guard let controller else { return }
        if inputMonitoringGranted { controller.startTapIfPermitted() }
        isCapturing = controller.isCapturing
    }

    func requestInputMonitoring() {
        Permissions.requestInputMonitoring()
        open(Permissions.inputMonitoringSettingsURL)
    }

    func requestAccessibility() {
        Permissions.requestAccessibility()
    }

    func open(_ url: String) {
        if let url = URL(string: url) { NSWorkspace.shared.open(url) }
    }

    func discardPendingText() { controller?.discardText() }

    func bumpRevision() { revision += 1 }

    func diagnostics() -> [CaptureController.Diagnostic] { controller?.currentDiagnostics() ?? [] }

    func prepareToQuit() { controller?.flushNow() }
}

/// Local-calendar helpers for building query ranges.
enum Day {
    static func start(of date: Date = Date()) -> TimeInterval {
        Calendar.current.startOfDay(for: date).timeIntervalSince1970
    }

    static func start(daysAgo: Int, from date: Date = Date()) -> TimeInterval {
        let today = Calendar.current.startOfDay(for: date)
        return (Calendar.current.date(byAdding: .day, value: -daysAgo, to: today) ?? today).timeIntervalSince1970
    }
}
