use serde::Serialize;
use std::{
    collections::BTreeMap,
    fs, io,
    path::PathBuf,
    sync::{atomic::{AtomicBool, Ordering}, Mutex},
};

pub const MIN_RENDER_WIDTH: u32 = 160;
pub const MAX_RENDER_WIDTH: u32 = 1200;
pub const DEFAULT_RENDER_WIDTH: u32 = 440;

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize)]
#[serde(rename_all = "lowercase")]
pub enum KeyboardOrientation {
    #[default]
    Normal,
    Screen,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize)]
pub enum KeyboardType {
    #[default]
    #[serde(rename = "64")]
    Compact,
    #[serde(rename = "104")]
    Full,
    #[serde(rename = "108")]
    Extended,
}

impl KeyboardType {
    pub fn key(self) -> &'static str {
        match self {
            Self::Compact => "64",
            Self::Full => "104",
            Self::Extended => "108",
        }
    }
}

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize)]
#[serde(rename_all = "lowercase")]
pub enum MouseHand {
    Left,
    #[default]
    Right,
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub enum PetPosition {
    TopLeft,
    TopRight,
    Center,
    BottomLeft,
    #[default]
    BottomRight,
    Free { x: f64, y: f64 },
}

impl PetPosition {
    pub fn key(self) -> &'static str {
        match self {
            Self::TopLeft => "top-left",
            Self::TopRight => "top-right",
            Self::Center => "screen-center",
            Self::BottomLeft => "bottom-left",
            Self::BottomRight => "bottom-right",
            Self::Free { .. } => "free",
        }
    }

    fn saved(self) -> io::Result<String> {
        match self {
            Self::Free { x, y } if x.is_finite() && y.is_finite() => Ok(format!("free {x} {y}")),
            Self::Free { .. } => Err(io::Error::new(io::ErrorKind::InvalidInput, "invalid window position")),
            _ => Ok(self.key().to_owned()),
        }
    }

    fn from_saved(value: &str) -> Option<Self> {
        let mut words = value.split_whitespace();
        let position = match words.next()? {
            "top-left" => Self::TopLeft,
            "top-right" => Self::TopRight,
            "screen-center" => Self::Center,
            "bottom-left" => Self::BottomLeft,
            "bottom-right" => Self::BottomRight,
            "free" => {
                let x: f64 = words.next()?.parse().ok()?;
                let y: f64 = words.next()?.parse().ok()?;
                if !x.is_finite() || !y.is_finite() {
                    return None;
                }
                Self::Free { x, y }
            }
            _ => return None,
        };
        words.next().is_none().then_some(position)
    }
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum Toggle {
    ShowPet,
    InputMonitoring,
    PauseForPassword,
    PressBubbles,
    ClickThrough,
    HideOnHover,
}

impl Toggle {
    pub fn key(self) -> &'static str {
        match self {
            Self::ShowPet => "show-pet",
            Self::InputMonitoring => "input-monitoring",
            Self::PauseForPassword => "pause-for-password",
            Self::PressBubbles => "press-bubbles",
            Self::ClickThrough => "click-through",
            Self::HideOnHover => "hide-on-hover",
        }
    }
}

#[derive(Clone, Copy, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct DeskPreferences {
    pub keyboard_orientation: KeyboardOrientation,
    pub keyboard_type: KeyboardType,
    pub mouse_hand: MouseHand,
    pub press_bubbles: bool,
    #[serde(skip)]
    pub input_monitoring: bool,
    #[serde(skip)]
    pub show_pet: bool,
    #[serde(skip)]
    pub pause_for_password: bool,
    #[serde(skip)]
    pub click_through: bool,
    #[serde(skip)]
    pub hide_on_hover: bool,
    #[serde(skip)]
    pub render_width: u32,
    #[serde(skip)]
    pub position: PetPosition,
}

impl DeskPreferences {
    pub fn enabled(mut self, toggle: Toggle) -> bool {
        *self.switch(toggle)
    }

    fn switch(&mut self, toggle: Toggle) -> &mut bool {
        match toggle {
            Toggle::ShowPet => &mut self.show_pet,
            Toggle::InputMonitoring => &mut self.input_monitoring,
            Toggle::PauseForPassword => &mut self.pause_for_password,
            Toggle::PressBubbles => &mut self.press_bubbles,
            Toggle::ClickThrough => &mut self.click_through,
            Toggle::HideOnHover => &mut self.hide_on_hover,
        }
    }
}

#[derive(Clone, Default)]
struct DisplayPlacement {
    preferred: Option<String>,
    positions: BTreeMap<String, PetPosition>,
}

fn valid_display_id(id: &str) -> bool {
    !id.is_empty() && id.bytes().all(|byte| byte.is_ascii_alphanumeric() || byte == b'-')
}

impl DisplayPlacement {
    fn from_saved(value: &str) -> Self {
        let mut placement = Self::default();
        for line in value.lines() {
            if let Some(id) = line.strip_prefix("preferred ").filter(|id| valid_display_id(id)) {
                placement.preferred = Some(id.to_owned());
            } else if let Some((id, position)) = line.split_once(' ') {
                if let Some(position) = PetPosition::from_saved(position).filter(|_| valid_display_id(id)) {
                    placement.positions.insert(id.to_owned(), position);
                }
            }
        }
        placement
    }

    fn saved(&self) -> io::Result<String> {
        let mut value = String::new();
        if let Some(id) = &self.preferred {
            value.push_str(&format!("preferred {id}\n"));
        }
        for (id, position) in &self.positions {
            value.push_str(&format!("{id} {}\n", position.saved()?));
        }
        Ok(value)
    }
}

pub struct DeskSettings {
    preferences: Mutex<DeskPreferences>,
    directory: PathBuf,
    display_placement: Mutex<DisplayPlacement>,
    guide_completed: Mutex<bool>,
    position_editing: AtomicBool,
}

impl DeskSettings {
    pub fn load(directory: PathBuf, already_authorized: bool) -> Self {
        let read = |name| fs::read_to_string(directory.join(name));
        let read_switch = |toggle: Toggle, default| {
            read(toggle.key())
                .ok()
                .and_then(|value| value.trim().parse().ok())
                .unwrap_or(default)
        };
        let keyboard_orientation = match read("keyboard-orientation").as_deref().map(str::trim) {
            Ok("screen") => KeyboardOrientation::Screen,
            _ => KeyboardOrientation::Normal,
        };
        let keyboard_type = match read("keyboard-type").as_deref().map(str::trim) {
            Ok("104") => KeyboardType::Full,
            Ok("108") => KeyboardType::Extended,
            _ => KeyboardType::Compact,
        };
        let mouse_hand = match read("mouse-hand").as_deref().map(str::trim) {
            Ok("left") => MouseHand::Left,
            _ => MouseHand::Right,
        };
        let render_width = read("render-width")
            .ok()
            .and_then(|value| value.trim().parse::<u32>().ok())
            .filter(|width| (MIN_RENDER_WIDTH..=MAX_RENDER_WIDTH).contains(width))
            .unwrap_or(DEFAULT_RENDER_WIDTH);
        let position = read("position")
            .ok()
            .and_then(|value| PetPosition::from_saved(&value))
            .unwrap_or_default();

        Self {
            preferences: Mutex::new(DeskPreferences {
                keyboard_orientation,
                keyboard_type,
                mouse_hand,
                input_monitoring: read_switch(Toggle::InputMonitoring, already_authorized),
                show_pet: read_switch(Toggle::ShowPet, true),
                pause_for_password: read_switch(Toggle::PauseForPassword, true),
                press_bubbles: read_switch(Toggle::PressBubbles, true),
                click_through: read_switch(Toggle::ClickThrough, true),
                hide_on_hover: read_switch(Toggle::HideOnHover, false),
                render_width,
                position,
            }),
            display_placement: Mutex::new(
                read("display-placement").ok().as_deref().map_or_else(
                    DisplayPlacement::default, DisplayPlacement::from_saved,
                ),
            ),
            guide_completed: Mutex::new(read("guide-completed").is_ok_and(|value| value.trim() == "true")),
            directory,
            position_editing: AtomicBool::new(false),
        }
    }

    pub fn current(&self) -> DeskPreferences {
        *self.preferences.lock().unwrap()
    }

    pub fn position_editing(&self) -> bool {
        self.position_editing.load(Ordering::Relaxed)
    }

    pub fn set_position_editing(&self, editing: bool) {
        self.position_editing.store(editing, Ordering::Relaxed);
    }

    pub fn select_position(&self, position: PetPosition) -> io::Result<()> {
        let value = position.saved()?;
        let mut preferences = self.preferences.lock().unwrap();
        self.save("position", &value)?;
        preferences.position = position;
        Ok(())
    }

    pub fn has_display_placement(&self) -> bool {
        !self.display_placement.lock().unwrap().positions.is_empty()
    }

    pub fn preferred_display(&self) -> Option<String> {
        self.display_placement.lock().unwrap().preferred.clone()
    }

    pub fn position_on_display(&self, id: &str) -> PetPosition {
        self.display_placement.lock().unwrap().positions.get(id).copied().unwrap_or_default()
    }

    pub fn select_display(&self, id: &str) -> io::Result<()> {
        self.update_display_placement(id, |placement| placement.preferred = Some(id.to_owned()))
    }

    pub fn save_display_position(&self, id: &str, position: PetPosition, prefer: bool) -> io::Result<()> {
        self.update_display_placement(id, |placement| {
            placement.positions.insert(id.to_owned(), position);
            if prefer {
                placement.preferred = Some(id.to_owned());
            }
        })
    }

    fn update_display_placement(&self, id: &str, update: impl FnOnce(&mut DisplayPlacement)) -> io::Result<()> {
        if !valid_display_id(id) {
            return Err(io::Error::new(io::ErrorKind::InvalidInput, "invalid display identifier"));
        }
        let mut existing = self.display_placement.lock().unwrap();
        let mut updated = existing.clone();
        update(&mut updated);
        self.save("display-placement", &updated.saved()?)?;
        *existing = updated;
        Ok(())
    }

    pub fn guide_completed(&self) -> bool {
        *self.guide_completed.lock().unwrap()
    }

    pub fn complete_guide(&self) -> io::Result<()> {
        let mut completed = self.guide_completed.lock().unwrap();
        if !*completed {
            self.save("guide-completed", "true")?;
            *completed = true;
        }
        Ok(())
    }

    pub fn select_toggle(&self, toggle: Toggle, enabled: bool) -> io::Result<()> {
        let mut preferences = self.preferences.lock().unwrap();
        self.save_toggle(toggle, enabled)?;
        *preferences.switch(toggle) = enabled;
        Ok(())
    }

    pub fn select_render_width(&self, width: u32) -> io::Result<()> {
        if !(MIN_RENDER_WIDTH..=MAX_RENDER_WIDTH).contains(&width) {
            return Err(io::Error::new(io::ErrorKind::InvalidInput, "render width out of range"));
        }
        let mut preferences = self.preferences.lock().unwrap();
        self.save("render-width", &width.to_string())?;
        preferences.render_width = width;
        Ok(())
    }

    pub fn remember_monitoring_on_exit(&self) -> io::Result<()> {
        let preferences = self.preferences.lock().unwrap();
        self.save_toggle(Toggle::InputMonitoring, preferences.input_monitoring)
    }

    fn save_toggle(&self, toggle: Toggle, enabled: bool) -> io::Result<()> {
        self.save(toggle.key(), if enabled { "true" } else { "false" })
    }

    pub fn select_keyboard(&self, orientation: KeyboardOrientation) -> io::Result<()> {
        let mut preferences = self.preferences.lock().unwrap();
        preferences.keyboard_orientation = orientation;
        let value = match orientation {
            KeyboardOrientation::Normal => "normal",
            KeyboardOrientation::Screen => "screen",
        };
        self.save("keyboard-orientation", value)
    }

    pub fn select_keyboard_type(&self, keyboard_type: KeyboardType) -> io::Result<()> {
        let mut preferences = self.preferences.lock().unwrap();
        self.save("keyboard-type", keyboard_type.key())?;
        preferences.keyboard_type = keyboard_type;
        Ok(())
    }

    pub fn select_mouse(&self, hand: MouseHand) -> io::Result<()> {
        let mut preferences = self.preferences.lock().unwrap();
        preferences.mouse_hand = hand;
        let value = match hand {
            MouseHand::Left => "left",
            MouseHand::Right => "right",
        };
        self.save("mouse-hand", value)
    }

    fn save(&self, name: &str, value: &str) -> io::Result<()> {
        fs::create_dir_all(&self.directory)?;
        let path = self.directory.join(name);
        let temporary = path.with_extension(format!("{}.tmp", std::process::id()));
        fs::write(&temporary, value)?;
        fs::rename(temporary, path)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn restores_keyboard_type_and_keeps_the_compact_default() {
        let directory = std::env::temp_dir().join(format!(
            "orange-cat-layout-{}", std::process::id()
        ));
        let settings = DeskSettings::load(directory.clone(), false);
        assert_eq!(settings.current().keyboard_type, KeyboardType::Compact);
        settings.select_keyboard_type(KeyboardType::Extended).unwrap();
        assert_eq!(DeskSettings::load(directory.clone(), false).current().keyboard_type, KeyboardType::Extended);
        fs::remove_file(directory.join("keyboard-type")).unwrap();
        fs::remove_dir(directory).unwrap();
    }

    #[test]
    fn restores_presets_and_free_positions_across_launches() {
        let directory = std::env::temp_dir().join(format!(
            "orange-cat-position-{}", std::process::id()
        ));
        let settings = DeskSettings::load(directory.clone(), false);
        assert_eq!(settings.current().position, PetPosition::BottomRight);
        settings.select_position(PetPosition::TopLeft).unwrap();
        assert_eq!(DeskSettings::load(directory.clone(), false).current().position, PetPosition::TopLeft);
        let free = PetPosition::Free { x: -135.5, y: 72.0 };
        settings.select_position(free).unwrap();
        assert_eq!(DeskSettings::load(directory.clone(), false).current().position, free);
        assert!(!DeskSettings::load(directory.clone(), false).position_editing());
        fs::write(directory.join("position"), "free NaN 0").unwrap();
        assert_eq!(DeskSettings::load(directory.clone(), false).current().position, PetPosition::BottomRight);
        fs::remove_file(directory.join("position")).unwrap();
        fs::remove_dir(directory).unwrap();
    }

    #[test]
    fn remembers_render_width_and_rejects_invalid_sizes() {
        let directory = std::env::temp_dir().join(format!(
            "orange-cat-render-size-{}", std::process::id()
        ));
        let settings = DeskSettings::load(directory.clone(), false);
        assert_eq!(settings.current().render_width, 440);
        settings.select_render_width(660).unwrap();
        assert!(settings.select_render_width(0).is_err());
        assert!(settings.select_render_width(1201).is_err());
        assert_eq!(DeskSettings::load(directory.clone(), false).current().render_width, 660);
        fs::remove_file(directory.join("render-width")).unwrap();
        fs::remove_dir(directory).unwrap();
    }

    #[test]
    fn remembers_monitoring_intent_separately_from_macos_permission_and_saves_switches() {
        let directory = std::env::temp_dir().join(format!(
            "orange-cat-interaction-settings-{}",
            std::process::id()
        ));
        let settings = DeskSettings::load(directory.clone(), true);
        assert!(settings.current().input_monitoring);
        assert!(settings.current().pause_for_password);
        assert!(settings.current().click_through);
        assert!(!settings.current().hide_on_hover);
        settings.remember_monitoring_on_exit().unwrap();
        assert!(DeskSettings::load(directory.clone(), false).current().input_monitoring);
        settings.select_toggle(Toggle::InputMonitoring, false).unwrap();
        settings.select_toggle(Toggle::PauseForPassword, false).unwrap();
        settings.select_toggle(Toggle::ClickThrough, false).unwrap();
        settings.select_toggle(Toggle::HideOnHover, true).unwrap();

        let reopened = DeskSettings::load(directory.clone(), true);
        assert!(!reopened.current().input_monitoring);
        assert!(!reopened.current().pause_for_password);
        assert!(!reopened.current().click_through);
        assert!(reopened.current().hide_on_hover);
        reopened.select_toggle(Toggle::InputMonitoring, true).unwrap();
        assert!(DeskSettings::load(directory.clone(), false).current().input_monitoring);
        for file in ["input-monitoring", "pause-for-password", "click-through", "hide-on-hover"] {
            fs::remove_file(directory.join(file)).unwrap();
        }
        fs::remove_dir(directory).unwrap();
    }

    #[test]
    fn press_bubbles_are_enabled_by_default_and_remember_the_last_selection() {
        let directory = std::env::temp_dir().join(format!(
            "orange-cat-press-bubbles-{}", std::process::id()
        ));
        let settings = DeskSettings::load(directory.clone(), false);
        assert!(settings.current().enabled(Toggle::PressBubbles));
        settings.select_toggle(Toggle::PressBubbles, false).unwrap();
        let reopened = DeskSettings::load(directory.clone(), false);
        assert!(!reopened.current().enabled(Toggle::PressBubbles));
        reopened.select_toggle(Toggle::PressBubbles, true).unwrap();
        assert!(DeskSettings::load(directory.clone(), false).current().enabled(Toggle::PressBubbles));
        fs::remove_file(directory.join(Toggle::PressBubbles.key())).unwrap();
        fs::remove_dir(directory).unwrap();
    }

    #[test]
    fn remembers_each_preference_and_preserves_the_previous_keyboard_file() {
        let directory = std::env::temp_dir().join(format!(
            "orange-cat-desk-settings-{}",
            std::process::id()
        ));
        let settings = DeskSettings::load(directory.clone(), false);
        assert_eq!(settings.current().keyboard_orientation, KeyboardOrientation::Normal);
        assert_eq!(settings.current().mouse_hand, MouseHand::Right);

        settings.select_keyboard(KeyboardOrientation::Screen).unwrap();
        let reopened = DeskSettings::load(directory.clone(), false);
        assert_eq!(reopened.current().keyboard_orientation, KeyboardOrientation::Screen);
        assert_eq!(reopened.current().mouse_hand, MouseHand::Right);
        reopened.select_mouse(MouseHand::Left).unwrap();

        let left = DeskSettings::load(directory.clone(), false);
        assert_eq!(left.current().keyboard_orientation, KeyboardOrientation::Screen);
        assert_eq!(left.current().mouse_hand, MouseHand::Left);
        left.select_keyboard(KeyboardOrientation::Normal).unwrap();
        left.select_mouse(MouseHand::Right).unwrap();

        let defaults = DeskSettings::load(directory.clone(), false);
        assert_eq!(defaults.current().keyboard_orientation, KeyboardOrientation::Normal);
        assert_eq!(defaults.current().mouse_hand, MouseHand::Right);
        fs::remove_file(directory.join("keyboard-orientation")).unwrap();
        fs::remove_file(directory.join("mouse-hand")).unwrap();
        fs::remove_dir(directory).unwrap();
    }
}

#[cfg(test)]
mod desktop_controls_tests {
    use super::*;

    #[test]
    fn keeps_visibility_and_guide_completion_across_launches() {
        let directory = std::env::temp_dir().join(format!(
            "orange-cat-desktop-controls-{}", std::process::id()
        ));
        let settings = DeskSettings::load(directory.clone(), false);
        assert!(settings.current().show_pet);
        assert!(!settings.guide_completed());
        settings.select_toggle(Toggle::ShowPet, false).unwrap();
        settings.complete_guide().unwrap();
        let reopened = DeskSettings::load(directory.clone(), false);
        assert!(!reopened.current().show_pet);
        assert!(reopened.guide_completed());
        fs::remove_dir_all(directory).unwrap();
    }

    #[test]
    fn remembers_independent_positions_and_preferred_display() {
        let directory = std::env::temp_dir().join(format!(
            "orange-cat-displays-{}", std::process::id()
        ));
        let settings = DeskSettings::load(directory.clone(), false);
        assert!(!settings.has_display_placement());
        let external = PetPosition::Free { x: 215.0, y: 44.5 };
        settings.save_display_position("primary-display", PetPosition::TopLeft, false).unwrap();
        settings.save_display_position("external-display", external, true).unwrap();

        let reopened = DeskSettings::load(directory.clone(), false);
        assert!(reopened.has_display_placement());
        assert_eq!(reopened.preferred_display().as_deref(), Some("external-display"));
        assert_eq!(reopened.position_on_display("primary-display"), PetPosition::TopLeft);
        assert_eq!(reopened.position_on_display("external-display"), external);
        assert_eq!(reopened.position_on_display("another-display"), PetPosition::BottomRight);
        reopened.select_display("primary-display").unwrap();
        assert_eq!(
            DeskSettings::load(directory.clone(), false).preferred_display().as_deref(),
            Some("primary-display")
        );
        fs::remove_dir_all(directory).unwrap();
    }
}
