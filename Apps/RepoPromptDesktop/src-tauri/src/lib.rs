pub mod daemon_ipc;

use daemon_ipc::{resolve_daemon_binary, DaemonRPCResponse, ManagedDaemon};
use serde::Serialize;
use serde_json::Value;
use std::sync::Mutex;
use tauri::{Manager, State};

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

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    tauri::Builder::default()
        .plugin(tauri_plugin_dialog::init())
        .plugin(tauri_plugin_clipboard_manager::init())
        .manage(DaemonState {
            inner: Mutex::new(None),
        })
        .invoke_handler(tauri::generate_handler![daemon_connection_info, daemon_rpc])
        .on_window_event(|window, event| {
            if let tauri::WindowEvent::Destroyed = event {
                if let Some(state) = window.try_state::<DaemonState>() {
                    if let Ok(mut guard) = state.inner.lock() {
                        if let Some(mut daemon) = guard.take() {
                            daemon.shutdown();
                        }
                    }
                }
            }
        })
        .run(tauri::generate_context!())
        .expect("error while running RepoPrompt CE Desktop");
}
