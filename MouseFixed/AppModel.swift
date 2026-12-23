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

        var message: LocalizedStringResource {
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
            Self.save(scroll, forKey: Self.scrollKey)
            scroller.settings = scroll
        }
    }
    var buttons: ButtonSettings {
        didSet {
            Self.save(buttons, forKey: Self.buttonsKey)
            buttonHandler.apply(buttons)
            updatePause()
            if (oldValue.dragKey == nil) != (buttons.dragKey == nil) {
                // The tap only sees the events it was made for.
                stopTap()
                refresh()
            }
        }
    }

    #if DEBUG
    let eventLog = EventLog()
    #endif

    private static let scrollKey = "scroll"
    private static let buttonsKey = "buttons"
    @ObservationIgnored private var tap: EventTap?
    private let scroller: SmoothScroller
    private let buttonHandler: ButtonHandler
    private let swiper = DockSwiper()
    private let undeclaredButtons = UndeclaredButtonReader()

    init() {
        // The format of all saved settings. A later version reads this to convert old settings.
        UserDefaults.standard.set(1, forKey: "settingsVersion")
        let scroll = Self.load(ScrollSettings.self, forKey: Self.scrollKey) ?? ScrollSettings()
        self.scroll = scroll
        scroller = SmoothScroller(settings: scroll)
        let buttons = Self.load(ButtonSettings.self, forKey: Self.buttonsKey) ?? .initial
        self.buttons = buttons
        buttonHandler = ButtonHandler(settings: buttons, runner: SystemActionRunner(), swiper: swiper)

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
        // The release of the button would be missed, which leaves the screen halfway between two Spaces.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification, object: nil, queue: .main
        ) { [buttonHandler] _ in buttonHandler.reset() }
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [buttonHandler] _ in buttonHandler.reset() }

        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.updatePause() }
        }
        undeclaredButtons.onDisconnect = buttonHandler.reset

        updatePause()
        refresh()
    }

    /// Whether this macOS lets the screen follow a drag.
    var canFollowMouse: Bool { swiper != nil }

    /// Waits for the next mouse button instead of using it. The left button still works as usual.
    func captureButton(_ handler: @escaping @MainActor (Int) -> Void) {
        buttonHandler.capture(handler)
    }

    func cancelCapture() {
        buttonHandler.capture(nil)
    }

    func restoreDefaults() {
        scroll = ScrollSettings()
        buttons = .initial
    }

    private func updatePause() {
        let app = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        buttonHandler.setPaused(app.map(buttons.ignoredApps.contains) ?? false)
    }

    private static func save(_ settings: some Encodable, forKey key: String) {
        UserDefaults.standard.set(try? JSONEncoder().encode(settings), forKey: key)
    }

    private static func load<T: Decodable>(_ type: T.Type, forKey key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            // The next change overwrites the settings, so keep what could not be read.
            UserDefaults.standard.set(data, forKey: key + ".unreadable")
            return nil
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
            undeclaredButtons.start()
            newStatus = tap == nil ? .failed : .running
        }
        if status != newStatus {
            status = newStatus
        }
    }

    private func startTap() {
        stopTap()
        let scroller = scroller
        let buttonHandler = buttonHandler
        let handle: EventTap.Handler = { type, event in
            // Both have to see every event, also the ones that the other hides.
            let passesScroller = scroller.handle(type, event)
            return buttonHandler.handle(type, event) && passesScroller
        }
        let watchesDragKey = buttons.dragKey != nil
        #if DEBUG
        let log = eventLog
        tap = EventTap(watchesDragKey: watchesDragKey, onDisabled: buttonHandler.reset) { type, event in
            guard !EventTap.dragKeyEventTypes.contains(type) else { return handle(type, event) }
            let sample = EventSample(type: type, event: event)
            DispatchQueue.main.async { log.append(sample) }
            return handle(type, event)
        }
        tap?.stop(after: 60) { [weak self] in
            DispatchQueue.main.async { self?.isEnabled = false }
        }
        #else
        tap = EventTap(watchesDragKey: watchesDragKey, onDisabled: buttonHandler.reset, onEvent: handle)
        #endif
    }

    private func stopTap() {
        tap?.stop()
        tap = nil
        scroller.stop()
        buttonHandler.reset()
        undeclaredButtons.stop()
    }
}
