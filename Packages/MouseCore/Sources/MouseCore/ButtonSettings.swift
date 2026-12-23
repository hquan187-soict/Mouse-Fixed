/// What the user does with a button. Buttons are numbered from 0 like in macOS: 0 left, 1 right, 2 middle.
public struct Trigger: Codable, Hashable, Sendable {
    public enum Press: String, Codable, CaseIterable, Sendable {
        case click
        /// The button is held while the mouse moves.
        case dragUp, dragDown, dragLeft, dragRight
        case hold, doubleClick

        public static let drags: [Press] = [.dragUp, .dragDown, .dragLeft, .dragRight]
    }

    /// Stands for `ButtonSettings.dragKey`, which has no number of its own.
    public static let dragKey = -1

    public var button: Int
    public var press: Press

    public init(button: Int, press: Press) {
        self.button = button
        self.press = press
    }

    /// Dragging sideways moves the Spaces along with the mouse, like fingers on a trackpad.
    public var suggestedAction: Action {
        switch (press, button) {
        case (.dragDown, _): .appExpose
        case (.dragLeft, _): .spaceRight
        case (.dragRight, _): .spaceLeft
        case (.click, 3): .back
        case (.click, 4): .forward
        default: .missionControl
        }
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

    public enum ModifierKey: String, Codable, CaseIterable, Sendable {
        case option, control, shift, command
    }

    public var assignments: [Assignment] = []
    /// The screen moves along with a drag, like with fingers on a trackpad, instead of switching at once.
    public var followsMouse = true
    /// Holding this key and moving the mouse does the same as dragging with the middle button.
    public var dragKey: ModifierKey?
    /// The bundle identifiers of the apps that get every button as it is.
    public var ignoredApps: [String] = []

    public init() {}

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        assignments = try container.decode([Assignment].self, forKey: .assignments)
        // Settings saved before these existed don't have them.
        followsMouse = try container.decodeIfPresent(Bool.self, forKey: .followsMouse) ?? true
        dragKey = try container.decodeIfPresent(ModifierKey.self, forKey: .dragKey)
        ignoredApps = try container.decodeIfPresent([String].self, forKey: .ignoredApps) ?? []
    }

    /// What a new user starts with. A plain click of the middle button still works as usual.
    public static var initial: ButtonSettings {
        var settings = ButtonSettings()
        settings.assignments = Trigger.Press.drags.map {
            let trigger = Trigger(button: 2, press: $0)
            return Assignment(trigger: trigger, action: trigger.suggestedAction)
        }
        return settings
    }

    /// The left button never has actions, so nobody can lock themselves out of the Mac.
    public func actions(for button: Int) -> [Trigger.Press: Action] {
        guard button != 0 else { return [:] }
        if button == Trigger.dragKey {
            guard dragKey != nil else { return [:] }
            return actions(for: 2).filter { Trigger.Press.drags.contains($0.key) }
        }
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
