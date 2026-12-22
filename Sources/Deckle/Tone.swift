import AppKit

/// What the display does to white and black. Everything between is a straight
/// line, so contrast softens evenly and text edges stay sharp.
struct Tone: Equatable {
    var sheet: Double
    var ink: Double

    static let neutral = Tone(sheet: 1, ink: 0)

    func mixed(_ other: Tone, _ t: Double) -> Tone {
        Tone(sheet: sheet + (other.sheet - sheet) * t, ink: ink + (other.ink - ink) * t)
    }
}

extension Paper {
    var tone: Tone { Tone(sheet: sheet, ink: ink) }
}

/// Applies a `Tone` through each display's transfer table.
///
/// A translucent window can only add one flat colour, which turns blacks to
/// mud. The transfer table moves white and black separately, costs no GPU time,
/// covers full-screen apps and never shows up in screenshots. macOS puts the
/// original table back when the process ends, even after a crash.
@MainActor
final class ToneEngine {
    private struct Table {
        var r, g, b: [Float]
    }

    private var originals: [CGDirectDisplayID: Table] = [:]
    private var tone = Tone.neutral

    init() { readOriginals() }

    /// Displays changed: forget our tables and start from the ColorSync ones.
    func displaysChanged() {
        CGDisplayRestoreColorSyncSettings()
        readOriginals()
        push()
    }

    func apply(_ tone: Tone) {
        guard tone != self.tone else { return }
        self.tone = tone
        push()
    }

    /// Wake from sleep, or another app, can silently drop our table.
    func repairIfNeeded() {
        guard tone != .neutral else { return }
        for (id, original) in originals {
            guard let live = Self.read(id) else { continue }
            let wanted = Self.mapped(original, tone)
            guard live.r.count == wanted.r.count, let last = live.r.indices.last else { continue }
            let drift = max(abs(live.r[last] - wanted.r[last]), abs(live.b[last] - wanted.b[last]),
                            abs(live.r[0] - wanted.r[0]))
            if drift > 0.01 { Self.write(wanted, to: id) }
        }
    }

    func restore() {
        tone = .neutral
        CGDisplayRestoreColorSyncSettings()
    }

    private func push() {
        for (id, original) in originals {
            Self.write(tone == .neutral ? original : Self.mapped(original, tone), to: id)
        }
    }

    private func readOriginals() {
        originals = [:]
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(16, &ids, &count) == .success else { return }
        for id in ids.prefix(Int(count)) { originals[id] = Self.read(id) }
    }

    private static func mapped(_ t: Table, _ tone: Tone) -> Table {
        let lo = Float(tone.ink), span = Float(tone.sheet - tone.ink)
        func line(_ values: [Float]) -> [Float] { values.map { lo + $0 * span } }
        return Table(r: line(t.r), g: line(t.g), b: line(t.b))
    }

    private static func read(_ id: CGDirectDisplayID) -> Table? {
        let capacity = CGDisplayGammaTableCapacity(id)
        guard capacity > 1 else { return nil }
        var r = [Float](repeating: 0, count: Int(capacity)), g = r, b = r
        var n: UInt32 = 0
        guard CGGetDisplayTransferByTable(id, capacity, &r, &g, &b, &n) == .success, n > 1 else { return nil }
        let used = Int(n)
        return Table(r: Array(r.prefix(used)), g: Array(g.prefix(used)), b: Array(b.prefix(used)))
    }

    private static func write(_ t: Table, to id: CGDirectDisplayID) {
        CGSetDisplayTransferByTable(id, UInt32(t.r.count), t.r, t.g, t.b)
    }
}
