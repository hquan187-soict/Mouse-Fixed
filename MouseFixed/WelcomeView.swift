import MouseCore
import SwiftUI

/// Opens by itself as long as the app may not read the mouse, and leads to that permission.
struct WelcomeView: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 64, height: 64)
                    .accessibilityHidden(true)
                VStack(alignment: .leading) {
                    Text("Welcome to Mouse Fixed")
                        .font(.title2.bold())
                    Text("Smooth scrolling and trackpad gestures for any mouse.")
                        .foregroundStyle(.secondary)
                }
            }
            Divider()
            if model.status == .needsPermission {
                permission
            } else {
                ready
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(24)
        .frame(width: 480, alignment: .leading)
    }

    @ViewBuilder
    private var permission: some View {
        Text("One step left: your permission")
            .font(.headline)
        Text("macOS asks for this before any app can read and change mouse events. Mouse Fixed does not record what you do.")
            .foregroundStyle(.secondary)

        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline) {
                    Text(verbatim: "\(index + 1).")
                    Text(step)
                }
            }
        }

        Button("Open System Settings") {
            Permission.request()
            Permission.openSystemSettings()
        }
        .keyboardShortcut(.defaultAction)

        VStack(alignment: .leading, spacing: 8) {
            Text("If the button opens the wrong page, follow the steps by hand. This window updates by itself.")
            Text("Did you just update the app? If Mouse Fixed is already on in the list, remove it with − and add it again.")
        }
        .font(.callout)
        .foregroundStyle(.secondary)
    }

    @ViewBuilder
    private var ready: some View {
        Label("You're all set", systemImage: "checkmark.circle.fill")
            .font(.headline)
        Text("Turn the wheel to feel the smooth scrolling. Then hold the middle button and move the mouse:")
            .foregroundStyle(.secondary)
        Grid(alignment: .leading, verticalSpacing: 8) {
            // What `ButtonSettings.initial` does.
            GridRow { Image(systemName: "arrow.left.and.right").accessibilityHidden(true); Text("Left or right: switch between Spaces") }
            GridRow { Image(systemName: "arrow.up").accessibilityHidden(true); Text("Up: Mission Control") }
            GridRow { Image(systemName: "arrow.down").accessibilityHidden(true); Text("Down: App Exposé") }
        }
        Text("Mouse Fixed stays in the menu bar. Click the mouse icon there to change anything.")
            .foregroundStyle(.secondary)
        HStack {
            Button("Settings…") {
                dismiss()
                openSettings()
            }
            Spacer()
            Button("Done") { dismiss() }
                .keyboardShortcut(.defaultAction)
        }
    }

    private var steps: [LocalizedStringKey] {
        // The names in System Settings are translated in the string catalog under their English name.
        let pane = String(localized: String.LocalizationValue(Permission.pane.title))
        let openPane: LocalizedStringKey = "Open System Settings > Privacy & Security > \(pane)."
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
