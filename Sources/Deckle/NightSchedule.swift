import Foundation

/// When it is night. Pure date maths, so the smoke test can check all of it.
/// Times are minutes past local midnight; the window may cross midnight.
struct NightSchedule: Codable, Equatable {
    var enabled = true
    var start = 22 * 60
    var end = 7 * 60
    /// Minutes to ease in after `start`, and to ease out before `end`.
    var fade = 10

    init() {}

    /// A missing or unreadable value means "use the default", as in `Config`.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func minute(_ key: CodingKeys, _ fallback: Int, _ range: ClosedRange<Int>) -> Int {
            guard let value = try? c.decode(Int.self, forKey: key), range.contains(value) else { return fallback }
            return value
        }
        let d = NightSchedule()
        enabled = (try? c.decode(Bool.self, forKey: .enabled)) ?? d.enabled
        start = minute(.start, d.start, 0...1439)
        end = minute(.end, d.end, 0...1439)
        fade = minute(.fade, d.fade, 0...240)
    }

    private var length: Double {
        let span = ((end - start) % 1440 + 1440) % 1440
        return Double(span == 0 ? 1440 : span)
    }

    /// Minutes since the window opened, or nil outside it.
    private func elapsed(at date: Date, _ calendar: Calendar) -> Double? {
        guard enabled else { return nil }
        let c = calendar.dateComponents([.hour, .minute, .second], from: date)
        let minute = Double((c.hour ?? 0) * 60 + (c.minute ?? 0)) + Double(c.second ?? 0) / 60
        let gone = (minute - Double(start) + 1440).truncatingRemainder(dividingBy: 1440)
        return gone < length ? gone : nil
    }

    func contains(_ date: Date, calendar: Calendar = .current) -> Bool {
        elapsed(at: date, calendar) != nil
    }

    /// 0 by day, 1 at night, sloping in between.
    func level(at date: Date, calendar: Calendar = .current) -> Double {
        guard let gone = elapsed(at: date, calendar) else { return 0 }
        guard fade > 0, length < 1440 else { return 1 }
        let ramp = min(Double(fade), length / 2)
        return min(1, gone / ramp, (length - gone) / ramp)
    }

    /// 0 when the night starts, 1 three hours in.
    func depth(at date: Date, calendar: Calendar = .current) -> Double {
        min(1, (elapsed(at: date, calendar) ?? 0) / 180)
    }

    /// How far through the night, 0...1, or nil by day.
    func progress(at date: Date, calendar: Calendar = .current) -> Double? {
        elapsed(at: date, calendar).map { $0 / length }
    }

    func next(minute: Int, after date: Date, calendar: Calendar = .current) -> Date {
        calendar.nextDate(
            after: date,
            matching: DateComponents(hour: minute / 60, minute: minute % 60, second: 0),
            matchingPolicy: .nextTime
        ) ?? date.addingTimeInterval(86_400)
    }
}
