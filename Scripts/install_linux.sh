#!/usr/bin/env bash
set -euo pipefail

# User-space installer for RepoPrompt CE CLI & local daemon on Linux.

BINARY_SOURCE=""
INSTALL_SYSTEMD=0
INSTALL_PREFIX="${XDG_DATA_HOME:-$HOME/.local/share}/repoprompt-ce"
BIN_LINK_DIR="$HOME/.local/bin"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --binary) BINARY_SOURCE="$2"; shift 2 ;;
    --systemd) INSTALL_SYSTEMD=1; shift ;;
    --prefix) INSTALL_PREFIX="$2"; shift 2 ;;
    --bin-dir) BIN_LINK_DIR="$2"; shift 2 ;;
    *) echo "Unknown option: $1" >&2; exit 2 ;;
  esac
done

if [[ -z "$BINARY_SOURCE" ]]; then
  SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  if [[ -x "$SCRIPT_DIR/bin/repoprompt-mcp" ]]; then
    BINARY_SOURCE="$SCRIPT_DIR/bin/repoprompt-mcp"
  elif [[ -x "$SCRIPT_DIR/../.build/release/repoprompt-mcp" ]]; then
    BINARY_SOURCE="$SCRIPT_DIR/../.build/release/repoprompt-mcp"
  else
    echo "error: pass --binary <path-to-repoprompt-mcp>" >&2
    exit 2
  fi
fi

mkdir -p "$INSTALL_PREFIX/bin" "$BIN_LINK_DIR"
install -m 0755 "$BINARY_SOURCE" "$INSTALL_PREFIX/bin/repoprompt-mcp"
ln -sf "$INSTALL_PREFIX/bin/repoprompt-mcp" "$BIN_LINK_DIR/rpce-cli"
ln -sf "$INSTALL_PREFIX/bin/repoprompt-mcp" "$BIN_LINK_DIR/repoprompt-mcp"

echo "Installed repoprompt-mcp -> $INSTALL_PREFIX/bin/repoprompt-mcp"
echo "Linked CLI -> $BIN_LINK_DIR/rpce-cli"

if [[ "$INSTALL_SYSTEMD" -eq 1 ]]; then
  UNIT_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
  mkdir -p "$UNIT_DIR"
  cat > "$UNIT_DIR/repoprompt-ce-daemon.service" <<EOF
[Unit]
Description=RepoPrompt CE Local Daemon
After=default.target

[Service]
Type=simple
ExecStart=$INSTALL_PREFIX/bin/repoprompt-mcp daemon --foreground
Restart=on-failure
RestartSec=2

[Install]
WantedBy=default.target
EOF
  echo "Wrote systemd user unit: $UNIT_DIR/repoprompt-ce-daemon.service"
  echo "Enable with: systemctl --user daemon-reload && systemctl --user enable --now repoprompt-ce-daemon.service"
fi
