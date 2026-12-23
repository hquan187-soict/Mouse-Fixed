import MouseCore
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    let model: AppModel

    var body: some View {
        TabView {
            GeneralTab(model: model)
                .tabItem { Label("General", systemImage: "gearshape") }
            ScrollingTab(model: model)
                .tabItem { Label("Scrolling", systemImage: "arrow.up.and.down") }
            ButtonsTab(model: model)
                .tabItem { Label("Buttons", systemImage: "computermouse") }
            GesturesTab(model: model)
                .tabItem { Label("Gestures", systemImage: "hand.draw") }
            AboutTab()
                .tabItem { Label("About", systemImage: "info.circle") }
        }
        .formStyle(.grouped)
        .frame(width: 540, height: 480)
    }
}

private struct GeneralTab: View {
    @Bindable var model: AppModel
    @Environment(\.openWindow) private var openWindow
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginProblem: String?
    @State private var asksToRestore = false

    var body: some View {
        Form {
            Section {
                Toggle("Enable Mouse Fixed", isOn: $model.isEnabled)
                LabeledContent("Status") { Text(model.status.message) }
                if model.status == .needsPermission {
                    Button("Grant Permission…") { openWindow(id: WindowID.welcome) }
                }
            }
            Section {
                Toggle(isOn: Binding(get: { opensAtLogin }, set: setOpensAtLogin)) {
                    Text("Open at login")
                    if let loginProblem {
                        Text(verbatim: loginProblem)
                    }
                }
            }
            Section {
                Button("Restore Defaults…") { asksToRestore = true }
                    .confirmationDialog("Restore the default settings?", isPresented: $asksToRestore) {
                        Button("Restore Defaults", role: .destructive, action: model.restoreDefaults)
                    } message: {
                        Text("Your settings for scrolling, buttons, gestures and ignored apps will be lost.")
                    }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            opensAtLogin = SMAppService.mainApp.status == .enabled
        }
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
            loginProblem = String(localized: "Allow Mouse Fixed in System Settings > General > Login Items.")
        }
        // The user can also change this in System Settings, so macOS has the last word.
        opensAtLogin = service.status == .enabled
    }
}

private struct ScrollingTab: View {
    @Bindable var model: AppModel

    var body: some View {
        Form {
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
            } footer: {
                Text("The trackpad is not affected.")
            }
            Section {
                KeyPicker(selection: $model.scroll.zoomKey, usedKey: model.scroll.sidewaysKey) {
                    Text("Zoom with a key")
                    Text("Hold the key and turn the wheel, like pinching on a trackpad. If this stops working after a macOS update, turn it off.")
                }
                KeyPicker(selection: $model.scroll.sidewaysKey, usedKey: model.scroll.zoomKey) {
                    Text("Scroll sideways with a key")
                }
            }
        }
    }
}

private struct ButtonsTab: View {
    let model: AppModel

    var body: some View {
        Form {
            AssignmentsSection(
                model: model, presses: Trigger.Press.allCases.filter { !Trigger.Press.drags.contains($0) },
                footer: "Buttons without an action work as usual. The left button can't be changed.")
            IgnoredAppsSection(model: model)
        }
    }
}

private struct GesturesTab: View {
    @Bindable var model: AppModel

    var body: some View {
        Form {
            AssignmentsSection(
                model: model, presses: Trigger.Press.drags,
                footer: "Hold a mouse button and move the mouse. A short press still works as a normal click.")
            Section {
                Toggle(isOn: $model.buttons.followsMouse) {
                    Text("Follow the mouse")
                    Text(
                        model.canFollowMouse
                            ? "While you drag, Spaces, Mission Control and App Exposé move with your hand, like on a trackpad. If this stops working after a macOS update, turn it off."
                            : "This version of macOS doesn't support it.")
                }
                .disabled(!model.canFollowMouse)
                KeyPicker(selection: $model.buttons.dragKey) {
                    Text("Drag with a key")
                    Text("Hold the key and move the mouse, without pressing a button. It does the same as dragging with the middle button.")
                }
            }
        }
    }
}

private struct AboutTab: View {
    private let info = Bundle.main.infoDictionary

    var body: some View {
        VStack(spacing: 12) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
                .accessibilityHidden(true)
            Text(verbatim: "Mouse Fixed")
                .font(.title.bold())
            Text("Version \(info?["CFBundleShortVersionString"] as? String ?? "")")
                .foregroundStyle(.secondary)
            Text("Smooth scrolling and trackpad gestures for any mouse.")
            Link("Source code on GitHub", destination: URL(string: "https://github.com/hquan187-soict/Mouse-Fixed")!)
            Text("An independent project, inspired by Mac Mouse Fix.")
                .font(.callout)
                .foregroundStyle(.secondary)
            Text(verbatim: info?["NSHumanReadableCopyright"] as? String ?? "")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
