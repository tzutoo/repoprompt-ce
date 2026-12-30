#Requires -Version 5.1
[CmdletBinding()]
param(
    [ValidateSet("debug", "release")]
    [string]$Configuration = "release",
    [string]$OutputDir = ""
)

$ErrorActionPreference = "Stop"
$RootDir = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
if ([string]::IsNullOrWhiteSpace($OutputDir)) {
    $OutputDir = Join-Path $RootDir "dist"
}

$Arch = if ([Environment]::Is64BitOperatingSystem) {
    if ($env:PROCESSOR_ARCHITECTURE -eq "ARM64") { "arm64" } else { "x64" }
} else {
    "x86"
}

Push-Location $RootDir
try {
    if ([string]::IsNullOrWhiteSpace($env:REPOPROMPT_IROH_LOCAL_ARTIFACT)) {
        $env:REPOPROMPT_IROH_LOCAL_ARTIFACT = (& bash (Join-Path $RootDir "Scripts/iroh_stub_path.sh")).Trim()
    }
    Write-Host "==> Building repoprompt-mcp.exe ($Configuration, arch=$Arch)"
    & swift build -c $Configuration --product repoprompt-mcp
    if ($LASTEXITCODE -ne 0) { throw "swift build failed with exit code $LASTEXITCODE" }

    $BinPath = (& swift build --show-bin-path -c $Configuration).Trim()
    $ExePath = Join-Path $BinPath "repoprompt-mcp.exe"
    if (-not (Test-Path $ExePath)) {
        throw "Expected built binary at $ExePath"
    }

    $PkgName = "repoprompt-ce-cli-windows-$Arch"
    $StageDir = Join-Path ([IO.Path]::GetTempPath()) ("rpce-stage-" + [Guid]::NewGuid().ToString("N"))
    $PkgRoot = Join-Path $StageDir $PkgName
    New-Item -ItemType Directory -Force -Path $PkgRoot | Out-Null

    Copy-Item $ExePath (Join-Path $PkgRoot "repoprompt-mcp.exe") -Force
    Copy-Item $ExePath (Join-Path $PkgRoot "rpce-cli.exe") -Force

    # Bundle adjacent runtime DLLs produced by SwiftPM or present in Swift runtime bin.
    Get-ChildItem -Path $BinPath -Filter "*.dll" -ErrorAction SilentlyContinue | ForEach-Object {
        Copy-Item $_.FullName (Join-Path $PkgRoot $_.Name) -Force
    }
    if ($env:SDKROOT) {
        $SwiftRuntimeBin = Join-Path (Split-Path (Split-Path $env:SDKROOT -Parent) -Parent) "Runtimes"
        if (Test-Path $SwiftRuntimeBin) {
            Get-ChildItem -Path $SwiftRuntimeBin -Recurse -Filter "*.dll" -ErrorAction SilentlyContinue |
                Where-Object { $_.DirectoryName -like "*usr\bin*" } |
                ForEach-Object {
                    $dest = Join-Path $PkgRoot $_.Name
                    if (-not (Test-Path $dest)) { Copy-Item $_.FullName $dest -Force }
                }
        }
    }

    foreach ($doc in @("LICENSE", "NOTICE")) {
        $docPath = Join-Path $RootDir $doc
        if (Test-Path $docPath) { Copy-Item $docPath (Join-Path $PkgRoot $doc) -Force }
    }

    New-Item -ItemType Directory -Force -Path $OutputDir | Out-Null
    $ArchivePath = Join-Path $OutputDir "$PkgName.zip"
    if (Test-Path $ArchivePath) { Remove-Item $ArchivePath -Force }
    Compress-Archive -Path $PkgRoot -DestinationPath $ArchivePath

    $Hash = (Get-FileHash -Path $ArchivePath -Algorithm SHA256).Hash.ToLowerInvariant()
    "$Hash  $PkgName.zip" | Set-Content -Path "$ArchivePath.sha256" -Encoding ASCII

    Remove-Item $StageDir -Recurse -Force -ErrorAction SilentlyContinue
    Write-Host "==> Packaged Windows Tier 1 CLI/daemon: $ArchivePath"
} finally {
    Pop-Location
}
