import AppKit
import SwiftUI

/// `--smoke-test` checks the parts that would ruin a night if they broke.
/// It touches the real display for about a second and puts it back.
@MainActor
enum SmokeTest {
    static func runIfRequested() -> Bool {
        guard CommandLine.arguments.contains("--smoke-test") else { return false }
        var failures = 0
        func check(_ name: String, _ ok: Bool) {
            print(ok ? "  ok    \(name)" : "  FAIL  \(name)")
            if !ok { failures += 1 }
        }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        func at(_ h: Int, _ m: Int, _ s: Int = 0) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: h, minute: m, second: s))!
        }
        let night = NightSchedule()
        func level(_ h: Int, _ m: Int, _ s: Int = 0) -> Double { night.level(at: at(h, m, s), calendar: calendar) }

        check("off just before 10pm", level(21, 59, 59) == 0 && !night.contains(at(21, 59, 59), calendar: calendar))
        check("inside at 10pm", night.contains(at(22, 0), calendar: calendar))
        check("half way at 10:05pm", abs(level(22, 5) - 0.5) < 1e-9)
        check("full at 10:10pm", level(22, 10) == 1)
        check("full after midnight", level(0, 0) == 1 && level(3, 30) == 1)
        check("easing out at 6:55am", abs(level(6, 55) - 0.5) < 1e-9)
        check("off at 7am and midday", level(7, 0) == 0 && level(12, 0) == 0)
        check("next end crosses midnight",
              night.next(minute: night.end, after: at(23, 0), calendar: calendar).timeIntervalSince(at(23, 0)) == 8 * 3600)
        var day = NightSchedule(); day.start = 9 * 60; day.end = 17 * 60; day.fade = 0
        check("daytime window", day.level(at: at(9, 0), calendar: calendar) == 1
              && day.level(at: at(17, 0), calendar: calendar) == 0)
        var off = night; off.enabled = false
        check("disabled schedule", off.level(at: at(23, 0), calendar: calendar) == 0)

        var config = Config()
        config.override = Override(on: false, until: at(23, 15))
        check("snooze holds, then lets go",
              Engine.strength(config, at: at(23, 10), calendar: calendar) == 0
              && Engine.strength(config, at: at(23, 15), calendar: calendar) == 1)

        let partial = try? JSONDecoder().decode(Config.self, from: Data(#"{"grains": {"laid": 9}, "mute": 0.3, "dim": 0.9, "warmth": 1, "deepen": true, "paper": "laid"}"#.utf8))
        check("old or odd settings load", partial?.grain == 1 && partial?.mute == 0 && partial?.paper == .laid)
        let older = try? JSONDecoder().decode(
            Config.self, from: Data(#"{"schedule": {"start": 1260, "end": 9999}}"#.utf8))
        check("a partial schedule keeps what it has", older?.schedule.start == 1260 && older?.schedule.end == 420)
        let folder = FileManager.default.temporaryDirectory.appending(path: "deckle-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? Data("not json".utf8).write(to: folder.appending(path: "config.json"))
        _ = Store(url: folder.appending(path: "config.json"))
        let kept = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        check("an unreadable file is kept", kept.contains { $0.hasPrefix("config-unreadable") })
        try? FileManager.default.removeItem(at: folder)
        config.grain = 0.7
        let trip = try? JSONDecoder().decode(Config.self, from: JSONEncoder().encode(config))
        check("settings round trip", trip == config)

        for paper in Paper.allCases {
            check("\(paper.title): keeps readable contrast", paper.sheet > 0.8 && paper.ink < 0.2)
            let f = Grain.field(paper), n = Grain.size
            func step(_ a: Int, _ b: Int) -> Float { (0..<n).reduce(0) { $0 + abs(f[$1 * n + a] - f[$1 * n + b]) } }
            check("\(paper.title): tile has no seam", step(n - 1, 0) < step(500, 501) * 1.6 + 60)
        }

        let id = CGMainDisplayID()
        func white() -> Float {
            var r = [Float](repeating: 0, count: 1024), g = r, b = r; var c: UInt32 = 0
            CGGetDisplayTransferByTable(id, 1024, &r, &g, &b, &c)
            return b[max(0, Int(c) - 1)]
        }
        // Another process's table cannot be reset from here, so a running Deckle
        // would make these three meaningless.
        if NSRunningApplication.runningApplications(withBundleIdentifier: "com.divijjain.deckle").isEmpty {
            let before = white(), tones = ToneEngine(), book = Paper.book.tone
            tones.apply(book)
            check("display takes the paper tone", abs(white() - Float(book.sheet) * before) < 0.02)
            CGDisplayRestoreColorSyncSettings()
            tones.repairIfNeeded()
            check("tone comes back if dropped", abs(white() - Float(book.sheet) * before) < 0.02)
            tones.restore()
            check("display is put back", abs(white() - before) < 0.01)
        } else {
            print("  SKIP  three display checks: quit Deckle to run them")
        }

        let paper = KeyLight.Saved(level: 0.3, auto: true, byPaper: true)
        let hand = KeyLight.Saved(level: 0.3, auto: true, byPaper: false)
        check("keys go dark when the paper starts", KeyLight.step(wanted: true, before: false, saved: nil) == .turnOff)
        check("keys lit by hand at night stay lit", KeyLight.step(wanted: true, before: true, saved: nil) == nil)
        check("keys come back when the paper ends", KeyLight.step(wanted: false, before: true, saved: paper) == .restore)
        check("keys come back if the night ended while closed", KeyLight.step(wanted: false, before: nil, saved: paper) == .restore)
        check("keys darkened by hand stay dark", KeyLight.step(wanted: false, before: true, saved: hand) == nil)
        let old = try? JSONDecoder().decode(KeyLight.Saved.self, from: Data(#"{"level": 0.2, "auto": true}"#.utf8))
        check("older keyboard setting loads", old?.level == 0.2)
        if let keys = KeyLight(), keys.level == 0 {
            // Restoring from dark would change the setting Deckle is holding.
            print("  SKIP  keyboard light: already off")
        } else if let keys = KeyLight() {
            let before = keys.current
            keys.turnOff()
            Thread.sleep(forTimeInterval: 0.6)
            check("keyboard light goes off", keys.current == KeyLight.Saved(level: 0, auto: false))
            keys.restore(before)
            Thread.sleep(forTimeInterval: 0.6)
            let after = keys.current
            print("        keys before \(before), after \(after)")
            check("keyboard light comes back", after.auto == before.auto
                  && (before.level == 0 || abs(after.level - before.level) < 0.05))
        } else {
            print("  SKIP  keyboard light: none on this Mac")
        }

        Task {
            for (name, ok) in await Snapshot.colourChecks() { check(name, ok) }
            print(failures == 0 ? "All good." : "\(failures) failed.")
            exit(failures == 0 ? 0 : 1)
        }
        return true
    }
}

/// `--snapshot <dir>` captures Deckle's own windows, which needs no Screen
/// Recording permission. The transfer table is never in a capture, so the
/// page sample has the tone painted in afterwards.
@MainActor
enum Snapshot {
    private typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?

    static func runIfRequested() -> Bool {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--snapshot"), args.count > i + 1 else { return false }
        let dir = URL(filePath: args[i + 1])
        Task { await run(dir); exit(0) }
        return true
    }

    private static func run(_ dir: URL) async {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return }
        let capture = unsafeBitCast(symbol, to: Capture.self)
        func save(_ image: CGImage?, _ name: String) {
            guard let image, let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
            else { print("could not capture \(name)"); return }
            try? png.write(to: dir.appending(path: name + ".png"))
        }

        let store = Store(url: nil), engine = Engine(store: store)
        for (name, view) in [("panel", AnyView(PanelView(store: store, engine: engine) {})),
                             ("settings", AnyView(SettingsView(store: store, hasKeyLight: true, unavailable: []).frame(width: 500, height: 900)))] {
            let host = NSHostingView(rootView: view.background(.background))
            let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: 80, y: 60), size: host.fittingSize),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            window.contentView = host
            window.orderFrontRegardless()
            try? await Task.sleep(for: .seconds(2))
            save(capture(.null, 8, UInt32(window.windowNumber), 1)?.takeRetainedValue(), name)
            window.orderOut(nil)
        }

        let size = CGSize(width: 520, height: 320), origin = CGPoint(x: 100, y: 100)
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let under = NSWindow(contentRect: CGRect(origin: origin, size: size), styleMask: .borderless,
                             backing: .buffered, defer: false)
        under.level = .screenSaver
        under.contentView = NSHostingView(rootView: SamplePage())
        under.orderFrontRegardless()
        for paper in Paper.allCases {
            let page = PageView(size: size, scale: scale)
            let over = NSPanel(contentRect: under.frame, styleMask: [.borderless, .nonactivatingPanel],
                               backing: .buffered, defer: false)
            over.isOpaque = false; over.backgroundColor = .clear; over.hasShadow = false
            over.level = NSWindow.Level(NSWindow.Level.screenSaver.rawValue + 1)
            over.contentView = page
            page.show(Surface(paper: paper, grain: Config.defaultGrain, saturation: Surface.saturation(
                                mute: paper.defaultMute, tone: paper.tone, grain: Config.defaultGrain),
                              lamp: paper == .laid ? 0.5 : 0, ruler: paper == .cotton ? 1 : 0, rulerHeight: 90))
            page.placeRuler(centre: 160)
            over.orderFrontRegardless()
            try? await Task.sleep(for: .seconds(0.6))
            let top = (NSScreen.screens.first?.frame.height ?? 0) - under.frame.maxY
            let rect = CGRect(origin: CGPoint(x: origin.x, y: top), size: size)
            // Only our two windows: the overlay, and what is below it inside `rect`.
            let shot = capture(rect, 4 | 8, UInt32(over.windowNumber), 0)?.takeRetainedValue()
            save(shot.flatMap { toned($0, paper.tone) }, "page-\(paper.rawValue)")
            over.orderOut(nil)
        }
    }

    /// Puts real colours under a real overlay and measures what comes out.
    static func colourChecks() async -> [(String, Bool)] {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else {
            return [("colour could be measured", false)]
        }
        let capture = unsafeBitCast(symbol, to: Capture.self)
        let swatches: [Color] = [.init(red: 0.75, green: 0.35, blue: 0.3), .init(red: 0.35, green: 0.65, blue: 0.4),
                                 .init(red: 0.3, green: 0.45, blue: 0.75), .init(red: 0.8, green: 0.65, blue: 0.35)]
        let frame = CGRect(x: 100, y: 100, width: 400, height: 100)
        let under = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        under.level = .screenSaver
        under.contentView = NSHostingView(rootView: HStack(spacing: 0) { ForEach(0..<4) { swatches[$0] } })
        under.orderFrontRegardless()
        try? await Task.sleep(for: .seconds(0.5))
        let top = (NSScreen.screens.first?.frame.height ?? 0) - frame.maxY

        /// Average spread between the strongest and weakest channel.
        func chroma(_ window: NSWindow, _ tone: Tone) -> Double? {
            let rect = CGRect(x: frame.minX, y: top, width: frame.width, height: frame.height)
            guard let shot = capture(rect, 4 | 8, UInt32(window.windowNumber), 0)?.takeRetainedValue(),
                  let image = toned(shot, tone),
                  let ctx = CGContext(data: nil, width: 4, height: 1, bitsPerComponent: 8, bytesPerRow: 16,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: 4, height: 1))
            let p = ctx.data!.bindMemory(to: UInt8.self, capacity: 16)
            return (0..<4).reduce(0.0) { sum, i in
                let c = [p[i * 4], p[i * 4 + 1], p[i * 4 + 2]].map(Double.init)
                return sum + c.max()! - c.min()!
            } / 4
        }

        guard let plain = chroma(under, .neutral), plain > 20 else { return [("colour could be measured", false)] }
        var results: [(String, Bool)] = []
        for paper in Paper.allCases {
            for mute in [0.0, 1.0] {
                let page = PageView(size: frame.size, scale: NSScreen.main?.backingScaleFactor ?? 2)
                let over = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                                   backing: .buffered, defer: false)
                over.isOpaque = false; over.backgroundColor = .clear; over.hasShadow = false
                over.level = NSWindow.Level(NSWindow.Level.screenSaver.rawValue + 1)
                over.contentView = page
                page.show(Surface(paper: paper, grain: Config.defaultGrain,
                                  saturation: Surface.saturation(mute: mute, tone: paper.tone, grain: Config.defaultGrain)))
                over.orderFrontRegardless()
                try? await Task.sleep(for: .seconds(0.4))
                let kept = (chroma(over, paper.tone) ?? -1) / plain
                over.orderOut(nil)
                let shown = Int((kept * 100).rounded())
                results.append(("\(paper.title): mute \(Int(mute * 100))% keeps \(shown)% of colour",
                                abs(kept - (1 - mute)) < 0.06))
            }
        }
        return results
    }

    private static func toned(_ image: CGImage, _ tone: Tone) -> CGImage? {
        let w = image.width, h = image.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let p = ctx.data!.bindMemory(to: UInt8.self, capacity: w * h * 4)
        for i in 0..<(w * h * 4) where i % 4 != 3 {
            p[i] = UInt8(255 * (tone.ink + (tone.sheet - tone.ink) * Double(p[i]) / 255))
        }
        return ctx.makeImage()
    }
}

private struct SamplePage: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("The Night Reader").font(.system(size: 26, weight: .semibold, design: .serif))
            Text("Paper does not shine. It takes the light that is already in the room and hands some of it back, unevenly, with a little warmth. A page is never quite white and ink is never quite black.")
                .font(.system(size: 15, design: .serif)).lineSpacing(5)
            HStack(spacing: 0) { ForEach([Color.red, .orange, .green, .blue, .purple, .black], id: \.self) { $0 } }
                .frame(height: 44)
            Text("Small interface text, 11 point, has to stay crisp.").font(.system(size: 11))
        }
        .foregroundStyle(.black).padding(28)
        .frame(width: 520, height: 320).background(.white)
    }
}
