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

foreach ($port in 11443..11449) {
    $conns = Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue
    foreach ($c in $conns) {
        $p = Get-Process -Id $c.OwningProcess -ErrorAction SilentlyContinue
        if ($p -and $p.ProcessName -ieq "cli-bridge") {
            Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
            $stopped = $true
        }
    }
}
Remove-Item (Join-Path $LogsDir "cli_bridge.port") -Force -ErrorAction SilentlyContinue
Write-Host "[cli-bridge] Stopped (was_running=$stopped)." -ForegroundColor Green
exit 0
