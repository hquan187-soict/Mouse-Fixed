import MouseCore
import SwiftUI

struct PermissionView: View {
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if model.status == .needsPermission {
                Text("Mouse Fixed needs your permission")
                    .font(.title2.bold())
                Text("macOS asks for this before any app can read and change mouse events. Mouse Fixed does not record what you do.")
                    .foregroundStyle(.secondary)

                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                        Text("\(index + 1). \(step)")
                    }
                }

                Button("Open System Settings") {
                    Permission.request()
                    Permission.openSystemSettings()
                }
                .keyboardShortcut(.defaultAction)

                Text("If the button opens the wrong page, follow the steps by hand. This window updates by itself.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                Label("Permission granted", systemImage: "checkmark.circle.fill")
                    .font(.title2.bold())
                Text("Status: \(model.status.message)")
                    .foregroundStyle(.secondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(24)
        .frame(width: 460, alignment: .leading)
    }

    private var steps: [String] {
        let openPane = "Open System Settings > Privacy & Security > \(Permission.pane.title)."
        switch Permission.pane {
        case .accessibility, .deviceControl:
            return [
                openPane,
                "Find Mouse Fixed in the list. If it is missing, click + and choose it.",
                "Turn on the switch and confirm with Touch ID or your password.",
            ]
        case .protectionOverride:
            return [
                openPane,
                "If Mouse Fixed is missing from the list, click + and choose it.",
                "Click Override System Protections. Choose Apps is not enough, because the mouse works in every app.",
                "Read each warning and click OK, then click Allow System & App Protection Override.",
                "Confirm with Touch ID or your password, then click Modify Settings.",
            ]
        }
    }
}
