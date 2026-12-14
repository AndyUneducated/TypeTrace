import ApplicationServices
import Foundation

/// Tells us when keyboard focus moves to another element inside the frontmost
/// app, so the engine can take a "before" snapshot of the new field.
@MainActor
final class FocusObserver {
    private var observer: AXObserver?
    private var pid: pid_t = 0
    private let handler: @Sendable () -> Void

    init(handler: @escaping @Sendable () -> Void) {
        self.handler = handler
    }

    func watch(pid newPID: pid_t) {
        guard newPID != pid || observer == nil else { return }
        stop()
        guard newPID > 0, AXIsProcessTrusted() else { return }
        var created: AXObserver?
        guard AXObserverCreate(newPID, focusCallback, &created) == .success, let created else { return }
        let app = AXUIElementCreateApplication(newPID)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        AXObserverAddNotification(created, app, kAXFocusedUIElementChangedNotification as CFString, refcon)
        // Common modes: focus changes must arrive even while a menu is tracking.
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), .commonModes)
        observer = created
        pid = newPID
    }

    func stop() {
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        observer = nil
        pid = 0
    }

    fileprivate nonisolated func fire() { handler() }
}

private func focusCallback(observer: AXObserver, element: AXUIElement, notification: CFString,
                           refcon: UnsafeMutableRawPointer?) {
    guard let refcon else { return }
    Unmanaged<FocusObserver>.fromOpaque(refcon).takeUnretainedValue().fire()
}
