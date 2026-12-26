#!/usr/bin/env bash
set -euo pipefail

# Build and package the Tier 1 Linux CLI & local daemon (`repoprompt-mcp`).
# Uses --static-swift-stdlib by default for portable glibc 2.34+/2.38+ distribution.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

CONFIGURATION="release"
STATIC_STDLIB=1
OUTPUT_DIR="$ROOT_DIR/dist"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --debug) CONFIGURATION="debug"; shift ;;
    --release) CONFIGURATION="release"; shift ;;
    --dynamic-stdlib) STATIC_STDLIB=0; shift ;;
    --output-dir) OUTPUT_DIR="$2"; shift 2 ;;
    *) echo "Unknown option: $1" >&2; exit 2 ;;
  esac
done

ARCH="$(uname -m)"
case "$ARCH" in
  x86_64|amd64) ARCH="x86_64" ;;
  aarch64|arm64) ARCH="arm64" ;;
esac

BUILD_FLAGS=(-c "$CONFIGURATION" --product repoprompt-mcp)
if [[ "$STATIC_STDLIB" -eq 1 ]]; then
  BUILD_FLAGS+=(--static-swift-stdlib)
fi

if [[ -z "${REPOPROMPT_IROH_LOCAL_ARTIFACT:-}" ]]; then
  export REPOPROMPT_IROH_LOCAL_ARTIFACT="$(bash "$ROOT_DIR/Scripts/iroh_stub_path.sh")"
fi

echo "==> Building repoprompt-mcp ($CONFIGURATION, arch=$ARCH, static_stdlib=$STATIC_STDLIB)"
swift build "${BUILD_FLAGS[@]}"

BIN_DIR="$(swift build --show-bin-path -c "$CONFIGURATION")"
BINARY_PATH="$BIN_DIR/repoprompt-mcp"
if [[ ! -x "$BINARY_PATH" ]]; then
  echo "error: expected built binary at $BINARY_PATH" >&2
  exit 1
fi

STAGE_DIR="$(mktemp -d)"
trap 'rm -rf "$STAGE_DIR"' EXIT

PKG_NAME="repoprompt-ce-cli-linux-${ARCH}"
PKG_ROOT="$STAGE_DIR/$PKG_NAME"
mkdir -p "$PKG_ROOT/bin"
cp "$BINARY_PATH" "$PKG_ROOT/bin/repoprompt-mcp"
chmod 0755 "$PKG_ROOT/bin/repoprompt-mcp"
ln -s repoprompt-mcp "$PKG_ROOT/bin/rpce-cli"

if [[ -f "$ROOT_DIR/LICENSE" ]]; then
  cp "$ROOT_DIR/LICENSE" "$PKG_ROOT/LICENSE"
fi
if [[ -f "$ROOT_DIR/NOTICE" ]]; then
  cp "$ROOT_DIR/NOTICE" "$PKG_ROOT/NOTICE"
fi

mkdir -p "$OUTPUT_DIR"
ARCHIVE_PATH="$OUTPUT_DIR/${PKG_NAME}.tar.gz"
tar -C "$STAGE_DIR" -czf "$ARCHIVE_PATH" "$PKG_NAME"

if command -v sha256sum >/dev/null 2>&1; then
  (cd "$OUTPUT_DIR" && sha256sum "$(basename "$ARCHIVE_PATH")" > "${ARCHIVE_PATH}.sha256")
else
  (cd "$OUTPUT_DIR" && shasum -a 256 "$(basename "$ARCHIVE_PATH")" > "${ARCHIVE_PATH}.sha256")
fi

echo "==> Packaged Linux Tier 1 CLI/daemon: $ARCHIVE_PATH"
