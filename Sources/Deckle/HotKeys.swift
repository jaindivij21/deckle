import Carbon.HIToolbox
import Foundation

/// System-wide shortcuts. Carbon is still the only API that does this without
/// asking for Accessibility permission.
@MainActor
final class HotKeys {
    enum Action: UInt32, CaseIterable {
        case toggle = 1, ruler, dimmer, brighter

        var key: Int {
            switch self {
            case .toggle:   return kVK_ANSI_P
            case .ruler:    return kVK_ANSI_R
            case .dimmer:   return kVK_ANSI_Minus
            case .brighter: return kVK_ANSI_Equal
            }
        }
        var label: String {
            switch self {
            case .toggle:   return "⌃⌥P"
            case .ruler:    return "⌃⌥R"
            case .dimmer:   return "⌃⌥−"
            case .brighter: return "⌃⌥="
            }
        }
        var title: String {
            switch self {
            case .toggle:   return "Paper on or off"
            case .ruler:    return "Reading ruler"
            case .dimmer:   return "Dimmer"
            case .brighter: return "Brighter"
            }
        }
    }

    private var refs: [EventHotKeyRef] = []
    private var handler: EventHandlerRef?
    private let perform: (Action) -> Void
    /// Shortcuts another app already owns.
    private(set) var unavailable: [Action] = []

    init(perform: @escaping (Action) -> Void) {
        self.perform = perform
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard let context, let action = Action(rawValue: id.id) else { return noErr }
            let keys = Unmanaged<HotKeys>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { keys.perform(action) }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)

        for action in Action.allCases {
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: OSType(0x44454B4C), id: action.rawValue)
            let status = RegisterEventHotKey(UInt32(action.key), UInt32(controlKey | optionKey), id,
                                             GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref { refs.append(ref) } else { unavailable.append(action) }
        }
    }
}
