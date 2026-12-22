import AppKit
import Combine

/// Decides how much paper should be on screen right now and eases towards it.
@MainActor
final class Engine: ObservableObject {
    /// Whether the page is meant to be on, before easing or paused apps.
    @Published private(set) var isOn = false
    @Published private(set) var pausedBy: String?
    @Published private(set) var now = Date()

    let store: Store
    private let tones = ToneEngine()
    private let overlay = OverlayController()
    private let keyLight = KeyLight()
    private var keysWereWanted: Bool?

    private struct Frame: Equatable {
        var tone = Tone.neutral
        var surface = Surface()
    }
    private var shown = Frame()
    private var from = Frame()
    private var target = Frame()
    private var easeStart = 0.0
    private var easeLength = 0.0
    private var easeTimer: Timer?
    private var tick: Timer?
    private var bag: Set<AnyCancellable> = []
    private var frontApp: NSRunningApplication?
    /// Changing a setting by day shows the page briefly, so you can see it.
    private var previewUntil: Date?

    init(store: Store) { self.store = store }

    func start() {
        frontApp = NSWorkspace.shared.frontmostApplication
        if store.config.keyLight != nil { keyLight?.turnOff() }
        // Draw the texture off the main thread before it is needed.
        let paper = store.config.paper
        DispatchQueue.global(qos: .userInitiated).async {
            _ = Grain.tile(paper)
            for other in Paper.allCases { _ = Grain.tile(other) }
        }

        store.$config.removeDuplicates().dropFirst().receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refresh(over: 0.2) }.store(in: &bag)

        let workspace = NSWorkspace.shared.notificationCenter
        workspace.publisher(for: NSWorkspace.didActivateApplicationNotification)
            .sink { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                self?.activated(app)
            }.store(in: &bag)
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.sessionDidBecomeActiveNotification] {
            workspace.publisher(for: name).sink { [weak self] _ in self?.woke() }.store(in: &bag)
        }

        let centre = NotificationCenter.default
        centre.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .debounce(for: .milliseconds(300), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                self?.tones.displaysChanged()
                self?.overlay.rebuild()
            }.store(in: &bag)
        for name in [Notification.Name.NSSystemClockDidChange, .NSSystemTimeZoneDidChange] {
            centre.publisher(for: name).receive(on: RunLoop.main)
                .sink { [weak self] _ in self?.refresh(over: 1) }.store(in: &bag)
        }

        let timer = Timer(timeInterval: 10, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.beat() }
        }
        timer.tolerance = 2
        RunLoop.main.add(timer, forMode: .common)
        tick = timer
        refresh(over: 1.5)
    }

    func stop() {
        easeTimer?.invalidate()
        tick?.invalidate()
        tones.restore()
        // The setting stays, so the next launch turns the keys off again.
        if let saved = store.config.keyLight { keyLight?.restore(saved) }
        store.flush()
    }

    // MARK: Actions

    func toggle() { setOn(!isOn) }

    /// A manual choice lasts until the end of the night, then the schedule
    /// takes over again.
    func setOn(_ on: Bool) {
        let date = Date(), schedule = store.config.schedule
        previewUntil = nil
        let alreadyScheduled = on ? schedule.level(at: date) >= 1 : !schedule.contains(date)
        if alreadyScheduled {
            store.config.override = nil
        } else {
            let until = schedule.enabled ? schedule.next(minute: schedule.end, after: date) : nil
            store.config.override = Override(on: on, until: until)
        }
        refresh(over: 1.2)
    }

    func snooze(minutes: Int) {
        previewUntil = nil
        store.config.override = Override(on: false, until: Date().addingTimeInterval(Double(minutes) * 60))
        refresh(over: 0.6)
    }

    var hasKeyLight: Bool { keyLight != nil }

    func toggleKeyLight() {
        store.config.keyLight == nil ? darkenKeys(byPaper: false) : lightKeys()
    }

    private func darkenKeys(byPaper: Bool) {
        guard let keyLight else { return }
        var saved = keyLight.current
        saved.byPaper = byPaper
        store.config.keyLight = saved
        keyLight.turnOff()
    }

    private func lightKeys() {
        guard let saved = store.config.keyLight else { return }
        keyLight?.restore(saved)
        store.config.keyLight = nil
    }

    private func followPaper() {
        // A snooze is for seeing true colours, not for lighting the room.
        let wanted = store.config.keysFollowPaper && (isOn || snoozedUntil != nil)
        let step = KeyLight.step(wanted: wanted, before: keysWereWanted, saved: store.config.keyLight)
        keysWereWanted = wanted
        switch step {
        case .turnOff: darkenKeys(byPaper: true)
        case .restore: lightKeys()
        case nil: break
        }
    }

    func preview() {
        guard !isOn else { return }
        previewUntil = Date().addingTimeInterval(4)
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.1) { [weak self] in self?.refresh(over: 0.8) }
        refresh(over: 0.3)
    }

    /// Whether we are on a snooze rather than off for the night.
    var snoozedUntil: Date? {
        guard let o = store.config.override, !o.on, let until = o.until, until > now,
              store.config.schedule.contains(until) else { return nil }
        return until
    }

    // MARK: Events

    private func beat() {
        refresh(over: 3)
        // Lit again while we had it off: you turned it up yourself, so let go.
        if let saved = store.config.keyLight, let level = keyLight?.level, level > 0 {
            keyLight?.restore(KeyLight.Saved(level: level, auto: saved.auto))
            store.config.keyLight = nil
        }
        tones.repairIfNeeded()
    }

    private func woke() {
        // First, so that waking after the night has ended lights the keys.
        refresh(over: 0.5)
        if store.config.keyLight != nil { keyLight?.turnOff() }
        // The display pipeline settles over a few seconds after waking.
        for delay in [0.3, 1.5, 4] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.tones.repairIfNeeded()
            }
        }
    }

    private func activated(_ app: NSRunningApplication?) {
        // Opening our own panel must not un-pause the app behind it.
        guard let app, app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        frontApp = app
        refresh(over: 0.5)
    }

    // MARK: Deciding

    /// How much paper the clock and any manual choice ask for.
    static func strength(_ config: Config, at date: Date, calendar: Calendar = .current) -> Double {
        if let o = config.override, o.applies(at: date) { return o.on ? 1 : 0 }
        return config.schedule.level(at: date, calendar: calendar)
    }

    private func refresh(over seconds: Double) {
        let date = Date(), config = store.config
        now = date
        if let o = config.override, !o.applies(at: date) { store.config.override = nil }

        let manual = config.override.flatMap { $0.applies(at: date) ? $0.on : nil }
        let on = manual ?? config.schedule.contains(date)
        if on != isOn { isOn = on }
        followPaper()

        var blocker: String?
        if let id = frontApp?.bundleIdentifier, config.pausedApps.contains(id) {
            blocker = frontApp?.localizedName ?? id
        }
        if blocker != pausedBy { pausedBy = blocker }

        var strength = Self.strength(config, at: date)
        if let until = previewUntil, date < until { strength = 1 }
        if blocker != nil { strength = 0 }

        var next = Frame()
        next.tone = Tone.neutral.mixed(config.paper.tone, strength)
        next.surface = Surface(
            paper: config.paper,
            grain: config.grain * strength,
            saturation: Surface.saturation(
                mute: config.mute * strength, tone: next.tone, grain: config.grain * strength),
            lamp: config.lamp ? config.lampStrength * strength : 0,
            // The ruler is its own tool: it works by day too.
            ruler: config.ruler && blocker == nil ? 1 : 0,
            rulerHeight: config.rulerHeight)
        ease(to: next, over: seconds)
    }

    // MARK: Easing

    private func ease(to next: Frame, over seconds: Double) {
        guard next != target else { return }
        from = shown
        target = next
        easeStart = CACurrentMediaTime()
        easeLength = seconds
        guard easeTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.step() }
        }
        RunLoop.main.add(timer, forMode: .common)
        easeTimer = timer
    }

    private func step() {
        let raw = easeLength > 0 ? min(1, (CACurrentMediaTime() - easeStart) / easeLength) : 1
        let t = raw * raw * (3 - 2 * raw)
        func mix(_ a: Double, _ b: Double) -> Double { a + (b - a) * t }
        if raw >= 1 {
            shown = target
            easeTimer?.invalidate()
            easeTimer = nil
        } else {
            let a = from.surface, b = target.surface
            shown = Frame(
                tone: from.tone.mixed(target.tone, t),
                surface: Surface(paper: b.paper, grain: mix(a.grain, b.grain), saturation: mix(a.saturation, b.saturation),
                                 lamp: mix(a.lamp, b.lamp), ruler: mix(a.ruler, b.ruler),
                                 rulerHeight: mix(a.rulerHeight, b.rulerHeight)))
        }
        tones.apply(shown.tone)
        overlay.apply(shown.surface)
    }
}
