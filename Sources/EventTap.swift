import AppKit
import Carbon.HIToolbox
import CoreGraphics

/// Marks events we synthesize so the tap lets them through untouched.
private let kSyntheticMarker: Int64 = 0xC06A4

/// Intercepts scroll and extra-button events coming from the Cougar only
/// (the trackpad and other mice are left alone).
final class EventTapController {
    private let store: ConfigStore
    private let devices: DeviceManager
    private var tap: CFMachPort?
    /// Button numbers seen from the mouse, so the UI can offer to remap them.
    var onButtonSeen: ((Int) -> Void)?

    var isRunning: Bool { tap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false }

    init(store: ConfigStore, devices: DeviceManager) {
        self.store = store
        self.devices = devices
    }

    @discardableResult
    func start() -> Bool {
        guard tap == nil else { return true }
        let types: [CGEventType] = [.scrollWheel, .otherMouseDown, .otherMouseUp, .otherMouseDragged]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask,
            callback: { _, type, event, refcon in
                let controller = Unmanaged<EventTapController>.fromOpaque(refcon!).takeUnretainedValue()
                return controller.handle(type: type, event: event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque())
        else { return false }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        return true
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        let config = store.config
        guard config.enabled, event.getIntegerValueField(.eventSourceUserData) != kSyntheticMarker else {
            return Unmanaged.passUnretained(event)
        }
        switch type {
        case .scrollWheel:
            return handleScroll(event, config)
        case .otherMouseDown, .otherMouseUp, .otherMouseDragged:
            return handleButton(type, event, config)
        default:
            return Unmanaged.passUnretained(event)
        }
    }

    private func isFromCougar(_ event: CGEvent, fallback: Bool) -> Bool {
        guard let sender = hidSenderID(of: event) else { return fallback }
        return devices.serviceIDs.contains(sender)
    }

    // MARK: Scroll

    private func handleScroll(_ event: CGEvent, _ config: Config) -> Unmanaged<CGEvent>? {
        let continuous = event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0
        // Without a sender ID, a notched (non-continuous) wheel is the best signal it's the mouse.
        guard isFromCougar(event, fallback: !continuous) else { return Unmanaged.passUnretained(event) }

        if config.scrollMode == .fixedLines {
            setFixedLines(event, axis: 1, lines: config.scrollLines)
            setFixedLines(event, axis: 2, lines: config.scrollLines)
        }
        if config.reverseVertical { negate(event, axis: 1) }
        if config.reverseHorizontal { negate(event, axis: 2) }
        return Unmanaged.passUnretained(event)
    }

    private func fields(axis: Int) -> (delta: CGEventField, fixed: CGEventField, point: CGEventField) {
        axis == 1
            ? (.scrollWheelEventDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis1, .scrollWheelEventPointDeltaAxis1)
            : (.scrollWheelEventDeltaAxis2, .scrollWheelEventFixedPtDeltaAxis2, .scrollWheelEventPointDeltaAxis2)
    }

    private func setFixedLines(_ event: CGEvent, axis: Int, lines: Int) {
        let f = fields(axis: axis)
        let delta = event.getIntegerValueField(f.delta)
        let fixed = event.getDoubleValueField(f.fixed)
        guard delta != 0 || fixed != 0 else { return }
        let sign: Int64 = (delta != 0 ? delta : Int64(fixed.sign == .minus ? -1 : 1)) > 0 ? 1 : -1
        event.setIntegerValueField(f.delta, value: sign * Int64(lines))
        event.setDoubleValueField(f.fixed, value: Double(sign * Int64(lines)))
        event.setIntegerValueField(f.point, value: sign * Int64(lines) * 10)
    }

    private func negate(_ event: CGEvent, axis: Int) {
        let f = fields(axis: axis)
        event.setIntegerValueField(f.delta, value: -event.getIntegerValueField(f.delta))
        event.setDoubleValueField(f.fixed, value: -event.getDoubleValueField(f.fixed))
        event.setIntegerValueField(f.point, value: -event.getIntegerValueField(f.point))
    }

    // MARK: Buttons

    private func handleButton(_ type: CGEventType, _ event: CGEvent, _ config: Config) -> Unmanaged<CGEvent>? {
        // Trackpads don't emit "other" buttons, so assume the Cougar when the sender is unknown.
        guard isFromCougar(event, fallback: true) else { return Unmanaged.passUnretained(event) }
        let button = Int(event.getIntegerValueField(.mouseEventButtonNumber))
        if type == .otherMouseDown { onButtonSeen?(button) }

        let action = config.buttons[button] ?? ButtonAction()
        guard action.kind != .passthrough else { return Unmanaged.passUnretained(event) }
        switch type {
        case .otherMouseDown: Actions.perform(action, down: true, at: event.location)
        case .otherMouseUp: Actions.perform(action, down: false, at: event.location)
        default: break
        }
        return nil
    }
}

enum Actions {
    static func perform(_ action: ButtonAction, down: Bool, at location: CGPoint) {
        switch action.kind {
        case .passthrough, .disabled:
            return
        case .middleClick:
            postMouse(down ? .otherMouseDown : .otherMouseUp, button: .center, at: location)
            return
        case .custom:
            if let code = action.keyCode {
                postKey(CGKeyCode(code), flags: CGEventFlags(rawValue: action.flags ?? 0), down: down)
            }
            return
        default:
            break
        }
        // Everything below is a one-shot action fired on press.
        guard down else { return }
        switch action.kind {
        case .back: pressCommand("[", fallback: CGKeyCode(kVK_ANSI_LeftBracket))
        case .forward: pressCommand("]", fallback: CGKeyCode(kVK_ANSI_RightBracket))
        case .copy: pressCommand("c", fallback: CGKeyCode(kVK_ANSI_C))
        case .paste: pressCommand("v", fallback: CGKeyCode(kVK_ANSI_V))
        case .undo: pressCommand("z", fallback: CGKeyCode(kVK_ANSI_Z))
        case .screenshot: press(CGKeyCode(kVK_ANSI_4), flags: [.maskCommand, .maskShift])
        case .spaceLeft: press(CGKeyCode(kVK_LeftArrow), flags: [.maskControl, .maskSecondaryFn])
        case .spaceRight: press(CGKeyCode(kVK_RightArrow), flags: [.maskControl, .maskSecondaryFn])
        case .missionControl: dock("com.apple.expose.awake", missionControlArg: nil)
        case .appWindows: dock("com.apple.expose.front.awake", missionControlArg: "2")
        case .showDesktop: dock("com.apple.showdesktop.awake", missionControlArg: "1")
        default: break
        }
    }

    private static func dock(_ notification: String, missionControlArg: String?) {
        if sendDockNotification(notification) { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/System/Applications/Mission Control.app/Contents/MacOS/Mission Control")
        process.arguments = missionControlArg.map { [$0] } ?? []
        try? process.run()
    }

    private static func press(_ code: CGKeyCode, flags: CGEventFlags) {
        postKey(code, flags: flags, down: true)
        postKey(code, flags: flags, down: false)
    }

    /// ⌘ shortcuts match by character, so find the key that types it on the current layout
    /// (e.g. "[" lives on a different key in Latin American than in US).
    private static func pressCommand(_ character: String, fallback: CGKeyCode) {
        let (code, extra) = keyFor(character) ?? (fallback, [])
        press(code, flags: extra.union(.maskCommand))
    }

    private static func keyFor(_ character: String) -> (CGKeyCode, CGEventFlags)? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        let combos: [(UInt32, CGEventFlags)] = [
            (UInt32(cmdKey), []), (UInt32(cmdKey | shiftKey), .maskShift), (UInt32(cmdKey | optionKey), .maskAlternate),
            (UInt32(cmdKey | optionKey | shiftKey), [.maskAlternate, .maskShift]),
        ]
        return data.withUnsafeBytes { buffer -> (CGKeyCode, CGEventFlags)? in
            guard let layout = buffer.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return nil }
            for (modifiers, flags) in combos {
                for code in 0..<128 {
                    var deadKeys: UInt32 = 0
                    var length = 0
                    var chars = [UniChar](repeating: 0, count: 4)
                    let status = UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDown), (modifiers >> 8) & 0xFF,
                                                UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit),
                                                &deadKeys, chars.count, &length, &chars)
                    if status == noErr, length > 0, String(utf16CodeUnits: chars, count: length) == character {
                        return (CGKeyCode(code), flags)
                    }
                }
            }
            return nil
        }
    }

    static func postKey(_ code: CGKeyCode, flags: CGEventFlags, down: Bool) {
        let source = CGEventSource(stateID: .hidSystemState)
        guard let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { return }
        event.flags = flags
        event.setIntegerValueField(.eventSourceUserData, value: kSyntheticMarker)
        event.post(tap: .cghidEventTap)
    }

    private static func postMouse(_ type: CGEventType, button: CGMouseButton, at location: CGPoint) {
        let source = CGEventSource(stateID: .hidSystemState)
        guard let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: location, mouseButton: button) else { return }
        event.setIntegerValueField(.eventSourceUserData, value: kSyntheticMarker)
        event.post(tap: .cghidEventTap)
    }
}
