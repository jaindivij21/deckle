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
        check("depth grows to 1am", night.depth(at: at(22, 0), calendar: calendar) == 0
              && night.depth(at: at(1, 0), calendar: calendar) == 1)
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

        let partial = try? JSONDecoder().decode(Config.self, from: Data(#"{"mute": 9, "dim": 0.9, "paper": "laid"}"#.utf8))
        check("old or odd settings load", partial?.mute == 1 && partial?.paper == .laid && partial?.warmth == Config().warmth)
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

        var cold = Config(); cold.warmth = 0
        check("warmth at 0 stays at 0 all night", cold.warmth(atDepth: 1) == 0)
        for paper in Paper.allCases {
            let plain = Tone(paper: paper, warmth: 0)
            check("\(paper.title): no tint at 0% warmth",
                  plain.sheet.r == plain.sheet.b && plain.sheet.r == plain.sheet.g && plain.ink.r == plain.ink.b)
            let darkest = Tone(paper: paper, warmth: 1)
            check("\(paper.title): readable at the extremes",
                  darkest.sheet.r > 0.2 && darkest.sheet.r > darkest.ink.r * 3)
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
        let before = white(), tones = ToneEngine(), book = Tone(paper: .book, warmth: 0.2)
        tones.apply(book)
        check("display takes the paper tone", abs(white() - Float(book.sheet.b) * before) < 0.02)
        CGDisplayRestoreColorSyncSettings()
        tones.repairIfNeeded()
        check("tone comes back if dropped", abs(white() - Float(book.sheet.b) * before) < 0.02)
        tones.restore()
        check("display is put back", abs(white() - before) < 0.01)

        print(failures == 0 ? "All good." : "\(failures) failed.")
        exit(failures == 0 ? 0 : 1)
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
                             ("settings", AnyView(SettingsView(store: store, unavailable: []).frame(width: 500, height: 900)))] {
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
        for (paper, warmth) in Paper.allCases.map({ ($0, Config().warmth) }) + [(.book, 0), (.book, 0.5), (.book, 1)] {
            let page = PageView(size: size, scale: scale)
            let over = NSPanel(contentRect: under.frame, styleMask: [.borderless, .nonactivatingPanel],
                               backing: .buffered, defer: false)
            over.isOpaque = false; over.backgroundColor = .clear; over.hasShadow = false
            over.level = NSWindow.Level(NSWindow.Level.screenSaver.rawValue + 1)
            over.contentView = page
            page.show(Surface(paper: paper, grain: Config.defaultGrain, mute: paper.isGreyscale ? 1 : 0.3,
                              lamp: paper == .laid ? 0.5 : 0, ruler: paper == .cotton ? 1 : 0, rulerHeight: 90))
            page.placeRuler(centre: 160)
            over.orderFrontRegardless()
            try? await Task.sleep(for: .seconds(0.6))
            let top = (NSScreen.screens.first?.frame.height ?? 0) - under.frame.maxY
            let rect = CGRect(origin: CGPoint(x: origin.x, y: top), size: size)
            // Only our two windows: the overlay, and what is below it inside `rect`.
            let shot = capture(rect, 4 | 8, UInt32(over.windowNumber), 0)?.takeRetainedValue()
            save(shot.flatMap { toned($0, Tone(paper: paper, warmth: warmth)) },
                 "page-\(paper.rawValue)-\(Int(warmth * 100))")
            over.orderOut(nil)
        }
    }

    private static func toned(_ image: CGImage, _ tone: Tone) -> CGImage? {
        let w = image.width, h = image.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let p = ctx.data!.bindMemory(to: UInt8.self, capacity: w * h * 4)
        let lo = [tone.ink.r, tone.ink.g, tone.ink.b], hi = [tone.sheet.r, tone.sheet.g, tone.sheet.b]
        for i in 0..<(w * h) {
            for c in 0..<3 {
                p[i * 4 + c] = UInt8(255 * (lo[c] + (hi[c] - lo[c]) * Double(p[i * 4 + c]) / 255))
            }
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
