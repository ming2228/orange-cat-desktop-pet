use crate::{desk_settings::{DeskSettings, Toggle}, input::{self, Monitor}};
use objc2::MainThreadMarker;
use objc2_app_kit::NSApplication;
use serde::Serialize;
use std::sync::Arc;
use tauri::{AppHandle, Manager, State, WebviewUrl, WebviewWindow, WebviewWindowBuilder, WindowEvent, menu::CheckMenuItem};

const LABEL: &str = "guide";

pub struct InputMenu(pub CheckMenuItem<tauri::Wry>);

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct GuideStatus {
    input_monitoring: bool,
    permission_granted: bool,
    keyboard_seen: bool,
    mouse_seen: bool,
}

fn check_window(window: &WebviewWindow) -> Result<(), String> {
    (window.label() == LABEL).then_some(()).ok_or_else(|| "使用引导窗口未打开。".into())
}

pub fn open_input_settings() -> std::io::Result<()> {
    std::process::Command::new("/usr/bin/open")
        .arg("x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")
        .spawn()
        .map(|_| ())
}

#[tauri::command]
pub fn guide_status(window: WebviewWindow, desk: State<'_, Arc<DeskSettings>>, monitor: State<'_, Arc<Monitor>>) -> Result<GuideStatus, String> {
    check_window(&window)?;
    let input_monitoring = desk.current().input_monitoring;
    let permission_granted = input::has_permission();
    let (keyboard_seen, mouse_seen) = monitor.guide_activity();
    Ok(GuideStatus { input_monitoring, permission_granted, keyboard_seen, mouse_seen })
}

#[tauri::command]
pub fn guide_enable(window: WebviewWindow, desk: State<'_, Arc<DeskSettings>>, item: State<'_, InputMenu>) -> Result<(), String> {
    check_window(&window)?;
    desk.select_toggle(Toggle::InputMonitoring, true).map_err(|error| error.to_string())?;
    let _ = item.0.set_checked(true);
    if !input::has_permission() {
        input::request_permission();
    }
    Ok(())
}

#[tauri::command]
pub fn guide_open_settings(window: WebviewWindow) -> Result<(), String> {
    check_window(&window)?;
    open_input_settings().map_err(|error| error.to_string())
}

#[tauri::command]
pub fn guide_finish(window: WebviewWindow, desk: State<'_, Arc<DeskSettings>>) -> Result<(), String> {
    check_window(&window)?;
    desk.complete_guide().map_err(|error| error.to_string())?;
    window.close().map_err(|error| error.to_string())
}

pub fn show(app: &AppHandle) -> tauri::Result<()> {
    let mtm = MainThreadMarker::new().expect("guide must open on the main thread");
    NSApplication::sharedApplication(mtm).activate();
    if let Some(window) = app.get_webview_window(LABEL) {
        window.show()?;
        return window.set_focus();
    }
    let monitor = app.state::<Arc<Monitor>>().inner().clone();
    let desk = app.state::<Arc<DeskSettings>>().inner().clone();
    let window = WebviewWindowBuilder::new(
        app, LABEL, WebviewUrl::App("index.html?guide=1".into()),
    )
    .title("橘猫桌宠使用引导")
    .inner_size(490.0, 580.0)
    .min_inner_size(340.0, 440.0)
    .center()
    .visible(false)
    .build()?;
    monitor.start_guide();
    window.on_window_event(move |event| match event {
        WindowEvent::Focused(focused) => monitor.set_guide_background(!focused),
        WindowEvent::CloseRequested { .. } => {
            if let Err(error) = desk.complete_guide() {
                eprintln!("Could not save guide completion: {error}");
            }
        }
        WindowEvent::Destroyed => monitor.stop_guide(),
        _ => {}
    });
    window.show()?;
    window.set_focus()
}
