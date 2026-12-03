import Carbon
import CoreGraphics
import Foundation
import IOKit.hid

struct InputFrame {
    var keys: [String] = []
    var presses: [String] = []
    var dx: Float = 0
    var dy: Float = 0
    var buttons: UInt8 = 0
    var clicks: UInt8 = 0
    var protected = false

    var hasActivity: Bool {
        !protected && (!keys.isEmpty || !presses.isEmpty || dx != 0 || dy != 0 || buttons != 0 || clicks != 0)
    }
}

struct CapsLockInput {
    private enum QuartzState { case released, held, pulse(until: TimeInterval) }

    private var keyboards: Set<ObjectIdentifier> = []
    private var reporting: Set<ObjectIdentifier> = []
    private var held: Set<ObjectIdentifier> = []
    private var quartz = QuartzState.released

    mutating func connect(_ keyboard: ObjectIdentifier) {
        keyboards.insert(keyboard)
    }

    mutating func disconnect(_ keyboard: ObjectIdentifier) {
        keyboards.remove(keyboard)
        reporting.remove(keyboard)
        held.remove(keyboard)
    }

    mutating func report(_ keyboard: ObjectIdentifier, down: Bool) {
        guard keyboards.contains(keyboard) else { return }
        reporting.insert(keyboard)
        quartz = .released
        if down { held.insert(keyboard) } else { held.remove(keyboard) }
    }

    mutating func quartzEvent(_ type: CGEventType, at time: TimeInterval) {
        guard reporting.isEmpty else { return }
        switch type {
        case .keyDown: quartz = .held
        case .keyUp: quartz = .released
        case .flagsChanged:
            if case .held = quartz { return }
            // A changed locking flag gives no physical release time.
            quartz = .pulse(until: time + 0.13)
        default: break
        }
    }

    func isDown(at time: TimeInterval) -> Bool {
        if !reporting.isEmpty { return !held.isEmpty }
        switch quartz {
        case .released: return false
        case .held: return true
        case .pulse(let until): return time < until
        }
    }

    mutating func releaseAll() {
        held.removeAll()
        quartz = .released
    }
}

final class DesktopInput {
    var enabled = false
    var pauseForPassword = true
    var onGuideActivity: ((GuideActivity) -> Void)?
    var onInputActivity: (() -> Void)?
    private(set) var permitted = false
    private var frame = InputFrame()
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var capsManager: IOHIDManager?
    private var capsLock = CapsLockInput()
    private var nextCheck: TimeInterval = 0
    private var secure = false
    var running: Bool { tap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false }

    func refresh() {
        permitted = CGPreflightListenEventAccess()
        if enabled && permitted {
            if let tap, CFMachPortIsValid(tap), CGEvent.tapIsEnabled(tap: tap) { return }
            stop()
            start()
        } else {
            stop()
        }
    }

    func request() {
        _ = CGRequestListenEventAccess()
        refresh()
    }

    func read(at now: TimeInterval) -> InputFrame {
        if now >= nextCheck {
            refresh()
            nextCheck = now + 1
        }
        updateProtection()
        updateCapsLock(at: now)
        let sample = frame
        frame.presses.removeAll(keepingCapacity: true)
        frame.dx = 0
        frame.dy = 0
        frame.clicks = 0
        return sample
    }

    func stop() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        if let capsManager {
            IOHIDManagerUnscheduleFromRunLoop(capsManager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            IOHIDManagerClose(capsManager, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        source = nil
        tap = nil
        capsManager = nil
        capsLock = CapsLockInput()
        frame = InputFrame()
    }

    private func start() {
        let events: [CGEventType] = [
            .keyDown, .keyUp, .flagsChanged, .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
            .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp,
        ]
        let mask = events.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly, eventsOfInterest: mask,
            callback: { _, type, event, info in
                if let info {
                    Unmanaged<DesktopInput>.fromOpaque(info).takeUnretainedValue().accept(type, event: event)
                }
                return Unmanaged.passUnretained(event)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()
        ), let source = CFMachPortCreateRunLoopSource(nil, port, 0) else { return }
        tap = port
        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        startCapsLockMonitor()
    }

    private static let capsElement: [String: Int] = [
        kIOHIDElementUsagePageKey: kHIDPage_KeyboardOrKeypad,
        kIOHIDElementUsageKey: kHIDUsage_KeyboardCapsLock,
    ]

    private func startCapsLockMonitor() {
        let options = IOOptionBits(kIOHIDOptionsTypeNone)
        let manager = IOHIDManagerCreate(nil, options)
        let keyboards = [kHIDUsage_GD_Keyboard, kHIDUsage_GD_Keypad].map { usage in
            [kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop, kIOHIDDeviceUsageKey: usage]
        }
        IOHIDManagerSetDeviceMatchingMultiple(manager, keyboards as CFArray)
        IOHIDManagerSetInputValueMatching(manager, Self.capsElement as CFDictionary)
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { context, result, _, device in
            guard result == kIOReturnSuccess, let context else { return }
            let monitor = Unmanaged<DesktopInput>.fromOpaque(context).takeUnretainedValue()
            monitor.connectCapsKeyboard(device)
        }, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { context, _, _, device in
            guard let context else { return }
            let monitor = Unmanaged<DesktopInput>.fromOpaque(context).takeUnretainedValue()
            monitor.capsLock.disconnect(ObjectIdentifier(device))
            monitor.updateCapsLock(at: ProcessInfo.processInfo.systemUptime)
        }, context)
        IOHIDManagerRegisterInputValueCallback(manager, { context, result, _, value in
            guard result == kIOReturnSuccess, let context else { return }
            let monitor = Unmanaged<DesktopInput>.fromOpaque(context).takeUnretainedValue()
            monitor.acceptCapsValue(value)
        }, context)
        // Open for shared observation so the OS still handles the input-source shortcut.
        guard IOHIDManagerOpen(manager, options) == kIOReturnSuccess else {
            IOHIDManagerClose(manager, options)
            return
        }
        capsManager = manager
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
    }

    private func connectCapsKeyboard(_ keyboard: IOHIDDevice) {
        guard let elements = IOHIDDeviceCopyMatchingElements(keyboard, Self.capsElement as CFDictionary, 0) as? [IOHIDElement],
              !elements.isEmpty else { return }
        capsLock.connect(ObjectIdentifier(keyboard))
        updateCapsLock(at: ProcessInfo.processInfo.systemUptime)
    }

    private func acceptCapsValue(_ value: IOHIDValue) {
        guard enabled, permitted else { return }
        updateProtection()
        let element = IOHIDValueGetElement(value)
        guard !secure, IOHIDElementGetUsagePage(element) == kHIDPage_KeyboardOrKeypad,
              IOHIDElementGetUsage(element) == kHIDUsage_KeyboardCapsLock else { return }
        let device = IOHIDElementGetDevice(element)
        capsLock.report(ObjectIdentifier(device), down: IOHIDValueGetIntegerValue(value) != 0)
        updateCapsLock(at: ProcessInfo.processInfo.systemUptime)
    }

    private func updateCapsLock(at time: TimeInterval) {
        setKey("CapsLock", down: !secure && capsLock.isDown(at: time))
    }

    private func updateProtection() {
        let next = enabled && permitted && IsSecureEventInputEnabled()
        if next != secure { frame = InputFrame() }
        secure = next
        if next {
            capsLock.releaseAll()
            frame.keys.removeAll(keepingCapacity: true)
            frame.presses.removeAll(keepingCapacity: true)
            if pauseForPassword { frame = InputFrame(protected: true) }
        }
        frame.protected = next && pauseForPassword
    }

    private func accept(_ type: CGEventType, event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            frame = InputFrame()
            capsLock.releaseAll()
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        guard enabled else { return }
        updateProtection()
        guard !frame.protected else { return }
        switch type {
        case .keyDown, .keyUp, .flagsChanged:
            let code = event.getIntegerValueField(.keyboardEventKeycode)
            guard !secure, let key = Self.keyNames[code] else { return }
            if type == .keyDown && event.getIntegerValueField(.keyboardEventAutorepeat) != 0 { return }
            if key == "CapsLock" {
                let time = ProcessInfo.processInfo.systemUptime
                capsLock.quartzEvent(type, at: time)
                updateCapsLock(at: time)
                return
            }
            if type == .flagsChanged {
                if key == "Fn" {
                    setKey(key, down: event.flags.contains(.maskSecondaryFn))
                } else if let (side, pair, group) = Self.modifiers[code] {
                    let flags = event.flags.rawValue
                    let down = flags & pair != 0 ? flags & side != 0 : flags & group != 0 && !frame.keys.contains(key)
                    setKey(key, down: down)
                }
            } else {
                setKey(key, down: type == .keyDown)
            }
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            let dx = Float(event.getIntegerValueField(.mouseEventDeltaX))
            let dy = Float(event.getIntegerValueField(.mouseEventDeltaY))
            frame.dx = clamp(frame.dx + dx, 16_384)
            frame.dy = clamp(frame.dy + dy, 16_384)
            if dx != 0 || dy != 0 {
                onGuideActivity?(.mouse)
                onInputActivity?()
            }
        case .leftMouseDown, .leftMouseUp:
            setButton(1, down: type == .leftMouseDown)
        case .rightMouseDown, .rightMouseUp:
            setButton(2, down: type == .rightMouseDown)
        case .otherMouseDown, .otherMouseUp:
            if event.getIntegerValueField(.mouseEventButtonNumber) == 2 {
                setButton(4, down: type == .otherMouseDown)
            }
        default: break
        }
    }

    private func setKey(_ key: String, down: Bool) {
        if down {
            if !frame.keys.contains(key) {
                frame.keys.append(key)
                if frame.presses.count < 128 { frame.presses.append(key) }
                onGuideActivity?(.keyboard)
                onInputActivity?()
            }
        } else {
            frame.keys.removeAll { $0 == key }
        }
    }

    private func setButton(_ mask: UInt8, down: Bool) {
        if down {
            frame.clicks |= mask & ~frame.buttons
            frame.buttons |= mask
            onInputActivity?()
        } else {
            frame.buttons &= ~mask
        }
    }

    private static let modifiers: [Int64: (UInt64, UInt64, UInt64)] = [
        56: (0x02, 0x06, 1 << 17), 60: (0x04, 0x06, 1 << 17),
        59: (0x01, 0x2001, 1 << 18), 62: (0x2000, 0x2001, 1 << 18),
        58: (0x20, 0x60, 1 << 19), 61: (0x40, 0x60, 1 << 19),
        55: (0x08, 0x18, 1 << 20), 54: (0x10, 0x18, 1 << 20),
    ]

    private static let keyNames: [Int64: String] = {
        let ansi: [String?] = [
            "KeyA", "KeyS", "KeyD", "KeyF", "KeyH", "KeyG", "KeyZ", "KeyX", "KeyC", "KeyV", nil, "KeyB",
            "KeyQ", "KeyW", "KeyE", "KeyR", "KeyY", "KeyT", "Digit1", "Digit2", "Digit3", "Digit4", "Digit6",
            "Digit5", "Equal", "Digit9", "Digit7", "Minus", "Digit8", "Digit0", "BracketRight", "KeyO",
            "KeyU", "BracketLeft", "KeyI", "KeyP", "Enter", "KeyL", "KeyJ", "Quote", "KeyK", "Semicolon",
            "Backslash", "Comma", "Slash", "KeyN", "KeyM", "Period", "Tab", "Space", "Backquote", "Backspace",
            nil, "Escape",
        ]
        var keys: [Int64: String] = [
            54: "MetaRight", 55: "MetaLeft", 56: "ShiftLeft", 57: "CapsLock", 58: "AltLeft",
            59: "ControlLeft", 60: "ShiftRight", 61: "AltRight", 62: "ControlRight", 63: "Fn",
            0x40: "F17", 0x41: "NumpadDecimal", 0x43: "NumpadMultiply", 0x45: "NumpadAdd", 0x47: "NumLock",
            0x4B: "NumpadDivide", 0x4C: "NumpadEnter", 0x4E: "NumpadSubtract", 0x4F: "F18", 0x50: "F19",
            0x52: "Numpad0", 0x53: "Numpad1", 0x54: "Numpad2", 0x55: "Numpad3", 0x56: "Numpad4",
            0x57: "Numpad5", 0x58: "Numpad6", 0x59: "Numpad7", 0x5B: "Numpad8", 0x5C: "Numpad9",
            0x60: "F5", 0x61: "F6", 0x62: "F7", 0x63: "F3", 0x64: "F8", 0x65: "F9", 0x67: "F11",
            0x69: "PrintScreen", 0x6A: "F16", 0x6B: "ScrollLock", 0x6D: "F10", 0x6E: "ContextMenu",
            0x6F: "F12", 0x71: "Pause", 0x72: "Insert", 0x73: "Home", 0x74: "PageUp", 0x75: "Delete",
            0x76: "F4", 0x77: "End", 0x78: "F2", 0x79: "PageDown", 0x7A: "F1",
            123: "ArrowLeft", 124: "ArrowRight", 125: "ArrowDown", 126: "ArrowUp",
        ]
        for (index, key) in ansi.enumerated() { keys[Int64(index)] = key }
        return keys
    }()
}
