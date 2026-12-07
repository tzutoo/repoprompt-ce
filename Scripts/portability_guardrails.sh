#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

errors=0

fail() {
  echo "portability_guardrails: FAIL: $1" >&2
  errors=$((errors + 1))
}

# 1. RepoPromptC must not link Apple-only icucore (UAX #9 BiDi table is self-contained).
if grep -n -E 'linkedLibrary\("icucore"\)' Package.swift >/dev/null 2>&1; then
  fail "Package.swift must not link Apple-only icucore (use self-contained unicode_bidi_class.c)"
fi
if grep -n -E '#include[[:space:]]+<unicode/' Sources/RepoPromptC/src/Utils/unicode_bidi_class.c >/dev/null 2>&1; then
  fail "unicode_bidi_class.c must not include ICU headers"
fi

# 2. Hardened Phase 0/1 cross-platform leaf targets must remain free of unguarded Apple-only imports.
hardened_targets=(
  "Sources/RepoPromptAIContracts"
  "Sources/RepoPromptAgentProviderContracts"
  "Sources/RepoPromptProviderQuota"
  "Sources/RepoPromptWorkspaceCore"
  "Sources/RepoPromptRegexCore"
  "Sources/RepoPromptCodeMapCore"
  "Sources/RepoPromptFoundation"
  "Sources/RepoPromptInstrumentation"
  "Sources/RepoPromptPiRuntime"
  "Packages/RepoPromptAgentProviders/Sources"
)

for dir in "${hardened_targets[@]}"; do
  if [[ ! -d "$dir" ]]; then
    continue
  fi
  if matches="$(grep -R -n -E '^[[:space:]]*import[[:space:]]+(AppKit|Cocoa|SwiftUI|Security|CoreServices|CoreGraphics|ImageIO|UniformTypeIdentifiers|Combine|Darwin|OSLog)([[:space:]]|$)' "$dir" --include='*.swift' || true)"; then
    if [[ -n "$matches" ]]; then
      fail "Forbidden Apple-only import in cross-platform leaf target $dir:
$matches"
    fi
  fi
  if matches="$(grep -R -n 'CFAbsoluteTimeGetCurrent' "$dir" --include='*.swift' || true)"; then
    if [[ -n "$matches" ]]; then
      fail "CFAbsoluteTimeGetCurrent is forbidden in $dir (use ContinuousClock):
$matches"
    fi
  fi
done

# 3. RepoPromptPlatform must never import Apple UI frameworks or UserDefaults.standard outside #if os(macOS).
if matches="$(grep -R -n -E '^[[:space:]]*import[[:space:]]+(AppKit|Cocoa|SwiftUI|Carbon|IOKit|WebKit)([[:space:]]|$)' Sources/RepoPromptPlatform --include='*.swift' || true)"; then
  if [[ -n "$matches" ]]; then
    fail "RepoPromptPlatform must remain UI-framework-free:
$matches"
  fi
fi

# 4. Enforce zero unguarded CoreFoundation/CryptoKit imports in RepoPromptCodeMapCore & RepoPromptProviderQuota.
python3 - <<'PY' || errors=$((errors + 1))
from pathlib import Path
import sys

checked_dirs = [
    Path("Sources/RepoPromptCodeMapCore"),
    Path("Sources/RepoPromptProviderQuota"),
    Path("Packages/RepoPromptAgentProviders/Sources"),
]
violations = []
for root in checked_dirs:
    for path in sorted(root.rglob("*.swift")):
        lines = path.read_text(encoding="utf-8").splitlines()
        in_guard = 0
        for idx, raw in enumerate(lines, start=1):
            stripped = raw.strip()
            if stripped.startswith("#if ") and ("canImport(" in stripped or "os(" in stripped):
                in_guard += 1
            elif stripped.startswith("#endif") and in_guard > 0:
                in_guard -= 1
            elif in_guard == 0 and stripped in {"import CoreFoundation", "import CryptoKit"}:
                violations.append(f"{path}:{idx}: unguarded '{stripped}'")
if violations:
    print("portability_guardrails: FAIL: unguarded Apple framework imports:\n" + "\n".join(violations), file=sys.stderr)
    sys.exit(1)
PY

if [[ "$errors" -ne 0 ]]; then
  exit 1
fi

echo "portability_guardrails: ok"
