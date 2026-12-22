import SwiftUI

@main
struct MouseFixedApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        MenuBarExtra {
            MenuContent(model: model)
        } label: {
            Label("Mouse Fixed", systemImage: model.status == .running ? "computermouse.fill" : "computermouse")
        }

        Window("Permission", id: WindowID.permission) {
            PermissionView(model: model)
        }
        .windowResizability(.contentSize)

        #if DEBUG
        Window("Event Inspector", id: WindowID.inspector) {
            EventInspectorView(model: model)
        }
        #endif

        Settings {
            SettingsView(model: model)
        }
    }
}

enum WindowID {
    static let permission = "permission"
    static let inspector = "inspector"
}

private struct MenuContent: View {
    @Bindable var model: AppModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Text(model.status.message)
        Toggle("Enabled", isOn: $model.isEnabled)
        if model.status == .needsPermission {
            Button("Grant Permission…") {
                bringAppForward()
                openWindow(id: WindowID.permission)
            }
        }

        Divider()

        Button("Settings…") {
            bringAppForward()
            openSettings()
        }
        .keyboardShortcut(",")
        #if DEBUG
        Button("Event Inspector") {
            bringAppForward()
            openWindow(id: WindowID.inspector)
        }
        #endif

        Divider()

        Button("Quit Mouse Fixed") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    /// An app without a Dock icon opens its windows behind the current app unless it activates first.
    private func bringAppForward() {
        NSApp.activate(ignoringOtherApps: true)
    }
}
