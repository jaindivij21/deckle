import Foundation

struct RGB: Equatable {
    var r, g, b: Double

    init(_ r: Double, _ g: Double, _ b: Double) { self.r = r; self.g = g; self.b = b }

    init(hex: UInt32) {
        self.init(Double((hex >> 16) & 0xFF) / 255, Double((hex >> 8) & 0xFF) / 255, Double(hex & 0xFF) / 255)
    }

    static func * (a: RGB, b: RGB) -> RGB { RGB(a.r * b.r, a.g * b.g, a.b * b.b) }
    static func * (a: RGB, k: Double) -> RGB { RGB(a.r * k, a.g * k, a.b * k) }

    /// The same lightness with no hue.
    var grey: RGB {
        let y = 0.2126 * r + 0.7152 * g + 0.0722 * b
        return RGB(y, y, y)
    }

    func mixed(_ other: RGB, _ t: Double) -> RGB {
        RGB(r + (other.r - r) * t, g + (other.g - g) * t, b + (other.b - b) * t)
    }
}

// MARK: - Papers

/// A paper is two colours and a texture: what white becomes, what black
/// becomes, and the grain that sits over both.
enum Paper: String, Codable, CaseIterable, Identifiable {
    case book, washi, laid, cotton, newsprint, eink

    var id: String { rawValue }

    var title: String {
        switch self {
        case .book:      return "Book"
        case .washi:     return "Washi"
        case .laid:      return "Laid"
        case .cotton:    return "Cotton"
        case .newsprint: return "Newsprint"
        case .eink:      return "E-ink"
        }
    }

    var detail: String {
        switch self {
        case .book:      return "Cream paperback stock"
        case .washi:     return "Long mulberry fibres"
        case .laid:      return "Ribbed letter paper"
        case .cotton:    return "Cold-pressed, toothy"
        case .newsprint: return "Grey, coarse and flecked"
        case .eink:      return "Flat grey, no colour"
        }
    }

    /// The colour pure white is printed as.
    var sheet: RGB {
        switch self {
        case .book:      return RGB(hex: 0xF3E9D2)
        case .washi:     return RGB(hex: 0xF5F0E3)
        case .laid:      return RGB(hex: 0xEFE3C8)
        case .cotton:    return RGB(hex: 0xF2EEE6)
        case .newsprint: return RGB(hex: 0xE2DED1)
        case .eink:      return RGB(hex: 0xD9D8D0)
        }
    }

    /// The colour pure black is printed as. Real ink is never black, and this
    /// lift is most of what stops text from glaring at night.
    var ink: RGB {
        switch self {
        case .book:      return RGB(hex: 0x1C1712)
        case .washi:     return RGB(hex: 0x1A1816)
        case .laid:      return RGB(hex: 0x1D1711)
        case .cotton:    return RGB(hex: 0x181716)
        case .newsprint: return RGB(hex: 0x262421)
        case .eink:      return RGB(hex: 0x2B2B29)
        }
    }

    var isGreyscale: Bool { self == .eink }
}

// MARK: - Configuration

/// A manual choice that beats the schedule for a while.
struct Override: Codable, Equatable {
    var on: Bool
    /// `nil` means until you change it, which only happens without a schedule.
    var until: Date?

    func applies(at date: Date) -> Bool { until.map { date < $0 } ?? true }
}

struct Config: Codable, Equatable {
    var paper: Paper = .book
    /// How strong each paper's texture is, remembered separately. 0...1.
    var grains: [String: Double] = [:]
    // All 0...1.
    /// Low on purpose: Night Shift is usually already warming the screen.
    var warmth = 0.1
    var mute = 0.3
    var lamp = false
    var lampStrength = 0.5
    var ruler = false
    var rulerHeight = 170.0

    var schedule = NightSchedule()
    /// Get slightly warmer over the first three hours.
    var deepen = true
    var pausedApps: [String] = []
    var override: Override?

    static let defaultGrain = 0.4

    var grain: Double {
        get { grains[paper.rawValue] ?? Self.defaultGrain }
        set { grains[paper.rawValue] = newValue }
    }

    /// E-ink has no colour to begin with.
    var effectiveMute: Double { paper.isGreyscale ? 1 : mute }

    /// Warmth `depth` of the way into the night. It scales what you chose, so
    /// 0 stays at 0 all night.
    func warmth(atDepth depth: Double) -> Double {
        deepen ? min(1, warmth * (1 + 0.5 * depth)) : warmth
    }

    init() {}

    /// Every field is optional on disk, so adding one never resets the rest.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func get<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            ((try? c.decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback
        }
        func unit(_ key: CodingKeys, _ fallback: Double) -> Double { min(1, max(0, get(key, fallback))) }
        let d = Config()
        paper = get(.paper, d.paper)
        grains = get(.grains, d.grains).mapValues { min(1, max(0, $0)) }
        warmth = unit(.warmth, d.warmth)
        mute = unit(.mute, d.mute)
        lamp = get(.lamp, d.lamp)
        lampStrength = unit(.lampStrength, d.lampStrength)
        ruler = get(.ruler, d.ruler)
        rulerHeight = min(500, max(80, get(.rulerHeight, d.rulerHeight)))
        schedule = get(.schedule, d.schedule)
        deepen = get(.deepen, d.deepen)
        pausedApps = get(.pausedApps, d.pausedApps)
        override = try? c.decodeIfPresent(Override.self, forKey: .override)
    }
}
