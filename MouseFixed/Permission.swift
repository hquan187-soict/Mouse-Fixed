import AppKit
@preconcurrency import ApplicationServices
import MouseCore

@MainActor
enum Permission {
    static let pane: PermissionPane = {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return PermissionPane(macOSMajor: version.majorVersion, minor: version.minorVersion)
    }()

    static var isGranted: Bool {
        AXIsProcessTrustedWithOptions(options(prompt: false))
    }

    /// Shows the macOS prompt, which also adds the app to the list in System Settings.
    static func request() {
        _ = AXIsProcessTrustedWithOptions(options(prompt: true))
    }

    static func openSystemSettings() {
        NSWorkspace.shared.open(
            URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility")!)
    }

    private static func options(prompt: Bool) -> CFDictionary {
        var options: [CFString: Any] = [kAXTrustedCheckOptionPrompt.takeUnretainedValue(): prompt]
        if #available(macOS 27.3, *) {
            // Since 27.3 the user can allow only some apps. A mouse event can go to any app, so ask about all of them.
            options[kAXTrustedCheckOptionTargetBundleIdentifier] = kAXTrustedCheckTargetAllApplications
        }
        return options as CFDictionary
    }
}
