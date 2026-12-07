# Interview demo: walks through the whole project, one step at a time.
#
#   powershell -ExecutionPolicy Bypass -File .\demo.ps1            # pause before each step
#   powershell -ExecutionPolicy Bypass -File .\demo.ps1 -NoPause   # run everything straight through
#   powershell -ExecutionPolicy Bypass -File .\demo.ps1 -Step 5    # start from step 5
#   powershell -ExecutionPolicy Bypass -File .\demo.ps1 -Skip 0,3  # leave out steps 0 and 3
#
# Uses the project's own .venv, so nothing needs to be activated first.

param(
    [switch]$NoPause,
    [int]$Step = 0,
    [string]$Skip = '',
    [string]$Original = "$env:USERPROFILE\Desktop\PyTest_QA_updates\Test_QA_expanded"
)

$ErrorActionPreference = 'Continue'
$skipList = @($Skip -split '[,\s]+' | Where-Object { $_ -match '^\d+$' } | ForEach-Object { [int]$_ })
$root = $PSScriptRoot
$py = Join-Path $root '.venv\Scripts\python.exe'
if (-not (Test-Path $py)) {
    Write-Host "No .venv found. Create it first:  py -3.11 -m venv .venv ; .venv\Scripts\python.exe -m pip install -r requirements-dev.txt" -ForegroundColor Red
    exit 1
}
Set-Location $root

function Show-Step([int]$n, [string]$title, [string]$say) {
    if ($n -lt $Step -or $skipList -contains $n) { return $false }
    Write-Host ''
    Write-Host ('=' * 78) -ForegroundColor DarkGray
    Write-Host "  STEP $n - $title" -ForegroundColor Cyan
    if ($say) { Write-Host "  $say" -ForegroundColor DarkCyan }
    Write-Host ('=' * 78) -ForegroundColor DarkGray
    if (-not $NoPause) { [void](Read-Host '  Press Enter to run') }
    return $true
}

function Run([string]$label) {
    Write-Host "> $label" -ForegroundColor Yellow
}

# ---------------------------------------------------------------- 0: the bug in the provided code
if (Show-Step 0 'Bugs: in the code I received, and one I found later' 'Original: wrong command -> no reply; the client returns None. Later: "localhost" cost 2 s per request.') {
    if (Test-Path (Join-Path $Original 'Ammeters\client.py')) {
        $before = @'
import threading, time
from Ammeters.Greenlee_Ammeter import GreenleeAmmeter
from Ammeters.client import request_current_from_ammeter
threading.Thread(target=GreenleeAmmeter(5011).start_server, daemon=True).start()
time.sleep(1)
print("--- command as written in the original main.py (no -get_measurement):")
request_current_from_ammeter(5011, b"MEASURE_GREENLEE")
print("--- documented command:")
value = request_current_from_ammeter(5011, b"MEASURE_GREENLEE -get_measurement")
print(f"    the function returned: {value!r}   <- nothing a test can assert on")
'@
        Run 'ORIGINAL code, from the Desktop copy'
        Push-Location $Original
        $before | & $py - 2>&1 | ForEach-Object { "$_" } | Where-Object { $_ -notmatch '^Connected by|^Greenlee Ammeter|is running on port|^Voltage|^Current' }
        Pop-Location
    } else {
        Write-Host "  Original copy not found at $Original - skipping the 'before' part." -ForegroundColor DarkYellow
    }

    $host_demo = @'
import threading, time
from Ammeters.Greenlee_Ammeter import GreenleeAmmeter
from Ammeters.client import request_current_from_ammeter
emu = GreenleeAmmeter(5012)
threading.Thread(target=emu.start_server, daemon=True).start()
emu.wait_until_ready()
for host in ("localhost", "127.0.0.1"):
    t = time.perf_counter()
    request_current_from_ammeter(5012, emu.get_current_command, host=host)
    print(f"    host={host:<10} {time.perf_counter() - t:.3f} s per request")
emu.stop()
'@
    Write-Host ''
    Run 'FIXED client: "localhost" vs "127.0.0.1" (fix #21 - Windows tries IPv6 first)'
    $host_demo | & $py - 2>&1 | ForEach-Object { "$_" } | Where-Object { $_ -match 'host=' }
}

# ---------------------------------------------------------------- 1: main.py works
if (Show-Step 1 'main.py after the fixes' 'One reading from each of the three emulators, ~17 ms per request.') {
    Run 'python main.py'
    & $py main.py
}

# ---------------------------------------------------------------- 2: the full suite
if (Show-Step 2 'Full test of all three devices' 'Sampling in parallel, statistics, ranking, PASS/FAIL per device.') {
    Run 'python run_tests.py run'
    & $py run_tests.py run 2>$null
    Write-Host "  exit code: $LASTEXITCODE" -ForegroundColor DarkGray
}

# ---------------------------------------------------------------- 3: the report
if (Show-Step 3 'HTML report with charts' 'Self-contained HTML + SVG: opens in any browser, no libraries.') {
    $report = Get-ChildItem (Join-Path $root 'results\reports\*suite*.html') -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime | Select-Object -Last 1
    if ($report) { Run "open $($report.Name)"; Invoke-Item $report.FullName }
    else { Write-Host '  No report yet - run step 2 first.' -ForegroundColor DarkYellow }
}

# ---------------------------------------------------------------- 4: plans from config
if (Show-Step 4 'Test plans defined in config.yaml' 'Named scenarios: devices, sampling, faults and limits in a few lines of YAML.') {
    Run 'python run_tests.py plans'
    & $py run_tests.py plans 2>$null
}

# ---------------------------------------------------------------- 5: stress plan
if (Show-Step 5 'Stress plan: 200 samples at 40 Hz with injected faults' 'Failures are recorded, the run completes; the plan allows up to 15 %.') {
    Run 'python run_tests.py run --plan stress'
    & $py run_tests.py run --plan stress 2>$null
    Write-Host "  exit code: $LASTEXITCODE" -ForegroundColor DarkGray
}

# ---------------------------------------------------------------- 6: a FAIL with reasons
if (Show-Step 6 'A failing run, and why it failed' 'Faults injected under the default limit (0 % failures allowed) -> FAIL, each reason printed, exit code 1.') {
    Run 'python run_tests.py run -a entes -n 60 -f 20 --simulate-errors'
    & $py run_tests.py run -a entes -n 60 -f 20 --simulate-errors 2>$null
    Write-Host "  exit code: $LASTEXITCODE  (1 = a run failed its acceptance criteria)" -ForegroundColor DarkGray
}

# ---------------------------------------------------------------- 7: archive
if (Show-Step 7 'Result archive: list, show, compare' 'Every run is a JSON file with a unique id and full metadata.') {
    Run 'python run_tests.py list -l 6'
    & $py run_tests.py list -l 6 2>$null
    $ids = & $py run_tests.py list -a circutor -l 2 2>$null | Select-Object -Skip 2 | ForEach-Object { ($_ -split '\s+')[0] } | Where-Object { $_ }
    if ($ids) {
        Write-Host ''
        Run "python run_tests.py show $($ids[0])"
        & $py run_tests.py show $ids[0] 2>$null
        if ($ids.Count -ge 2) {
            Write-Host ''
            Run "python run_tests.py compare $($ids -join ' ')"
            & $py run_tests.py compare @ids 2>$null
        }
    }
}

# ---------------------------------------------------------------- 8: error handling
if (Show-Step 8 'Error handling: clear message, exit code 2' 'Unknown device, contradictory sampling.') {
    Run 'python run_tests.py run -a fluke'
    & $py run_tests.py run -a fluke 2>&1 | ForEach-Object { "$_" } | Select-String 'ERROR'
    Write-Host "  exit code: $LASTEXITCODE" -ForegroundColor DarkGray
    Run 'python run_tests.py run -n 10 -d 1 -f 50'
    & $py run_tests.py run -n 10 -d 1 -f 50 2>&1 | ForEach-Object { "$_" } | Select-String 'ERROR'
    Write-Host "  exit code: $LASTEXITCODE" -ForegroundColor DarkGray
}

# ---------------------------------------------------------------- 9: regression tests for the bugs found
if (Show-Step 9 'Regression tests for the bugs found along the way' 'Drift false alarm, coarse Windows timer, real macOS CI timings.') {
    Run 'pytest -v -k "spike or coarse or macos or late_last"'
    & $py -m pytest -v -p no:cacheprovider -k "spike or coarse or macos or late_last"
}

# ---------------------------------------------------------------- 10: the whole suite
if (Show-Step 10 'The whole test suite' '111 tests, about 10 seconds. The same suite runs in CI on Ubuntu, Windows and macOS.') {
    Run 'pytest'
    & $py -m pytest -q -p no:cacheprovider
}

Write-Host ''
Write-Host 'Done. CI runs: https://github.com/qanida32-prog/dani_auto_4g/actions' -ForegroundColor Green
