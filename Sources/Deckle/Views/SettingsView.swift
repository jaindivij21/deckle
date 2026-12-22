import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @ObservedObject var store: Store
    var hasKeyLight: Bool
    var unavailable: [HotKeys.Action]
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    var body: some View {
        Form {
            Section("Night") {
                Toggle("Turn on by itself", isOn: $store.config.schedule.enabled)
                if store.config.schedule.enabled {
                    DatePicker("From", selection: time(\.start), displayedComponents: .hourAndMinute)
                    DatePicker("To", selection: time(\.end), displayedComponents: .hourAndMinute)
                    Picker("Fade in and out", selection: $store.config.schedule.fade) {
                        Text("Straight away").tag(0)
                        ForEach([5, 10, 20, 30, 60], id: \.self) { Text("Over \($0) minutes").tag($0) }
                    }
                }
                if hasKeyLight {
                    Toggle(isOn: $store.config.keysFollowPaper) {
                        Text("Keyboard light off with the paper")
                        Text("It comes back when the paper ends.")
                    }
                }
                LabeledContent {
                    Button("Night Shift settings…") {
                        NSWorkspace.shared.open(
                            URL(string: "x-apple.systempreferences:com.apple.Displays-Settings.extension")!)
                    }
                } label: {
                    Text("Warmth")
                    Text("Night Shift handles this.")
                }
            }

            Section("Reading tools") {
                LabeledContent("Lamp shadow") {
                    Slider(value: $store.config.lampStrength, in: 0.1...1).frame(width: 200)
                }
                LabeledContent("Ruler height") {
                    Slider(value: $store.config.rulerHeight, in: 80...500).frame(width: 200)
                }
            }

            Section {
                ForEach(store.config.pausedApps, id: \.self) { id in
                    PausedAppRow(id: id) { store.config.pausedApps.removeAll { $0 == id } }
                }
                Button("Add an app…", action: addApp)
            } header: {
                Text("Pause in these apps")
            } footer: {
                Text("For photos, video and design work, where colour has to be right.")
            }

            Section("Shortcuts") {
                ForEach(HotKeys.Action.allCases, id: \.self) { action in
                    LabeledContent(action.title) {
                        Text(unavailable.contains(action) ? "\(action.label), used by another app" : action.label)
                            .monospaced()
                    }
                }
            }

            Section("General") {
                Toggle("Open at login", isOn: Binding(get: { opensAtLogin }, set: setLogin))
                if let loginError { Text(loginError).foregroundStyle(.red) }
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 460, minHeight: 420)
        .onAppear { opensAtLogin = SMAppService.mainApp.status == .enabled }
    }

    private func time(_ key: WritableKeyPath<NightSchedule, Int>) -> Binding<Date> {
        Binding {
            let minute = store.config.schedule[keyPath: key]
            return Calendar.current.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: Date()) ?? Date()
        } set: {
            let c = Calendar.current.dateComponents([.hour, .minute], from: $0)
            store.config.schedule[keyPath: key] = (c.hour ?? 0) * 60 + (c.minute ?? 0)
        }
    }

    private func addApp() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(filePath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        guard panel.runModal() == .OK else { return }
        for id in panel.urls.compactMap({ Bundle(url: $0)?.bundleIdentifier })
        where !store.config.pausedApps.contains(id) {
            store.config.pausedApps.append(id)
        }
    }

    private func setLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginError = nil
        } catch {
            loginError = "macOS refused: \(error.localizedDescription)"
        }
        opensAtLogin = SMAppService.mainApp.status == .enabled
    }
}

private struct PausedAppRow: View {
    var id: String
    var remove: () -> Void

    var body: some View {
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
        HStack {
            if let url {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 20, height: 20)
            }
            Text(url.map { FileManager.default.displayName(atPath: $0.path) } ?? id)
            Spacer()
            Button("Remove", systemImage: "minus.circle", action: remove)
                .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
        }
    }
}
