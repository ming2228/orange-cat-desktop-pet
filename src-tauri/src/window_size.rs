#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn keeps_the_render_ratio_and_anchors_the_window_at_the_work_area_corner() {
        let work = NSRect::new(NSPoint::new(-200.0, 35.0), NSSize::new(1000.0, 800.0));
        let frame = frame_for_width(660, work, PetPosition::BottomRight);
        assert_eq!(frame.size, NSSize::new(660.0, 540.0));
        assert_eq!(frame.origin, NSPoint::new(122.0, 53.0));
    }

    #[test]
    fn scales_down_to_fit_a_shorter_screen() {
        let work = NSRect::new(NSPoint::new(0.0, 0.0), NSSize::new(1440.0, 612.0));
        let fitted = frame_for_width(1200, work, PetPosition::BottomRight);
        assert!(fitted.size.height <= 612.0 - 36.0);
        assert_eq!(fitted.size.width, f64::from(width_limit(work.size)));
        assert_eq!(fitted.origin.x + fitted.size.width, 1422.0);
    }

    #[test]
    fn anchors_five_choices_and_keeps_free_positions_on_screen() {
        use PetPosition::*;
        let work = NSRect::new(NSPoint::new(-200.0, 35.0), NSSize::new(1000.0, 800.0));
        let test_cases = [
            (TopLeft, NSPoint::new(-182.0, 457.0)),
            (TopRight, NSPoint::new(342.0, 457.0)),
            (Center, NSPoint::new(80.0, 255.0)),
            (BottomLeft, NSPoint::new(-182.0, 53.0)),
            (BottomRight, NSPoint::new(342.0, 53.0)),
            (Free { x: -145.0, y: 60.0 }, NSPoint::new(-145.0, 60.0)),
            (Free { x: -1300.0, y: 900.0 }, NSPoint::new(-200.0, 475.0)),
        ];
        for (position, origin) in test_cases {
            assert_eq!(frame_for_width(440, work, position).origin, origin);
        }
    }

    fn display(id: &str, x: f64, y: f64) -> Display {
        Display {
            id: id.into(),
            name: id.into(),
            frame: NSRect::new(NSPoint::new(x, y), NSSize::new(1000.0, 825.0)),
            work: NSRect::new(NSPoint::new(x, y + 25.0), NSSize::new(1000.0, 800.0)),
        }
    }

    #[test]
    fn saved_free_offsets_follow_a_rearranged_display() {
        let original = display("external", -1000.0, 0.0);
        let rearranged = display("external", 1000.0, -200.0);
        let saved = PetPosition::Free { x: 120.0, y: 60.0 };

        assert_eq!(
            frame_on_display(440, &original, saved).origin,
            NSPoint::new(-880.0, 85.0)
        );
        assert_eq!(
            frame_on_display(440, &rearranged, saved).origin,
            NSPoint::new(1120.0, -115.0)
        );
    }

    #[test]
    fn dragging_across_displays_chooses_the_one_with_the_greatest_overlap() {
        let displays = [display("primary", 0.0, 0.0), display("external", -1000.0, 0.0)];
        let straddling = NSRect::new(NSPoint::new(-110.0, 90.0), NSSize::new(440.0, 360.0));
        let (id, position) = position_for_frame(straddling, &displays).unwrap();

        assert_eq!(id, "primary");
        assert_eq!(position, PetPosition::Free { x: -110.0, y: 65.0 });
        assert_eq!(frame_on_display(440, &displays[0], position).origin.x, 0.0);

        let on_external = NSRect::new(NSPoint::new(-900.0, 90.0), NSSize::new(440.0, 360.0));
        assert_eq!(
            position_for_frame(on_external, &displays),
            Some(("external".into(), PetPosition::Free { x: 100.0, y: 65.0 }))
        );
    }
}
use crate::desk_settings::{DeskSettings, PetPosition, MAX_RENDER_WIDTH, MIN_RENDER_WIDTH};
use core_foundation::{
    base::{kCFAllocatorDefault, TCFType},
    string::CFString,
    uuid::{CFUUIDCreateString, CFUUIDRef, CFUUID},
};
use objc2::MainThreadMarker;
use objc2_app_kit::{
    NSAlert, NSAlertFirstButtonReturn, NSAlertStyle, NSApplication, NSScreen, NSTextField, NSWindow,
};
use objc2_foundation::{ns_string, NSNumber, NSPoint, NSRect, NSSize, NSString};
use tauri::WebviewWindow;

const EDGE_MARGIN: f64 = 18.0;
const HEIGHT_PER_WIDTH: f64 = 360.0 / 440.0;

#[link(name = "ColorSync", kind = "framework")]
extern "C" {
    fn CGDisplayCreateUUIDFromDisplayID(display: u32) -> CFUUIDRef;
}

#[derive(Clone, Debug, PartialEq)]
pub struct Display {
    pub id: String,
    pub name: String,
    pub work: NSRect,
    pub frame: NSRect,
}

fn display_uuid(number: u32) -> Option<String> {
    // Both Core Foundation functions return owned references, released by their wrappers.
    let uuid = unsafe { CGDisplayCreateUUIDFromDisplayID(number) };
    if uuid.is_null() {
        return None;
    }
    let uuid = unsafe { CFUUID::wrap_under_create_rule(uuid) };
    let text = unsafe { CFUUIDCreateString(kCFAllocatorDefault, uuid.as_concrete_TypeRef()) };
    if text.is_null() {
        return None;
    }
    Some(unsafe { CFString::wrap_under_create_rule(text) }.to_string())
}

pub fn displays() -> Vec<Display> {
    let mtm = MainThreadMarker::new().expect("displays must be enumerated on the main thread");
    NSScreen::screens(mtm)
        .iter()
        .filter_map(|screen| {
            let number = screen
                .deviceDescription()
                .objectForKey(ns_string!("NSScreenNumber"))?
                .downcast::<NSNumber>()
                .ok()?
                .unsignedIntValue();
            Some(Display {
                id: display_uuid(number).unwrap_or_else(|| format!("display-{number}")),
                name: screen.localizedName().to_string(),
                work: screen.visibleFrame(),
                frame: screen.frame(),
            })
        })
        .collect()
}

fn width_limit(work: NSSize) -> u32 {
    let width = work.width - 2.0 * EDGE_MARGIN;
    let height = work.height - 2.0 * EDGE_MARGIN;
    (width.min(height / HEIGHT_PER_WIDTH) as u32).clamp(MIN_RENDER_WIDTH, MAX_RENDER_WIDTH)
}

fn frame_for_width(requested: u32, work: NSRect, position: PetPosition) -> NSRect {
    let width = f64::from(requested.min(width_limit(work.size)));
    let size = NSSize::new(width, (width * HEIGHT_PER_WIDTH).round());
    let left = work.origin.x;
    let bottom = work.origin.y;
    let right = (left + work.size.width - size.width).max(left);
    let top = (bottom + work.size.height - size.height).max(bottom);
    let inset_left = (left + EDGE_MARGIN).min(right);
    let inset_right = (right - EDGE_MARGIN).max(left);
    let inset_top = (top - EDGE_MARGIN).max(bottom);
    let inset_bottom = (bottom + EDGE_MARGIN).min(top);
    let (x, y) = match position {
        PetPosition::TopLeft => (inset_left, inset_top),
        PetPosition::TopRight => (inset_right, inset_top),
        PetPosition::Center => ((left + right) / 2.0, (bottom + top) / 2.0),
        PetPosition::BottomLeft => (inset_left, inset_bottom),
        PetPosition::BottomRight => (inset_right, inset_bottom),
        PetPosition::Free { x, y } => (x.clamp(left, right), y.clamp(bottom, top)),
    };
    let origin = NSPoint::new(x, y);
    NSRect::new(origin, size)
}

fn frame_on_display(width: u32, display: &Display, position: PetPosition) -> NSRect {
    let position = match position {
        PetPosition::Free { x, y } => PetPosition::Free {
            x: display.work.origin.x + x,
            y: display.work.origin.y + y,
        },
        preset => preset,
    };
    frame_for_width(width, display.work, position)
}

fn intersection_area(a: NSRect, b: NSRect) -> f64 {
    let width = (a.origin.x + a.size.width).min(b.origin.x + b.size.width)
        - a.origin.x.max(b.origin.x);
    let height = (a.origin.y + a.size.height).min(b.origin.y + b.size.height)
        - a.origin.y.max(b.origin.y);
    width.max(0.0) * height.max(0.0)
}

fn contains_point(rect: NSRect, point: NSPoint) -> bool {
    (rect.origin.x..rect.origin.x + rect.size.width).contains(&point.x)
        && (rect.origin.y..rect.origin.y + rect.size.height).contains(&point.y)
}

fn position_for_frame(frame: NSRect, displays: &[Display]) -> Option<(String, PetPosition)> {
    let center = NSPoint::new(
        frame.origin.x + frame.size.width / 2.0,
        frame.origin.y + frame.size.height / 2.0,
    );
    // Reversing keeps the primary display when neither area nor center breaks the tie.
    let display = displays.iter().rev().max_by(|a, b| {
        intersection_area(frame, a.frame)
            .total_cmp(&intersection_area(frame, b.frame))
            .then_with(|| contains_point(a.frame, center).cmp(&contains_point(b.frame, center)))
    })?;
    Some((
        display.id.clone(),
        PetPosition::Free {
            x: frame.origin.x - display.work.origin.x,
            y: frame.origin.y - display.work.origin.y,
        },
    ))
}

fn work_area(mtm: MainThreadMarker, position: PetPosition) -> Option<NSRect> {
    let screens = NSScreen::screens(mtm);
    if let PetPosition::Free { x, y } = position {
        let origin = NSPoint::new(x, y);
        if let Some(screen) = screens.iter().find(|screen| contains_point(screen.frame(), origin)) {
            return Some(screen.visibleFrame());
        }
    }
    screens.firstObject().map(|screen| screen.visibleFrame())
}

fn native_window(window: &WebviewWindow, _mtm: MainThreadMarker) -> tauri::Result<&NSWindow> {
    // The WebviewWindow owns this NSWindow and the borrow is confined to the main thread.
    Ok(unsafe { &*window.ns_window()?.cast::<NSWindow>() })
}

pub fn current_position(window: &WebviewWindow) -> tauri::Result<PetPosition> {
    let mtm = MainThreadMarker::new().expect("position must be read on the main thread");
    let origin = native_window(window, mtm)?.frame().origin;
    Ok(PetPosition::Free { x: origin.x, y: origin.y })
}

pub fn current_display_position(
    window: &WebviewWindow,
    displays: &[Display],
) -> tauri::Result<Option<(String, PetPosition)>> {
    let mtm = MainThreadMarker::new().expect("position must be read on the main thread");
    Ok(position_for_frame(native_window(window, mtm)?.frame(), displays))
}

pub fn apply(window: &WebviewWindow, width: u32, position: PetPosition) -> tauri::Result<()> {
    apply_to_display(window, width, position, None)
}

pub fn apply_to_display(
    window: &WebviewWindow,
    width: u32,
    position: PetPosition,
    display: Option<&Display>,
) -> tauri::Result<()> {
    let mtm = MainThreadMarker::new().expect("window frame must be set on the main thread");
    let native = native_window(window, mtm)?;
    let frame = if let Some(display) = display {
        frame_on_display(width, display, position)
    } else if let Some(work) = work_area(mtm, position) {
        frame_for_width(width, work, position)
    } else {
        let old = native.frame();
        let width = f64::from(width);
        let origin = match position {
            PetPosition::Free { x, y } => NSPoint::new(x, y),
            _ => NSPoint::new(old.origin.x + old.size.width - width, old.origin.y),
        };
        NSRect::new(
            origin,
            NSSize::new(width, (width * HEIGHT_PER_WIDTH).round()),
        )
    };
    native.setFrame_display(frame, true);
    Ok(())
}

pub fn edit(
    window: &WebviewWindow,
    settings: &DeskSettings,
    display: Option<&Display>,
    position: PetPosition,
) -> tauri::Result<()> {
    let mtm = MainThreadMarker::new().expect("size dialog must open on the main thread");
    let work = display.map(|screen| screen.work).or_else(|| work_area(mtm, position));
    let max_width = work.map_or(MAX_RENDER_WIDTH, |work| width_limit(work.size));
    let width = settings.current().render_width.min(max_width);
    let alert = NSAlert::new(mtm);
    alert.setAlertStyle(NSAlertStyle::Informational);
    alert.setMessageText(&NSString::from_str("桌宠大小"));
    alert.setInformativeText(&NSString::from_str(&format!(
        "输入渲染宽度（{MIN_RENDER_WIDTH}–{max_width} 逻辑像素），高度按原比例自动调整。"
    )));
    alert.addButtonWithTitle(&NSString::from_str("应用"));
    alert.addButtonWithTitle(&NSString::from_str("取消"));

    let field = NSTextField::initWithFrame(
        mtm.alloc(),
        NSRect::new(NSPoint::new(0.0, 0.0), NSSize::new(170.0, 24.0)),
    );
    field.setStringValue(&NSString::from_str(&width.to_string()));
    field.setEditable(true);
    field.setSelectable(true);
    field.setBezeled(true);
    alert.setAccessoryView(Some(&field));
    alert.layout();
    let dialog = alert.window();
    dialog.setInitialFirstResponder(Some(&field));
    NSApplication::sharedApplication(mtm).activate();

    loop {
        dialog.makeFirstResponder(Some(&field));
        // No sender is needed to select the entire width for immediate replacement.
        unsafe { field.selectText(None) };
        if alert.runModal() != NSAlertFirstButtonReturn {
            return Ok(());
        }

        let value = field.stringValue().to_string();
        if let Ok(width) = value.trim().parse::<u32>() {
            if (MIN_RENDER_WIDTH..=max_width).contains(&width) {
                // A display can be rearranged or unplugged while the dialog is open.
                let live_display = display.and_then(|screen| {
                    displays().into_iter().find(|live| live.id == screen.id)
                });
                let position = if display.is_some() && live_display.is_none() {
                    current_position(window)?
                } else {
                    position
                };
                settings.select_render_width(width)?;
                return apply_to_display(window, width, position, live_display.as_ref());
            }
        }
        alert.setInformativeText(&NSString::from_str(&format!(
            "请输入 {MIN_RENDER_WIDTH}–{max_width} 之间的整数。"
        )));
    }
}

