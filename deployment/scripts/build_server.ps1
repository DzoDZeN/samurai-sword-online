param(
    [string]$Godot = $env:GODOT_BIN,
    [string]$Preset = "Linux Dedicated Server"
)
# Builds the Linux dedicated server export into export\server\ using a Windows
# (or any local) Godot 4.8 console binary and the "Linux Dedicated Server" preset.
#
# Usage:
#   .\deployment\scripts\build_server.ps1
#   .\deployment\scripts\build_server.ps1 -Godot "D:\tools\godot-4.8-stable\Godot_v4.8-stable_win64_console.exe"
#
# Artifacts: export\server\SamuraiSwordServer.x86_64 + SamuraiSwordServer.pck
# Linux export templates must be installed for Godot 4.8.

if (-not $Godot) {
    $Godot = "D:\tools\godot-4.8-stable\Godot_v4.8-stable_win64_console.exe"
}
if (-not (Test-Path -LiteralPath $Godot)) {
    Write-Host "[build] Godot binary not found: $Godot"
    Write-Host "Set GODOT_BIN or pass -Godot <path>."
    exit 2
}

$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$outDir = Join-Path $root "export\server"
$outBin = Join-Path $outDir "SamuraiSwordServer.x86_64"
$outPck = Join-Path $outDir "SamuraiSwordServer.pck"
New-Item -ItemType Directory -Force -Path $outDir | Out-Null

& $Godot --headless --path "$root" --import *> $null
# --import can return a non-zero exit code without real errors; do not fail here.

& $Godot --headless --path "$root" --export-release "$Preset" "$outBin"
$code = $LASTEXITCODE
if ($code -ne 0) {
    Write-Host "[build] Export failed with exit code $code"
    exit $code
}
if (-not (Test-Path -LiteralPath $outBin) -or -not (Test-Path -LiteralPath $outPck)) {
    Write-Host "[build] Export failed: artifacts are missing in $outDir"
    exit 1
}
Write-Host "[build] Server export ready:"
Get-Item -LiteralPath $outBin, $outPck | Select-Object Name, Length | Format-Table -AutoSize
