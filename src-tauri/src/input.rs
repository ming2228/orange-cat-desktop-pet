use crate::desk_settings::{DeskPreferences, DeskSettings};
use serde::Serialize;
use std::sync::{atomic::{AtomicU8, Ordering}, Mutex};
use std::thread;
use std::time::{Duration, Instant};

use core_foundation::runloop::{kCFRunLoopDefaultMode, CFRunLoop};
use core_graphics::event::{
    CallbackResult, CGEvent, CGEventTap, CGEventTapLocation, CGEventTapOptions, CGEventTapPlacement,
    CGEventType, EventField,
};

#[link(name = "CoreGraphics", kind = "framework")]
extern "C" {
    fn CGPreflightListenEventAccess() -> bool;
    fn CGRequestListenEventAccess() -> bool;
}

#[link(name = "Carbon", kind = "framework")]
extern "C" {
    fn IsSecureEventInputEnabled() -> u8;
}

fn secure_input_active() -> bool {
    // HIToolbox documents this query as not thread-safe. The tap and IPC serialize calls.
    static QUERY: Mutex<()> = Mutex::new(());
    let _query = QUERY.lock().unwrap();
    unsafe { IsSecureEventInputEnabled() != 0 }
}

pub fn has_permission() -> bool {
    // This checks the app's Input Monitoring permission without displaying a prompt.
    unsafe { CGPreflightListenEventAccess() }
}

pub fn request_permission() {
    // Called from the menu action so the user initiates the system prompt.
    unsafe { CGRequestListenEventAccess() };
}

#[derive(Debug, Default, Serialize)]
pub struct InputFrame {
    keys: Vec<&'static str>,
    #[serde(rename = "keyPresses")]
    key_presses: Vec<&'static str>,
    dx: i64,
    dy: i64,
    buttons: u8,
    #[serde(rename = "buttonPresses")]
    button_presses: u8,
    #[serde(rename = "protectedInput")]
    protected_input: bool,
}

#[derive(Clone, Copy, Default, PartialEq, Eq)]
enum CaptureMode {
    #[default]
    KeyboardAndMouse,
    MouseOnly,
    Paused,
}

impl CaptureMode {
    fn select(secure_input: bool, pause_for_password: bool) -> Self {
        match (secure_input, pause_for_password) {
            (false, _) => Self::KeyboardAndMouse,
            (true, false) => Self::MouseOnly,
            (true, true) => Self::Paused,
        }
    }

    fn current(settings: DeskPreferences) -> Self {
        Self::select(secure_input_active(), settings.pause_for_password)
    }

    fn accepts(self, event: CGEventType) -> bool {
        use CGEventType::*;
        match self {
            Self::KeyboardAndMouse => true,
            // Keep the app's keyboard filter even when extra password protection is unchecked.
            Self::MouseOnly => matches!(
                event,
                MouseMoved | LeftMouseDragged | RightMouseDragged | OtherMouseDragged
                    | LeftMouseDown | LeftMouseUp | RightMouseDown | RightMouseUp
                    | OtherMouseDown | OtherMouseUp
            ),
            Self::Paused => false,
        }
    }
}

#[derive(Default)]
struct InputState {
    mode: CaptureMode,
    keys: Vec<&'static str>,
    last_sample: InputFrame,
    caps_pulse_until: Option<Instant>,
}

impl InputState {
    fn use_mode(&mut self, mode: CaptureMode) {
        if self.mode != mode {
            *self = Self { mode, ..Self::default() };
        }
    }

    fn set_key(&mut self, key: &'static str, down: bool) {
        if down {
            if !self.keys.contains(&key) {
                self.keys.push(key);
                // Keep taps that begin and end between two render frames visible once.
                self.press_key(key);
            }
        } else {
            self.keys.retain(|entry| *entry != key);
        }
    }

    fn press_key(&mut self, key: &'static str) {
        self.last_sample.key_presses.retain(|entry| *entry != key);
        self.last_sample.key_presses.push(key);
    }

    fn set_button(&mut self, mask: u8, down: bool) {
        if down {
            self.last_sample.button_presses |= mask & !self.last_sample.buttons;
            self.last_sample.buttons |= mask;
        } else {
            self.last_sample.buttons &= !mask;
        }
    }

    fn take_frame(&mut self) -> InputFrame {
        if self.mode == CaptureMode::Paused {
            return InputFrame { protected_input: true, ..InputFrame::default() };
        }
        let mut frame = std::mem::take(&mut self.last_sample);
        self.last_sample.buttons = frame.buttons;
        frame.keys.extend(
            frame.key_presses.iter().copied()
                .filter(|key| *key != "CapsLock" && !self.keys.contains(key)),
        );
        frame.keys.extend(self.keys.iter().copied());
        if self.caps_pulse_until.is_some_and(|until| Instant::now() < until) {
            frame.keys.push("CapsLock");
        }
        frame
    }
}

const GUIDE_OPEN: u8 = 1;
const GUIDE_BACKGROUND: u8 = 2;
const GUIDE_KEYBOARD: u8 = 4;
const GUIDE_MOUSE: u8 = 8;

#[derive(Default)]
pub struct Monitor {
    input: Mutex<InputState>,
    guide_activity: AtomicU8,
}

impl Monitor {
    pub fn start_guide(&self) {
        self.guide_activity.store(GUIDE_OPEN, Ordering::Relaxed);
    }

    pub fn set_guide_background(&self, background: bool) {
        if background {
            self.guide_activity.fetch_or(GUIDE_BACKGROUND, Ordering::Relaxed);
        } else {
            self.guide_activity.fetch_and(!GUIDE_BACKGROUND, Ordering::Relaxed);
        }
    }

    pub fn stop_guide(&self) {
        self.guide_activity.store(0, Ordering::Relaxed);
    }

    pub fn guide_activity(&self) -> (bool, bool) {
        let activity = self.guide_activity.load(Ordering::Relaxed);
        (activity & GUIDE_KEYBOARD != 0, activity & GUIDE_MOUSE != 0)
    }

    fn record_guide_activity(&self, event: CGEventType) {
        let flag = match event {
            CGEventType::KeyDown => GUIDE_KEYBOARD,
            CGEventType::MouseMoved => GUIDE_MOUSE,
            _ => return,
        };
        const READY: u8 = GUIDE_OPEN | GUIDE_BACKGROUND;
        let activity = self.guide_activity.load(Ordering::Relaxed);
        if activity & READY == READY && activity & flag == 0 {
            let _ = self.guide_activity.compare_exchange(
                activity, activity | flag, Ordering::Relaxed, Ordering::Relaxed,
            );
        }
    }

    pub fn clear(&self) {
        *self.input.lock().unwrap() = InputState::default();
    }

    pub fn read(&self, settings: DeskPreferences) -> InputFrame {
        if !settings.input_monitoring {
            return InputFrame::default();
        }
        let mut input = self.input.lock().unwrap();
        input.use_mode(CaptureMode::current(settings));
        input.take_frame()
    }

    pub fn run(&self, settings: &DeskSettings, mut show_status: impl FnMut(&str)) {
        let tick = Duration::from_millis(120);
        let mut previous = "";
        let mut report = |text: &'static str| {
            if text != previous {
                show_status(text);
                previous = text;
            }
        };

        loop {
            let options = settings.current();
            if !options.input_monitoring {
                self.clear();
                report("输入监控已暂停");
                thread::sleep(tick);
                continue;
            }
            if !has_permission() {
                self.clear();
                report("等待 macOS 输入监控授权");
                thread::sleep(Duration::from_millis(750));
                continue;
            }
            if CaptureMode::current(options) == CaptureMode::Paused {
                self.clear();
                report("安全输入期间已暂停");
                thread::sleep(tick);
                continue;
            }

            let restart = std::cell::Cell::new(false);
            let result = CGEventTap::with_enabled(
                CGEventTapLocation::Session,
                CGEventTapPlacement::HeadInsertEventTap,
                CGEventTapOptions::ListenOnly,
                vec![
                    CGEventType::KeyDown,
                    CGEventType::KeyUp,
                    CGEventType::FlagsChanged,
                    CGEventType::MouseMoved,
                    CGEventType::LeftMouseDragged,
                    CGEventType::RightMouseDragged,
                    CGEventType::OtherMouseDragged,
                    CGEventType::LeftMouseDown,
                    CGEventType::LeftMouseUp,
                    CGEventType::RightMouseDown,
                    CGEventType::RightMouseUp,
                    CGEventType::OtherMouseDown,
                    CGEventType::OtherMouseUp,
                ],
                |_, event_type, event| {
                    match event_type {
                        CGEventType::TapDisabledByTimeout | CGEventType::TapDisabledByUserInput => {
                            self.clear();
                            restart.set(true);
                        }
                        _ => {
                            let options = settings.current();
                            if !options.input_monitoring {
                                return CallbackResult::Keep;
                            }
                            let mut input = self.input.lock().unwrap();
                            let mode = CaptureMode::current(options);
                            input.use_mode(mode);
                            if mode == CaptureMode::Paused {
                                restart.set(true);
                                CFRunLoop::get_current().stop();
                            } else if mode.accepts(event_type) {
                                apply_event(&mut input, event_type, event);
                                if mode == CaptureMode::KeyboardAndMouse {
                                    self.record_guide_activity(event_type);
                                }
                            }
                        }
                    }
                    CallbackResult::Keep
                },
                || {
                    while !restart.get() {
                        let options = settings.current();
                        if !options.input_monitoring || !has_permission() {
                            break;
                        }
                        let mode = CaptureMode::current(options);
                        self.input.lock().unwrap().use_mode(mode);
                        match mode {
                            CaptureMode::KeyboardAndMouse => report("正在监听鼠标与键盘"),
                            CaptureMode::MouseOnly => report("安全输入期间仅监控鼠标"),
                            CaptureMode::Paused => break,
                        }
                        // The mode constant is exported by Core Foundation for process-wide use.
                        CFRunLoop::run_in_mode(unsafe { kCFRunLoopDefaultMode }, tick, false);
                    }
                },
            );

            self.clear();
            if result.is_err() {
                report("输入监听暂未启动");
                thread::sleep(Duration::from_secs(1));
            }
        }
    }
}

fn apply_event(input: &mut InputState, event_type: CGEventType, event: &CGEvent) {
    use CGEventType::*;
    match event_type {
        KeyDown | KeyUp => {
            let code = event.get_integer_value_field(EventField::KEYBOARD_EVENT_KEYCODE);
            if let Some(key) = key_id(code) {
                input.set_key(key, matches!(event_type, KeyDown));
            }
        }
        FlagsChanged => {
            let code = event.get_integer_value_field(EventField::KEYBOARD_EVENT_KEYCODE);
            let Some(key) = key_id(code) else { return };
            if key == "CapsLock" {
                input.press_key(key);
                input.caps_pulse_until = Some(Instant::now() + Duration::from_millis(130));
            } else if let Some((side, pair, group)) = modifier_masks(code) {
                let flags = event.get_flags().bits();
                let down = if flags & pair != 0 {
                    flags & side != 0
                } else {
                    flags & group != 0 && !input.keys.contains(&key)
                };
                input.set_key(key, down);
            }
        }
        MouseMoved | LeftMouseDragged | RightMouseDragged | OtherMouseDragged => {
            let dx = event.get_integer_value_field(EventField::MOUSE_EVENT_DELTA_X);
            let dy = event.get_integer_value_field(EventField::MOUSE_EVENT_DELTA_Y);
            input.last_sample.dx = (input.last_sample.dx + dx).clamp(-16_384, 16_384);
            input.last_sample.dy = (input.last_sample.dy + dy).clamp(-16_384, 16_384);
        }
        LeftMouseDown | LeftMouseUp | RightMouseDown | RightMouseUp | OtherMouseDown | OtherMouseUp => {
            let number = event.get_integer_value_field(EventField::MOUSE_EVENT_BUTTON_NUMBER);
            if let Some(mask) = mouse_button_mask(event_type, number) {
                input.set_button(mask, matches!(event_type, LeftMouseDown | RightMouseDown | OtherMouseDown));
            }
        }
        _ => {}
    }
}

fn mouse_button_mask(event: CGEventType, button_number: i64) -> Option<u8> {
    use CGEventType::*;
    match event {
        LeftMouseDown | LeftMouseUp => Some(1),
        RightMouseDown | RightMouseUp => Some(2),
        OtherMouseDown | OtherMouseUp if button_number == 2 => Some(4),
        _ => None,
    }
}

fn modifier_masks(code: i64) -> Option<(u64, u64, u64)> {
    // The per-side masks are defined in IOKit/hidsystem/IOLLEvent.h.
    Some(match code {
        56 => (0x02, 0x06, 1 << 17),
        60 => (0x04, 0x06, 1 << 17),
        59 => (0x01, 0x2001, 1 << 18),
        62 => (0x2000, 0x2001, 1 << 18),
        58 => (0x20, 0x60, 1 << 19),
        61 => (0x40, 0x60, 1 << 19),
        55 => (0x08, 0x18, 1 << 20),
        54 => (0x10, 0x18, 1 << 20),
        _ => return None,
    })
}

fn key_id(code: i64) -> Option<&'static str> {
    // The scene draws an ANSI layout, using physical key positions regardless of input source.
    const ANSI: [Option<&str>; 54] = [
        Some("KeyA"), Some("KeyS"), Some("KeyD"), Some("KeyF"), Some("KeyH"), Some("KeyG"),
        Some("KeyZ"), Some("KeyX"), Some("KeyC"), Some("KeyV"), None, Some("KeyB"),
        Some("KeyQ"), Some("KeyW"), Some("KeyE"), Some("KeyR"), Some("KeyY"), Some("KeyT"),
        Some("Digit1"), Some("Digit2"), Some("Digit3"), Some("Digit4"), Some("Digit6"),
        Some("Digit5"), Some("Equal"), Some("Digit9"), Some("Digit7"), Some("Minus"),
        Some("Digit8"), Some("Digit0"), Some("BracketRight"), Some("KeyO"), Some("KeyU"),
        Some("BracketLeft"), Some("KeyI"), Some("KeyP"), Some("Enter"), Some("KeyL"),
        Some("KeyJ"), Some("Quote"), Some("KeyK"), Some("Semicolon"), Some("Backslash"),
        Some("Comma"), Some("Slash"), Some("KeyN"), Some("KeyM"), Some("Period"), Some("Tab"),
        Some("Space"), Some("Backquote"), Some("Backspace"), None, Some("Escape"),
    ];
    if let Some(entry) = usize::try_from(code).ok().and_then(|index| ANSI.get(index)) {
        return *entry;
    }
    Some(match code {
        54 => "MetaRight",
        55 => "MetaLeft",
        56 => "ShiftLeft",
        57 => "CapsLock",
        58 => "AltLeft",
        59 => "ControlLeft",
        60 => "ShiftRight",
        61 => "AltRight",
        62 => "ControlRight",
        0x40 => "F17",
        0x41 => "NumpadDecimal",
        0x43 => "NumpadMultiply",
        0x45 => "NumpadAdd",
        0x47 => "NumLock",
        0x4B => "NumpadDivide",
        0x4C => "NumpadEnter",
        0x4E => "NumpadSubtract",
        0x4F => "F18",
        0x50 => "F19",
        0x52 => "Numpad0",
        0x53 => "Numpad1",
        0x54 => "Numpad2",
        0x55 => "Numpad3",
        0x56 => "Numpad4",
        0x57 => "Numpad5",
        0x58 => "Numpad6",
        0x59 => "Numpad7",
        0x5B => "Numpad8",
        0x5C => "Numpad9",
        0x60 => "F5",
        0x61 => "F6",
        0x62 => "F7",
        0x63 => "F3",
        0x64 => "F8",
        0x65 => "F9",
        0x67 => "F11",
        // The Mac extended keyboard assigns F13–F15 to these PC layout positions.
        0x69 => "PrintScreen",
        0x6A => "F16",
        0x6B => "ScrollLock",
        0x6D => "F10",
        0x6E => "ContextMenu",
        0x6F => "F12",
        0x71 => "Pause",
        0x72 => "Insert",
        0x73 => "Home",
        0x74 => "PageUp",
        0x75 => "Delete",
        0x76 => "F4",
        0x77 => "End",
        0x78 => "F2",
        0x79 => "PageDown",
        0x7A => "F1",
        123 => "ArrowLeft",
        124 => "ArrowRight",
        125 => "ArrowDown",
        126 => "ArrowUp",
        _ => return None,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn middle_button_presses_are_detected_and_short_clicks_survive_a_poll() {
        assert_eq!(mouse_button_mask(CGEventType::OtherMouseDown, 2), Some(4));
        assert_eq!(mouse_button_mask(CGEventType::OtherMouseUp, 3), None);
        let mut input = InputState::default();
        input.set_button(4, true);
        input.set_button(4, false);
        let frame = input.take_frame();
        assert_eq!(frame.buttons, 0);
        assert_eq!(frame.button_presses, 4);
        assert_eq!(input.take_frame().button_presses, 0);
    }

    #[test]
    fn mac_virtual_codes_cover_function_navigation_and_keypad_clusters() {
        for (code, expected) in [
            (0x32, "Backquote"), (0x7A, "F1"), (0x6F, "F12"), (0x6A, "F16"), (0x50, "F19"),
            (0x73, "Home"), (0x75, "Delete"), (0x47, "NumLock"), (0x4C, "NumpadEnter"),
            (0x52, "Numpad0"), (0x5C, "Numpad9"),
        ] {
            assert_eq!(key_id(code), Some(expected));
        }
    }

    #[test]
    fn secure_input_can_allow_mouse_animation_without_exposing_keyboard_events() {
        let mode = CaptureMode::select(true, false);
        assert!(mode.accepts(CGEventType::MouseMoved));
        assert!(mode.accepts(CGEventType::LeftMouseDown));
        assert!(!mode.accepts(CGEventType::KeyDown));
        assert!(!mode.accepts(CGEventType::KeyUp));
        assert!(!mode.accepts(CGEventType::FlagsChanged));
        assert!(!CaptureMode::select(true, true).accepts(CGEventType::MouseMoved));
        assert!(CaptureMode::select(false, true).accepts(CGEventType::KeyDown));
    }

    #[test]
    fn secure_input_clears_pending_and_held_state_before_capture_resumes() {
        let mut input = InputState::default();
        input.set_key("KeyA", true);
        input.set_key("KeyW", true);
        input.set_key("KeyW", false);
        input.last_sample.dx = 44;
        input.last_sample.buttons = 1;
        input.caps_pulse_until = Some(Instant::now() + Duration::from_secs(1));

        input.use_mode(CaptureMode::Paused);
        assert!(input.take_frame().protected_input);
        input.use_mode(CaptureMode::MouseOnly);
        let frame = input.take_frame();
        assert!(frame.keys.is_empty());
        assert!(frame.key_presses.is_empty());
        assert_eq!(frame.dx, 0);
        assert_eq!(frame.buttons, 0);
        input.use_mode(CaptureMode::KeyboardAndMouse);
        input.set_key("KeyS", true);
        assert_eq!(input.take_frame().keys, ["KeyS"]);
    }

    #[test]
    fn a_key_repressed_between_polls_has_a_new_press_edge() {
        let mut input = InputState::default();
        input.set_key("KeyW", true);
        assert_eq!(input.take_frame().key_presses, ["KeyW"]);
        input.set_key("KeyW", true);
        assert!(input.take_frame().key_presses.is_empty());
        input.set_key("KeyW", false);
        input.set_key("KeyW", true);
        let frame = input.take_frame();
        assert_eq!(frame.keys, ["KeyW"]);
        assert_eq!(frame.key_presses, ["KeyW"]);
    }

    #[test]
    fn a_quick_tap_is_visible_once_while_a_held_key_and_button_persist() {
        let mut input = InputState::default();
        input.set_key("KeyA", true);
        input.set_key("KeyW", true);
        input.set_key("KeyW", false);
        input.last_sample.dx = 60;
        input.last_sample.buttons = 1;

        let first = input.take_frame();
        assert_eq!(first.keys, ["KeyW", "KeyA"]);
        assert_eq!(first.key_presses, ["KeyA", "KeyW"]);
        assert_eq!(first.dx, 60);
        let second = input.take_frame();
        assert_eq!(second.keys, ["KeyA"]);
        assert!(second.key_presses.is_empty());
        assert_eq!(second.dx, 0);
        assert_eq!(second.buttons, 1);
    }
}

#[cfg(test)]
mod guide_tests {
    use super::*;

    #[test]
    fn guide_records_only_activity_while_open_and_another_window_has_focus() {
        let monitor = Monitor::default();
        monitor.set_guide_background(true);
        monitor.record_guide_activity(CGEventType::KeyDown);
        assert_eq!(monitor.guide_activity(), (false, false));
        monitor.start_guide();
        monitor.record_guide_activity(CGEventType::KeyDown);
        assert_eq!(monitor.guide_activity(), (false, false));
        monitor.set_guide_background(true);
        monitor.record_guide_activity(CGEventType::MouseMoved);
        assert_eq!(monitor.guide_activity(), (false, true));
        monitor.record_guide_activity(CGEventType::KeyDown);
        assert_eq!(monitor.guide_activity(), (true, true));
        monitor.stop_guide();
        assert_eq!(monitor.guide_activity(), (false, false));
    }
}
