import AppKit
import MouseCore

@MainActor
protocol ActionRunner: Sendable {
    func run(_ action: Action)
}

/// Runs actions with public API only: it presses the keys that macOS and the apps already listen to.
struct SystemActionRunner: ActionRunner {
    func run(_ action: Action) {
        switch action {
        case .nothing:
            break
        case .back:
            navigate(button: 3, bracket: 33, arrow: 123)
        case .forward:
            navigate(button: 4, bracket: 30, arrow: 124)
        case .missionControl, .appExpose, .showDesktop, .spaceLeft, .spaceRight:
            if let keys = SystemShortcut(action)?.keys {
                press(keys.code, keys.flags)
            } else {
                NSSound.beep()
            }
        case .shortcut(let combo):
            press(combo.keyCode, CGEventFlags(rawValue: combo.flags))
        case .openApp(let path):
            NSWorkspace.shared.openApplication(at: URL(filePath: path), configuration: .init()) { _, error in
                if error != nil {
                    DispatchQueue.main.async { NSSound.beep() }
                }
            }
        }
    }

    /// Apps that ignore the side buttons of a mouse and go back with ⌘[ instead.
    /// ⌘[ is not safe everywhere: in code editors it changes the text.
    private static let bracketApps: Set<String> = [
        "com.apple.finder", "com.apple.Safari", "com.apple.SafariTechnologyPreview", "com.apple.systempreferences",
        "com.apple.AppStore", "com.apple.Music", "com.apple.Preview",
    ]

    private func navigate(button: UInt32, bracket: CGKeyCode, arrow: CGKeyCode) {
        let app = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
        if Self.bracketApps.contains(app) {
            press(bracket, .maskCommand)
        } else if app == "com.apple.dt.Xcode" {
            press(arrow, [.maskCommand, .maskControl, .maskSecondaryFn, .maskNumericPad])
        } else {
            click(button)
        }
    }

    private func press(_ key: CGKeyCode, _ flags: CGEventFlags) {
        for isDown in [true, false] {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: isDown)
            // The release has no modifiers, or macOS would think they are still down and turn the next click into a ⌘-click.
            event?.flags = isDown ? flags : []
            event?.post(tap: .cghidEventTap)
        }
    }

    private func click(_ button: UInt32) {
        guard let position = CGEvent(source: nil)?.location, let button = CGMouseButton(rawValue: button) else { return }
        for type in [CGEventType.otherMouseDown, .otherMouseUp] {
            let event = CGEvent(
                mouseEventSource: nil, mouseType: type, mouseCursorPosition: position, mouseButton: button)
            event?.setIntegerValueField(.eventSourceUserData, value: EventTap.ownEventMark)
            event?.post(tap: .cghidEventTap)
        }
    }
}

/// The keyboard shortcuts of macOS that the user can change or turn off in System Settings.
/// The raw value is the number macOS stores the shortcut under.
enum SystemShortcut: Int, CaseIterable {
    case missionControl = 32
    case appExpose = 33
    case showDesktop = 36
    case spaceLeft = 79
    case spaceRight = 81

    init?(_ action: Action) {
        switch action {
        case .missionControl: self = .missionControl
        case .appExpose: self = .appExpose
        case .showDesktop: self = .showDesktop
        case .spaceLeft: self = .spaceLeft
        case .spaceRight: self = .spaceRight
        default: return nil
        }
    }

    /// The keys the user has chosen, or nil when the shortcut is turned off.
    var keys: (code: CGKeyCode, flags: CGEventFlags)? {
        let domain = "com.apple.symbolichotkeys" as CFString
        CFPreferencesAppSynchronize(domain)
        let all = CFPreferencesCopyAppValue("AppleSymbolicHotKeys" as CFString, domain) as? [String: Any]
        // macOS stores only what the user has changed.
        guard let stored = all?["\(rawValue)"] as? [String: Any] else { return defaultKeys }
        guard stored["enabled"] as? Bool ?? true else { return nil }
        guard let value = stored["value"] as? [String: Any], let parameters = value["parameters"] as? [Int],
            parameters.count == 3, let code = CGKeyCode(exactly: parameters[1])
        else { return defaultKeys }
        return (code, CGEventFlags(rawValue: UInt64(parameters[2])))
    }

    private var defaultKeys: (code: CGKeyCode, flags: CGEventFlags) {
        let arrow: CGEventFlags = [.maskControl, .maskSecondaryFn, .maskNumericPad]
        return switch self {
        case .missionControl: (126, arrow)
        case .appExpose: (125, arrow)
        case .showDesktop: (103, .maskSecondaryFn)
        case .spaceLeft: (123, arrow)
        case .spaceRight: (124, arrow)
        }
    }
}
