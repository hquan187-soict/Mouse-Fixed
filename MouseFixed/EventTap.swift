import CoreGraphics
import Foundation

/// Sees every scroll, button and drag event before other apps do, on its own thread.
///
/// Unchecked because the stored properties are only written during `init`, and the calls made on them are thread-safe.
final class EventTap: @unchecked Sendable {
    /// Returns false to keep the event from reaching other apps.
    typealias Handler = @Sendable (CGEventType, CGEvent) -> Bool

    /// Marks the events this app posts, in `eventSourceUserData`, so the tap lets them through.
    static let ownEventMark: Int64 = 0x4D46_4958

    private static let eventTypes: [CGEventType] = [
        .scrollWheel,
        .leftMouseDown, .leftMouseUp, .leftMouseDragged,
        .rightMouseDown, .rightMouseUp, .rightMouseDragged,
        .otherMouseDown, .otherMouseUp, .otherMouseDragged,
    ]
    /// Many events, so only for people who drag with a key.
    static let dragKeyEventTypes: [CGEventType] = [.mouseMoved, .flagsChanged, .keyDown]

    private let onEvent: Handler
    private let onDisabled: @Sendable () -> Void
    private var port: CFMachPort!
    private var runLoop: CFRunLoop!

    /// Returns nil when macOS refuses the tap, usually because the permission is missing.
    /// Both closures run on the tap thread and must return quickly: the mouse waits for them.
    /// `onDisabled` means that macOS paused the tap, so some events never reached `onEvent`.
    init?(watchesDragKey: Bool, onDisabled: @escaping @Sendable () -> Void, onEvent: @escaping Handler) {
        self.onDisabled = onDisabled
        self.onEvent = onEvent

        let types = Self.eventTypes + (watchesDragKey ? Self.dragKeyEventTypes : [])
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard
            let port = CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .headInsertEventTap,
                options: .defaultTap,
                eventsOfInterest: mask,
                callback: eventTapCallback,
                userInfo: Unmanaged.passUnretained(self).toOpaque())
        else { return nil }
        self.port = port

        let ready = DispatchSemaphore(value: 0)
        // The thread keeps `self` alive until `stop()`, so the callback never sees a freed pointer.
        let thread = Thread { [self] in
            runLoop = CFRunLoopGetCurrent()
            CFRunLoopAddSource(runLoop, CFMachPortCreateRunLoopSource(nil, self.port, 0), .commonModes)
            ready.signal()
            while isValid {
                CFRunLoopRun()
            }
        }
        thread.name = "Event tap"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()
    }

    var isValid: Bool { CFMachPortIsValid(port) }

    func enableIfNeeded() {
        if !CGEvent.tapIsEnabled(tap: port) {
            CGEvent.tapEnable(tap: port, enable: true)
        }
    }

    /// Removes the tap for good. Create a new one to start again.
    func stop() {
        CFMachPortInvalidate(port)
        // Invalidating the port does not wake the run loop, so the thread would never end.
        CFRunLoopStop(runLoop)
    }

    #if DEBUG
    /// Safety net while developing: gives the mouse back even if the main thread or the tap thread hangs.
    func stop(after seconds: Double, onStop: @escaping @Sendable () -> Void) {
        DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self, isValid else { return }
            stop()
            onStop()
        }
    }
    #endif

    fileprivate func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            onDisabled()
            enableIfNeeded()
            return true
        default:
            return event.getIntegerValueField(.eventSourceUserData) == Self.ownEventMark || onEvent(type, event)
        }
    }
}

private let eventTapCallback: CGEventTapCallBack = { _, type, event, userInfo in
    if let userInfo, !Unmanaged<EventTap>.fromOpaque(userInfo).takeUnretainedValue().handle(type, event) {
        return nil
    }
    return Unmanaged.passUnretained(event)
}
