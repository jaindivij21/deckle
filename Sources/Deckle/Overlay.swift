import AppKit
import QuartzCore

/// What the overlay windows draw at one instant.
struct Surface: Equatable {
    var paper: Paper = .book
    var grain = 0.0
    /// 1 leaves colour alone, 0 is greyscale, above 1 adds colour back.
    var saturation = 1.0
    var lamp = 0.0
    var ruler = 0.0
    var rulerHeight = 170.0

    /// The grain is a thin mid-grey layer; this is how thick.
    static func grainOpacity(_ grain: Double) -> Double { grain * 0.26 }

    /// Soft contrast and grain both pull colour towards grey by a known amount.
    /// This cancels that exactly, so only `mute` decides how colourful the
    /// screen is.
    static func saturation(mute: Double, tone: Tone, grain: Double) -> Double {
        (1 - mute) / ((tone.sheet - tone.ink) * (1 - grainOpacity(grain)))
    }

    var isEmpty: Bool { grain < 0.001 && abs(saturation - 1) < 0.001 && lamp < 0.001 && ruler < 0.001 }
}

/// One click-through window per display, above everything including full-screen
/// apps. Its layers are static, so an idle page costs no redraws.
@MainActor
final class OverlayController {
    private var windows: [OverlayWindow] = []
    private var surface = Surface()
    private var mouseMonitors: [Any] = []

    func rebuild() {
        windows.forEach { $0.orderOut(nil) }
        windows = NSScreen.screens.map(OverlayWindow.init)
        let current = surface
        surface = Surface()
        apply(current)
    }

    func apply(_ next: Surface) {
        guard next != surface else { return }
        surface = next
        if windows.isEmpty, !next.isEmpty { windows = NSScreen.screens.map(OverlayWindow.init) }
        for window in windows {
            window.page.show(next)
            if next.isEmpty {
                window.orderOut(nil)
            } else if !window.isVisible {
                window.orderFrontRegardless()
            }
        }
        trackMouse(next.ruler > 0.001)
    }

    private func trackMouse(_ wanted: Bool) {
        if !wanted {
            mouseMonitors.forEach(NSEvent.removeMonitor)
            mouseMonitors = []
            return
        }
        moveRuler()
        guard mouseMonitors.isEmpty else { return }
        let events: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        if let m = NSEvent.addGlobalMonitorForEvents(matching: events, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.moveRuler() }
        }) { mouseMonitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: events, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.moveRuler() }
            return event
        }) { mouseMonitors.append(m) }
    }

    private func moveRuler() {
        let mouse = NSEvent.mouseLocation
        for window in windows {
            let here = NSMouseInRect(mouse, window.frame, false)
            window.page.placeRuler(centre: here ? mouse.y - window.frame.minY : nil)
        }
    }
}

final class OverlayWindow: NSPanel {
    let page: PageView

    init(screen: NSScreen) {
        page = PageView(size: screen.frame.size, scale: screen.backingScaleFactor)
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        level = .screenSaver
        // Asks to be left out of screenshots. Some capture tools ignore this.
        sharingType = .none
        collectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications, .stationary,
                              .fullScreenAuxiliary, .ignoresCycle]
        contentView = page
        setFrame(screen.frame, display: false)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ rect: NSRect, to screen: NSScreen?) -> NSRect { rect }
}

final class PageView: NSView {
    private let grain = CALayer()
    private let lamp = CAGradientLayer()
    private let above = CAGradientLayer()
    private let below = CAGradientLayer()
    private var colour: ColourFilter?
    private var paper: Paper?
    private var rulerHeight = 170.0
    private var rulerCentre: CGFloat?
    private let feather: CGFloat = 36

    init(size: CGSize, scale: CGFloat) {
        super.init(frame: CGRect(origin: .zero, size: size))
        let root = CALayer()
        layer = root
        wantsLayer = true
        root.masksToBounds = true

        // Repeated tiles share one bitmap, so this is 1 MB, not a full screen.
        let side = CGFloat(Grain.size) / scale
        for x in stride(from: 0, to: size.width, by: side) {
            for y in stride(from: 0, to: size.height, by: side) {
                let tile = CALayer()
                tile.frame = CGRect(x: x, y: y, width: side, height: side)
                tile.contentsScale = scale
                tile.magnificationFilter = .nearest
                grain.addSublayer(tile)
            }
        }

        lamp.type = .radial
        lamp.frame = bounds
        lamp.startPoint = CGPoint(x: 0.5, y: 0.58)
        lamp.endPoint = CGPoint(x: 1.2, y: 1.45)
        let shade = [0, 0, 0.22, 0.6, 0.85].map { CGColor(gray: 0, alpha: $0) }
        lamp.colors = shade
        lamp.locations = [0, 0.3, 0.58, 0.85, 1]

        let solid = CGColor(gray: 0, alpha: 0.6), clear = CGColor(gray: 0, alpha: 0)
        for (band, colours) in [(above, [clear, solid]), (below, [solid, clear])] {
            band.colors = colours
            band.startPoint = CGPoint(x: 0.5, y: 0)
            band.endPoint = CGPoint(x: 0.5, y: 1)
        }
        for sublayer in [lamp, above, below, grain] {
            sublayer.opacity = 0
            root.addSublayer(sublayer)
        }
    }

    required init?(coder: NSCoder) { nil }

    func show(_ s: Surface) {
        still {
            if s.grain > 0, paper != s.paper {
                paper = s.paper
                let image = Grain.tile(s.paper)
                grain.sublayers?.forEach { $0.contents = image }
            }
            grain.opacity = Float(Surface.grainOpacity(s.grain))
            lamp.opacity = Float(s.lamp)
            above.opacity = Float(s.ruler)
            below.opacity = Float(s.ruler)
            if s.rulerHeight != rulerHeight {
                rulerHeight = s.rulerHeight
                layoutRuler()
            }
            // The filter makes the GPU re-read the screen, so it only exists
            // while it is doing something.
            if abs(s.saturation - 1) > 0.001 {
                if colour == nil, let made = ColourFilter(frame: bounds) {
                    layer?.insertSublayer(made.layer, at: 0)
                    colour = made
                }
                colour?.set(s.saturation)
            } else {
                colour?.layer.removeFromSuperlayer()
                colour = nil
            }
        }
    }

    /// nil when the pointer is on another display: this one dims completely.
    func placeRuler(centre: CGFloat?) {
        rulerCentre = centre
        still(layoutRuler)
    }

    private func layoutRuler() {
        let width = bounds.width, height = bounds.height
        let centre = rulerCentre ?? -height * 2
        let top = centre + rulerHeight / 2, bottom = centre - rulerHeight / 2
        above.frame = CGRect(x: 0, y: top, width: width, height: max(height * 4, 1))
        below.frame = CGRect(x: 0, y: bottom - height * 4, width: width, height: height * 4)
        let soft = NSNumber(value: Double(feather / (height * 4)))
        above.locations = [0, soft]
        below.locations = [NSNumber(value: 1 - soft.doubleValue), 1]
    }

    private func still(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
    }
}

/// Changes how colourful everything behind the window is.
///
/// There is no public API for this, so it uses the same two Core Animation
/// classes that `NSVisualEffectView` is built from. If a future macOS removes
/// them, `init` returns nil and the rest of the app is unaffected.
private final class ColourFilter {
    let layer: CALayer
    private let name = "colour"

    init?(frame: CGRect) {
        let make = NSSelectorFromString("filterWithType:")
        guard let backdrop = NSClassFromString("CABackdropLayer") as? CALayer.Type,
              let filters = NSClassFromString("CAFilter") as? NSObject.Type,
              filters.responds(to: make),
              let filter = filters.perform(make, with: "colorSaturate")?.takeUnretainedValue() as? NSObject,
              backdrop.instancesRespond(to: NSSelectorFromString("setWindowServerAware:")),
              backdrop.instancesRespond(to: NSSelectorFromString("setScale:"))
        else { return nil }
        layer = backdrop.init()
        layer.frame = frame
        layer.setValue(true, forKey: "windowServerAware")
        layer.setValue(1.0, forKey: "scale")
        filter.setValue(name, forKey: "name")
        filter.setValue(1.0, forKey: "inputAmount")
        layer.filters = [filter]
    }

    func set(_ saturation: Double) {
        layer.setValue(saturation, forKeyPath: "filters.\(name).inputAmount")
    }
}
