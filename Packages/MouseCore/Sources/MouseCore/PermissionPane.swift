/// The System Settings pane where the user lets an app read and change mouse events.
/// Apple renamed it twice during macOS 27.
public enum PermissionPane: Sendable {
    case accessibility
    case deviceControl
    case protectionOverride

    public init(macOSMajor major: Int, minor: Int) {
        if (major, minor) < (27, 0) {
            self = .accessibility
        } else if (major, minor) < (27, 3) {
            self = .deviceControl
        } else {
            self = .protectionOverride
        }
    }

    /// The pane name exactly as System Settings shows it in English.
    public var title: String {
        switch self {
        case .accessibility: "Accessibility"
        case .deviceControl: "Device Control and Data Access"
        case .protectionOverride: "System & App Protection Override"
        }
    }
}
