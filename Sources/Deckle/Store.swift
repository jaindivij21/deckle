import Combine
import Foundation

/// One JSON file in Application Support.
@MainActor
final class Store: ObservableObject {
    @Published var config: Config

    private let url: URL?
    private var saver: AnyCancellable?

    /// Pass nil to keep everything in memory (smoke test and snapshots).
    init(url: URL?) {
        self.url = url
        config = Config()
        if let url, let data = try? Data(contentsOf: url) {
            if let saved = try? JSONDecoder().decode(Config.self, from: data) {
                config = saved
            } else {
                // Keep the only copy of a file we could not read.
                let backup = url.deletingLastPathComponent()
                    .appending(path: "config-unreadable-\(Int(Date().timeIntervalSince1970)).json")
                try? data.write(to: backup)
                NSLog("Deckle: settings were unreadable, kept a copy at \(backup.path)")
            }
        }
        saver = $config.dropFirst().removeDuplicates()
            .debounce(for: .milliseconds(400), scheduler: RunLoop.main)
            .sink { [weak self] in self?.write($0) }
    }

    static var defaultURL: URL {
        URL.applicationSupportDirectory.appending(path: "Deckle/config.json")
    }

    func flush() { write(config) }

    private func write(_ config: Config) {
        guard let url else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try encoder.encode(config).write(to: url, options: .atomic)
        } catch {
            NSLog("Deckle: could not save settings: \(error)")
        }
    }
}
