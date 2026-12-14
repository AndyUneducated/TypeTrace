import CoreGraphics
import Foundation

/// A listen-only keyboard event tap on its own thread. It never modifies or
/// blocks events; it only reports key codes, modifier flags and timing.
final class EventTapSource: @unchecked Sendable {
    struct RawKey: Sendable {
        let time: TimeInterval
        let keyCode: UInt16
        let flags: CGEventFlags
        let isRepeat: Bool
    }

    private let handler: @Sendable (RawKey) -> Void
    private let lock = NSLock()
    private var tap: CFMachPort?
    private var runLoop: CFRunLoop?

    init(handler: @escaping @Sendable (RawKey) -> Void) {
        self.handler = handler
    }

    var isRunning: Bool {
        lock.withLock {
            guard let tap else { return false }
            return CFMachPortIsValid(tap) && CGEvent.tapIsEnabled(tap: tap)
        }
    }

    /// Returns false when the tap cannot be created (Input Monitoring not granted).
    @discardableResult
    func start() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if tap != nil { return true }
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
            eventsOfInterest: mask, callback: eventTapCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return false }
        tap = port
        nonisolated(unsafe) let unsafePort = port
        let thread = Thread { [weak self] in
            let source = CFMachPortCreateRunLoopSource(nil, unsafePort, 0)
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
            self?.lock.withLock { self?.runLoop = CFRunLoopGetCurrent() }
            CGEvent.tapEnable(tap: unsafePort, enable: true)
            CFRunLoopRun()
        }
        thread.name = "TypeTrace.EventTap"
        thread.qualityOfService = .userInteractive
        thread.start()
        return true
    }

    func stop() {
        lock.lock()
        defer { lock.unlock() }
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let runLoop { CFRunLoopStop(runLoop) }
        tap = nil
        runLoop = nil
    }

    fileprivate func reenable() {
        lock.withLock {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
        }
    }

    fileprivate func deliver(_ event: CGEvent) {
        handler(RawKey(
            time: Date().timeIntervalSince1970,
            keyCode: UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode)),
            flags: event.flags,
            isRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0
        ))
    }
}

private func eventTapCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent,
                              refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    if let refcon {
        let source = Unmanaged<EventTapSource>.fromOpaque(refcon).takeUnretainedValue()
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            // The system switches slow or interrupted taps off; turn it back on.
            source.reenable()
        case .keyDown:
            source.deliver(event)
        default:
            break
        }
    }
    return Unmanaged.passUnretained(event)
}
