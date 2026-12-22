import Foundation

/// Turns the MacBook's keyboard backlight off and puts it back as it was.
///
/// There is no public API for this, so it uses the class macOS itself does. If
/// that is missing, or the Mac has no backlit keyboard, `init` returns nil and
/// the button is hidden.
@MainActor
final class KeyLight {
    /// What to go back to. Kept in the settings file, so it survives a crash.
    struct Saved: Codable, Equatable {
        var level: Float
        var auto: Bool
        /// True when the paper turned the light off, not you. Optional so that
        /// settings saved before this existed still load.
        var byPaper: Bool?
    }

    enum Step { case turnOff, restore }

    /// What to do when the paper starts or stops wanting dark keys. It acts only
    /// on the change, so lighting the keys by hand at night sticks, and keys
    /// you turned off yourself stay off in the morning.
    static func step(wanted: Bool, before: Bool?, saved: Saved?) -> Step? {
        guard wanted != before else { return nil }
        if wanted { return saved == nil ? .turnOff : nil }
        return saved?.byPaper == true ? .restore : nil
    }

    private typealias GetLevel = @convention(c) (NSObject, Selector, UInt64) -> Float
    private typealias SetLevel = @convention(c) (NSObject, Selector, Float, UInt64) -> Bool
    private typealias GetAuto = @convention(c) (NSObject, Selector, UInt64) -> Bool
    private typealias SetAuto = @convention(c) (NSObject, Selector, Bool, UInt64) -> Bool

    private static let getLevel = NSSelectorFromString("brightnessForKeyboard:")
    private static let setLevel = NSSelectorFromString("setBrightness:forKeyboard:")
    private static let getAuto = NSSelectorFromString("isAutoBrightnessEnabledForKeyboard:")
    private static let setAuto = NSSelectorFromString("enableAutoBrightness:forKeyboard:")

    private let client: NSObject
    private let keyboard: UInt64

    init?() {
        dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_NOW)
        let list = NSSelectorFromString("copyKeyboardBacklightIDs")
        guard let type = NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type,
              [list, Self.getLevel, Self.setLevel, Self.getAuto, Self.setAuto]
                .allSatisfy({ type.instancesRespond(to: $0) }) else { return nil }
        client = type.init()
        guard let ids = client.perform(list)?.takeRetainedValue() as? [NSNumber], let id = ids.first else { return nil }
        keyboard = id.uint64Value
    }

    var current: Saved {
        let auto = unsafeBitCast(client.method(for: Self.getAuto), to: GetAuto.self)
        return Saved(level: level, auto: auto(client, Self.getAuto, keyboard))
    }

    var level: Float {
        unsafeBitCast(client.method(for: Self.getLevel), to: GetLevel.self)(client, Self.getLevel, keyboard)
    }

    /// Automatic brightness goes off too, or it would relight the keys when the
    /// room changes.
    func turnOff() { apply(Saved(level: 0, auto: false)) }

    func restore(_ saved: Saved) {
        // Already dark by hand: come back to something you can see.
        let dark = saved.level <= 0 && !saved.auto
        apply(Saved(level: dark ? 0.25 : saved.level, auto: saved.auto))
    }

    private func apply(_ state: Saved) {
        let setAuto = unsafeBitCast(client.method(for: Self.setAuto), to: SetAuto.self)
        let setLevel = unsafeBitCast(client.method(for: Self.setLevel), to: SetLevel.self)
        if !state.auto { _ = setAuto(client, Self.setAuto, false, keyboard) }
        _ = setLevel(client, Self.setLevel, state.level, keyboard)
        if state.auto { _ = setAuto(client, Self.setAuto, true, keyboard) }
    }
}
