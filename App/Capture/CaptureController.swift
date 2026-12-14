import Foundation
import TypeTraceKit

/// Wires the system adapters to the engine: keys in, counters out.
/// All pipeline state lives on one serial queue.
final class CaptureController: @unchecked Sendable {
    struct Options: Sendable, Equatable {
        var precise = true
        var recordContent = false
        var paused = false
        var forceChromium = false
        /// Writes a numbers-only decision log for diagnosing miscounts.
        var trace = false
    }

    /// Which layer is in effect for an app, for the diagnostics page.
    struct Diagnostic: Sendable, Identifiable, Equatable {
        var bundleID: String
        var appName: String
        var reason: AccessibilityReader.Reason
        var lastSeen: TimeInterval
        var id: String { bundleID }
    }

    let store: Store
    private let queue = DispatchQueue(label: "dev.typetrace.capture", qos: .userInitiated)
    private let onFlush: @Sendable () -> Void

    // Queue-confined state.
    private var engine = CaptureEngine()
    private var aggregator = Aggregator()
    private let reader = AccessibilityReader()
    private var options = Options()
    private var cipher: ContentCipher?
    private var accessibilityTrusted = false
    private var settleWork: DispatchWorkItem?
    private var compositionWork: DispatchWorkItem?
    private var followUpWork: [DispatchWorkItem] = []
    private var firstUnsettledKey: TimeInterval?
    private var timer: DispatchSourceTimer?
    private var diagnostics: [String: Diagnostic] = [:]
    private var namedApps: Set<String> = []

    private var tap: EventTapSource?
    private var context: SystemContext?
    @MainActor private var focusObserver: FocusObserver?

    static let settleDelay: TimeInterval = 0.15
    static let quickSettleDelay: TimeInterval = 0.03
    static let maxSettleWait: TimeInterval = 1.0
    static let compositionTimeout: TimeInterval = 3
    static let returnFollowUps: [TimeInterval] = [0.25, 1.0]
    static let flushInterval: TimeInterval = 3

    init(store: Store, onFlush: @escaping @Sendable () -> Void) {
        self.store = store
        self.onFlush = onFlush
    }

    // MARK: Lifecycle (main thread)

    @MainActor func start(options: Options) {
        apply(options)
        let context = SystemContext { [weak self] in self?.appChanged() }
        self.context = context
        context.start()
        focusObserver = FocusObserver { [weak self] in self?.focusMoved() }
        focusObserver?.watch(pid: context.current.pid)
        tap = EventTapSource { [weak self] raw in
            guard let self else { return }
            self.context?.noteKey()
            self.queue.async { self.handle(raw) }
        }
        startFlushTimer()
        startTapIfPermitted()
    }

    private nonisolated func startFlushTimer() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + CaptureController.flushInterval, repeating: CaptureController.flushInterval)
        timer.setEventHandler { [weak self] in self?.flush() }
        timer.resume()
        queue.async { self.timer = timer }
    }

    /// Safe to call repeatedly; starts the tap once Input Monitoring is granted.
    @MainActor @discardableResult
    func startTapIfPermitted() -> Bool {
        guard let tap else { return false }
        if tap.isRunning { return true }
        guard Permissions.inputMonitoring else { return false }
        tap.stop()   // a tap the system invalidated is replaced, not reused
        return tap.start()
    }

    @MainActor var isCapturing: Bool { tap?.isRunning ?? false }

    func apply(_ new: Options) {
        queue.async {
            let wasPaused = self.options.paused
            self.options = new
            self.aggregator.recordContent = new.recordContent
            self.engine.traceEnabled = new.trace
            if new.recordContent && self.cipher == nil {
                self.cipher = (try? KeychainKey.loadOrCreate()).map(ContentCipher.init(keyData:))
            }
            self.refreshPrecision()
            if new.paused && !wasPaused {
                // Forget the field we were watching: text typed while paused must
                // never show up in a later diff.
                self.settleWork?.cancel()
                self.compositionWork?.cancel()
                self.followUpWork.forEach { $0.cancel() }
                self.followUpWork = []
                self.firstUnsettledKey = nil
                self.aggregator.add(self.engine.focusChanged(to: .unavailable))
                self.flush()
            } else if !new.paused && wasPaused {
                self.takeBaseline()
            }
        }
    }

    /// Writes everything pending. Called before quitting.
    func flushNow() {
        queue.sync {
            aggregator.add(engine.flush())
            aggregator.tick(now: .greatestFiniteMagnitude)
            flush()
        }
    }

    /// Drops typed text still held in memory. Call before erasing stored text.
    func discardText() {
        queue.sync { aggregator.discardContent() }
    }

    func currentDiagnostics() -> [Diagnostic] {
        queue.sync { diagnostics.values.sorted { $0.lastSeen > $1.lastSeen } }
    }

    // MARK: Pipeline (capture queue)

    private func refreshPrecision() {
        accessibilityTrusted = Permissions.accessibility
        engine.preciseEnabled = options.precise && accessibilityTrusted
    }

    private func handle(_ raw: EventTapSource.RawKey) {
        guard !options.paused, var ctx = context?.current, let context else { return }
        ctx.inputSource = context.liveInputSource()
        var mods: KeyClassifier.Modifiers = []
        if raw.flags.contains(.maskCommand) { mods.insert(.command) }
        if raw.flags.contains(.maskShift) { mods.insert(.shift) }
        if raw.flags.contains(.maskControl) { mods.insert(.control) }
        if raw.flags.contains(.maskAlternate) { mods.insert(.option) }
        let cls = KeyClassifier.classify(keyCode: raw.keyCode, modifiers: mods)
        let event = KeyEvent(time: raw.time, keyCode: raw.keyCode, keyClass: cls.keyClass, shortcut: cls.shortcut,
                             isCommandChord: cls.isCommandChord, isRepeat: raw.isRepeat,
                             bundleID: ctx.bundleID, inputSource: ctx.inputSource)
        record(engine.key(event), ctx)

        if namedApps.insert(ctx.bundleID).inserted, !ctx.appName.isEmpty {
            try? store.setAppName(bundleID: ctx.bundleID, name: ctx.appName)
        }
        guard engine.preciseEnabled else {
            note(ctx, reason: nil)
            return
        }

        // Read the field once typing pauses — at once after keys that may make
        // the field disappear — but never leave a long burst unread.
        let urgent = cls.keyClass == .returnKey || cls.keyClass == .tab || cls.keyClass == .escape
        followUpWork.forEach { $0.cancel() }
        followUpWork = []
        if cls.keyClass == .returnKey {
            // Apps that send on Return often empty the field a little later. Look
            // again so that is seen as the app's doing, not mixed into the next typing.
            for delay in CaptureController.returnFollowUps {
                let work = DispatchWorkItem { [weak self] in self?.settle() }
                followUpWork.append(work)
                queue.asyncAfter(deadline: .now() + delay, execute: work)
            }
        }
        let first = firstUnsettledKey ?? raw.time
        firstUnsettledKey = first
        let overdue = raw.time - first > CaptureController.maxSettleWait
        scheduleSettle(after: urgent || overdue ? CaptureController.quickSettleDelay : CaptureController.settleDelay)
    }

    private func record(_ output: EngineOutput, _ ctx: SystemContext.Snapshot) {
        aggregator.add(output)
        if !output.trace.isEmpty { writeTrace(output.trace, ctx) }
    }

    /// Appends to the diagnostic log (only when the hidden `traceEnabled` default is set).
    /// Lines hold rule names and numbers; typed text is never written.
    private func writeTrace(_ lines: [String], _ ctx: SystemContext.Snapshot) {
        guard options.trace, let path = try? AppState.tracePath() else { return }
        // Keep the log from growing without bound: start over past 5 MB.
        if let size = (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? Int, size > 5 << 20 {
            try? FileManager.default.removeItem(atPath: path)
        }
        let stamp = String(format: "%.3f", Date().timeIntervalSince1970)
        let text = lines.map { "\(stamp) \(ctx.bundleID) \($0)\n" }.joined()
        if let handle = FileHandle(forWritingAtPath: path) {
            handle.seekToEndOfFile()
            handle.write(Data(text.utf8))
            try? handle.close()
        } else {
            FileManager.default.createFile(atPath: path, contents: Data(text.utf8), attributes: [.posixPermissions: 0o600])
        }
    }

    private func scheduleSettle(after delay: TimeInterval) {
        settleWork?.cancel()
        compositionWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.settle() }
        settleWork = work
        queue.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func settle() {
        firstUnsettledKey = nil
        guard !options.paused, let ctx = context?.current else { return }
        let reading = reader.read(pid: ctx.pid, bundleID: ctx.bundleID, forceChromium: options.forceChromium)
        if options.trace { writeTrace(["settle read=\(reading.reason.rawValue)"], ctx) }
        record(engine.snapshot(reading.snapshot), ctx)
        note(ctx, reason: reading.reason)

        if engine.isComposing {
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.engine.compositionTimedOut()
                self.settle()
            }
            compositionWork = work
            queue.asyncAfter(deadline: .now() + CaptureController.compositionTimeout, execute: work)
        }
    }

    private func note(_ ctx: SystemContext.Snapshot, reason: AccessibilityReader.Reason?) {
        guard let reason = reason ?? (options.precise && accessibilityTrusted ? nil : .noValue) else { return }
        diagnostics[ctx.bundleID] = Diagnostic(bundleID: ctx.bundleID, appName: ctx.appName, reason: reason,
                                               lastSeen: Date().timeIntervalSince1970)
    }

    /// Another app came to the front (main thread).
    private func appChanged() {
        let pid = context?.current.pid ?? 0
        Task { @MainActor in self.focusObserver?.watch(pid: pid) }
        focusMoved()
    }

    /// Focus moved to another element: take the "before" picture of the new field.
    private func focusMoved() {
        queue.async { self.takeBaseline() }
    }

    private func takeBaseline() {
        settleWork?.cancel()
        followUpWork.forEach { $0.cancel() }
        followUpWork = []
        compositionWork?.cancel()
        firstUnsettledKey = nil
        guard !options.paused else { return }
        guard engine.preciseEnabled, let ctx = context?.current else {
            aggregator.add(engine.focusChanged(to: .unavailable))
            return
        }
        // One read serves both purposes: if focus has not really moved it settles
        // the keys still pending; either way it becomes the new "before" picture.
        let reading = reader.read(pid: ctx.pid, bundleID: ctx.bundleID, forceChromium: options.forceChromium)
        if options.trace { writeTrace(["focus read=\(reading.reason.rawValue)"], ctx) }
        record(engine.snapshot(reading.snapshot), ctx)
        record(engine.focusChanged(to: reading.snapshot), ctx)
    }

    /// Re-installs the focus observer, e.g. once Accessibility has been granted.
    @MainActor func refreshFocusObserver() {
        focusObserver?.watch(pid: context?.current.pid ?? 0)
    }

    private func flush() {
        refreshPrecision()
        aggregator.tick(now: Date().timeIntervalSince1970)
        let batch = aggregator.drain()
        guard !batch.isEmpty else { return }
        do {
            try store.apply(batch, cipher: options.recordContent ? cipher : nil)
            onFlush()
        } catch {
            // Writes are additive, so the batch can simply be tried again.
            aggregator.requeue(batch)
            NSLog("TypeTrace: failed to write batch: \(error)")
        }
    }
}
