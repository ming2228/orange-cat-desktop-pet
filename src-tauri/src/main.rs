#[cfg(target_os = "macos")]
mod input;

#[cfg(target_os = "macos")]
mod desk_settings;

#[cfg(target_os = "macos")]
mod overlay;

#[cfg(target_os = "macos")]
mod window_size;

#[cfg(target_os = "macos")]
mod display_placement;

#[cfg(target_os = "macos")]
mod guide;

#[cfg(target_os = "macos")]
mod login_start;

#[cfg(target_os = "macos")]
mod model_library;

#[cfg(not(target_os = "macos"))]
fn main() {
    eprintln!("This prototype uses macOS Input Monitoring.");
}

#[cfg(target_os = "macos")]
fn main() {
    use input::{InputFrame, Monitor};
    use display_placement::PlacementMenus;
    use desk_settings::{DeskPreferences, DeskSettings, KeyboardOrientation, KeyboardType, MouseHand, PetPosition, Toggle};
    use serde::Serialize;
    use std::sync::Arc;
    use tauri::{
        image::Image,
        menu::{CheckMenuItem, Menu, MenuItem, PredefinedMenuItem, Submenu},
        tray::{TrayIconBuilder, TrayIconEvent},
        Manager, WebviewWindow,
    };

    #[derive(Serialize)]
    struct PetFrame {
        #[serde(flatten)]
        input: InputFrame,
        #[serde(flatten)]
        desk: DeskPreferences,
        #[serde(rename = "positionEditing")]
        position_editing: bool,
    }

    #[tauri::command]
    fn input_frame(
        monitor: tauri::State<'_, Arc<Monitor>>,
        desk: tauri::State<'_, Arc<DeskSettings>>,
    ) -> PetFrame {
        let selected = desk.current();
        PetFrame { input: monitor.read(selected), desk: selected, position_editing: desk.position_editing() }
    }

    fn begin_placement(window: &WebviewWindow, settings: &DeskSettings) -> tauri::Result<()> {
        window.set_focusable(true)?;
        if let Err(error) = window.set_focus() {
            let _ = window.set_focusable(false);
            return Err(error);
        }
        settings.set_position_editing(true);
        Ok(())
    }

    fn end_placement(window: &WebviewWindow, settings: &DeskSettings) -> tauri::Result<()> {
        if settings.position_editing() {
            window.set_focusable(false)?;
            settings.set_position_editing(false);
        }
        Ok(())
    }

    #[tauri::command]
    fn finish_position(
        window: WebviewWindow,
        desk: tauri::State<'_, Arc<DeskSettings>>,
        menus: tauri::State<'_, PlacementMenus>,
    ) -> Result<(), String> {
        if window.label() == "pet" && desk.position_editing() {
            let finish = || -> tauri::Result<()> {
                display_placement::save_free_position(&window, &desk)?;
                end_placement(&window, &desk)?;
                menus.update_marks(&window_size::displays(), &desk)
            };
            finish().map_err(|error| error.to_string())?;
        }
        Ok(())
    }

    fn tray_cat() -> Image<'static> {
        const SIZE: u32 = 36;
        let mut pixels = Vec::with_capacity((SIZE * SIZE * 4) as usize);
        for y in 0..SIZE {
            for x in 0..SIZE {
                let x = x as f32 - 17.5;
                let y = y as f32 - 18.0;
                let face = (x / 14.0).powi(2) + ((y - 2.5) / 11.7).powi(2) < 1.0;
                let ear = y > -13.0 && y < -1.0 && (x.abs() - 9.0).abs() < (y + 15.0) * 0.44;
                let eye = (x.abs() - 4.7).powi(2) + (y - 1.5).powi(2) < 1.75_f32.powi(2);
                let nose = x.abs() < 1.5 && y > 5.4 && y < 8.0;
                let alpha = if (face || ear) && !eye && !nose { 255 } else { 0 };
                pixels.extend([0, 0, 0, alpha]);
            }
        }
        Image::new_owned(pixels, SIZE, SIZE)
    }

    fn visibility_label(visible: bool) -> &'static str {
        if visible { "隐藏桌宠" } else { "显示桌宠" }
    }

    fn set_pet_visibility(window: &WebviewWindow, settings: &DeskSettings, visible: bool) -> tauri::Result<()> {
        if visible {
            display_placement::apply(window, settings, &window_size::displays())?;
            window.show()?;
        } else {
            end_placement(window, settings)?;
            window.hide()?;
        }
        if let Err(error) = settings.select_toggle(Toggle::ShowPet, visible) {
            let _ = if visible { window.hide() } else { window.show() };
            return Err(error.into());
        }
        Ok(())
    }

    fn update_login_item(item: &CheckMenuItem<tauri::Wry>, status: login_start::Status) -> tauri::Result<()> {
        use login_start::Status::*;
        let title = match status {
            RequiresApproval => "登录时启动（需系统允许）",
            Unavailable => "登录时启动（需从应用包打开）",
            _ => "登录时启动",
        };
        item.set_text(title)?;
        item.set_checked(status == Enabled)?;
        item.set_enabled(status != Unavailable)?;
        Ok(())
    }

    tauri::Builder::default()
        .manage(Arc::new(Monitor::default()))
        .invoke_handler(tauri::generate_handler![
            input_frame, finish_position,
            guide::guide_status, guide::guide_enable, guide::guide_open_settings, guide::guide_finish,
            model_library::model_library_list, model_library::model_library_pick,
            model_library::model_library_take_drop,
            model_library::model_library_manifest, model_library::model_library_glb,
            model_library::model_library_apply, model_library::model_library_discard,
        ])
        .setup(|app| {
            app.set_activation_policy(tauri::ActivationPolicy::Accessory);
            app.manage(Arc::new(model_library::ModelLibrary::new(
                app.path().app_data_dir()?.join("model-library"),
            )));
            let desk = Arc::new(DeskSettings::load(
                app.path().app_config_dir()?,
                input::has_permission(),
            ));
            let selected = desk.current();
            let screen_facing = selected.keyboard_orientation == KeyboardOrientation::Screen;
            let left_handed = selected.mouse_hand == MouseHand::Left;
            app.manage(desk.clone());
            let overlay = app.get_webview_window("pet").expect("configured pet window");
            overlay.set_ignore_cursor_events(selected.click_through)?;
            let displays = window_size::displays();
            display_placement::apply(&overlay, &desk, &displays)?;

            let monitor = app.state::<Arc<Monitor>>().inner().clone();
            let status = MenuItem::with_id(app, "status", "正在准备输入监控", false, None::<&str>)?;
            let check = |toggle: Toggle, label| {
                CheckMenuItem::with_id(app, toggle.key(), label, true, selected.enabled(toggle), None::<&str>)
            };
            let input_switch = check(Toggle::InputMonitoring, "输入监控")?;
            app.manage(guide::InputMenu(input_switch.clone()));
            let password_switch = check(Toggle::PauseForPassword, "密码框暂停监控")?;
            let bubbles_switch = check(Toggle::PressBubbles, "按键气泡")?;
            let passthrough_switch = check(Toggle::ClickThrough, "点击穿透")?;
            let hover_switch = check(Toggle::HideOnHover, "鼠标移入隐藏")?;
            hover_switch.set_enabled(selected.click_through)?;
            let preferences = MenuItem::with_id(app, "settings", "打开输入监控设置…", true, None::<&str>)?;
            let left = CheckMenuItem::with_id(
                app, "mouse-left", "左手操作", true, left_handed, None::<&str>,
            )?;
            let right = CheckMenuItem::with_id(
                app, "mouse-right", "右手操作", true, !left_handed, None::<&str>,
            )?;
            let mouse_menu = Submenu::with_items(app, "鼠标用手", true, &[&left, &right])?;
            let normal = CheckMenuItem::with_id(
                app, "keyboard-normal", "正常朝向", true, !screen_facing, None::<&str>,
            )?;
            let screen = CheckMenuItem::with_id(
                app, "keyboard-screen", "朝向屏幕", true, screen_facing, None::<&str>,
            )?;
            let keyboard_menu = Submenu::with_items(app, "键盘朝向", true, &[&normal, &screen])?;
            let keyboard_type_menu = Submenu::new(app, "键盘类型", true)?;
            let mut keyboard_types = Vec::new();
            for (keyboard_type, label) in [
                (KeyboardType::Compact, "64 键（紧凑）"),
                (KeyboardType::Full, "104 键（全尺寸）"),
                (KeyboardType::Extended, "108 键（扩展）"),
            ] {
                let item = CheckMenuItem::with_id(
                    app, keyboard_type.key(), label, true,
                    keyboard_type == selected.keyboard_type, None::<&str>,
                )?;
                keyboard_type_menu.append(&item)?;
                keyboard_types.push((keyboard_type, item));
            }
            let size = MenuItem::with_id(app, "render-size", "桌宠大小…", true, None::<&str>)?;
            let models = MenuItem::with_id(app, "models", "桌宠模型…", true, None::<&str>)?;
            let position_menu = Submenu::new(app, "桌宠位置", true)?;
            let mut position_choices = Vec::new();
            for (position, label) in [
                (PetPosition::TopLeft, "左上角"),
                (PetPosition::TopRight, "右上角"),
                (PetPosition::Center, "屏幕中心"),
                (PetPosition::BottomLeft, "左下角"),
                (PetPosition::BottomRight, "右下角"),
                (PetPosition::Free { x: 0.0, y: 0.0 }, "自由拖动"),
            ] {
                let key = position.key();
                let item = CheckMenuItem::with_id(
                    app, key, label, true, key == display_placement::current_position(&desk, &displays).key(), None::<&str>,
                )?;
                position_menu.append(&item)?;
                position_choices.push((position, item));
            }
            let display_menu = Submenu::new(app, "显示器", true)?;
            let placement_menus = PlacementMenus { displays: display_menu.clone(), positions: position_menu.clone() };
            placement_menus.rebuild_displays(app.handle(), &displays, &desk)?;
            app.manage(placement_menus.clone());
            let visibility = MenuItem::with_id(app, "visibility", visibility_label(selected.show_pet), true, None::<&str>)?;
            let login_switch = CheckMenuItem::with_id(app, "login-start", "登录时启动", true, false, None::<&str>)?;
            update_login_item(&login_switch, login_start::status())?;
            let guide_menu = MenuItem::with_id(app, "start-guide", "使用引导…", true, None::<&str>)?;
            let quit = MenuItem::with_id(app, "quit", "退出橘猫桌宠", true, None::<&str>)?;
            let separator = PredefinedMenuItem::separator(app)?;
            let menu = Menu::with_items(
                app,
                &[
                    &status, &visibility, &login_switch, &separator,
                    &display_menu, &position_menu, &size, &models, &mouse_menu, &keyboard_type_menu, &keyboard_menu,
                    &input_switch, &password_switch, &bubbles_switch, &passthrough_switch, &hover_switch,
                    &preferences, &guide_menu, &quit,
                ],
            )?;
            let switches = [
                (Toggle::InputMonitoring, input_switch),
                (Toggle::PauseForPassword, password_switch),
                (Toggle::PressBubbles, bubbles_switch),
                (Toggle::ClickThrough, passthrough_switch),
                (Toggle::HideOnHover, hover_switch.clone()),
            ];
            let login_tray_item = login_switch.clone();
            TrayIconBuilder::with_id("orange-cat")
                .icon_templated(tray_cat())
                .tooltip("橘猫桌宠")
                .menu(&menu)
                .on_tray_icon_event(move |_, event| {
                    if matches!(event, TrayIconEvent::Click { .. }) {
                        let _ = update_login_item(&login_tray_item, login_start::status());
                    }
                })
                .on_menu_event(move |app, event| {
                    let settings = app.state::<Arc<DeskSettings>>();
                    let menus = app.state::<PlacementMenus>();
                    if let Some(id) = event.id().as_ref().strip_prefix(display_placement::ITEM_PREFIX) {
                        let displays = window_size::displays();
                        if let Some(window) = app.get_webview_window("pet").filter(|_| {
                            displays.iter().any(|display| display.id == id)
                        }) {
                            let result = (|| -> tauri::Result<()> {
                                settings.select_display(id)?;
                                end_placement(&window, &settings)?;
                                display_placement::apply(&window, &settings, &displays)?;
                                menus.update_marks(&displays, &settings)
                            })();
                            if let Err(error) = result {
                                eprintln!("Could not change pet display: {error}");
                            }
                        }
                        return;
                    }
                    if let Some((keyboard_type, _)) = keyboard_types.iter().find(|(_, item)| item.id() == event.id()) {
                        if let Err(error) = settings.select_keyboard_type(*keyboard_type) {
                            eprintln!("Could not save keyboard type: {error}");
                        }
                        let selected = settings.current().keyboard_type;
                        for (option, item) in &keyboard_types {
                            let _ = item.set_checked(*option == selected);
                        }
                        return;
                    }
                    if let Some((position, _)) = position_choices.iter().find(|(_, item)| item.id() == event.id()) {
                        let Some(window) = app.get_webview_window("pet") else { return };
                        let displays = window_size::displays();
                        let result = (|| -> tauri::Result<()> {
                            if matches!(position, PetPosition::Free { .. }) {
                                if !settings.current().show_pet {
                                    set_pet_visibility(&window, &settings, true)?;
                                    visibility.set_text(visibility_label(true))?;
                                }
                                begin_placement(&window, &settings)
                            } else {
                                display_placement::save_preset(&settings, &displays, *position)?;
                                end_placement(&window, &settings)?;
                                display_placement::apply(&window, &settings, &displays)
                            }
                        })();
                        if let Err(error) = result {
                            eprintln!("Could not change desk pet position: {error}");
                        }
                        let _ = menus.update_marks(&displays, &settings);
                        return;
                    }
                    if let Some((setting, item)) = switches.iter().find(|(_, item)| item.id() == event.id()) {
                        let current = settings.current();
                        if *setting == Toggle::HideOnHover && !current.click_through {
                            let _ = item.set_checked(current.hide_on_hover);
                            return;
                        }
                        let enabled = !current.enabled(*setting);
                        match settings.select_toggle(*setting, enabled) {
                            Ok(()) if *setting == Toggle::InputMonitoring => {
                                if enabled && !input::has_permission() {
                                    input::request_permission();
                                } else if !enabled {
                                    app.state::<Arc<Monitor>>().clear();
                                }
                            }
                            Err(error) => eprintln!("Could not save {}: {error}", setting.key()),
                            Ok(()) => {}
                        }
                        let current = settings.current();
                        let _ = item.set_checked(current.enabled(*setting));
                        if *setting == Toggle::ClickThrough {
                            let _ = hover_switch.set_enabled(current.click_through);
                        }
                        return;
                    }
                    match event.id().as_ref() {
                        "visibility" => {
                            let Some(window) = app.get_webview_window("pet") else { return };
                            if let Err(error) = set_pet_visibility(&window, &settings, !settings.current().show_pet) {
                                eprintln!("Could not change pet visibility: {error}");
                            }
                            let _ = visibility.set_text(visibility_label(settings.current().show_pet));
                            let _ = menus.update_marks(&window_size::displays(), &settings);
                        }
                        "login-start" => {
                            use login_start::Status::*;
                            let status = login_start::status();
                            if status == RequiresApproval {
                                login_start::open_settings();
                            } else {
                                match login_start::set_enabled(status != Enabled) {
                                    Ok(RequiresApproval) => login_start::open_settings(),
                                    Ok(_) => {}
                                    Err(error) => {
                                        eprintln!("Could not change login item: {error}");
                                        login_start::open_settings();
                                    }
                                }
                            }
                            let _ = update_login_item(&login_switch, login_start::status());
                        }
                        "start-guide" => {
                            let handle = app.clone();
                            let _ = app.run_on_main_thread(move || {
                                if let Err(error) = guide::show(&handle) {
                                    eprintln!("Could not open onboarding guide: {error}");
                                }
                            });
                        }
                        "models" => {
                            let handle = app.clone();
                            let _ = app.run_on_main_thread(move || {
                                if let Err(error) = model_library::show(&handle) {
                                    eprintln!("Could not open the pet model library: {error}");
                                }
                            });
                        }
                        id @ ("keyboard-normal" | "keyboard-screen") => {
                            let orientation = if id == "keyboard-screen" {
                                KeyboardOrientation::Screen
                            } else {
                                KeyboardOrientation::Normal
                            };
                            if let Err(error) = settings.select_keyboard(orientation) {
                                eprintln!("Could not save keyboard orientation: {error}");
                            }
                            let _ = normal.set_checked(orientation == KeyboardOrientation::Normal);
                            let _ = screen.set_checked(orientation == KeyboardOrientation::Screen);
                        }
                        id @ ("mouse-left" | "mouse-right") => {
                            let hand = if id == "mouse-left" { MouseHand::Left } else { MouseHand::Right };
                            if let Err(error) = settings.select_mouse(hand) {
                                eprintln!("Could not save the mouse hand: {error}");
                            }
                            let _ = left.set_checked(hand == MouseHand::Left);
                            let _ = right.set_checked(hand == MouseHand::Right);
                        }
                        "render-size" => {
                            let handle = app.clone();
                            if let Err(error) = app.run_on_main_thread(move || {
                                let Some(window) = handle.get_webview_window("pet") else { return };
                                let settings = handle.state::<Arc<DeskSettings>>();
                                if let Err(error) = display_placement::edit_size(&window, &settings) {
                                    eprintln!("Could not change desk pet size: {error}");
                                }
                            }) {
                                eprintln!("Could not open desk pet size: {error}");
                            }
                        }
                        "settings" => {
                            if !input::has_permission() {
                                input::request_permission();
                            }
                            let _ = guide::open_input_settings();
                        }
                        "quit" => app.exit(0),
                        _ => {}
                    }
                })
                .build(app)?;
            overlay::watch(overlay.clone(), desk.clone())?;
            display_placement::watch(app.handle().clone(), placement_menus, displays)?;
            let show_guide = !desk.guide_completed();
            std::thread::Builder::new()
                .name("macos-input".into())
                .spawn(move || monitor.run(&desk, |text| { let _ = status.set_text(text); }))?;

            if selected.show_pet {
                overlay.show()?;
            }
            if show_guide {
                let handle = app.handle().clone();
                app.run_on_main_thread(move || {
                    if let Err(error) = guide::show(&handle) {
                        eprintln!("Could not open first-start guide: {error}");
                    }
                })?;
            }
            Ok(())
        })
        .build(tauri::generate_context!())
        .expect("failed to build the orange cat overlay")
        .run(|app, event| {
            if let tauri::RunEvent::Exit = event {
                if let Err(error) = app.state::<Arc<DeskSettings>>().remember_monitoring_on_exit() {
                    eprintln!("Could not save input monitoring on exit: {error}");
                }
            }
        });
}
