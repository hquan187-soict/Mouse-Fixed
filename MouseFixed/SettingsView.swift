import MouseCore
import SwiftUI

struct SettingsView: View {
    @Bindable var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Form {
            Toggle("Enable Mouse Fixed", isOn: $model.isEnabled)
            LabeledContent("Status", value: model.status.message)
            if model.status == .needsPermission {
                Button("Grant Permission…") { openWindow(id: WindowID.permission) }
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
            } header: {
                Text("Mouse wheel")
            } footer: {
                Text("The trackpad is not affected.")
            }

            ButtonsSection(model: model)
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 620)
    }
}
