import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store: Store
    let engine: Engine
    private(set) var hotKeys: HotKeys?

    override init() {
        let testing = CommandLine.arguments.contains { $0.hasPrefix("--") }
        store = Store(url: testing ? nil : Store.defaultURL)
        engine = Engine(store: store)
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        if SmokeTest.runIfRequested() || Snapshot.runIfRequested() { return }

        // Two copies would fight over the display.
        if let id = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: id).count > 1 {
            NSApp.terminate(nil)
            return
        }
        engine.start()
        hotKeys = HotKeys { [weak self] action in
            guard let self else { return }
            switch action {
            case .toggle:   engine.toggle()
            case .ruler:    store.config.ruler.toggle()
            case .keyLight: engine.toggleKeyLight()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) { engine.stop() }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

@main
struct DeckleApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        MenuBarExtra {
            PanelView(store: delegate.store, engine: delegate.engine) {
                NSApp.activate(ignoringOtherApps: true)
                openWindow(id: "settings")
            }
        } label: {
            MenuBarLabel(engine: delegate.engine)
        }
        .menuBarExtraStyle(.window)

        Window("Deckle Settings", id: "settings") {
            SettingsView(store: delegate.store, hasKeyLight: delegate.engine.hasKeyLight,
                         unavailable: delegate.hotKeys?.unavailable ?? [])
        }
        .defaultSize(width: 500, height: 680)
        .windowResizability(.contentMinSize)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
        .commandsRemoved()
    }
}

private struct MenuBarLabel: View {
    @ObservedObject var engine: Engine

    var body: some View {
        Image(systemName: engine.isOn && engine.pausedBy == nil ? "book.pages.fill" : "book.pages")
            .accessibilityLabel(engine.isOn ? "Deckle, on" : "Deckle, off")
    }
}
