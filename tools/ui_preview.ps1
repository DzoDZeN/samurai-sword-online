param(
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$Rest
)
# Wrapper around tools/ui_preview.py (UI mock preview mode).
# Usage:
#   .\tools\ui_preview.ps1 --screen menu
#   .\tools\ui_preview.ps1 --screen pending --pending battle_cry
#   .\tools\ui_preview.ps1 --screen result --shot "$env:TEMP\result.png"
#   .\tools\ui_preview.ps1 --screen table --headless

$python = if ($env:PYTHON) { $env:PYTHON } else { "python" }
$script = Join-Path $PSScriptRoot "ui_preview.py"
& $python $script @Rest
exit $LASTEXITCODE
