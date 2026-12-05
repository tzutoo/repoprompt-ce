use rand::RngCore;
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::io::{BufRead, BufReader, Write};
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::atomic::{AtomicU64, Ordering};

pub const PROTOCOL_VERSION: i64 = 1;
pub const MIN_COMPATIBLE_PROTOCOL_VERSION: i64 = 1;

static NEXT_REQUEST_ID: AtomicU64 = AtomicU64::new(1);

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct DaemonRPCRequest {
    pub id: String,
    pub method: String,
    pub token: String,
    #[serde(skip_serializing_if = "Option::is_none")]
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
    pub result: Option<Value>,
    pub error: Option<DaemonRPCError>,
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

pub struct ManagedDaemon {
    pub endpoint: String,
    pub token: String,
    pub build_version: String,
    child: Option<Child>,
}

impl ManagedDaemon {
    pub fn connect_external(endpoint: String, token: String, build_version: String) -> Self {
        Self {
            endpoint,
            token,
            build_version,
            child: None,
        }
    }

    /// Spawns `repoprompt-mcp daemon --foreground --ipc-token-stdin --print-ready-json`,
    /// delivering the 256-bit bearer token over stdin (never argv) and waiting for the
    /// `daemon.ready` announcement on stderr.
    pub fn spawn(
        binary: &Path,
        endpoint: &str,
        token_file: &Path,
        build_version: &str,
    ) -> Result<Self, String> {
        let token = generate_launch_token();
        let mut cmd = Command::new(binary);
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
        .stderr(Stdio::piped());

        let mut child = cmd
            .spawn()
            .map_err(|e| format!("Failed to spawn repoprompt-mcp daemon: {e}"))?;

        if let Some(mut stdin) = child.stdin.take() {
            stdin
                .write_all(format!("{token}\n").as_bytes())
                .map_err(|e| format!("Failed to write launch token to daemon stdin: {e}"))?;
            stdin
                .flush()
                .map_err(|e| format!("Failed to flush launch token: {e}"))?;
        }

        let stderr = child
            .stderr
            .take()
            .ok_or_else(|| "Daemon stderr unavailable".to_string())?;
        let mut reader = BufReader::new(stderr);
        let mut line = String::new();
        loop {
            line.clear();
            let read = reader
                .read_line(&mut line)
                .map_err(|e| format!("Failed reading daemon readiness: {e}"))?;
            if read == 0 {
                let status = child.wait().ok();
                return Err(format!("Daemon exited before ready: {status:?}"));
            }
            let trimmed = line.trim();
            if trimmed.starts_with('{') && trimmed.contains("\"daemon.ready\"") {
                break;
            }
        }

        Ok(Self {
            endpoint: endpoint.to_string(),
            token,
            build_version: build_version.to_string(),
            child: Some(child),
        })
    }

    pub fn call(&self, method: &str, params: Option<Value>) -> Result<DaemonRPCResponse, String> {
        let id = format!("req-{}", NEXT_REQUEST_ID.fetch_add(1, Ordering::Relaxed));
        let req = DaemonRPCRequest {
            id,
            method: method.to_string(),
            token: self.token.clone(),
            params,
        };
        send_rpc(&self.endpoint, &req)
    }

    pub fn shutdown(&mut self) {
        let _ = self.call(
            "daemon.restart_for_upgrade",
            Some(serde_json::json!({ "force": true })),
        );
        if let Some(mut child) = self.child.take() {
            let _ = child.wait();
        }
    }
}

impl Drop for ManagedDaemon {
    fn drop(&mut self) {
        self.shutdown();
    }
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

#[cfg(unix)]
pub fn send_rpc(endpoint: &str, request: &DaemonRPCRequest) -> Result<DaemonRPCResponse, String> {
    use std::os::unix::net::UnixStream;
    let mut stream = UnixStream::connect(endpoint)
        .map_err(|e| format!("Failed connecting to daemon socket {endpoint}: {e}"))?;
    let mut wire = serde_json::to_vec(request).map_err(|e| e.to_string())?;
    wire.push(b'\n');
    stream
        .write_all(&wire)
        .map_err(|e| format!("Failed writing daemon RPC: {e}"))?;
    stream
        .flush()
        .map_err(|e| format!("Failed flushing daemon RPC: {e}"))?;

    let mut reader = BufReader::new(stream);
    let mut line = String::new();
    reader
        .read_line(&mut line)
        .map_err(|e| format!("Failed reading daemon response: {e}"))?;
    serde_json::from_str(line.trim()).map_err(|e| format!("Malformed daemon JSON response: {e}"))
}

#[cfg(windows)]
pub fn send_rpc(endpoint: &str, request: &DaemonRPCRequest) -> Result<DaemonRPCResponse, String> {
    use std::fs::OpenOptions;
    let mut pipe = OpenOptions::new()
        .read(true)
        .write(true)
        .open(endpoint)
        .map_err(|e| format!("Failed opening daemon named pipe {endpoint}: {e}"))?;
    let mut wire = serde_json::to_vec(request).map_err(|e| e.to_string())?;
    wire.push(b'\n');
    pipe.write_all(&wire)
        .map_err(|e| format!("Failed writing daemon RPC: {e}"))?;
    pipe.flush()
        .map_err(|e| format!("Failed flushing daemon RPC: {e}"))?;

    let mut reader = BufReader::new(pipe);
    let mut line = String::new();
    reader
        .read_line(&mut line)
        .map_err(|e| format!("Failed reading daemon response: {e}"))?;
    serde_json::from_str(line.trim()).map_err(|e| format!("Malformed daemon JSON response: {e}"))
}

#[cfg(test)]
mod tests {
    use super::*;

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
        };

        assert_eq!(
            evaluate_upgrade_decision(&make(1, "1.0.0", 2), "1.0.0"),
            UpgradeDecision::CompatibleReuse
        );
        assert_eq!(
            evaluate_upgrade_decision(&make(1, "0.9.0", 0), "1.0.0"),
            UpgradeDecision::RestartForUpgrade
        );
        assert_eq!(
            evaluate_upgrade_decision(&make(1, "0.9.0", 3), "1.0.0"),
            UpgradeDecision::DeferUpgradeActiveRuns(3)
        );
        assert_eq!(
            evaluate_upgrade_decision(&make(99, "1.0.0", 0), "1.0.0"),
            UpgradeDecision::IncompatibleProtocol {
                client_version: 1,
                daemon_version: 99
            }
        );
    }

    #[cfg(unix)]
    #[test]
    fn unix_socket_ndjson_roundtrip() {
        use std::os::unix::net::UnixListener;
        use std::thread;

        let dir = std::env::temp_dir().join(format!("rpce-tauri-ipc-{}", generate_launch_token()[..8].to_string()));
        std::fs::create_dir_all(&dir).unwrap();
        let sock_path = dir.join("test.sock");
        let sock_str = sock_path.to_string_lossy().to_string();

        let listener = UnixListener::bind(&sock_path).unwrap();
        let handle = thread::spawn(move || {
            let (mut stream, _) = listener.accept().unwrap();
            let mut reader = BufReader::new(stream.try_clone().unwrap());
            let mut line = String::new();
            reader.read_line(&mut line).unwrap();
            let req: DaemonRPCRequest = serde_json::from_str(line.trim()).unwrap();
            let resp = DaemonRPCResponse {
                id: req.id,
                ok: true,
                result: Some(serde_json::json!({ "echo": req.method })),
                error: None,
            };
            let mut out = serde_json::to_vec(&resp).unwrap();
            out.push(b'\n');
            stream.write_all(&out).unwrap();
        });

        let req = DaemonRPCRequest {
            id: "test-1".to_string(),
            method: "daemon.ping".to_string(),
            token: "abc".to_string(),
            params: None,
        };
        let resp = send_rpc(&sock_str, &req).unwrap();
        assert!(resp.ok);
        assert_eq!(resp.id, "test-1");
        assert_eq!(resp.result.unwrap()["echo"], "daemon.ping");

        handle.join().unwrap();
        let _ = std::fs::remove_dir_all(&dir);
    }
}
