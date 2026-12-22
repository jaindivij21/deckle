import Foundation

// MARK: - Papers

/// A paper is two shades and a texture: what white becomes, what black becomes,
/// and the grain that sits over both.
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
        case .book:      return "Smooth paperback stock"
        case .washi:     return "Long mulberry fibres"
        case .laid:      return "Ribbed letter paper"
        case .cotton:    return "Cold-pressed, toothy"
        case .newsprint: return "Grey, coarse and flecked"
        case .eink:      return "Flat grey, colour drained"
        }
    }

    /// How bright pure white is printed, 0...1. Neutral on purpose: warmth is
    /// Night Shift's job.
    var sheet: Double {
        switch self {
        case .book:      return 0.92
        case .washi:     return 0.94
        case .laid:      return 0.90
        case .cotton:    return 0.935
        case .newsprint: return 0.87
        case .eink:      return 0.845
        }
    }

    /// How bright pure black is printed. Real ink is never black, and this lift
    /// is most of what stops text from glaring at night.
    var ink: Double {
        switch self {
        case .book, .laid, .cotton: return 0.05
        case .washi:                return 0.05
        case .newsprint:            return 0.08
        case .eink:                 return 0.10
        }
    }

    /// How much colour to drain until you say otherwise.
    var defaultMute: Double { self == .eink ? 1 : 0 }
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
    /// How much colour each paper drains, remembered separately. 0...1.
    var mutes: [String: Double] = [:]
    var lamp = false
    var lampStrength = 0.5
    var ruler = false
    var rulerHeight = 170.0

    var schedule = NightSchedule()
    var pausedApps: [String] = []
    var override: Override?
    /// Turn the keyboard light off and on with the paper.
    var keysFollowPaper = true
    /// Set while the keyboard light is off: how to put it back.
    var keyLight: KeyLight.Saved?

    static let defaultGrain = 0.4

    var grain: Double {
        get { grains[paper.rawValue] ?? Self.defaultGrain }
        set { grains[paper.rawValue] = newValue }
    }

    var mute: Double {
        get { mutes[paper.rawValue] ?? paper.defaultMute }
        set { mutes[paper.rawValue] = newValue }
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
        mutes = get(.mutes, d.mutes).mapValues { min(1, max(0, $0)) }
        lamp = get(.lamp, d.lamp)
        lampStrength = unit(.lampStrength, d.lampStrength)
        ruler = get(.ruler, d.ruler)
        rulerHeight = min(500, max(80, get(.rulerHeight, d.rulerHeight)))
        schedule = get(.schedule, d.schedule)
        pausedApps = get(.pausedApps, d.pausedApps)
        keysFollowPaper = get(.keysFollowPaper, d.keysFollowPaper)
        keyLight = try? c.decodeIfPresent(KeyLight.Saved.self, forKey: .keyLight)
        override = try? c.decodeIfPresent(Override.self, forKey: .override)
    }
}
