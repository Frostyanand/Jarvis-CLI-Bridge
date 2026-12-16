$ErrorActionPreference = "Stop"
[System.Net.WebRequest]::DefaultWebProxy = $null
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$ModRoot = (Resolve-Path "$ScriptDir\..").Path

$daemonExe = Join-Path $ModRoot "bin\cli-bridge.exe"
$mcpExe = Join-Path $ModRoot "bin\cli-bridge-mcp.exe"
Write-Host "  Daemon Binary   : $(if (Test-Path $daemonExe) {'OK'} else {'MISSING'})" -ForegroundColor $(if (Test-Path $daemonExe) {'Green'} else {'Red'})
Write-Host "  MCP Binary      : $(if (Test-Path $mcpExe) {'OK'} else {'MISSING'})" -ForegroundColor $(if (Test-Path $mcpExe) {'Green'} else {'Red'})

$portFile = Join-Path $ModRoot "logs\cli_bridge.port"
$candPorts = @()
if (Test-Path $portFile) {
    $rawP = (Get-Content $portFile -Raw).Trim()
    if ($rawP -match '^\d+$') { $candPorts += [int]$rawP }
}
$candPorts += @(11443..11449 | Where-Object { $_ -notin $candPorts })

$runningUrl = ""
foreach ($p in $candPorts) {
    try {
        $h = Invoke-RestMethod -Uri "http://127.0.0.1:$p/health" -TimeoutSec 2 -ErrorAction Stop
        if ($h -and $h.ok -and $h.service -eq "cli-bridge") {
            $runningUrl = "http://127.0.0.1:$p"
            Write-Host "  Daemon Status   : RUNNING on $runningUrl (active_jobs=$($h.active_jobs), total_jobs=$($h.total_jobs))" -ForegroundColor Green
            foreach ($k in @("claude", "codex", "agy")) {
                $b = $h.backends.$k
                $col = if ($b.installed) { "Green" } else { "DarkYellow" }
                $txt = if ($b.installed) { "READY ($($b.path))" } else { "NOT FOUND ON PATH" }
                Write-Host ("    CLI [{0,-6}]  : {1}" -f $k, $txt) -ForegroundColor $col
            }
            break
        }
    } catch {}
}

if (-not $runningUrl) {
    Write-Host "  Daemon Status   : STOPPED (on-demand via START.bat or MCP_SERVER.bat)" -ForegroundColor DarkYellow
    foreach ($bin in @("claude", "codex", "agy")) {
        $cmd = Get-Command $bin -ErrorAction SilentlyContinue
        $col = if ($cmd) { "Green" } else { "DarkYellow" }
        $txt = if ($cmd) { "READY ($($cmd.Source))" } else { "NOT FOUND ON PATH" }
        Write-Host ("    CLI [{0,-6}]  : {1}" -f $bin, $txt) -ForegroundColor $col
    }
}
