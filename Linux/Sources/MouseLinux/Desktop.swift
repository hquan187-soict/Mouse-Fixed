import MouseCore

/// What the desktop can do and which keys it listens to. Users can change the keys, these are the defaults.
public struct Desktop: Codable, Equatable, Sendable {
    /// The value of XDG_CURRENT_DESKTOP, such as "ubuntu:GNOME".
    public var name: String
    /// The value of XDG_SESSION_TYPE.
    public var session: String
    public var pointer: PointerSpeed?

    public init(name: String, session: String, pointer: PointerSpeed? = nil) {
        self.name = name
        self.session = session
        self.pointer = pointer
    }

    /// The user and the session type in a file of /run/systemd/sessions, if somebody is sitting there.
    public static func session(in text: String) -> (user: String, type: String)? {
        let pairs = text.split(separator: "\n").compactMap { line -> (Substring, Substring)? in
            let parts = line.split(separator: "=", maxSplits: 1)
            return parts.count == 2 ? (parts[0], parts[1]) : nil
        }
        let values = Dictionary(pairs, uniquingKeysWith: { first, _ in first })
        guard values["ACTIVE"] == "1", values["CLASS"]?.hasPrefix("user") == true, let user = values["UID"],
            let type = values["TYPE"], ["wayland", "x11"].contains(type)
        else { return nil }
        return (String(user), String(type))
    }

    /// The desktop that a running program belongs to. The session files don't always name it, as on Debian 13.
    public static func name(ofProcess name: String) -> String? {
        ["gnome-shell": "GNOME", "plasmashell": "KDE", "cinnamon": "X-Cinnamon"][name]
    }

    private var names: [Substring] { name.uppercased().split(separator: ":") }

    /// GNOME moves the screen along with three fingers on a touchpad, but only on Wayland.
    // shortcut: KDE can do it too, with other fingers per direction. Add it when it can be tried on a real one.
    public var canFollow: Bool { names.contains("GNOME") && session == "wayland" }

    /// The key codes to press together, or nil when the desktop has nothing like it.
    public func keys(for action: Action) -> [UInt16]? {
        let (control, alt, meta): (UInt16, UInt16, UInt16) = (29, 56, 125)
        let (left, right, up, w, d, f7): (UInt16, UInt16, UInt16, UInt16, UInt16, UInt16) = (105, 106, 103, 17, 32, 65)
        let isKDE = names.contains("KDE")
        return switch action {
        case .spaceLeft: isKDE ? [control, meta, left] : [control, alt, left]
        case .spaceRight: isKDE ? [control, meta, right] : [control, alt, right]
        case .missionControl: names.contains("GNOME") ? [meta] : isKDE ? [meta, w] : [control, alt, up]
        case .appExpose: isKDE ? [control, f7] : nil
        case .showDesktop: [meta, d]
        case .shortcut(let combo): combo.linuxKeys
        case .nothing, .back, .forward, .openApp: nil
        }
    }
}

extension KeyCombo {
    /// On Linux `flags` has one bit for each of these keys, and `keyCode` is the number of the kernel.
    private static let modifiers: [(flag: UInt64, key: UInt16)] = [(1, 42), (2, 29), (4, 56), (8, 125)]

    fileprivate var linuxKeys: [UInt16] {
        Self.modifiers.filter { flags & $0.flag != 0 }.map(\.key) + [keyCode]
    }
}
