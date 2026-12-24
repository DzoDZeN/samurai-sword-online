param(
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$Rest
)
# Wrapper around tools/run_all_tests.py.
# Usage: .\tools\run_all_tests.ps1
#        .\tools\run_all_tests.ps1 --only=unit,ui
#        .\tools\run_all_tests.ps1 --skip=network,integration
# Exit code: 0 when all selected steps pass.

$python = if ($env:PYTHON) { $env:PYTHON } else { "python" }
$script = Join-Path $PSScriptRoot "run_all_tests.py"
& $python $script @Rest
exit $LASTEXITCODE
