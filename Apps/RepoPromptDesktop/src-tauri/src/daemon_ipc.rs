use rand::RngCore;
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::collections::{HashMap, VecDeque};
use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::sync::atomic::{AtomicBool, AtomicI32, AtomicU64, Ordering};
use std::sync::{Arc, RwLock as StdRwLock};
use std::time::Duration;
use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader};
use tokio::process::{Child, Command as TokioCommand};
use tokio::sync::{mpsc, oneshot, Mutex as TokioMutex, Notify, RwLock as TokioRwLock};
use tokio::task::JoinHandle;

pub const PROTOCOL_VERSION: i64 = 2;
pub const MIN_COMPATIBLE_PROTOCOL_VERSION: i64 = 1;
const OUTBOUND_QUEUE_CAPACITY: usize = 256;
const STDERR_RING_CAPACITY: usize = 200;

static NEXT_REQUEST_ID: AtomicU64 = AtomicU64::new(1);

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct DaemonRPCRequest {
    pub id: String,
    pub method: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub token: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub params: Option<Value>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct DaemonRPCError {
    pub code: String,
    pub message: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct DaemonRPCResponse {
    pub id: String,
    pub ok: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub result: Option<Value>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub error: Option<DaemonRPCError>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct DaemonEventFrame {
    pub seq: u64,
    pub topic: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub session_id: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub workspace_id: Option<String>,
    #[serde(rename = "timestampISO8601")]
    pub timestamp_iso8601: String,
    pub payload: Value,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct DaemonInteractionRequestFrame {
    pub interaction_id: String,
    pub seq: u64,
    pub kind: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub session_id: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub timeout_seconds: Option<f64>,
    pub payload: Value,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct DaemonInteractionResponseFrame {
    pub interaction_id: String,
    pub decision: Value,
}

/// Flat-tagged multiplexed duplex NDJSON v2 wire envelope matching Swift `DaemonWireFrame`.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(tag = "type")]
pub enum DaemonWireFrame {
    #[serde(rename = "request")]
    Request(DaemonRPCRequest),
    #[serde(rename = "response")]
    Response(DaemonRPCResponse),
    #[serde(rename = "event")]
    Event(DaemonEventFrame),
    #[serde(rename = "interaction_request")]
    InteractionRequest(DaemonInteractionRequestFrame),
    #[serde(rename = "interaction_response")]
    InteractionResponse(DaemonInteractionResponseFrame),
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct DaemonHelloResponse {
    pub protocol_version: i64,
    pub daemon_build_version: String,
    pub pid: i32,
    pub profile: String,
    pub platform: String,
    pub active_run_count: i64,
    pub capabilities: Vec<String>,
    pub providers: Value,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub daemon_instance_id: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct DaemonConnectionInfo {
    pub connected: bool,
    pub endpoint: Option<String>,
    pub build_version: String,
    pub pid: Option<i32>,
    pub platform: String,
    pub last_seen_seq: u64,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum UpgradeDecision {
    CompatibleReuse,
    RestartForUpgrade,
    DeferUpgradeActiveRuns(i64),
    IncompatibleProtocol {
        client_version: i64,
        daemon_version: i64,
    },
}

pub fn evaluate_upgrade_decision(
    hello: &DaemonHelloResponse,
    expected_build_version: &str,
) -> UpgradeDecision {
    if hello.protocol_version < MIN_COMPATIBLE_PROTOCOL_VERSION
        || hello.protocol_version > PROTOCOL_VERSION
    {
        return UpgradeDecision::IncompatibleProtocol {
            client_version: PROTOCOL_VERSION,
            daemon_version: hello.protocol_version,
        };
    }
    if hello.daemon_build_version == expected_build_version {
        return UpgradeDecision::CompatibleReuse;
    }
    if hello.active_run_count == 0 {
        return UpgradeDecision::RestartForUpgrade;
    }
    UpgradeDecision::DeferUpgradeActiveRuns(hello.active_run_count)
}

pub fn generate_launch_token() -> String {
    let mut bytes = [0u8; 32];
    rand::thread_rng().fill_bytes(&mut bytes);
    let mut hex = String::with_capacity(64);
    for b in bytes {
        use std::fmt::Write as _;
        let _ = write!(&mut hex, "{:02x}", b);
    }
    hex
}

pub fn resolve_daemon_binary() -> Option<PathBuf> {
    if let Ok(explicit) = std::env::var("RPCE_DAEMON_BIN") {
        let path = PathBuf::from(explicit);
        if path.is_file() {
            return Some(path);
        }
    }
    let exe_name = if cfg!(windows) {
        "repoprompt-mcp.exe"
    } else {
        "repoprompt-mcp"
    };
    if let Ok(current) = std::env::current_exe() {
        if let Some(dir) = current.parent() {
            let sibling = dir.join(exe_name);
            if sibling.is_file() {
                return Some(sibling);
            }
        }
    }
    let dev_candidates = [
        PathBuf::from("../../.build/debug").join(exe_name),
        PathBuf::from("../../.build/release").join(exe_name),
        PathBuf::from(".build/debug").join(exe_name),
    ];
    dev_candidates.into_iter().find(|p| p.is_file())
}

pub fn current_platform_name() -> &'static str {
    if cfg!(target_os = "macos") {
        "macos"
    } else if cfg!(target_os = "windows") {
        "windows"
    } else {
        "linux"
    }
}

/// Sink for forwarding pushed daemon frames to Tauri events or test recorders.
pub trait DaemonEventSink: Send + Sync + 'static {
    fn emit_event(&self, frame: &DaemonEventFrame);
    fn emit_interaction(&self, frame: &DaemonInteractionRequestFrame);
}

#[derive(Default)]
pub struct NoopEventSink;

impl DaemonEventSink for NoopEventSink {
    fn emit_event(&self, _frame: &DaemonEventFrame) {}
    fn emit_interaction(&self, _frame: &DaemonInteractionRequestFrame) {}
}

#[derive(Debug, Clone)]
pub enum DaemonLaunchConfig {
    /// Connect to an externally managed daemon (NEVER shut down by this bridge).
    External {
        endpoint: String,
        token: String,
        build_version: String,
    },
    /// Spawn and supervise an owned `repoprompt-mcp daemon` child process.
    Owned {
        binary: PathBuf,
        endpoint: String,
        token_file: PathBuf,
        build_version: String,
    },
    /// Resolve from environment (`RPCE_DAEMON_ENDPOINT` + `RPCE_DAEMON_TOKEN`) or spawn local binary lazily.
    Auto { build_version: String },
}

#[derive(Debug, Clone)]
struct BridgeMetadata {
    endpoint: Option<String>,
    build_version: String,
    platform: String,
    daemon_instance_id: Option<String>,
}

struct OwnedChildHandle {
    child: Child,
    stderr_task: JoinHandle<()>,
    stderr_recent: Arc<std::sync::Mutex<VecDeque<String>>>,
}

struct ActiveTransport {
    tx_out: mpsc::Sender<Vec<u8>>,
    reader_task: JoinHandle<()>,
    writer_task: JoinHandle<()>,
}

/// Persistent non-blocking Tokio duplex transport bridge to `RepoPromptDaemonHost`.
///
/// Guarantees:
/// - Never holds a blocking `std::sync::Mutex` across any socket/pipe I/O.
/// - Maintains a persistent child `stderr` drain task for the entire lifetime of any owned child.
/// - Multiplexes concurrent RPCs over a single persistent Unix domain socket or Windows Named Pipe
///   (with `ERROR_PIPE_BUSY` retry backoff on Windows).
/// - Emits pushed `event` and `interaction_request` frames immediately without blocking RPCs.
/// - Automatically reconnects, re-authenticates (`daemon.hello`), and re-subscribes (`events.subscribe`).
/// - Sends graceful shutdown ONLY to owned spawned children (`child.is_some()`), never external daemons.
pub struct DaemonBridge {
    launch_config: TokioRwLock<DaemonLaunchConfig>,
    token: TokioRwLock<String>,
    metadata: StdRwLock<BridgeMetadata>,
    connected: AtomicBool,
    last_seen_seq: AtomicU64,
    pid: AtomicI32,
    background_daemon_mode: AtomicBool,
    is_owned_daemon: AtomicBool,
    shutting_down: AtomicBool,
    connect_lock: TokioMutex<()>,
    transport: TokioRwLock<Option<ActiveTransport>>,
    pending: Arc<TokioMutex<HashMap<String, oneshot::Sender<DaemonRPCResponse>>>>,
    channels: Arc<TokioMutex<Vec<mpsc::Sender<DaemonEventFrame>>>>,
    owned_child: TokioMutex<Option<OwnedChildHandle>>,
    event_sink: Arc<dyn DaemonEventSink>,
    disconnect_notify: Arc<Notify>,
    supervisor_started: AtomicBool,
}

impl DaemonBridge {
    pub fn new(config: DaemonLaunchConfig, event_sink: Arc<dyn DaemonEventSink>) -> Arc<Self> {
        let (initial_endpoint, initial_build, initial_token, initial_owned) = match &config {
            DaemonLaunchConfig::External {
                endpoint,
                token,
                build_version,
            } => (
                Some(endpoint.clone()),
                build_version.clone(),
                token.clone(),
                false,
            ),
            DaemonLaunchConfig::Owned {
                endpoint,
                build_version,
                ..
            } => (
                Some(endpoint.clone()),
                build_version.clone(),
                String::new(),
                true,
            ),
            DaemonLaunchConfig::Auto { build_version } => {
                (None, build_version.clone(), String::new(), false)
            }
        };

        Arc::new(Self {
            launch_config: TokioRwLock::new(config),
            token: TokioRwLock::new(initial_token),
            metadata: StdRwLock::new(BridgeMetadata {
                endpoint: initial_endpoint,
                build_version: initial_build,
                platform: current_platform_name().to_string(),
                daemon_instance_id: None,
            }),
            connected: AtomicBool::new(false),
            last_seen_seq: AtomicU64::new(0),
            pid: AtomicI32::new(0),
            background_daemon_mode: AtomicBool::new(false),
            is_owned_daemon: AtomicBool::new(initial_owned),
            shutting_down: AtomicBool::new(false),
            connect_lock: TokioMutex::new(()),
            transport: TokioRwLock::new(None),
            pending: Arc::new(TokioMutex::new(HashMap::new())),
            channels: Arc::new(TokioMutex::new(Vec::new())),
            owned_child: TokioMutex::new(None),
            event_sink,
            disconnect_notify: Arc::new(Notify::new()),
            supervisor_started: AtomicBool::new(false),
        })
    }

    /// Lock-free / instant connection snapshot (never blocks on socket I/O).
    pub fn connection_info(&self) -> DaemonConnectionInfo {
        let meta = self
            .metadata
            .read()
            .map(|g| g.clone())
            .unwrap_or_else(|_| BridgeMetadata {
                endpoint: None,
                build_version: String::new(),
                platform: current_platform_name().to_string(),
                daemon_instance_id: None,
            });
        let raw_pid = self.pid.load(Ordering::Relaxed);
        DaemonConnectionInfo {
            connected: self.connected.load(Ordering::Acquire),
            endpoint: meta.endpoint,
            build_version: meta.build_version,
            pid: if raw_pid > 0 { Some(raw_pid) } else { None },
            platform: meta.platform,
            last_seen_seq: self.last_seen_seq.load(Ordering::Relaxed),
        }
    }

    pub fn is_owned(&self) -> bool {
        self.is_owned_daemon.load(Ordering::Acquire)
    }

    pub fn background_daemon_mode(&self) -> bool {
        self.background_daemon_mode.load(Ordering::Relaxed)
    }

    pub fn set_background_daemon_mode(&self, enabled: bool) {
        self.background_daemon_mode.store(enabled, Ordering::Relaxed);
    }

    pub fn should_shutdown_on_exit(&self) -> bool {
        self.is_owned() && !self.background_daemon_mode()
    }

    pub fn last_seen_seq(&self) -> u64 {
        self.last_seen_seq.load(Ordering::Relaxed)
    }

    /// Returns recent stderr lines captured from an owned spawned daemon child (if any).
    pub async fn owned_stderr_lines(&self) -> Vec<String> {
        let guard = self.owned_child.lock().await;
        if let Some(handle) = guard.as_ref() {
            if let Ok(ring) = handle.stderr_recent.lock() {
                return ring.iter().cloned().collect();
            }
        }
        Vec::new()
    }

    /// Ensures the persistent duplex connection is established, authenticated, and subscribed.
    pub async fn ensure_connected(self: &Arc<Self>) -> Result<(), String> {
        if self.shutting_down.load(Ordering::Acquire) {
            return Err("Daemon bridge is shutting down".to_string());
        }
        if self.connected.load(Ordering::Acquire) && self.transport.read().await.is_some() {
            return Ok(());
        }

        let _flight = self.connect_lock.lock().await;
        if self.connected.load(Ordering::Acquire) && self.transport.read().await.is_some() {
            return Ok(());
        }

        self.start_supervisor_once();
        self.connect_and_handshake_locked().await
    }

    /// Sends an RPC request asynchronously over the persistent duplex socket without holding locks across I/O.
    pub async fn call(
        self: &Arc<Self>,
        method: &str,
        params: Option<Value>,
    ) -> Result<DaemonRPCResponse, String> {
        self.ensure_connected().await?;
        let resp = self.send_request_over_active_transport(method, params, false).await?;
        if (method == "settings.get" || method == "settings.update") && resp.ok {
            if let Some(bg) = resp
                .result
                .as_ref()
                .and_then(|r| r.get("backgroundDaemonMode"))
                .and_then(|v| v.as_bool())
            {
                self.background_daemon_mode.store(bg, Ordering::Relaxed);
            }
        }
        Ok(resp)
    }

    /// Sends a flat `interaction_response` frame over the authenticated persistent duplex socket.
    pub async fn respond_interaction(
        self: &Arc<Self>,
        interaction_id: String,
        decision: Value,
    ) -> Result<(), String> {
        self.ensure_connected().await?;
        let frame = DaemonWireFrame::InteractionResponse(DaemonInteractionResponseFrame {
            interaction_id,
            decision,
        });
        let mut wire = serde_json::to_vec(&frame).map_err(|e| e.to_string())?;
        wire.push(b'\n');

        let tx_out = {
            let guard = self.transport.read().await;
            guard
                .as_ref()
                .map(|t| t.tx_out.clone())
                .ok_or_else(|| "Daemon IPC transport not connected".to_string())?
        };
        tx_out
            .send(wire)
            .await
            .map_err(|_| "Daemon IPC writer channel closed".to_string())
    }

    /// Registers a direct event channel receiver and optionally triggers an explicit `events.subscribe`.
    pub async fn subscribe_channel(
        self: &Arc<Self>,
        last_seen_seq: Option<u64>,
    ) -> Result<mpsc::Receiver<DaemonEventFrame>, String> {
        let (tx, rx) = mpsc::channel(OUTBOUND_QUEUE_CAPACITY);
        {
            let mut list = self.channels.lock().await;
            list.push(tx);
        }
        self.ensure_connected().await?;
        if let Some(seq) = last_seen_seq {
            let instance_id = self
                .metadata
                .read()
                .ok()
                .and_then(|m| m.daemon_instance_id.clone());
            let mut params = serde_json::json!({ "lastSeenSeq": seq });
            if let Some(id) = instance_id {
                params["daemonInstanceId"] = Value::String(id);
            }
            let _ = self
                .send_request_over_active_transport("events.subscribe", Some(params), false)
                .await?;
        }
        Ok(rx)
    }

    /// Gracefully shuts down ONLY owned spawned daemons (`child.is_some()`), awaiting exit up to `timeout`.
    /// For externally attached daemons, ONLY disconnects the client socket — NEVER sends a shutdown RPC.
    pub async fn shutdown(&self, timeout: Duration) {
        self.shutting_down.store(true, Ordering::Release);
        self.disconnect_notify.notify_waiters();

        let owned = self.is_owned_daemon.load(Ordering::Acquire);
        if owned && self.connected.load(Ordering::Acquire) {
            // Ask owned daemon to checkpoint WAL and stop cleanly.
            let _ = tokio::time::timeout(
                timeout.min(Duration::from_secs(2)),
                self.send_request_over_active_transport(
                    "daemon.restart_for_upgrade",
                    Some(serde_json::json!({ "force": true })),
                    true,
                ),
            )
            .await;
        }

        // Tear down local client transport tasks.
        self.teardown_transport().await;

        // Reap owned child process ONLY if this bridge spawned it.
        let child_opt = {
            let mut guard = self.owned_child.lock().await;
            guard.take()
        };
        if let Some(mut handle) = child_opt {
            let waited = tokio::time::timeout(timeout, handle.child.wait()).await;
            if waited.is_err() {
                let _ = handle.child.kill().await;
                let _ = handle.child.wait().await;
            }
            handle.stderr_task.abort();
        }
    }

    fn start_supervisor_once(self: &Arc<Self>) {
        if self
            .supervisor_started
            .compare_exchange(false, true, Ordering::AcqRel, Ordering::Acquire)
            .is_err()
        {
            return;
        }
        let weak_bridge = Arc::downgrade(self);
        tokio::spawn(async move {
            let mut backoff_ms: u64 = 50;
            loop {
                let Some(bridge) = weak_bridge.upgrade() else {
                    return;
                };
                bridge.disconnect_notify.notified().await;
                if bridge.shutting_down.load(Ordering::Acquire) {
                    return;
                }
                loop {
                    if bridge.shutting_down.load(Ordering::Acquire) {
                        return;
                    }
                    if bridge.connected.load(Ordering::Acquire) {
                        backoff_ms = 50;
                        break;
                    }
                    tokio::time::sleep(Duration::from_millis(backoff_ms)).await;
                    if bridge.shutting_down.load(Ordering::Acquire) {
                        return;
                    }
                    let attempt_result = {
                        let _flight = bridge.connect_lock.lock().await;
                        if bridge.connected.load(Ordering::Acquire) {
                            Ok(())
                        } else {
                            bridge.connect_and_handshake_locked().await
                        }
                    };
                    match attempt_result {
                        Ok(()) => {
                            backoff_ms = 50;
                            break;
                        }
                        Err(_) => {
                            backoff_ms = (backoff_ms * 2).min(2000);
                        }
                    }
                }
            }
        });
    }

    async fn resolve_launch_config(&self) -> Result<(), String> {
        let mut cfg = self.launch_config.write().await;
        if let DaemonLaunchConfig::Auto { build_version } = &*cfg {
            if let (Ok(endpoint), Ok(token)) = (
                std::env::var("RPCE_DAEMON_ENDPOINT"),
                std::env::var("RPCE_DAEMON_TOKEN"),
            ) {
                let resolved_build = build_version.clone();
                *cfg = DaemonLaunchConfig::External {
                    endpoint: endpoint.clone(),
                    token: token.clone(),
                    build_version: resolved_build,
                };
                self.is_owned_daemon.store(false, Ordering::Release);
                *self.token.write().await = token;
                if let Ok(mut meta) = self.metadata.write() {
                    meta.endpoint = Some(endpoint);
                }
                return Ok(());
            }

            let binary = resolve_daemon_binary().ok_or_else(|| {
                "repoprompt-mcp daemon binary not found. Set RPCE_DAEMON_BIN or build repoprompt-mcp."
                    .to_string()
            })?;
            let runtime_dir =
                std::env::temp_dir().join(format!("rpce-desktop-{}", std::process::id()));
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
            let resolved_build = build_version.clone();
            *cfg = DaemonLaunchConfig::Owned {
                binary,
                endpoint: endpoint.clone(),
                token_file,
                build_version: resolved_build,
            };
            self.is_owned_daemon.store(true, Ordering::Release);
            if let Ok(mut meta) = self.metadata.write() {
                meta.endpoint = Some(endpoint);
            }
        }
        Ok(())
    }

    async fn ensure_owned_child_running(&self) -> Result<(String, String, String), String> {
        self.resolve_launch_config().await?;
        let cfg = self.launch_config.read().await.clone();
        match cfg {
            DaemonLaunchConfig::External {
                endpoint,
                token,
                build_version,
            } => {
                *self.token.write().await = token.clone();
                Ok((endpoint, token, build_version))
            }
            DaemonLaunchConfig::Owned {
                binary,
                endpoint,
                token_file,
                build_version,
            } => {
                let mut child_guard = self.owned_child.lock().await;
                let needs_spawn = match child_guard.as_mut() {
                    Some(handle) => match handle.child.try_wait() {
                        Ok(None) => false, // Still alive
                        Ok(Some(_)) | Err(_) => {
                            handle.stderr_task.abort();
                            *child_guard = None;
                            true
                        }
                    },
                    None => true,
                };

                if needs_spawn {
                    let fresh_token = generate_launch_token();
                    let spawned =
                        spawn_owned_daemon(&binary, &endpoint, &token_file, &build_version, &fresh_token)
                            .await?;
                    *child_guard = Some(spawned);
                    *self.token.write().await = fresh_token.clone();
                    Ok((endpoint, fresh_token, build_version))
                } else {
                    let current_token = self.token.read().await.clone();
                    Ok((endpoint, current_token, build_version))
                }
            }
            DaemonLaunchConfig::Auto { .. } => {
                Err("Failed to resolve daemon launch config".to_string())
            }
        }
    }

    async fn connect_and_handshake_locked(self: &Arc<Self>) -> Result<(), String> {
        let (endpoint, token, expected_build) = self.ensure_owned_child_running().await?;
        if let Ok(mut meta) = self.metadata.write() {
            meta.endpoint = Some(endpoint.clone());
        }

        self.teardown_transport().await;

        let (read_half, write_half) = connect_duplex(&endpoint).await?;
        let (tx_out, mut rx_out) = mpsc::channel::<Vec<u8>>(OUTBOUND_QUEUE_CAPACITY);

        // Writer task owns write half exclusively.
        let writer_disconnect = self.disconnect_notify.clone();
        let writer_task = tokio::spawn(async move {
            let mut writer = write_half;
            while let Some(bytes) = rx_out.recv().await {
                if writer.write_all(&bytes).await.is_err() {
                    break;
                }
                if writer.flush().await.is_err() {
                    break;
                }
            }
            let _ = writer.shutdown().await;
            writer_disconnect.notify_waiters();
        });

        // Reader task owns read half exclusively and dispatches frames.
        let reader_bridge = Arc::downgrade(self);
        let reader_task = tokio::spawn(async move {
            let mut reader = BufReader::new(read_half);
            let mut line = String::new();
            loop {
                line.clear();
                match reader.read_line(&mut line).await {
                    Ok(0) => break, // EOF
                    Ok(_) => {
                        let trimmed = line.trim();
                        if trimmed.is_empty() {
                            continue;
                        }
                        let Some(bridge) = reader_bridge.upgrade() else {
                            return;
                        };
                        bridge.handle_inbound_line(trimmed).await;
                    }
                    Err(_) => break,
                }
            }

            if let Some(bridge) = reader_bridge.upgrade() {
                bridge.handle_connection_dropped().await;
            }
        });

        {
            let mut transport_guard = self.transport.write().await;
            *transport_guard = Some(ActiveTransport {
                tx_out,
                reader_task,
                writer_task,
            });
        }

        // Authenticate over the live persistent connection via daemon.hello(clientProtocolVersion: 2).
        let hello_resp = self
            .send_request_over_active_transport(
                "daemon.hello",
                Some(serde_json::json!({
                    "clientProtocolVersion": PROTOCOL_VERSION,
                    "clientId": "repoprompt-desktop"
                })),
                true,
            )
            .await;

        let hello_resp = match hello_resp {
            Ok(r) if r.ok => r,
            Ok(r) => {
                self.teardown_transport().await;
                let msg = r
                    .error
                    .map(|e| format!("{}: {}", e.code, e.message))
                    .unwrap_or_else(|| "daemon.hello failed".to_string());
                return Err(msg);
            }
            Err(e) => {
                self.teardown_transport().await;
                return Err(e);
            }
        };

        let hello_value = hello_resp
            .result
            .ok_or_else(|| "daemon.hello returned empty result".to_string())?;
        let hello: DaemonHelloResponse = serde_json::from_value(hello_value)
            .map_err(|e| format!("Invalid daemon.hello payload: {e}"))?;

        if let UpgradeDecision::IncompatibleProtocol {
            client_version,
            daemon_version,
        } = evaluate_upgrade_decision(&hello, &expected_build)
        {
            self.teardown_transport().await;
            return Err(format!(
                "Incompatible daemon protocol (client={client_version}, daemon={daemon_version})"
            ));
        }

        let prev_instance_id = self
            .metadata
            .read()
            .ok()
            .and_then(|m| m.daemon_instance_id.clone());

        self.pid.store(hello.pid, Ordering::Relaxed);
        if let Ok(mut meta) = self.metadata.write() {
            meta.build_version = hello.daemon_build_version.clone();
            meta.platform = hello.platform.clone();
            meta.daemon_instance_id = hello.daemon_instance_id.clone();
        }
        self.connected.store(true, Ordering::Release);

        // Subscribe to duplex event stream when negotiated protocol >= 2.
        if hello.protocol_version >= 2 {
            let last_seq = self.last_seen_seq.load(Ordering::Relaxed);
            let mut sub_params = serde_json::Map::new();
            if last_seq > 0 {
                sub_params.insert("lastSeenSeq".to_string(), Value::from(last_seq));
            }
            if let Some(prev_id) = prev_instance_id {
                sub_params.insert("daemonInstanceId".to_string(), Value::String(prev_id));
            }
            let _ = self
                .send_request_over_active_transport(
                    "events.subscribe",
                    Some(Value::Object(sub_params)),
                    false,
                )
                .await;
        }

        let _ = token;
        Ok(())
    }

    async fn send_request_over_active_transport(
        &self,
        method: &str,
        params: Option<Value>,
        include_token: bool,
    ) -> Result<DaemonRPCResponse, String> {
        let id = format!("req-{}", NEXT_REQUEST_ID.fetch_add(1, Ordering::Relaxed));
        let token = if include_token {
            Some(self.token.read().await.clone())
        } else {
            None
        };
        let frame = DaemonWireFrame::Request(DaemonRPCRequest {
            id: id.clone(),
            method: method.to_string(),
            token,
            params,
        });
        let mut wire = serde_json::to_vec(&frame).map_err(|e| e.to_string())?;
        wire.push(b'\n');

        let (resp_tx, resp_rx) = oneshot::channel();
        {
            let mut pending = self.pending.lock().await;
            pending.insert(id.clone(), resp_tx);
        }

        let tx_out = {
            let guard = self.transport.read().await;
            guard.as_ref().map(|t| t.tx_out.clone())
        };
        let Some(tx_out) = tx_out else {
            let mut pending = self.pending.lock().await;
            pending.remove(&id);
            return Err("Daemon IPC connection not established".to_string());
        };

        if tx_out.send(wire).await.is_err() {
            let mut pending = self.pending.lock().await;
            pending.remove(&id);
            return Err("Failed writing daemon RPC: writer channel closed".to_string());
        }

        resp_rx
            .await
            .map_err(|_| "Daemon IPC connection lost while awaiting RPC response".to_string())
    }

    async fn handle_inbound_line(&self, trimmed: &str) {
        let parsed: Result<DaemonWireFrame, _> = serde_json::from_str(trimmed);
        match parsed {
            Ok(DaemonWireFrame::Response(resp)) => {
                let tx = {
                    let mut pending = self.pending.lock().await;
                    pending.remove(&resp.id)
                };
                if let Some(tx) = tx {
                    let _ = tx.send(resp);
                }
            }
            Ok(DaemonWireFrame::Event(event)) => {
                // Update monotonic last_seen_seq (resetting to currentSeq on snapshot_required).
                if event.topic == "snapshot_required" {
                    if let Some(curr) = event
                        .payload
                        .get("currentSeq")
                        .and_then(|v| v.as_u64())
                    {
                        self.last_seen_seq.store(curr, Ordering::Relaxed);
                    }
                } else {
                    self.last_seen_seq
                        .fetch_max(event.seq, Ordering::Relaxed);
                }
                if event.topic == "settings.updated" {
                    if let Some(bg) = event
                        .payload
                        .get("backgroundDaemonMode")
                        .and_then(|v| v.as_bool())
                    {
                        self.background_daemon_mode.store(bg, Ordering::Relaxed);
                    }
                }

                self.event_sink.emit_event(&event);
                let mut channels = self.channels.lock().await;
                channels.retain(|tx| match tx.try_send(event.clone()) {
                    Ok(()) => true,
                    Err(mpsc::error::TrySendError::Full(_)) => true,
                    Err(mpsc::error::TrySendError::Closed(_)) => false,
                });
            }
            Ok(DaemonWireFrame::InteractionRequest(req)) => {
                self.event_sink.emit_interaction(&req);
            }
            Ok(_) => {}
            Err(_) => {
                // Fallback for raw v1 response without "type" discriminator.
                if let Ok(resp) = serde_json::from_str::<DaemonRPCResponse>(trimmed) {
                    let tx = {
                        let mut pending = self.pending.lock().await;
                        pending.remove(&resp.id)
                    };
                    if let Some(tx) = tx {
                        let _ = tx.send(resp);
                    }
                }
            }
        }
    }

    async fn handle_connection_dropped(&self) {
        self.connected.store(false, Ordering::Release);
        self.fail_all_pending("connection_lost", "Daemon IPC connection lost.")
            .await;
        {
            let mut transport_guard = self.transport.write().await;
            if let Some(active) = transport_guard.take() {
                active.writer_task.abort();
            }
        }
        if !self.shutting_down.load(Ordering::Acquire) {
            self.disconnect_notify.notify_waiters();
        }
    }

    async fn teardown_transport(&self) {
        self.connected.store(false, Ordering::Release);
        let active = {
            let mut guard = self.transport.write().await;
            guard.take()
        };
        if let Some(active) = active {
            active.reader_task.abort();
            active.writer_task.abort();
        }
        self.fail_all_pending("connection_lost", "Daemon IPC transport closed.")
            .await;
    }

    async fn fail_all_pending(&self, code: &str, message: &str) {
        let drained: Vec<(String, oneshot::Sender<DaemonRPCResponse>)> = {
            let mut pending = self.pending.lock().await;
            pending.drain().collect()
        };
        for (id, tx) in drained {
            let _ = tx.send(DaemonRPCResponse {
                id,
                ok: false,
                result: None,
                error: Some(DaemonRPCError {
                    code: code.to_string(),
                    message: message.to_string(),
                }),
            });
        }
    }
}

/// Spawns an owned `repoprompt-mcp daemon` child process, sends the 256-bit launch token over stdin
/// (never argv), waits for `daemon.ready`, and keeps a persistent Tokio `stderr` drain task running
/// for the ENTIRE lifetime of the child process.
async fn spawn_owned_daemon(
    binary: &Path,
    endpoint: &str,
    token_file: &Path,
    build_version: &str,
    token: &str,
) -> Result<OwnedChildHandle, String> {
    let mut cmd = TokioCommand::new(binary);
    cmd.args([
        "daemon",
        "--foreground",
        "--ipc-token-stdin",
        "--endpoint",
        endpoint,
        "--token-file",
        &token_file.to_string_lossy(),
        "--build-version",
        build_version,
        "--print-ready-json",
    ])
    .stdin(Stdio::piped())
    .stdout(Stdio::null())
    .stderr(Stdio::piped())
    .kill_on_drop(false);

    let mut child = cmd
        .spawn()
        .map_err(|e| format!("Failed to spawn repoprompt-mcp daemon: {e}"))?;

    if let Some(mut stdin) = child.stdin.take() {
        stdin
            .write_all(format!("{token}\n").as_bytes())
            .await
            .map_err(|e| format!("Failed writing launch token to daemon stdin: {e}"))?;
        stdin
            .flush()
            .await
            .map_err(|e| format!("Failed flushing launch token: {e}"))?;
        drop(stdin);
    }

    let stderr = child
        .stderr
        .take()
        .ok_or_else(|| "Daemon stderr unavailable".to_string())?;
    let mut reader = BufReader::new(stderr);
    let stderr_recent = Arc::new(std::sync::Mutex::new(VecDeque::with_capacity(
        STDERR_RING_CAPACITY,
    )));

    // Wait for "daemon.ready" with a bounded startup timeout.
    let ready_result = tokio::time::timeout(Duration::from_secs(10), async {
        let mut line = String::new();
        loop {
            line.clear();
            let read = reader
                .read_line(&mut line)
                .await
                .map_err(|e| format!("Failed reading daemon readiness: {e}"))?;
            if read == 0 {
                let status = child.wait().await.ok();
                return Err(format!("Daemon exited before ready: {status:?}"));
            }
            let trimmed = line.trim();
            if !trimmed.is_empty() {
                if let Ok(mut ring) = stderr_recent.lock() {
                    if ring.len() >= STDERR_RING_CAPACITY {
                        ring.pop_front();
                    }
                    ring.push_back(trimmed.to_string());
                }
            }
            if trimmed.starts_with('{') && trimmed.contains("\"daemon.ready\"") {
                return Ok(());
            }
        }
    })
    .await;

    match ready_result {
        Ok(Ok(())) => {}
        Ok(Err(e)) => {
            let _ = child.kill().await;
            let _ = child.wait().await;
            return Err(e);
        }
        Err(_) => {
            let _ = child.kill().await;
            let _ = child.wait().await;
            return Err("Timed out waiting for daemon.ready announcement".to_string());
        }
    }

    // Keep draining child stderr for the ENTIRE lifetime of the child (prevents EPIPE / pipe-buffer deadlocks!).
    let ring_for_drain = stderr_recent.clone();
    let stderr_task = tokio::spawn(async move {
        let mut line = String::new();
        loop {
            line.clear();
            match reader.read_line(&mut line).await {
                Ok(0) | Err(_) => break,
                Ok(_) => {
                    let trimmed = line.trim();
                    if !trimmed.is_empty() {
                        if let Ok(mut ring) = ring_for_drain.lock() {
                            if ring.len() >= STDERR_RING_CAPACITY {
                                ring.pop_front();
                            }
                            ring.push_back(trimmed.to_string());
                        }
                    }
                }
            }
        }
    });

    Ok(OwnedChildHandle {
        child,
        stderr_task,
        stderr_recent,
    })
}

#[cfg(unix)]
type DuplexRead = tokio::net::unix::OwnedReadHalf;
#[cfg(unix)]
type DuplexWrite = tokio::net::unix::OwnedWriteHalf;

#[cfg(unix)]
async fn connect_duplex(endpoint: &str) -> Result<(DuplexRead, DuplexWrite), String> {
    let stream = tokio::net::UnixStream::connect(endpoint)
        .await
        .map_err(|e| format!("Failed connecting to daemon socket {endpoint}: {e}"))?;
    Ok(stream.into_split())
}

#[cfg(windows)]
type DuplexRead = tokio::io::ReadHalf<tokio::net::windows::named_pipe::NamedPipeClient>;
#[cfg(windows)]
type DuplexWrite = tokio::io::WriteHalf<tokio::net::windows::named_pipe::NamedPipeClient>;

#[cfg(windows)]
async fn connect_duplex(endpoint: &str) -> Result<(DuplexRead, DuplexWrite), String> {
    use tokio::net::windows::named_pipe::ClientOptions;

    const ERROR_PIPE_BUSY: i32 = 231;
    let deadline = tokio::time::Instant::now() + Duration::from_secs(5);
    let mut backoff_ms: u64 = 5;

    loop {
        match ClientOptions::new().open(endpoint) {
            Ok(client) => return Ok(tokio::io::split(client)),
            Err(e) if e.raw_os_error() == Some(ERROR_PIPE_BUSY) => {
                if tokio::time::Instant::now() >= deadline {
                    return Err(format!(
                        "Timed out waiting for busy daemon named pipe {endpoint}: {e}"
                    ));
                }
                tokio::time::sleep(Duration::from_millis(backoff_ms)).await;
                backoff_ms = (backoff_ms * 2).min(50);
            }
            Err(e) => {
                return Err(format!(
                    "Failed opening daemon named pipe {endpoint}: {e}"
                ));
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::Mutex as StdMutex;

    #[derive(Default)]
    struct RecordingSink {
        events: StdMutex<Vec<DaemonEventFrame>>,
        interactions: StdMutex<Vec<DaemonInteractionRequestFrame>>,
    }

    impl DaemonEventSink for RecordingSink {
        fn emit_event(&self, frame: &DaemonEventFrame) {
            self.events.lock().unwrap().push(frame.clone());
        }

        fn emit_interaction(&self, frame: &DaemonInteractionRequestFrame) {
            self.interactions.lock().unwrap().push(frame.clone());
        }
    }

    #[test]
    fn generates_256_bit_hex_tokens() {
        let a = generate_launch_token();
        let b = generate_launch_token();
        assert_eq!(a.len(), 64);
        assert_eq!(b.len(), 64);
        assert_ne!(a, b);
        assert!(a.chars().all(|c| c.is_ascii_hexdigit()));
    }

    #[test]
    fn upgrade_policy_matches_swift_contract() {
        let make = |proto: i64, build: &str, runs: i64| DaemonHelloResponse {
            protocol_version: proto,
            daemon_build_version: build.to_string(),
            pid: 100,
            profile: "default".to_string(),
            platform: "linux".to_string(),
            active_run_count: runs,
            capabilities: vec![],
            providers: serde_json::json!([]),
            daemon_instance_id: Some("inst-1".to_string()),
        };

        assert_eq!(
            evaluate_upgrade_decision(&make(2, "1.0.0", 2), "1.0.0"),
            UpgradeDecision::CompatibleReuse
        );
        assert_eq!(
            evaluate_upgrade_decision(&make(1, "1.0.0", 0), "1.0.0"),
            UpgradeDecision::CompatibleReuse
        );
        assert_eq!(
            evaluate_upgrade_decision(&make(2, "0.9.0", 0), "1.0.0"),
            UpgradeDecision::RestartForUpgrade
        );
        assert_eq!(
            evaluate_upgrade_decision(&make(2, "0.9.0", 3), "1.0.0"),
            UpgradeDecision::DeferUpgradeActiveRuns(3)
        );
        assert_eq!(
            evaluate_upgrade_decision(&make(99, "1.0.0", 0), "1.0.0"),
            UpgradeDecision::IncompatibleProtocol {
                client_version: PROTOCOL_VERSION,
                daemon_version: 99
            }
        );
    }

    #[test]
    fn wire_frame_flat_json_matches_swift_schema() {
        let event = DaemonWireFrame::Event(DaemonEventFrame {
            seq: 7,
            topic: "agent.delta".to_string(),
            session_id: Some("sess-1".to_string()),
            workspace_id: None,
            timestamp_iso8601: "2026-12-07T00:00:00Z".to_string(),
            payload: serde_json::json!({ "text": "hi" }),
        });
        let val = serde_json::to_value(&event).unwrap();
        assert_eq!(val["type"], "event");
        assert_eq!(val["seq"], 7);
        assert_eq!(val["timestampISO8601"], "2026-12-07T00:00:00Z");
        assert_eq!(serde_json::from_value::<DaemonWireFrame>(val).unwrap(), event);

        let interaction = DaemonWireFrame::InteractionResponse(DaemonInteractionResponseFrame {
            interaction_id: "int-1".to_string(),
            decision: serde_json::json!({ "approved": true }),
        });
        let int_val = serde_json::to_value(&interaction).unwrap();
        assert_eq!(int_val["type"], "interaction_response");
        assert_eq!(int_val["interactionId"], "int-1");
        assert_eq!(
            serde_json::from_value::<DaemonWireFrame>(int_val).unwrap(),
            interaction
        );
    }

    fn run_async<F: std::future::Future<Output = ()>>(fut: F) {
        tokio::runtime::Builder::new_multi_thread()
            .enable_all()
            .build()
            .unwrap()
            .block_on(fut);
    }

    #[cfg(unix)]
    #[test]
    fn persistent_duplex_concurrent_nonblocking_rpcs_and_pushed_frames() {
        run_async(async {
        use tokio::net::UnixListener;

        let dir = std::env::temp_dir().join(format!(
            "rpce-bridge-duplex-{}",
            &generate_launch_token()[..8]
        ));
        std::fs::create_dir_all(&dir).unwrap();
        let sock_path = dir.join("daemon.sock");
        let sock_str = sock_path.to_string_lossy().to_string();
        let listener = UnixListener::bind(&sock_path).unwrap();

        let (interaction_received_tx, interaction_received_rx) =
            oneshot::channel::<DaemonInteractionResponseFrame>();
        let interaction_tx_holder = Arc::new(TokioMutex::new(Some(interaction_received_tx)));
        let shutdown_rpc_seen = Arc::new(AtomicBool::new(false));
        let shutdown_flag_srv = shutdown_rpc_seen.clone();

        let server_task = tokio::spawn(async move {
            let (stream, _) = listener.accept().await.unwrap();
            let (read_half, write_half) = stream.into_split();
            let writer = Arc::new(TokioMutex::new(write_half));
            let mut reader = BufReader::new(read_half);
            let mut line = String::new();

            loop {
                line.clear();
                let n = reader.read_line(&mut line).await.unwrap();
                if n == 0 {
                    break;
                }
                let frame: DaemonWireFrame = serde_json::from_str(line.trim()).unwrap();
                match frame {
                    DaemonWireFrame::Request(req) => {
                        let w = writer.clone();
                        let s_flag = shutdown_flag_srv.clone();
                        tokio::spawn(async move {
                            let resp = match req.method.as_str() {
                                "daemon.hello" => DaemonRPCResponse {
                                    id: req.id,
                                    ok: true,
                                    result: Some(serde_json::json!({
                                        "protocolVersion": 2,
                                        "daemonBuildVersion": "0.1.0",
                                        "pid": 4242,
                                        "profile": "test",
                                        "platform": "macos",
                                        "activeRunCount": 0,
                                        "capabilities": ["daemon.hello", "events.subscribe"],
                                        "providers": [],
                                        "daemonInstanceId": "inst-duplex"
                                    })),
                                    error: None,
                                },
                                "events.subscribe" => {
                                    // Immediately push an event and an interaction_request after replying.
                                    let reply = DaemonRPCResponse {
                                        id: req.id,
                                        ok: true,
                                        result: Some(serde_json::json!({
                                            "subscribed": true,
                                            "currentSeq": 0,
                                            "replayedCount": 0,
                                            "snapshotRequired": false,
                                            "daemonInstanceId": "inst-duplex"
                                        })),
                                        error: None,
                                    };
                                    let mut wguard = w.lock().await;
                                    let mut out =
                                        serde_json::to_vec(&DaemonWireFrame::Response(reply))
                                            .unwrap();
                                    out.push(b'\n');
                                    wguard.write_all(&out).await.unwrap();

                                    let ev = DaemonWireFrame::Event(DaemonEventFrame {
                                        seq: 10,
                                        topic: "agent.delta".to_string(),
                                        session_id: Some("s1".to_string()),
                                        workspace_id: None,
                                        timestamp_iso8601: "2026-12-07T00:00:00Z".to_string(),
                                        payload: serde_json::json!({ "text": "streaming" }),
                                    });
                                    let mut ev_bytes = serde_json::to_vec(&ev).unwrap();
                                    ev_bytes.push(b'\n');
                                    wguard.write_all(&ev_bytes).await.unwrap();

                                    let int_req = DaemonWireFrame::InteractionRequest(
                                        DaemonInteractionRequestFrame {
                                            interaction_id: "int-42".to_string(),
                                            seq: 11,
                                            kind: "pi_extension_ui".to_string(),
                                            session_id: Some("s1".to_string()),
                                            timeout_seconds: Some(30.0),
                                            payload: serde_json::json!({ "tool": "bash" }),
                                        },
                                    );
                                    let mut int_bytes = serde_json::to_vec(&int_req).unwrap();
                                    int_bytes.push(b'\n');
                                    wguard.write_all(&int_bytes).await.unwrap();
                                    wguard.flush().await.unwrap();
                                    return;
                                }
                                "test.slow" => {
                                    tokio::time::sleep(Duration::from_millis(120)).await;
                                    DaemonRPCResponse {
                                        id: req.id,
                                        ok: true,
                                        result: Some(serde_json::json!({ "kind": "slow" })),
                                        error: None,
                                    }
                                }
                                "test.fast" => DaemonRPCResponse {
                                    id: req.id,
                                    ok: true,
                                    result: Some(serde_json::json!({ "kind": "fast" })),
                                    error: None,
                                },
                                "daemon.restart_for_upgrade" => {
                                    s_flag.store(true, Ordering::SeqCst);
                                    DaemonRPCResponse {
                                        id: req.id,
                                        ok: true,
                                        result: Some(serde_json::json!({ "accepted": true })),
                                        error: None,
                                    }
                                }
                                _ => DaemonRPCResponse {
                                    id: req.id,
                                    ok: false,
                                    result: None,
                                    error: Some(DaemonRPCError {
                                        code: "method_not_found".to_string(),
                                        message: "unknown".to_string(),
                                    }),
                                },
                            };
                            let mut wguard = w.lock().await;
                            let mut out =
                                serde_json::to_vec(&DaemonWireFrame::Response(resp)).unwrap();
                            out.push(b'\n');
                            let _ = wguard.write_all(&out).await;
                            let _ = wguard.flush().await;
                        });
                    }
                    DaemonWireFrame::InteractionResponse(resp) => {
                        if let Some(tx) = interaction_tx_holder.lock().await.take() {
                            let _ = tx.send(resp);
                        }
                    }
                    _ => {}
                }
            }
        });

        let sink = Arc::new(RecordingSink::default());
        let bridge = DaemonBridge::new(
            DaemonLaunchConfig::External {
                endpoint: sock_str,
                token: "secret-token".to_string(),
                build_version: "0.1.0".to_string(),
            },
            sink.clone(),
        );

        let mut ch = bridge.subscribe_channel(None).await.unwrap();

        // Connection info is lock-free and reflects handshake state.
        let info = bridge.connection_info();
        assert!(info.connected);
        assert_eq!(info.pid, Some(4242));

        // Verify pushed event arrived on both channel and sink, and last_seen_seq updated.
        let pushed_ev = tokio::time::timeout(Duration::from_secs(2), ch.recv())
            .await
            .unwrap()
            .unwrap();
        assert_eq!(pushed_ev.seq, 10);
        assert_eq!(bridge.last_seen_seq(), 10);

        // Wait briefly for interaction_request to be delivered to sink, then respond.
        for _ in 0..40 {
            if !sink.interactions.lock().unwrap().is_empty() {
                break;
            }
            tokio::time::sleep(Duration::from_millis(10)).await;
        }
        assert_eq!(sink.interactions.lock().unwrap().len(), 1);
        assert_eq!(sink.interactions.lock().unwrap()[0].interaction_id, "int-42");

        bridge
            .respond_interaction("int-42".to_string(), serde_json::json!({ "approved": true }))
            .await
            .unwrap();
        let got_int_resp = tokio::time::timeout(Duration::from_secs(2), interaction_received_rx)
            .await
            .unwrap()
            .unwrap();
        assert_eq!(got_int_resp.interaction_id, "int-42");
        assert_eq!(got_int_resp.decision["approved"], true);

        // Concurrent non-blocking RPCs: fire slow RPC, then fast RPC; fast MUST finish before slow!
        let b1 = bridge.clone();
        let b2 = bridge.clone();
        let order = Arc::new(StdMutex::new(Vec::<&'static str>::new()));
        let o1 = order.clone();
        let o2 = order.clone();

        let slow_task = tokio::spawn(async move {
            let r = b1.call("test.slow", None).await.unwrap();
            assert!(r.ok);
            o1.lock().unwrap().push("slow");
        });
        tokio::time::sleep(Duration::from_millis(10)).await;
        let fast_task = tokio::spawn(async move {
            let r = b2.call("test.fast", None).await.unwrap();
            assert!(r.ok);
            o2.lock().unwrap().push("fast");
        });

        slow_task.await.unwrap();
        fast_task.await.unwrap();
        assert_eq!(*order.lock().unwrap(), vec!["fast", "slow"]);

        // External daemon shutdown MUST NOT send daemon.restart_for_upgrade!
        assert!(!bridge.is_owned());
        assert!(!bridge.should_shutdown_on_exit());
        bridge.shutdown(Duration::from_secs(1)).await;
        tokio::time::sleep(Duration::from_millis(30)).await;
        assert!(!shutdown_rpc_seen.load(Ordering::SeqCst));

        server_task.abort();
        let _ = std::fs::remove_dir_all(&dir);
        });
    }

    #[cfg(unix)]
    #[test]
    fn reconnect_supervisor_fails_inflight_and_resubscribes_with_last_seen_seq() {
        run_async(async {
        use tokio::net::UnixListener;

        let dir = std::env::temp_dir().join(format!(
            "rpce-bridge-reconn-{}",
            &generate_launch_token()[..8]
        ));
        std::fs::create_dir_all(&dir).unwrap();
        let sock_path = dir.join("daemon.sock");
        let sock_str = sock_path.to_string_lossy().to_string();
        let listener = UnixListener::bind(&sock_path).unwrap();

        let (resub_seq_tx, resub_seq_rx) = oneshot::channel::<u64>();

        let server_task = tokio::spawn(async move {
            // Connection #1: hello, subscribe, push seq=25, then abruptly drop while "test.hang" is in flight.
            {
                let (mut stream, _) = listener.accept().await.unwrap();
                let (r, mut w) = stream.split();
                let mut reader = BufReader::new(r);
                let mut line = String::new();
                loop {
                    line.clear();
                    if reader.read_line(&mut line).await.unwrap() == 0 {
                        break;
                    }
                    let DaemonWireFrame::Request(req) =
                        serde_json::from_str(line.trim()).unwrap()
                    else {
                        continue;
                    };
                    match req.method.as_str() {
                        "daemon.hello" => {
                            let resp = DaemonWireFrame::Response(DaemonRPCResponse {
                                id: req.id,
                                ok: true,
                                result: Some(serde_json::json!({
                                    "protocolVersion": 2,
                                    "daemonBuildVersion": "0.1.0",
                                    "pid": 5001,
                                    "profile": "test",
                                    "platform": "macos",
                                    "activeRunCount": 0,
                                    "capabilities": ["daemon.hello", "events.subscribe"],
                                    "providers": [],
                                    "daemonInstanceId": "inst-reconn"
                                })),
                                error: None,
                            });
                            let mut out = serde_json::to_vec(&resp).unwrap();
                            out.push(b'\n');
                            w.write_all(&out).await.unwrap();
                        }
                        "events.subscribe" => {
                            let resp = DaemonWireFrame::Response(DaemonRPCResponse {
                                id: req.id,
                                ok: true,
                                result: Some(serde_json::json!({
                                    "subscribed": true,
                                    "currentSeq": 25,
                                    "replayedCount": 0,
                                    "snapshotRequired": false,
                                    "daemonInstanceId": "inst-reconn"
                                })),
                                error: None,
                            });
                            let mut out = serde_json::to_vec(&resp).unwrap();
                            out.push(b'\n');
                            w.write_all(&out).await.unwrap();

                            let ev = DaemonWireFrame::Event(DaemonEventFrame {
                                seq: 25,
                                topic: "agent.state".to_string(),
                                session_id: None,
                                workspace_id: None,
                                timestamp_iso8601: "2026-12-07T00:00:00Z".to_string(),
                                payload: serde_json::json!({ "ok": true }),
                            });
                            let mut ev_out = serde_json::to_vec(&ev).unwrap();
                            ev_out.push(b'\n');
                            w.write_all(&ev_out).await.unwrap();
                            w.flush().await.unwrap();
                        }
                        "test.hang" => {
                            // Drop connection abruptly while RPC is in flight!
                            break;
                        }
                        _ => {}
                    }
                }
            }

            // Connection #2: supervisor reconnects, re-authenticates, and sends events.subscribe(lastSeenSeq: 25).
            {
                let (mut stream, _) = listener.accept().await.unwrap();
                let (r, mut w) = stream.split();
                let mut reader = BufReader::new(r);
                let mut line = String::new();
                let mut seq_tx = Some(resub_seq_tx);
                loop {
                    line.clear();
                    if reader.read_line(&mut line).await.unwrap() == 0 {
                        break;
                    }
                    let DaemonWireFrame::Request(req) =
                        serde_json::from_str(line.trim()).unwrap()
                    else {
                        continue;
                    };
                    match req.method.as_str() {
                        "daemon.hello" => {
                            assert_eq!(
                                req.params.as_ref().and_then(|p| p.get("clientProtocolVersion")).and_then(|v| v.as_i64()),
                                Some(2)
                            );
                            let resp = DaemonWireFrame::Response(DaemonRPCResponse {
                                id: req.id,
                                ok: true,
                                result: Some(serde_json::json!({
                                    "protocolVersion": 2,
                                    "daemonBuildVersion": "0.1.0",
                                    "pid": 5001,
                                    "profile": "test",
                                    "platform": "macos",
                                    "activeRunCount": 0,
                                    "capabilities": ["daemon.hello", "events.subscribe"],
                                    "providers": [],
                                    "daemonInstanceId": "inst-reconn"
                                })),
                                error: None,
                            });
                            let mut out = serde_json::to_vec(&resp).unwrap();
                            out.push(b'\n');
                            w.write_all(&out).await.unwrap();
                        }
                        "events.subscribe" => {
                            let seen = req
                                .params
                                .as_ref()
                                .and_then(|p| p.get("lastSeenSeq"))
                                .and_then(|v| v.as_u64())
                                .unwrap_or(0);
                            if let Some(tx) = seq_tx.take() {
                                let _ = tx.send(seen);
                            }
                            let resp = DaemonWireFrame::Response(DaemonRPCResponse {
                                id: req.id,
                                ok: true,
                                result: Some(serde_json::json!({
                                    "subscribed": true,
                                    "currentSeq": 25,
                                    "replayedCount": 0,
                                    "snapshotRequired": false,
                                    "daemonInstanceId": "inst-reconn"
                                })),
                                error: None,
                            });
                            let mut out = serde_json::to_vec(&resp).unwrap();
                            out.push(b'\n');
                            w.write_all(&out).await.unwrap();
                        }
                        _ => {}
                    }
                }
            }
        });

        let bridge = DaemonBridge::new(
            DaemonLaunchConfig::External {
                endpoint: sock_str,
                token: "tok".to_string(),
                build_version: "0.1.0".to_string(),
            },
            Arc::new(NoopEventSink),
        );

        bridge.ensure_connected().await.unwrap();
        // Wait until seq 25 is observed.
        for _ in 0..40 {
            if bridge.last_seen_seq() == 25 {
                break;
            }
            tokio::time::sleep(Duration::from_millis(10)).await;
        }
        assert_eq!(bridge.last_seen_seq(), 25);

        // Fire an RPC that causes server #1 to drop the socket -> must receive connection_lost.
        let lost_resp = bridge.call("test.hang", None).await.unwrap();
        assert!(!lost_resp.ok);
        assert_eq!(
            lost_resp.error.as_ref().map(|e| e.code.as_str()),
            Some("connection_lost")
        );

        // Supervisor should automatically reconnect and send events.subscribe with lastSeenSeq == 25!
        let resub_seq = tokio::time::timeout(Duration::from_secs(3), resub_seq_rx)
            .await
            .unwrap()
            .unwrap();
        assert_eq!(resub_seq, 25);

        bridge.shutdown(Duration::from_secs(1)).await;
        server_task.abort();
        let _ = std::fs::remove_dir_all(&dir);
        });
    }

    #[cfg(unix)]
    #[test]
    fn owned_child_persistent_stderr_drain_never_deadlocks_or_epipes() {
        run_async(async {
        use std::os::unix::fs::PermissionsExt;

        let dir = std::env::temp_dir().join(format!(
            "rpce-stderr-drain-{}",
            &generate_launch_token()[..8]
        ));
        std::fs::create_dir_all(&dir).unwrap();
        let script = dir.join("fake-daemon.sh");
        let done_marker = dir.join("drained.ok");

        // Script reads stdin token, emits daemon.ready, then writes >200 KiB to stderr (far exceeding OS 64 KiB pipe buffer).
        // If the parent dropped child stderr after daemon.ready, the script would die with EPIPE or block forever!
        let script_body = format!(
            r#"#!/bin/sh
read _token
echo '{{"event":"daemon.ready","protocolVersion":2}}' >&2
i=0
while [ $i -lt 250 ]; do
  printf 'diag-line-%04d-%01024d\n' "$i" 0 >&2
  i=$((i + 1))
done
touch '{}'
sleep 5
"#,
            done_marker.display()
        );
        std::fs::write(&script, script_body).unwrap();
        let mut perms = std::fs::metadata(&script).unwrap().permissions();
        perms.set_mode(0o755);
        std::fs::set_permissions(&script, perms).unwrap();

        let token_file = dir.join("daemon.token");
        let mut handle = spawn_owned_daemon(
            &script,
            &dir.join("unused.sock").to_string_lossy(),
            &token_file,
            "0.1.0",
            "test-token",
        )
        .await
        .unwrap();

        // Wait for the child to finish writing >250 KiB to stderr without blocking or EPIPE.
        let mut finished = false;
        for _ in 0..100 {
            if done_marker.exists() {
                finished = true;
                break;
            }
            tokio::time::sleep(Duration::from_millis(20)).await;
        }
        assert!(
            finished,
            "Child blocked or crashed with EPIPE writing >250 KiB to stderr!"
        );

        let captured_len = handle.stderr_recent.lock().unwrap().len();
        assert!(captured_len > 0 && captured_len <= STDERR_RING_CAPACITY);

        let _ = handle.child.kill().await;
        let _ = handle.child.wait().await;
        handle.stderr_task.abort();
        let _ = std::fs::remove_dir_all(&dir);
        });
    }
}
