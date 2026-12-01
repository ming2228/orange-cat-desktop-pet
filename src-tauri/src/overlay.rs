#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn placing_the_pet_keeps_it_visible_and_clickable_over_the_pointer() {
        let normal = Presentation::new(true, true, true, false);
        assert!(normal.hidden && normal.ignores_clicks);
        let editing = Presentation::new(true, true, true, true);
        assert!(!editing.hidden && !editing.ignores_clicks);
    }

    #[test]
    fn fade_reaches_intermediate_opacity_and_reverses_without_jumping() {
        let start = Instant::now();
        let mut fade = Fade::new(start);
        assert_eq!(fade.toward(true, start), 1.0);
        let halfway = start + Duration::from_millis(90);
        assert!((fade.toward(true, halfway) - 0.5).abs() < 0.001);
        assert!((fade.toward(false, halfway) - 0.5).abs() < 0.001);
        let returning = fade.toward(false, halfway + Duration::from_millis(90));
        assert!(returning > 0.5 && returning < 1.0);
        assert_eq!(fade.toward(false, halfway + Duration::from_millis(180)), 1.0);
        let exit = halfway + Duration::from_millis(200);
        assert_eq!(fade.toward(true, exit), 1.0);
        assert_eq!(fade.toward(true, exit + Duration::from_millis(180)), 0.0);
    }

    #[test]
    fn hover_hiding_requires_click_through() {
        let without_click_through = Presentation::new(false, true, true, false);
        assert!(!without_click_through.hidden && !without_click_through.ignores_clicks);

        let both_enabled = Presentation::new(true, true, true, false);
        assert!(both_enabled.hidden && both_enabled.ignores_clicks);

        let after_pointer_leaves = Presentation::new(true, true, false, false);
        assert!(!after_pointer_leaves.hidden && after_pointer_leaves.ignores_clicks);

        let only_click_through = Presentation::new(true, false, true, false);
        assert_eq!(only_click_through, after_pointer_leaves);
    }

    #[test]
    fn cursor_must_be_inside_the_full_window_bounds() {
        assert!(inside_window(0.0, 0.0, 440.0, 360.0));
        assert!(inside_window(439.9, 359.9, 440.0, 360.0));
        assert!(!inside_window(440.0, 359.9, 440.0, 360.0));
        assert!(!inside_window(439.9, 360.0, 440.0, 360.0));
        assert!(!inside_window(-0.1, 200.0, 440.0, 360.0));
    }
}
use crate::desk_settings::{DeskPreferences, DeskSettings};
use objc2_app_kit::NSWindow;
use std::{
    io,
    sync::{mpsc, Arc},
    thread,
    time::{Duration, Instant},
};
use tauri::WebviewWindow;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
struct Presentation {
    hidden: bool,
    ignores_clicks: bool,
}

impl Presentation {
    fn new(click_through: bool, hide_on_hover: bool, cursor_inside: bool, editing: bool) -> Self {
        let hidden = tracks_hover(click_through, hide_on_hover, editing) && cursor_inside;
        Self { hidden, ignores_clicks: click_through && !editing }
    }
}

fn tracks_hover(click_through: bool, hide_on_hover: bool, editing: bool) -> bool {
    click_through && hide_on_hover && !editing
}

fn inside_window(x: f64, y: f64, width: f64, height: f64) -> bool {
    (0.0..width).contains(&x) && (0.0..height).contains(&y)
}

#[derive(Clone, Copy)]
struct Fade {
    from: f64,
    target: f64,
    started: Instant,
}

impl Fade {
    const DURATION: Duration = Duration::from_millis(180);

    fn new(now: Instant) -> Self {
        Self { from: 1.0, target: 1.0, started: now }
    }

    fn toward(&mut self, hidden: bool, now: Instant) -> f64 {
        let target = if hidden { 0.0 } else { 1.0 };
        let elapsed = now.duration_since(self.started);
        let alpha = if elapsed >= Self::DURATION {
            self.target
        } else {
            let t = elapsed.as_secs_f64() / Self::DURATION.as_secs_f64();
            let eased = t * t * (3.0 - 2.0 * t);
            self.from + (self.target - self.from) * eased
        };
        if self.target != target {
            *self = Self { from: alpha, target, started: now };
        }
        alpha
    }
}

#[derive(Clone, Copy)]
struct AppliedPresentation {
    fade: Fade,
    alpha: f64,
    ignores_clicks: bool,
}

fn apply_presentation(
    window: &WebviewWindow,
    settings: DeskPreferences,
    editing: bool,
    previous: Option<AppliedPresentation>,
) -> Option<AppliedPresentation> {
    // This function runs on the main thread and borrows the NSWindow owned by Tauri.
    let native = unsafe { window.ns_window().ok()?.cast::<NSWindow>().as_ref()? };
    let cursor_inside = if tracks_hover(settings.click_through, settings.hide_on_hover, editing) {
        let cursor = native.mouseLocationOutsideOfEventStream();
        let size = native.frame().size;
        inside_window(cursor.x, cursor.y, size.width, size.height)
    } else {
        false
    };
    let next = Presentation::new(settings.click_through, settings.hide_on_hover, cursor_inside, editing);
    let now = Instant::now();
    let mut fade = previous.map_or_else(|| Fade::new(now), |state| state.fade);
    let alpha = fade.toward(next.hidden, now);
    if previous.is_none_or(|state| state.ignores_clicks != next.ignores_clicks) {
        native.setIgnoresMouseEvents(next.ignores_clicks);
    }
    if previous.is_none_or(|state| state.alpha != alpha) {
        native.setAlphaValue(alpha);
    }
    Some(AppliedPresentation { fade, alpha, ignores_clicks: next.ignores_clicks })
}

pub fn watch(window: WebviewWindow, settings: Arc<DeskSettings>) -> io::Result<()> {
    thread::Builder::new().name("pet-pointer-hover".into()).spawn(move || {
        let mut previous: Option<AppliedPresentation> = None;
        loop {
            let current = settings.current();
            let editing = settings.position_editing();
            let settled = previous.is_some_and(|state| {
                state.fade.target == 1.0 && state.alpha == 1.0
                    && state.ignores_clicks == (current.click_through && !editing)
            });
            if tracks_hover(current.click_through, current.hide_on_hover, editing) || !settled {
                let overlay = window.clone();
                let (send, receive) = mpsc::sync_channel(1);
                if window.run_on_main_thread(move || {
                    let _ = send.send(apply_presentation(&overlay, current, editing, previous));
                }).is_err() {
                    break;
                }
                let Ok(next) = receive.recv() else { break };
                previous = next;
            }
            let fading = previous.is_some_and(|state| state.alpha != state.fade.target);
            thread::sleep(Duration::from_millis(if fading { 16 } else { 35 }));
        }
    })?;
    Ok(())
}

