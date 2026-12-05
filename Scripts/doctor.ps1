#Requires -Version 5.1
[CmdletBinding()]
param(
    [switch]$Quiet
)

$ErrorActionPreference = "Stop"
$RootDir = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path

function Write-Info([string]$Message) {
    if (-not $Quiet) { Write-Host $Message }
}

function Require-Tool([string]$Name, [string]$Hint) {
    $cmd = Get-Command $Name -ErrorAction SilentlyContinue
    if (-not $cmd) {
        throw "Missing required tool: $Name. $Hint"
    }
    Write-Info "  [ok] $Name -> $($cmd.Source)"
}

Write-Info "==> Checking required Windows toolchain prerequisites"
Require-Tool "swift" "Install Swift 6.2+ for Windows (winget install Swift.Toolchain)."
Require-Tool "git" "Install Git for Windows."
$pythonCmd = Get-Command "python" -ErrorAction SilentlyContinue
if (-not $pythonCmd) { $pythonCmd = Get-Command "py" -ErrorAction SilentlyContinue }
if (-not $pythonCmd) {
    throw "Missing required tool: python/py. Install Python 3.10+."
}
Write-Info "  [ok] python -> $($pythonCmd.Source)"

Write-Info "`n==> Swift toolchain version"
$swiftVersion = (& swift --version) | Out-String
Write-Info $swiftVersion.Trim()
if ($swiftVersion -notmatch "Swift version ([0-9]+)\.([0-9]+)") {
    throw "Unable to parse Swift version from: $swiftVersion"
}
$major = [int]$Matches[1]
$minor = [int]$Matches[2]
if ($major -lt 6 -or ($major -eq 6 -and $minor -lt 2)) {
    throw "Swift 6.2 or newer is required on Windows. Found $major.$minor."
}

Write-Info "`n==> Windows SDK / MSVC environment"
if ($env:SDKROOT) {
    Write-Info "  [ok] SDKROOT=$env:SDKROOT"
} else {
    Write-Info "  [warn] SDKROOT is not set; ensure Swift for Windows developer environment is initialized."
}

$debugExe = Join-Path $RootDir ".build\debug\repoprompt-mcp.exe"
$releaseExe = Join-Path $RootDir ".build\release\repoprompt-mcp.exe"
Write-Info "`n==> Built CLI/daemon binaries"
if (Test-Path $debugExe) { Write-Info "  [ok] Debug binary: $debugExe" } else { Write-Info "  [info] Debug binary not built yet" }
if (Test-Path $releaseExe) { Write-Info "  [ok] Release binary: $releaseExe" } else { Write-Info "  [info] Release binary not built yet" }

Write-Info "`nOK: Windows doctor checks passed."
