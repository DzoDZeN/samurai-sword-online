param(
    [string]$Godot = $env:GODOT_BIN,
    [int]$TimeoutSeconds = 300
)
# Runs GameCore unit tests in headless Godot.
# Exit code: 0 = all checks passed, non-zero = failures / timeout / missing Godot.

if (-not $Godot) {
    $Godot = "D:\tools\godot-4.8-stable\Godot_v4.8-stable_win64_console.exe"
}
if (-not (Test-Path -LiteralPath $Godot)) {
    Write-Host "[run_unit_tests] Godot binary not found: $Godot"
    Write-Host "Set GODOT_BIN or pass -Godot <path>."
    exit 2
}

$root = Split-Path -Parent $PSScriptRoot
$outFile = [System.IO.Path]::GetTempFileName()
$errFile = [System.IO.Path]::GetTempFileName()
try {
    $proc = Start-Process -FilePath $Godot `
        -ArgumentList "--headless", "--path", "`"$root`"", "--script", "res://tests/unit/run_unit_tests.gd" `
        -RedirectStandardOutput $outFile -RedirectStandardError $errFile `
        -PassThru -NoNewWindow
    $finished = $proc.WaitForExit($TimeoutSeconds * 1000)
    if (-not $finished) {
        try { $proc.Kill() } catch {}
        Get-Content -LiteralPath $outFile -Encoding UTF8
        Get-Content -LiteralPath $errFile -Encoding UTF8
        Write-Host "[run_unit_tests] TIMEOUT after $TimeoutSeconds s"
        exit 3
    }
    $proc.WaitForExit()
    Get-Content -LiteralPath $outFile -Encoding UTF8
    $errText = Get-Content -LiteralPath $errFile -Encoding UTF8
    if ($errText) {
        Write-Host "--- stderr ---"
        $errText
    }
    if ($proc.ExitCode -ne 0 -and -not ($errText -match "SCRIPT ERROR|Parse Error")) {
        # keep the real exit code
    }
    if ($errText -match "SCRIPT ERROR|Parse Error") {
        exit 1
    }
    exit $proc.ExitCode
}
finally {
    Remove-Item -LiteralPath $outFile, $errFile -ErrorAction SilentlyContinue
}
