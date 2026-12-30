#!/usr/bin/env bash
# Creates a local stub for the macOS-only IrohTransportFFI XCFramework binary
# target declared unconditionally by the repoprompt-remote package, and prints
# its absolute path. Linux/Windows SwiftPM otherwise tries to download the
# XCFramework during resolution (crashing libcurl on Linux); the Iroh
# transport is never built on those platforms. Usage:
#   export REPOPROMPT_IROH_LOCAL_ARTIFACT="$(bash Scripts/iroh_stub_path.sh)"
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
stub="$root/.build/iroh-stub/IrohTransportFFI.xcframework"
mkdir -p "$stub/macos-arm64"
: > "$stub/macos-arm64/libIrohTransportFFI.a"
cat > "$stub/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>AvailableLibraries</key>
  <array>
    <dict>
      <key>LibraryIdentifier</key>
      <string>macos-arm64</string>
      <key>LibraryPath</key>
      <string>libIrohTransportFFI.a</string>
      <key>SupportedArchitectures</key>
      <array><string>arm64</string></array>
      <key>SupportedPlatform</key>
      <string>macos</string>
    </dict>
  </array>
  <key>CFBundlePackageType</key>
  <string>XFWK</string>
  <key>XCFrameworkFormatVersion</key>
  <string>1.0</string>
</dict>
</plist>
PLIST
# SwiftPM requires binary-target paths to be relative to the consuming
# package root (.build/checkouts/repoprompt-remote), hence ../../ from there
# back to the workspace .build directory.
printf '%s\n' "../../iroh-stub/IrohTransportFFI.xcframework"
