$ErrorActionPreference = "SilentlyContinue"
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$ModRoot = (Resolve-Path "$ScriptDir\..").Path
$LogsDir = Join-Path $ModRoot "logs"
$stopped = $false

$pidFile = Join-Path $LogsDir "cli_bridge.pid"
if (Test-Path $pidFile) {
    $raw = (Get-Content $pidFile -Raw).Trim()
    Remove-Item $pidFile -Force -ErrorAction SilentlyContinue
    if ($raw -match '^\d+$') {
        $p = Get-Process -Id ([int]$raw) -ErrorAction SilentlyContinue
        if ($p -and $p.ProcessName -ieq "cli-bridge") {
            Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
            $stopped = $true
        }
    }
}

# Also any daemon started from this folder that has no PID file (START.bat reuses a running one; the MCP server can start one).
# It cannot be found by port: it listens through Windows' HTTP.sys, so the port belongs to PID 4.
$DaemonExe = Join-Path $ModRoot "bin\cli-bridge.exe"
foreach ($p in (Get-Process -Name "cli-bridge" -ErrorAction SilentlyContinue)) {
    if ($p.Path -ieq $DaemonExe) {
        Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
        $stopped = $true
    }
}
Remove-Item (Join-Path $LogsDir "cli_bridge.port") -Force -ErrorAction SilentlyContinue
Write-Host "[cli-bridge] Stopped (was_running=$stopped)." -ForegroundColor Green
exit 0
