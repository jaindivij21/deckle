import AppKit

/// What the display does to white and black. Everything between is a straight
/// line, so contrast softens evenly and text edges stay sharp.
struct Tone: Equatable {
    var sheet: RGB
    var ink: RGB

    static let neutral = Tone(sheet: RGB(1, 1, 1), ink: RGB(0, 0, 0))

    init(sheet: RGB, ink: RGB) { self.sheet = sheet; self.ink = ink }

    init(paper: Paper, warmth: Double, dim: Double) {
        let warm = RGB(1, 1 - 0.16 * warmth, 1 - 0.5 * warmth)
        // Never below 30%, so no setting can black the screen out.
        let light = 1 - 0.7 * min(1, max(0, dim))
        sheet = paper.sheet * warm * light
        ink = paper.ink * warm * light
    }

    func mixed(_ other: Tone, _ t: Double) -> Tone {
        Tone(sheet: sheet.mixed(other.sheet, t), ink: ink.mixed(other.ink, t))
    }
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
            guard let live = Self.read(id), let wanted = Optional(Self.mapped(original, tone)),
                  live.r.count == wanted.r.count, let last = live.r.indices.last else { continue }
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
        func line(_ values: [Float], _ lo: Double, _ hi: Double) -> [Float] {
            values.map { Float(lo) + $0 * Float(hi - lo) }
        }
        return Table(r: line(t.r, tone.ink.r, tone.sheet.r),
                     g: line(t.g, tone.ink.g, tone.sheet.g),
                     b: line(t.b, tone.ink.b, tone.sheet.b))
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
