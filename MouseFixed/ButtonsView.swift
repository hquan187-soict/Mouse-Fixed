import AppKit
import MouseCore
import SwiftUI
import UniformTypeIdentifiers

/// The part of the settings where each mouse button gets its actions.
struct ButtonsSection: View {
    private enum Prompt: Identifiable {
        case button
        case keys(Trigger)

        var id: String { "\(self)" }
    }

    @Bindable var model: AppModel
    @State private var prompt: Prompt?
    @State private var disabledShortcuts: Set<SystemShortcut> = []

    var body: some View {
        Section {
            ForEach($model.buttons.assignments, id: \.trigger) { $assignment in
                row($assignment)
            }
            Button("Add…") { prompt = .button }
                .disabled(model.status != .running)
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
        } header: {
            Text("Mouse buttons")
        } footer: {
            Text("Buttons without an action work as usual. The left button can't be changed.")
        }
        .onAppear(perform: checkShortcuts)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            checkShortcuts()
        }
        .sheet(item: $prompt) { prompt in
            switch prompt {
            case .button:
                ButtonPrompt(model: model)
            case .keys(let trigger):
                KeysPrompt { setAction(.shortcut($0), for: trigger) }
            }
        }
    }

    @ViewBuilder
    private func row(_ assignment: Binding<ButtonSettings.Assignment>) -> some View {
        let trigger = assignment.wrappedValue.trigger
        let action = assignment.wrappedValue.action
        VStack(alignment: .leading) {
            HStack {
                Text(trigger.buttonName)
                Spacer()
                Picker("When", selection: assignment.trigger.press) {
                    ForEach(Trigger.Press.allCases, id: \.self) { press in
                        if press == trigger.press || model.buttons.freePresses(for: trigger.button).contains(press) {
                            Text(press.title).tag(press)
                        }
                    }
                }
                .labelsHidden()
                .fixedSize()
                Menu(action.title) {
                    ForEach(Action.simpleGroups, id: \.self) { group in
                        ForEach(group, id: \.self) { action in
                            Button(action.title) { assignment.wrappedValue.action = action }
                        }
                        Divider()
                    }
                    Button("Keyboard Shortcut…") { prompt = .keys(trigger) }
                    Button("Open App…") { chooseApp(for: trigger) }
                }
                .fixedSize()
                .accessibilityLabel("Action: \(action.title)")
                Button("Remove", systemImage: "minus.circle") {
                    model.buttons.assignments.removeAll { $0.trigger == trigger }
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
            }
            if let shortcut = SystemShortcut(action), disabledShortcuts.contains(shortcut) {
                Label(
                    "macOS has this turned off. Turn it on in System Settings > Keyboard > Keyboard Shortcuts > Mission Control.",
                    systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
        }
    }

    private func checkShortcuts() {
        disabledShortcuts = Set(SystemShortcut.allCases.filter { $0.keys == nil })
    }

    private func setAction(_ action: Action, for trigger: Trigger) {
        guard let index = model.buttons.assignments.firstIndex(where: { $0.trigger == trigger }) else { return }
        model.buttons.assignments[index].action = action
    }

    private func chooseApp(for trigger: Trigger) {
        if let url = URL.chooseApp() {
            setAction(.openApp(path: url.path(percentEncoded: false)), for: trigger)
        }
    }
}

/// The part of the settings with the apps that use the mouse buttons in their own way.
struct IgnoredAppsSection: View {
    @Bindable var model: AppModel

    var body: some View {
        Section {
            ForEach(model.buttons.ignoredApps, id: \.self) { app in
                HStack {
                    Text(name(of: app))
                    Spacer()
                    Button("Remove", systemImage: "minus.circle") {
                        model.buttons.ignoredApps.removeAll { $0 == app }
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                }
            }
            Button("Add App…", action: add)
        } header: {
            Text("Ignored apps")
        } footer: {
            Text("In these apps every button works as usual. Add apps that need the middle button themselves, such as Blender.")
        }
    }

    private func add() {
        guard let url = URL.chooseApp(), let app = Bundle(url: url)?.bundleIdentifier,
            !model.buttons.ignoredApps.contains(app)
        else { return }
        model.buttons.ignoredApps.append(app)
    }

    /// An app that is no longer installed only has its identifier.
    private func name(of app: String) -> String {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: app)?.deletingPathExtension().lastPathComponent ?? app
    }
}

/// Waits for a mouse button and adds it to the settings.
private struct ButtonPrompt: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var fullButton: String?

    var body: some View {
        PromptLayout(title: "Press a mouse button") {
            if let fullButton {
                Text("\(fullButton) already has an action for every kind of press. Press another button.")
            } else {
                Text("Press the button you want to set up. If nothing happens, macOS can't see that button, so it can't have an action.")
            }
        }
        .onAppear(perform: wait)
        .onDisappear(perform: model.cancelCapture)
    }

    private func wait() {
        model.captureButton { button in
            let free = model.buttons.freePresses(for: button)
            // The right and middle buttons keep their normal click unless the user decides otherwise.
            guard let press = free.first(where: { $0 != .click || button > 2 }) ?? free.first else {
                fullButton = Trigger(button: button, press: .click).buttonName
                wait()
                return
            }
            let trigger = Trigger(button: button, press: press)
            model.buttons.assignments.append(.init(trigger: trigger, action: trigger.suggestedAction))
            dismiss()
        }
    }
}

/// Waits for a keyboard shortcut.
private struct KeysPrompt: View {
    let onKeys: (KeyCombo) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var monitor: Any?

    var body: some View {
        PromptLayout(title: "Press a keyboard shortcut") {
            Text("Press the keys that the mouse button should press for you.")
        }
        .onAppear {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                onKeys(KeyCombo(event))
                dismiss()
                return nil
            }
        }
        .onDisappear {
            monitor.map(NSEvent.removeMonitor)
            monitor = nil
        }
    }
}

private struct PromptLayout<Message: View>: View {
    let title: String
    @ViewBuilder let message: Message
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 12) {
            Text(title)
                .font(.title2.bold())
            message
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Cancel", role: .cancel) { dismiss() }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(24)
        .frame(width: 360)
    }
}

extension URL {
    @MainActor
    fileprivate static func chooseApp() -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(filePath: "/Applications")
        return panel.runModal() == .OK ? panel.url : nil
    }
}

struct KeyPicker<Label: View>: View {
    @Binding var selection: ButtonSettings.ModifierKey?
    /// A key that already does something else.
    var usedKey: ButtonSettings.ModifierKey?
    @ViewBuilder let label: Label

    var body: some View {
        Picker(selection: $selection) {
            Text("Off").tag(ButtonSettings.ModifierKey?.none)
            ForEach(ButtonSettings.ModifierKey.allCases.filter { $0 != usedKey }, id: \.self) { key in
                Text(key.title).tag(Optional(key))
            }
        } label: {
            label
        }
    }
}

extension ButtonSettings.ModifierKey {
    fileprivate var title: String {
        switch self {
        case .option: "⌥ Option"
        case .control: "⌃ Control"
        case .shift: "⇧ Shift"
        case .command: "⌘ Command"
        }
    }
}

extension Trigger {
    fileprivate var buttonName: String {
        switch button {
        case 1: "Right button"
        case 2: "Middle button"
        default: "Button \(button + 1)"
        }
    }
}

extension Trigger.Press {
    fileprivate var title: String {
        switch self {
        case .click: "Click"
        case .doubleClick: "Double click"
        case .hold: "Hold"
        case .dragUp: "Hold and drag up"
        case .dragDown: "Hold and drag down"
        case .dragLeft: "Hold and drag left"
        case .dragRight: "Hold and drag right"
        }
    }
}

extension Action {
    /// Every action that needs no further choice.
    fileprivate static let simpleGroups: [[Action]] = [
        [.back, .forward],
        [.missionControl, .appExpose, .showDesktop, .spaceLeft, .spaceRight],
        [.nothing],
    ]

    fileprivate var title: String {
        switch self {
        case .nothing: "Do Nothing"
        case .back: "Back"
        case .forward: "Forward"
        case .missionControl: "Mission Control"
        case .appExpose: "App Exposé"
        case .showDesktop: "Show Desktop"
        case .spaceLeft: "Move Left a Space"
        case .spaceRight: "Move Right a Space"
        case .shortcut(let keys): "Press \(keys.label)"
        case .openApp(let path): "Open \(URL(filePath: path).deletingPathExtension().lastPathComponent)"
        }
    }
}

extension KeyCombo {
    fileprivate init(_ event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([
            .control, .option, .shift, .command, .function, .numericPad,
        ])
        let symbols: [(NSEvent.ModifierFlags, String)] = [
            (.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘"),
        ]
        let key =
            Self.keyNames[event.keyCode] ?? event.characters(byApplyingModifiers: [])?.uppercased()
            ?? "Key \(event.keyCode)"
        self.init(
            keyCode: event.keyCode,
            // AppKit and Core Graphics use the same bits for these.
            flags: UInt64(modifiers.rawValue),
            label: symbols.filter { modifiers.contains($0.0) }.map(\.1).joined() + key)
    }

    /// Keys whose character is invisible.
    private static let keyNames: [UInt16: String] = [
        36: "Return", 48: "Tab", 49: "Space", 51: "Delete", 53: "Esc", 76: "Enter", 117: "Forward Delete",
        115: "Home", 119: "End", 116: "Page Up", 121: "Page Down", 123: "←", 124: "→", 125: "↓", 126: "↑",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10",
        103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15", 106: "F16", 64: "F17", 79: "F18", 80: "F19",
    ]
}
