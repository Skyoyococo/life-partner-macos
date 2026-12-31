import AppKit
import BuddyCore
import IOKit.hidsystem

/// Use the system media keys, never type a space into the focused app.
@MainActor enum RemoteEvents {
    static let readingTag: Int64 = 0x4C50_5244
    static func scroll(_ pixels: Int32, reading: Bool = false, target: pid_t? = nil) -> Bool {
        guard pixels != 0, (-720...720).contains(pixels), CGPreflightPostEventAccess(),
            let e = CGEvent(
                scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                wheel1: pixels, wheel2: 0, wheel3: 0)
        else { return false }
        e.flags = []
        if reading {
            guard let pointer = CGEvent(source: nil)?.location else { return false }
            e.location = pointer
            e.setIntegerValueField(.eventSourceUserData, value: readingTag)
        }
        if let target { e.postToPid(target) } else { e.post(tap: .cghidEventTap) }
        return true
    }
    static func make(_ action: RemoteAction) -> [CGEvent] {
        let key: Int32
        switch action {
        case .toggle: key = NX_KEYTYPE_PLAY
        case .louder: key = NX_KEYTYPE_SOUND_UP
        case .quieter: key = NX_KEYTYPE_SOUND_DOWN
        case .mute: key = NX_KEYTYPE_MUTE
        case .scrollDown, .scrollUp:
            guard
                let scroll = CGEvent(
                    scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                    wheel1: action == .scrollDown ? -280 : 280, wheel2: 0, wheel3: 0)
            else { return [] }
            scroll.flags = []
            return [scroll]
        case .stop, .off: return []
        }
        let pair = [0xA00, 0xB00].compactMap { flags in
            NSEvent.otherEvent(
                with: .systemDefined, location: .zero,
                modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(flags)), timestamp: 0,
                windowNumber: 0, context: nil, subtype: Int16(NX_SUBTYPE_AUX_CONTROL_BUTTONS),
                data1: Int(key) << 16 | flags, data2: -1)?.cgEvent
        }
        return pair.count == 2 ? pair : []
    }

    static func send(_ action: RemoteAction) -> Bool {
        guard CGPreflightPostEventAccess() else { return false }
        let events = make(action)
        for event in events { event.post(tap: .cghidEventTap) }
        return !events.isEmpty
    }
}
