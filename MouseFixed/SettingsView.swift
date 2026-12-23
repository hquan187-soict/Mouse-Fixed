import MouseCore
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @Bindable var model: AppModel
    @Environment(\.openWindow) private var openWindow
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginProblem: String?

    var body: some View {
        Form {
            Toggle("Enable Mouse Fixed", isOn: $model.isEnabled)
            LabeledContent("Status", value: model.status.message)
            if model.status == .needsPermission {
                Button("Grant Permission…") { openWindow(id: WindowID.permission) }
            }

            Toggle(isOn: Binding(get: { opensAtLogin }, set: setOpensAtLogin)) {
                Text("Open at login")
                if let loginProblem {
                    Text(loginProblem)
                }
            }

            Section {
                Picker("Smooth scrolling", selection: $model.scroll.smoothness) {
                    Text("Off").tag(ScrollSettings.Smoothness.off)
                    Text("Medium").tag(ScrollSettings.Smoothness.medium)
                    Text("High").tag(ScrollSettings.Smoothness.high)
                }
                Slider(value: $model.scroll.speed, in: 0.5...3, step: 0.25) {
                    Text("Speed")
                } minimumValueLabel: {
                    Text("Slow")
                } maximumValueLabel: {
                    Text("Fast")
                }
                .disabled(model.scroll.smoothness == .off)
                Toggle("Reverse vertical direction", isOn: $model.scroll.reverseVertical)
                Toggle("Reverse horizontal direction", isOn: $model.scroll.reverseHorizontal)
                KeyPicker(selection: $model.scroll.zoomKey, usedKey: model.scroll.sidewaysKey) {
                    Text("Zoom with a key")
                    Text("Hold the key and turn the wheel, like pinching on a trackpad. If this stops working after a macOS update, turn it off.")
                }
                KeyPicker(selection: $model.scroll.sidewaysKey, usedKey: model.scroll.zoomKey) {
                    Text("Scroll sideways with a key")
                }
            } header: {
                Text("Mouse wheel")
            } footer: {
                Text("The trackpad is not affected.")
            }

            ButtonsSection(model: model)
            IgnoredAppsSection(model: model)
        }
        .formStyle(.grouped)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            opensAtLogin = SMAppService.mainApp.status == .enabled
        }
        .frame(width: 520, height: 620)
    }

    private func setOpensAtLogin(_ isOn: Bool) {
        let service = SMAppService.mainApp
        do {
            try isOn ? service.register() : service.unregister()
            loginProblem = nil
        } catch {
            loginProblem = error.localizedDescription
        }
        if service.status == .requiresApproval {
            loginProblem = "Allow Mouse Fixed in System Settings > General > Login Items."
        }
        // The user can also change this in System Settings, so macOS has the last word.
        opensAtLogin = service.status == .enabled
    }
}
