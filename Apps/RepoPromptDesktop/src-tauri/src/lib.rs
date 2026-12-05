pub mod daemon_ipc;

use daemon_ipc::{resolve_daemon_binary, DaemonRPCResponse, ManagedDaemon};
use serde::Serialize;
use serde_json::Value;
use std::sync::Mutex;
use tauri::menu::{Menu, MenuBuilder, MenuItemBuilder, PredefinedMenuItem, SubmenuBuilder};
use tauri::{AppHandle, Emitter, Manager, Runtime, State, WebviewUrl, WebviewWindowBuilder};

const MAIN_WINDOW_LABEL: &str = "main";
const SETTINGS_WINDOW_LABEL: &str = "settings";
const MENU_OPEN_SETTINGS_ID: &str = "open_settings";
const MENU_NEW_SESSION_ID: &str = "new_session";
const EVENT_SETTINGS_SELECT_TAB: &str = "settings://select-tab";
const EVENT_UI_SYNC: &str = "rpce://ui-sync";
const EVENT_MENU_NEW_SESSION: &str = "rpce://menu-new-session";

pub struct DaemonState {
    inner: Mutex<Option<ManagedDaemon>>,
}

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct DaemonConnectionInfo {
    pub connected: bool,
    pub endpoint: Option<String>,
    pub build_version: String,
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

fn ensure_daemon(state: &State<'_, DaemonState>) -> Result<(), String> {
    let mut guard = state
        .inner
        .lock()
        .map_err(|_| "Daemon state lock poisoned".to_string())?;
    if guard.is_some() {
        return Ok(());
    }
    let build_version = env!("CARGO_PKG_VERSION").to_string();

    if let (Ok(endpoint), Ok(token)) = (
        std::env::var("RPCE_DAEMON_ENDPOINT"),
        std::env::var("RPCE_DAEMON_TOKEN"),
    ) {
        *guard = Some(ManagedDaemon::connect_external(
            endpoint,
            token,
            build_version,
        ));
        return Ok(());
    }

    let binary = resolve_daemon_binary().ok_or_else(|| {
        "repoprompt-mcp daemon binary not found. Set RPCE_DAEMON_BIN or build repoprompt-mcp."
            .to_string()
    })?;
    let runtime_dir = std::env::temp_dir().join(format!("rpce-desktop-{}", std::process::id()));
    std::fs::create_dir_all(&runtime_dir)
        .map_err(|e| format!("Failed creating desktop daemon runtime dir: {e}"))?;
    let endpoint = if cfg!(windows) {
        format!(r"\\.\pipe\repoprompt-ce-desktop-{}", std::process::id())
    } else {
        runtime_dir
            .join("daemon.sock")
            .to_string_lossy()
            .to_string()
    };
    let token_file = runtime_dir.join("daemon.token");
    let daemon = ManagedDaemon::spawn(&binary, &endpoint, &token_file, &build_version)?;
    *guard = Some(daemon);
    Ok(())
}

#[tauri::command]
fn daemon_connection_info(state: State<'_, DaemonState>) -> Result<DaemonConnectionInfo, String> {
    let guard = state
        .inner
        .lock()
        .map_err(|_| "Daemon state lock poisoned".to_string())?;
    Ok(DaemonConnectionInfo {
        connected: guard.is_some(),
        endpoint: guard.as_ref().map(|d| d.endpoint.clone()),
        build_version: env!("CARGO_PKG_VERSION").to_string(),
    })
}

#[tauri::command]
fn daemon_rpc(
    state: State<'_, DaemonState>,
    method: String,
    params: Option<Value>,
) -> Result<DaemonRPCResponse, String> {
    ensure_daemon(&state)?;
    let guard = state
        .inner
        .lock()
        .map_err(|_| "Daemon state lock poisoned".to_string())?;
    let daemon = guard
        .as_ref()
        .ok_or_else(|| "Daemon not connected".to_string())?;
    daemon.call(&method, params)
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
    tauri::Builder::default()
        .plugin(tauri_plugin_dialog::init())
        .plugin(tauri_plugin_clipboard_manager::init())
        .manage(DaemonState {
            inner: Mutex::new(None),
        })
        .setup(|app| {
            let menu = build_app_menu(app.handle())?;
            app.set_menu(menu)?;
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
            open_settings_window,
            broadcast_ui_sync
        ])
        .on_window_event(|window, event| {
            if let tauri::WindowEvent::Destroyed = event {
                if should_shutdown_daemon_on_window_destroy(window.label()) {
                    if let Some(settings_win) =
                        window.app_handle().get_webview_window(SETTINGS_WINDOW_LABEL)
                    {
                        let _ = settings_win.close();
                    }
                    if let Some(state) = window.try_state::<DaemonState>() {
                        if let Ok(mut guard) = state.inner.lock() {
                            if let Some(mut daemon) = guard.take() {
                                daemon.shutdown();
                            }
                        }
                    }
                }
            }
        })
        .run(tauri::generate_context!())
        .expect("error while running RepoPrompt CE Desktop");
}

#[cfg(test)]
mod tests {
    use super::{
        build_settings_url, sanitize_settings_tab, should_shutdown_daemon_on_window_destroy,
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
}
