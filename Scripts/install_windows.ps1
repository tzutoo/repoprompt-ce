#Requires -Version 5.1
[CmdletBinding()]
param(
    [string]$SourceDir = "",
    [switch]$AddToUserPath
)

$ErrorActionPreference = "Stop"

if ([string]::IsNullOrWhiteSpace($SourceDir)) {
    $SourceDir = $PSScriptRoot
}

$ExeSource = Join-Path $SourceDir "repoprompt-mcp.exe"
if (-not (Test-Path $ExeSource)) {
    throw "repoprompt-mcp.exe not found in $SourceDir. Pass -SourceDir <path>."
}

$InstallBin = Join-Path $env:LOCALAPPDATA "RepoPrompt CE\bin"
New-Item -ItemType Directory -Force -Path $InstallBin | Out-Null

Copy-Item $ExeSource (Join-Path $InstallBin "repoprompt-mcp.exe") -Force
Copy-Item $ExeSource (Join-Path $InstallBin "rpce-cli.exe") -Force
Get-ChildItem -Path $SourceDir -Filter "*.dll" -ErrorAction SilentlyContinue | ForEach-Object {
    Copy-Item $_.FullName (Join-Path $InstallBin $_.Name) -Force
}

Write-Host "Installed RepoPrompt CE CLI/daemon into $InstallBin"

if ($AddToUserPath) {
    $UserPath = [Environment]::GetEnvironmentVariable("Path", "User")
    $Parts = if ($UserPath) { $UserPath.Split(";") | Where-Object { $_ } } else { @() }
    if ($Parts -notcontains $InstallBin) {
        $NewPath = (($Parts + $InstallBin) -join ";")
        [Environment]::SetEnvironmentVariable("Path", $NewPath, "User")
        Write-Host "Added $InstallBin to user PATH (open a new shell to take effect)."
    }
}
