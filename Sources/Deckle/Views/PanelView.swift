import SwiftUI

extension Color {
    init(_ c: RGB) { self.init(.sRGB, red: c.r, green: c.g, blue: c.b) }
}

enum Fmt {
    static func clock(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

    static func clock(minute: Int) -> String {
        clock(Calendar.current.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: Date()) ?? Date())
    }
}

/// The menu bar popover: everything you would reach for while reading.
struct PanelView: View {
    @ObservedObject var store: Store
    @ObservedObject var engine: Engine
    var openSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            if store.config.schedule.enabled {
                NightBar(schedule: store.config.schedule, now: engine.now)
            }
            papers
            sliders
            tools
            Divider()
            footer
        }
        .padding(16)
        .frame(width: 340)
        .onChange(of: look) { engine.preview() }
    }

    /// The settings that change how the page looks.
    private var look: [Double] {
        let c = store.config
        return [Double(Paper.allCases.firstIndex(of: c.paper) ?? 0), c.grain, c.warmth, c.mute,
                c.lamp ? 1 : 0]
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 22, weight: .semibold))
                Text(subtitle).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("Paper", isOn: Binding(get: { engine.isOn }, set: { engine.setOn($0) }))
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.large)
        }
    }

    private var title: String {
        if engine.isOn { return engine.pausedBy == nil ? store.config.paper.title : "Paused" }
        return engine.snoozedUntil == nil ? "Off" : "Snoozed"
    }

    private var subtitle: String {
        let schedule = store.config.schedule
        if engine.isOn, let app = engine.pausedBy { return "while \(app) is in front" }
        if let until = engine.snoozedUntil { return "back at \(Fmt.clock(until))" }
        guard schedule.enabled else { return engine.isOn ? "until you turn it off" : "no schedule set" }
        return engine.isOn
            ? "until \(Fmt.clock(minute: schedule.end))"
            : "starts at \(Fmt.clock(minute: schedule.start))"
    }

    // MARK: Papers

    private var papers: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
            ForEach(Paper.allCases) { paper in
                PaperSwatch(paper: paper, warmth: store.config.warmth, selected: store.config.paper == paper) {
                    store.config.paper = paper
                }
            }
        }
    }

    // MARK: Sliders

    private var sliders: some View {
        VStack(spacing: 10) {
            LevelRow(title: "Texture", symbol: "circle.dotted", value: $store.config.grain)
            LevelRow(title: "Warmth", symbol: "flame", value: $store.config.warmth)
            LevelRow(title: "Mute colour", symbol: "drop.halffull",
                     value: store.config.paper.isGreyscale ? .constant(1) : $store.config.mute)
                .disabled(store.config.paper.isGreyscale)
        }
    }

    // MARK: Tools

    private var tools: some View {
        HStack(spacing: 8) {
            ToolButton(title: "Lamp", symbol: "lamp.desk", active: store.config.lamp,
                       help: "Let the edges of the screen fall into shadow") { store.config.lamp.toggle() }
            ToolButton(title: "Ruler", symbol: "text.line.first.and.arrowtriangle.forward",
                       active: store.config.ruler,
                       help: "Light only the lines around the pointer (⌃⌥R)") { store.config.ruler.toggle() }
            ToolButton(title: "15 min off", symbol: "zzz", active: engine.snoozedUntil != nil,
                       help: "See true colours for 15 minutes") {
                engine.snoozedUntil == nil ? engine.snooze(minutes: 15) : engine.setOn(true)
            }
            .disabled(!engine.isOn && engine.snoozedUntil == nil)
        }
    }

    private var footer: some View {
        HStack {
            Button("Settings…", action: openSettings)
            Spacer()
            Button("Quit") { NSApp.terminate(nil) }
        }
        .buttonStyle(.plain)
        .font(.system(size: 12))
        .foregroundStyle(.secondary)
    }
}

// MARK: - Pieces

/// The night as a strip, sloped where the page fades, with a mark for now.
struct NightBar: View {
    var schedule: NightSchedule
    var now: Date

    var body: some View {
        VStack(spacing: 5) {
            GeometryReader { proxy in
                let progress = schedule.progress(at: now)
                ZStack(alignment: .leading) {
                    Capsule().fill(.primary.opacity(0.1))
                    if let progress {
                        Capsule().fill(.orange.gradient).frame(width: max(6, proxy.size.width * progress))
                    }
                }
            }
            .frame(height: 6)
            HStack {
                Text(Fmt.clock(minute: schedule.start))
                Spacer()
                Text(Fmt.clock(minute: schedule.end))
            }
            .font(.system(size: 11).monospacedDigit())
            .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Night from \(Fmt.clock(minute: schedule.start)) to \(Fmt.clock(minute: schedule.end))")
    }
}

/// A real piece of the paper, printed with its own ink.
struct PaperSwatch: View {
    var paper: Paper
    var warmth: Double
    var selected: Bool
    var action: () -> Void
    @State private var tile: CGImage?

    /// Shown at the current warmth, so the swatch matches the screen.
    private var tone: Tone { Tone(paper: paper, warmth: warmth) }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Color(tone.sheet)
                    .overlay {
                        Text("Aa")
                            .font(.system(size: 21, weight: .medium, design: .serif))
                            .foregroundStyle(Color(tone.ink))
                    }
                    // An overlay, because the tile is far bigger than the swatch
                    // and must not take part in layout.
                    .overlay {
                        if let tile { Image(decorative: tile, scale: 2).opacity(0.16) }
                    }
                .frame(height: 50)
                .clipShape(.rect(cornerRadius: 9))
                .overlay {
                    RoundedRectangle(cornerRadius: 9)
                        .strokeBorder(selected ? Color.orange : .primary.opacity(0.12), lineWidth: selected ? 2.5 : 1)
                }
                Text(paper.title)
                    .font(.system(size: 11, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? .primary : .secondary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(paper.detail)
        .accessibilityLabel("\(paper.title). \(paper.detail)")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .task { tile = await Task.detached { Grain.tile(paper) }.value }
    }
}

struct LevelRow: View {
    var title: String
    var symbol: String
    @Binding var value: Double

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).frame(width: 16).foregroundStyle(.secondary)
            Text(title).frame(width: 80, alignment: .leading)
            Slider(value: $value, in: 0...1) { Text(title) }
                .labelsHidden()
                .controlSize(.small)
                .tint(.orange)
            Text(value, format: .percent.precision(.fractionLength(0)))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 36, alignment: .trailing)
        }
        .font(.system(size: 12))
    }
}

struct ToolButton: View {
    var title: String
    var symbol: String
    var active: Bool
    var help: String
    var action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 15)).frame(height: 18)
                Text(title).font(.system(size: 11))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .foregroundStyle(active ? Color.orange : .primary)
            .background(active ? Color.orange.opacity(0.16) : .primary.opacity(0.06), in: .rect(cornerRadius: 10))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.4)
        .help(help)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}
