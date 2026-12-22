import AppKit
import MouseCore
import Observation

@MainActor
@Observable
final class AppModel {
    enum Status {
        case off
        case needsPermission
        case running
        case failed

        var message: String {
            switch self {
            case .off: "Off"
            case .needsPermission: "Needs permission"
            case .running: "Running"
            case .failed: "Can't read the mouse. Quit and reopen the app."
            }
        }
    }

    private(set) var status = Status.off
    var isEnabled = true {
        didSet { refresh() }
    }
    var scroll: ScrollSettings {
        didSet {
            UserDefaults.standard.set(try? JSONEncoder().encode(scroll), forKey: Self.scrollKey)
            scroller.settings = scroll
        }
    }

    #if DEBUG
    let eventLog = EventLog()
    #endif

    private static let scrollKey = "scroll"
    @ObservationIgnored private var tap: EventTap?
    private let scroller: SmoothScroller

    init() {
        let scroll = UserDefaults.standard.data(forKey: Self.scrollKey)
            .flatMap { try? JSONDecoder().decode(ScrollSettings.self, from: $0) } ?? ScrollSettings()
        self.scroll = scroll
        scroller = SmoothScroller(settings: scroll)

        // Polling is the only way to notice both a new grant and a revoked one: macOS sends no public notification.
        // `.common` keeps it running while the menu is open.
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)

        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }

        refresh()
        if status == .needsPermission {
            Permission.request()
        }
    }

    /// Brings the tap in line with the switch and the permission, and repairs it if macOS disabled or dropped it.
    private func refresh() {
        let newStatus: Status
        if !isEnabled {
            stopTap()
            newStatus = .off
        } else if !Permission.isGranted {
            // A live tap without permission can freeze all input, so it must go right away.
            stopTap()
            newStatus = .needsPermission
        } else {
            if let tap, tap.isValid {
                tap.enableIfNeeded()
            } else {
                startTap()
            }
            newStatus = tap == nil ? .failed : .running
        }
        if status != newStatus {
            status = newStatus
        }
    }

    private func startTap() {
        stopTap()
        let scroller = scroller
        #if DEBUG
        let log = eventLog
        tap = EventTap { type, event in
            let sample = EventSample(type: type, event: event)
            DispatchQueue.main.async { log.append(sample) }
            return scroller.handle(type, event)
        }
        tap?.stop(after: 60) { [weak self] in
            DispatchQueue.main.async { self?.isEnabled = false }
        }
        #else
        tap = EventTap { type, event in scroller.handle(type, event) }
        #endif
    }

    private func stopTap() {
        tap?.stop()
        tap = nil
        scroller.stop()
    }
}
