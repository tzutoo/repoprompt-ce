pub mod daemon_ipc;

use daemon_ipc::{
    current_platform_name, DaemonBridge, DaemonConnectionInfo, DaemonEventFrame, DaemonEventSink,
    DaemonInteractionRequestFrame, DaemonLaunchConfig, DaemonRPCResponse,
};
use serde::Serialize;
use serde_json::Value;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::time::Duration;
use tauri::ipc::Channel;
use tauri::menu::{Menu, MenuBuilder, MenuItemBuilder, PredefinedMenuItem, SubmenuBuilder};
use tauri::{
    AppHandle, Emitter, Manager, RunEvent, Runtime, State, WebviewUrl, WebviewWindow,
    WebviewWindowBuilder,
};

const MAIN_WINDOW_LABEL: &str = "main";
const SETTINGS_WINDOW_LABEL: &str = "settings";
const MENU_OPEN_SETTINGS_ID: &str = "open_settings";
const MENU_NEW_SESSION_ID: &str = "new_session";
const EVENT_SETTINGS_SELECT_TAB: &str = "settings://select-tab";
const EVENT_UI_SYNC: &str = "rpce://ui-sync";
const EVENT_MENU_NEW_SESSION: &str = "rpce://menu-new-session";
const EVENT_DAEMON_EVENT: &str = "daemon://event";
const EVENT_DAEMON_INTERACTION: &str = "daemon://interaction";
const OWNED_DAEMON_SHUTDOWN_TIMEOUT: Duration = Duration::from_secs(3);

pub struct DaemonState {
    bridge: Arc<DaemonBridge>,
    exit_shutdown_started: AtomicBool,
}

#[derive(Debug, Clone, Serialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct WindowChromeInfo {
    pub os: String,
    pub titlebar_height: f64,
    pub leading_inset: f64,
    pub trailing_inset: f64,
    pub is_fullscreen: bool,
    pub uses_overlay_titlebar: bool,
}

struct TauriEventSink<R: Runtime> {
    app: AppHandle<R>,
}

impl<R: Runtime> DaemonEventSink for TauriEventSink<R> {
    fn emit_event(&self, frame: &DaemonEventFrame) {
        let _ = self.app.emit(EVENT_DAEMON_EVENT, frame);
    }

    fn emit_interaction(&self, frame: &DaemonInteractionRequestFrame) {
        let _ = self.app.emit(EVENT_DAEMON_INTERACTION, frame);
    }
}

fn sanitize_settings_tab(tab: Option<&str>) -> Option<String> {
    let raw = tab?.trim();
    if raw.is_empty() {
        return None;
    }
    let filtered: String = raw
        .chars()
        .filter(|c| c.is_ascii_alphanumeric() || *c == '-' || *c == '_')
        .collect();
    if filtered.is_empty() {
        None
    } else {
        Some(filtered)
    }
}

fn build_settings_url(tab: Option<&str>) -> String {
    match sanitize_settings_tab(tab) {
        Some(clean_tab) => format!("index.html?window=settings&tab={clean_tab}"),
        None => "index.html?window=settings".to_string(),
    }
}

fn should_shutdown_daemon_on_window_destroy(label: &str) -> bool {
    label == MAIN_WINDOW_LABEL
}

fn should_gracefully_shutdown_on_exit(is_owned_daemon: bool, background_daemon_mode: bool) -> bool {
    is_owned_daemon && !background_daemon_mode
}

fn compute_window_chrome_info(os: &str, is_fullscreen: bool) -> WindowChromeInfo {
    let uses_overlay = os == "macos";
    let leading_inset = if uses_overlay {
        if is_fullscreen {
            12.0
        } else {
            76.0
        }
    } else {
        12.0
    };
    WindowChromeInfo {
        os: os.to_string(),
        titlebar_height: 38.0,
        leading_inset,
        trailing_inset: 12.0,
        is_fullscreen,
        uses_overlay_titlebar: uses_overlay,
    }
}

fn open_or_focus_settings_window<R: Runtime>(
    app: &AppHandle<R>,
    tab: Option<String>,
) -> Result<(), String> {
    let clean_tab = sanitize_settings_tab(tab.as_deref());

    if let Some(existing) = app.get_webview_window(SETTINGS_WINDOW_LABEL) {
        let _ = existing.unminimize();
        let _ = existing.show();
        existing.set_focus().map_err(|e| e.to_string())?;
        if let Some(requested_tab) = clean_tab {
            let _ = existing.emit(EVENT_SETTINGS_SELECT_TAB, requested_tab);
        }
        return Ok(());
    }

    let url = build_settings_url(clean_tab.as_deref());
    WebviewWindowBuilder::new(app, SETTINGS_WINDOW_LABEL, WebviewUrl::App(url.into()))
        .title("Settings")
        .inner_size(960.0, 700.0)
        .min_inner_size(860.0, 620.0)
        .resizable(true)
        .center()
        .build()
        .map_err(|e| e.to_string())?;

    Ok(())
}

fn build_app_menu<R: Runtime>(app: &AppHandle<R>) -> tauri::Result<Menu<R>> {
    let settings_item = MenuItemBuilder::with_id(MENU_OPEN_SETTINGS_ID, "Settings…")
        .accelerator("CmdOrCtrl+,")
        .build(app)?;

    let edit_menu = SubmenuBuilder::new(app, "Edit")
        .item(&PredefinedMenuItem::undo(app, None)?)
        .item(&PredefinedMenuItem::redo(app, None)?)
        .separator()
        .item(&PredefinedMenuItem::cut(app, None)?)
        .item(&PredefinedMenuItem::copy(app, None)?)
        .item(&PredefinedMenuItem::paste(app, None)?)
        .item(&PredefinedMenuItem::select_all(app, None)?)
        .build()?;

    #[cfg(target_os = "macos")]
    {
        let app_menu = SubmenuBuilder::new(app, "RepoPrompt CE")
            .item(&PredefinedMenuItem::about(app, None, None)?)
            .separator()
            .item(&settings_item)
            .separator()
            .item(&PredefinedMenuItem::services(app, None)?)
            .separator()
            .item(&PredefinedMenuItem::hide(app, None)?)
            .item(&PredefinedMenuItem::hide_others(app, None)?)
            .item(&PredefinedMenuItem::show_all(app, None)?)
            .separator()
            .item(&PredefinedMenuItem::quit(app, None)?)
            .build()?;

        let new_session_item = MenuItemBuilder::with_id(MENU_NEW_SESSION_ID, "New Session")
            .accelerator("CmdOrCtrl+T")
            .build(app)?;

        let file_menu = SubmenuBuilder::new(app, "File")
            .item(&new_session_item)
            .separator()
            .item(&PredefinedMenuItem::close_window(app, None)?)
            .build()?;

        let view_menu = SubmenuBuilder::new(app, "View")
            .item(&PredefinedMenuItem::fullscreen(app, None)?)
            .build()?;

        let window_menu = SubmenuBuilder::new(app, "Window")
            .item(&PredefinedMenuItem::minimize(app, None)?)
            .item(&PredefinedMenuItem::maximize(app, None)?)
            .build()?;

        MenuBuilder::new(app)
            .item(&app_menu)
            .item(&file_menu)
            .item(&edit_menu)
            .item(&view_menu)
            .item(&window_menu)
            .build()
    }

    #[cfg(not(target_os = "macos"))]
    {
        let file_menu = SubmenuBuilder::new(app, "File")
            .item(&settings_item)
            .separator()
            .item(&PredefinedMenuItem::quit(app, None)?)
            .build()?;

        let window_menu = SubmenuBuilder::new(app, "Window")
            .item(&PredefinedMenuItem::minimize(app, None)?)
            .item(&PredefinedMenuItem::close_window(app, None)?)
            .build()?;

        MenuBuilder::new(app)
            .item(&file_menu)
            .item(&edit_menu)
            .item(&window_menu)
            .build()
    }
}

#[tauri::command]
fn daemon_connection_info(state: State<'_, DaemonState>) -> Result<DaemonConnectionInfo, String> {
    Ok(state.bridge.connection_info())
}

#[tauri::command]
async fn daemon_rpc(
    state: State<'_, DaemonState>,
    method: String,
    params: Option<Value>,
) -> Result<DaemonRPCResponse, String> {
    state.bridge.call(&method, params).await
}

#[tauri::command]
async fn daemon_respond_interaction(
    state: State<'_, DaemonState>,
    interaction_id: String,
    decision: Value,
) -> Result<(), String> {
    state
        .bridge
        .respond_interaction(interaction_id, decision)
        .await
}

#[tauri::command]
async fn daemon_subscribe_events(
    state: State<'_, DaemonState>,
    channel: Channel<Value>,
    last_seen_seq: Option<u64>,
) -> Result<(), String> {
    let mut rx = state.bridge.subscribe_channel(last_seen_seq).await?;
    tauri::async_runtime::spawn(async move {
        while let Some(event) = rx.recv().await {
            if let Ok(value) = serde_json::to_value(&event) {
                if channel.send(value).is_err() {
                    break;
                }
            }
        }
    });
    Ok(())
}

#[tauri::command]
fn window_platform_chrome_info(window: WebviewWindow) -> Result<WindowChromeInfo, String> {
    let is_fullscreen = window.is_fullscreen().unwrap_or(false);
    Ok(compute_window_chrome_info(
        current_platform_name(),
        is_fullscreen,
    ))
}

#[tauri::command]
fn open_settings_window(app: AppHandle, tab: Option<String>) -> Result<(), String> {
    open_or_focus_settings_window(&app, tab)
}

#[tauri::command]
fn broadcast_ui_sync(app: AppHandle, payload: Value) -> Result<(), String> {
    app.emit(EVENT_UI_SYNC, payload)
        .map_err(|e| e.to_string())
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    let app = tauri::Builder::default()
        .plugin(tauri_plugin_dialog::init())
        .plugin(tauri_plugin_clipboard_manager::init())
        .setup(|app| {
            let menu = build_app_menu(app.handle())?;
            app.set_menu(menu)?;

            let sink = Arc::new(TauriEventSink {
                app: app.handle().clone(),
            });
            let bridge = DaemonBridge::new(
                DaemonLaunchConfig::Auto {
                    build_version: env!("CARGO_PKG_VERSION").to_string(),
                },
                sink,
            );
            app.manage(DaemonState {
                bridge,
                exit_shutdown_started: AtomicBool::new(false),
            });
            Ok(())
        })
        .on_menu_event(|app, event| {
            if event.id() == MENU_OPEN_SETTINGS_ID {
                let _ = open_or_focus_settings_window(app, None);
            } else if event.id() == MENU_NEW_SESSION_ID {
                let _ = app.emit_to(MAIN_WINDOW_LABEL, EVENT_MENU_NEW_SESSION, ());
            }
        })
        .invoke_handler(tauri::generate_handler![
            daemon_connection_info,
            daemon_rpc,
            daemon_respond_interaction,
            daemon_subscribe_events,
            window_platform_chrome_info,
            open_settings_window,
            broadcast_ui_sync
        ])
        .on_window_event(|window, event| {
            if let tauri::WindowEvent::Destroyed = event {
                // Closing the dedicated Settings window must NEVER close the main window or shut down the daemon.
                // Closing the main window closes the Settings window; owned-daemon graceful shutdown runs cleanly in RunEvent::ExitRequested.
                if should_shutdown_daemon_on_window_destroy(window.label()) {
                    if let Some(settings_win) =
                        window.app_handle().get_webview_window(SETTINGS_WINDOW_LABEL)
                    {
                        let _ = settings_win.close();
                    }
                }
            }
        })
        .build(tauri::generate_context!())
        .expect("error while building RepoPrompt CE Desktop");

    app.run(|app_handle, event| {
        if let RunEvent::ExitRequested { api, .. } = event {
            if let Some(state) = app_handle.try_state::<DaemonState>() {
                let should_shutdown = should_gracefully_shutdown_on_exit(
                    state.bridge.is_owned(),
                    state.bridge.background_daemon_mode(),
                );
                if should_shutdown
                    && !state
                        .exit_shutdown_started
                        .swap(true, Ordering::AcqRel)
                {
                    api.prevent_exit();
                    let bridge = state.bridge.clone();
                    let handle = app_handle.clone();
                    tauri::async_runtime::spawn(async move {
                        bridge.shutdown(OWNED_DAEMON_SHUTDOWN_TIMEOUT).await;
                        handle.exit(0);
                    });
                }
            }
        }
    });
}

#[cfg(test)]
mod tests {
    use super::{
        build_settings_url, compute_window_chrome_info, sanitize_settings_tab,
        should_gracefully_shutdown_on_exit, should_shutdown_daemon_on_window_destroy,
    };

    #[test]
    fn builds_settings_url_with_and_without_tab() {
        assert_eq!(build_settings_url(None), "index.html?window=settings");
        assert_eq!(build_settings_url(Some("")), "index.html?window=settings");
        assert_eq!(build_settings_url(Some("   ")), "index.html?window=settings");
        assert_eq!(
            build_settings_url(Some("mcpTools")),
            "index.html?window=settings&tab=mcpTools"
        );
        assert_eq!(
            build_settings_url(Some("agent-permissions")),
            "index.html?window=settings&tab=agent-permissions"
        );
        assert_eq!(
            sanitize_settings_tab(Some("apiProviders?&foo=bar")),
            Some("apiProvidersfoobar".to_string())
        );
    }

    #[test]
    fn shuts_down_daemon_only_for_main_window() {
        assert!(should_shutdown_daemon_on_window_destroy("main"));
        assert!(!should_shutdown_daemon_on_window_destroy("settings"));
        assert!(!should_shutdown_daemon_on_window_destroy("other"));
    }

    #[test]
    fn exit_shutdown_policy_only_stops_owned_non_background_daemon() {
        assert!(should_gracefully_shutdown_on_exit(true, false));
        assert!(!should_gracefully_shutdown_on_exit(true, true));
        assert!(!should_gracefully_shutdown_on_exit(false, false));
        assert!(!should_gracefully_shutdown_on_exit(false, true));
    }

    #[test]
    fn computes_platform_chrome_insets_for_windowed_and_fullscreen() {
        let mac_windowed = compute_window_chrome_info("macos", false);
        assert_eq!(mac_windowed.titlebar_height, 38.0);
        assert_eq!(mac_windowed.leading_inset, 76.0);
        assert!(mac_windowed.uses_overlay_titlebar);

        let mac_fs = compute_window_chrome_info("macos", true);
        assert_eq!(mac_fs.leading_inset, 12.0);
        assert!(mac_fs.is_fullscreen);

        let linux = compute_window_chrome_info("linux", false);
        assert_eq!(linux.leading_inset, 12.0);
        assert!(!linux.uses_overlay_titlebar);
    }
}
