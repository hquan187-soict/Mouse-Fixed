/// What the user does with a button. Buttons are numbered from 0 like in macOS: 0 left, 1 right, 2 middle.
public struct Trigger: Codable, Hashable, Sendable {
    public enum Press: String, Codable, CaseIterable, Sendable {
        case click, doubleClick, hold
    }

    public var button: Int
    public var press: Press

    public init(button: Int, press: Press) {
        self.button = button
        self.press = press
    }
}

public struct KeyCombo: Codable, Hashable, Sendable {
    public var keyCode: UInt16
    /// The raw value of `CGEventFlags`.
    public var flags: UInt64
    /// How the keys looked when the user pressed them, such as "⌘C".
    public var label: String

    public init(keyCode: UInt16, flags: UInt64, label: String) {
        self.keyCode = keyCode
        self.flags = flags
        self.label = label
    }
}

public enum Action: Codable, Hashable, Sendable {
    case nothing
    case back, forward
    case missionControl, appExpose, showDesktop
    case spaceLeft, spaceRight
    case shortcut(KeyCombo)
    case openApp(path: String)
}

public struct ButtonSettings: Codable, Equatable, Sendable {
    public struct Assignment: Codable, Equatable, Sendable {
        public var trigger: Trigger
        public var action: Action

        public init(trigger: Trigger, action: Action) {
            self.trigger = trigger
            self.action = action
        }
    }

    public var assignments: [Assignment] = []

    public init() {}

    /// The left button never has actions, so nobody can lock themselves out of the Mac.
    public func actions(for button: Int) -> [Trigger.Press: Action] {
        guard button != 0 else { return [:] }
        return Dictionary(
            assignments.filter { $0.trigger.button == button }.map { ($0.trigger.press, $0.action) },
            uniquingKeysWith: { first, _ in first })
    }

    public func freePresses(for button: Int) -> [Trigger.Press] {
        guard button != 0 else { return [] }
        let used = actions(for: button)
        return Trigger.Press.allCases.filter { used[$0] == nil }
    }
}
