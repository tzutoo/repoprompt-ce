#!/usr/bin/env python3
"""Cross-OS end-to-end smoke test for `repoprompt-mcp daemon`.

Launches `repoprompt-mcp daemon --foreground --ipc-token-stdin --print-ready-json`,
delivers a 256-bit launch bearer token over stdin (never argv), verifies unauthorized
rejection, `daemon.hello`, `workspace.open` / `workspace.read_file` / `prompt.set` /
`prompt.get`, and clean `daemon.restart_for_upgrade` shutdown.
"""

from __future__ import annotations

import argparse
import json
import os
import secrets
import socket
import subprocess
import sys
import tempfile
from pathlib import Path


def send_rpc_posix(sock_path: str, payload: dict) -> dict:
    wire = (json.dumps(payload, separators=(",", ":")) + "\n").encode("utf-8")
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as sock:
        sock.settimeout(5.0)
        sock.connect(sock_path)
        sock.sendall(wire)
        buf = b""
        while b"\n" not in buf:
            chunk = sock.recv(65536)
            if not chunk:
                break
            buf += chunk
    line = buf.split(b"\n", 1)[0].decode("utf-8")
    return json.loads(line)


def send_rpc_windows(pipe_name: str, payload: dict) -> dict:
    wire = (json.dumps(payload, separators=(",", ":")) + "\n").encode("utf-8")
    with open(pipe_name, "r+b", buffering=0) as pipe:
        pipe.write(wire)
        buf = b""
        while b"\n" not in buf:
            chunk = pipe.read(4096)
            if not chunk:
                break
            buf += chunk
    line = buf.split(b"\n", 1)[0].decode("utf-8")
    return json.loads(line)


def send_rpc(endpoint: str, payload: dict) -> dict:
    if sys.platform == "win32":
        return send_rpc_windows(endpoint, payload)
    return send_rpc_posix(endpoint, payload)


def run_smoke(binary: Path) -> int:
    token = secrets.token_hex(32)
    with tempfile.TemporaryDirectory(prefix="rpce-smoke-", dir="/tmp" if sys.platform != "win32" else None) as tmp:
        tmp_path = Path(tmp)
        workspace = tmp_path / "workspace"
        workspace.mkdir(parents=True, exist_ok=True)
        sample_file = workspace / "README.txt"
        sample_file.write_text("cross-platform daemon smoke ok", encoding="utf-8")

        if sys.platform == "win32":
            endpoint = rf"\\.\pipe\repoprompt-ce-smoke-{secrets.token_hex(6)}"
        else:
            endpoint = str(tmp_path / "daemon.sock")
        token_file = str(tmp_path / "daemon.token")

        proc = subprocess.Popen(
            [
                str(binary),
                "daemon",
                "--foreground",
                "--ipc-token-stdin",
                "--endpoint",
                endpoint,
                "--token-file",
                token_file,
                "--build-version",
                "smoke-1.0.0",
                "--print-ready-json",
            ],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
        )
        try:
            assert proc.stdin is not None and proc.stderr is not None
            proc.stdin.write(token + "\n")
            proc.stdin.flush()
            proc.stdin.close()

            ready_line = ""
            while True:
                line = proc.stderr.readline()
                if not line:
                    rc = proc.wait(timeout=5)
                    raise RuntimeError(f"Daemon exited before ready (rc={rc})")
                line = line.strip()
                if line.startswith("{") and '"daemon.ready"' in line:
                    ready_line = line
                    break
            ready = json.loads(ready_line)
            assert ready["event"] == "daemon.ready", ready
            assert ready["buildVersion"] == "smoke-1.0.0", ready

            # 1. Unauthorized call must be rejected.
            unauth = send_rpc(endpoint, {"id": "1", "method": "daemon.hello", "token": "wrong"})
            assert unauth["ok"] is False and unauth["error"]["code"] == "unauthorized", unauth

            # 2. Authorized daemon.hello succeeds.
            hello = send_rpc(endpoint, {"id": "2", "method": "daemon.hello", "token": token})
            assert hello["ok"] is True, hello
            assert hello["result"]["daemonBuildVersion"] == "smoke-1.0.0", hello
            assert hello["result"]["activeRunCount"] == 0, hello

            # 3. Workspace open + read_file + prompt round-trip.
            opened = send_rpc(
                endpoint,
                {"id": "3", "method": "workspace.open", "token": token, "params": {"path": str(workspace)}},
            )
            assert opened["ok"] is True, opened

            read_resp = send_rpc(
                endpoint,
                {"id": "4", "method": "workspace.read_file", "token": token, "params": {"path": str(sample_file)}},
            )
            assert read_resp["ok"] is True, read_resp
            assert read_resp["result"]["content"] == "cross-platform daemon smoke ok", read_resp

            prompt_set = send_rpc(
                endpoint,
                {"id": "5", "method": "prompt.set", "token": token, "params": {"text": "Smoke prompt"}},
            )
            assert prompt_set["ok"] is True, prompt_set

            prompt_get = send_rpc(endpoint, {"id": "6", "method": "prompt.get", "token": token})
            assert prompt_get["ok"] is True and prompt_get["result"]["text"] == "Smoke prompt", prompt_get

            # 4. Graceful upgrade restart exits cleanly with exit code 0.
            restart = send_rpc(
                endpoint,
                {"id": "7", "method": "daemon.restart_for_upgrade", "token": token, "params": {"force": False}},
            )
            assert restart["ok"] is True and restart["result"]["accepted"] is True, restart
            exit_code = proc.wait(timeout=10)
            assert exit_code == 0, f"Expected exit code 0, got {exit_code}"
            assert not Path(token_file).exists(), "Token file should be cleaned up on shutdown"
            print(f"OK: daemon smoke passed ({hello['result']['platform']} endpoint={endpoint})")
            return 0
        finally:
            if proc.poll() is None:
                proc.terminate()
                try:
                    proc.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    proc.kill()


def main() -> int:
    parser = argparse.ArgumentParser(description="Run cross-OS RepoPrompt CE daemon smoke test")
    parser.add_argument(
        "--binary",
        type=Path,
        default=Path(".build/debug/repoprompt-mcp.exe" if sys.platform == "win32" else ".build/debug/repoprompt-mcp"),
        help="Path to repoprompt-mcp binary",
    )
    args = parser.parse_args()
    if not args.binary.exists():
        print(f"error: binary not found at {args.binary}", file=sys.stderr)
        return 2
    return run_smoke(args.binary)


if __name__ == "__main__":
    raise SystemExit(main())
