use crate::{desk_settings::{DeskSettings, PetPosition}, window_size::{self, Display}};
use std::{io, sync::mpsc, thread, time::Duration};
use tauri::{AppHandle, Manager, WebviewWindow, menu::{CheckMenuItem, Submenu}};

pub const ITEM_PREFIX: &str = "display-";

fn effective_display<'a>(displays: &'a [Display], preferred: Option<&str>) -> Option<&'a Display> {
    preferred
        .and_then(|id| displays.iter().find(|display| display.id == id))
        .or_else(|| displays.first())
}

fn selected_display<'a>(displays: &'a [Display], settings: &DeskSettings) -> Option<&'a Display> {
    effective_display(displays, settings.preferred_display().as_deref())
}

pub fn current_position(settings: &DeskSettings, displays: &[Display]) -> PetPosition {
    selected_display(displays, settings)
        .filter(|_| settings.has_display_placement())
        .map_or(settings.current().position, |display| settings.position_on_display(&display.id))
}

pub fn apply(window: &WebviewWindow, settings: &DeskSettings, displays: &[Display]) -> tauri::Result<()> {
    let preferences = settings.current();
    let Some(display) = selected_display(displays, settings) else { return Ok(()) };
    if !settings.has_display_placement() {
        window_size::apply(window, preferences.render_width, preferences.position)?;
        if matches!(preferences.position, PetPosition::Free { .. }) {
            if let Some((id, position)) = window_size::current_display_position(window, displays)? {
                settings.save_display_position(&id, position, true)?;
            }
        } else {
            settings.save_display_position(&display.id, preferences.position, false)?;
        }
        return Ok(());
    }
    window_size::apply_to_display(
        window, preferences.render_width, settings.position_on_display(&display.id), Some(display),
    )
}

pub fn save_preset(settings: &DeskSettings, displays: &[Display], position: PetPosition) -> io::Result<()> {
    if let Some(display) = selected_display(displays, settings) {
        settings.save_display_position(&display.id, position, false)
    } else {
        settings.select_position(position)
    }
}

pub fn save_free_position(window: &WebviewWindow, settings: &DeskSettings) -> tauri::Result<()> {
    let displays = window_size::displays();
    if let Some((id, position)) = window_size::current_display_position(window, &displays)? {
        settings.save_display_position(&id, position, true)?;
    } else {
        settings.select_position(window_size::current_position(window)?)?;
    }
    Ok(())
}

pub fn edit_size(window: &WebviewWindow, settings: &DeskSettings) -> tauri::Result<()> {
    let displays = window_size::displays();
    if settings.position_editing() {
        let current = window_size::current_display_position(window, &displays)?;
        if let Some((id, position)) = current {
            let display = displays.iter().find(|display| display.id == id);
            return window_size::edit(window, settings, display, position);
        }
        return window_size::edit(window, settings, None, window_size::current_position(window)?);
    }
    window_size::edit(
        window, settings, selected_display(&displays, settings), current_position(settings, &displays),
    )
}

#[derive(Clone)]
pub struct PlacementMenus {
    pub displays: Submenu<tauri::Wry>,
    pub positions: Submenu<tauri::Wry>,
}

impl PlacementMenus {
    pub fn rebuild_displays(&self, app: &AppHandle, displays: &[Display], settings: &DeskSettings) -> tauri::Result<()> {
        for item in self.displays.items()? {
            self.displays.remove(&item)?;
        }
        let selected = selected_display(displays, settings);
        for (index, display) in displays.iter().enumerate() {
            let suffix = if index == 0 { "（主显示器）" } else { "" };
            let label = format!("{} · {}{suffix}", index + 1, display.name);
            let item = CheckMenuItem::with_id(
                app, format!("{ITEM_PREFIX}{}", display.id), label, true,
                selected.is_some_and(|selected| selected.id == display.id), None::<&str>,
            )?;
            self.displays.append(&item)?;
        }
        self.displays.set_enabled(!displays.is_empty())?;
        Ok(())
    }

    pub fn update_marks(&self, displays: &[Display], settings: &DeskSettings) -> tauri::Result<()> {
        let selected = selected_display(displays, settings);
        for item in self.displays.items()? {
            if let Some(check) = item.as_check_menuitem() {
                let id = item.id().as_ref().strip_prefix(ITEM_PREFIX);
                check.set_checked(selected.is_some_and(|display| id == Some(display.id.as_str())))?;
            }
        }
        let position = if settings.position_editing() { "free" } else { current_position(settings, displays).key() };
        for item in self.positions.items()? {
            if let Some(check) = item.as_check_menuitem() {
                check.set_checked(item.id().as_ref() == position)?;
            }
        }
        Ok(())
    }
}

pub fn watch(app: AppHandle, menus: PlacementMenus, initial: Vec<Display>) -> io::Result<()> {
    thread::Builder::new().name("pet-display-topology".into()).spawn(move || {
        let mut previous = initial;
        loop {
            thread::sleep(Duration::from_millis(850));
            let handle = app.clone();
            let menus = menus.clone();
            let (send, receive) = mpsc::sync_channel(1);
            if app.run_on_main_thread(move || {
                let current = window_size::displays();
                if current != previous {
                    let settings = handle.state::<std::sync::Arc<DeskSettings>>();
                    if let Some(window) = handle.get_webview_window("pet") {
                        if !settings.position_editing() {
                            if let Err(error) = apply(&window, &settings, &current) {
                                eprintln!("Could not place pet after display change: {error}");
                            }
                        }
                    }
                    if let Err(error) = menus.rebuild_displays(&handle, &current, &settings)
                        .and_then(|()| menus.update_marks(&current, &settings))
                    {
                        eprintln!("Could not refresh display menu: {error}");
                    }
                }
                let _ = send.send(current);
            }).is_err() {
                break;
            }
            let Ok(current) = receive.recv() else { break };
            previous = current;
        }
    })?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use objc2_foundation::{NSPoint, NSRect, NSSize};

    fn display(id: &str) -> Display {
        let area = NSRect::new(NSPoint::new(0.0, 0.0), NSSize::new(800.0, 600.0));
        Display { id: id.into(), name: id.into(), work: area, frame: area }
    }

    #[test]
    fn preferred_display_returns_after_reconnection_and_primary_is_fallback() {
        let mut screens = vec![display("primary"), display("external")];
        let preferred = Some("external");
        assert_eq!(effective_display(&screens, preferred).unwrap().id, "external");
        let external = screens.pop().unwrap();
        assert_eq!(effective_display(&screens, preferred).unwrap().id, "primary");
        screens.push(external);
        assert_eq!(effective_display(&screens, preferred).unwrap().id, "external");
        assert!(effective_display(&[], preferred).is_none());
    }
}
