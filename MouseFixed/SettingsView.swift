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
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .fixedSize(horizontal: false, vertical: true)
    }
}
