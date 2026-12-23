import SwiftUI

@main
struct MouseFixedApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        MenuBarExtra {
            MenuContent(model: model)
        } label: {
            MenuLabel(status: model.status)
        }

        Window("Welcome", id: WindowID.welcome) {
            WelcomeView(model: model)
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
    static let welcome = "welcome"
    static let inspector = "inspector"
}

/// The only view that exists from the start, so it also opens the first window.
private struct MenuLabel: View {
    let status: AppModel.Status
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Label("Mouse Fixed", systemImage: status == .running ? "computermouse.fill" : "computermouse")
            .task {
                if status == .needsPermission {
                    NSApp.activate(ignoringOtherApps: true)
                    openWindow(id: WindowID.welcome)
                }
            }
    }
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
                openWindow(id: WindowID.welcome)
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
