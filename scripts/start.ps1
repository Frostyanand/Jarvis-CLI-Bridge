param(
    [int]$Port = 11443
)

$ErrorActionPreference = "Stop"
[System.Net.WebRequest]::DefaultWebProxy = $null
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$ModRoot = (Resolve-Path "$ScriptDir\..").Path
$BinDir = Join-Path $ModRoot "bin"
$LogsDir = Join-Path $ModRoot "logs"
if (-not (Test-Path $LogsDir)) { New-Item -ItemType Directory -Path $LogsDir -Force | Out-Null }

# Auto-compile if binary missing or source updated
$CscExe = "C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
$DaemonSrc = Join-Path $ScriptDir "src\CliBridgeDaemon.cs"
$DaemonExe = Join-Path $BinDir "cli-bridge.exe"
if ((Test-Path $CscExe) -and (-not (Test-Path $DaemonExe) -or ((Get-Item $DaemonSrc).LastWriteTimeUtc -gt (Get-Item $DaemonExe).LastWriteTimeUtc))) {
    & $CscExe /nologo /target:exe /optimize+ /out:"$DaemonExe" /r:System.Web.Extensions.dll "$DaemonSrc"
    if ($LASTEXITCODE -ne 0) { throw "Failed compiling cli-bridge.exe" }
}
$McpSrc = Join-Path $ScriptDir "src\CliBridgeMcp.cs"
$McpExe = Join-Path $BinDir "cli-bridge-mcp.exe"
if ((Test-Path $CscExe) -and (-not (Test-Path $McpExe) -or ((Get-Item $McpSrc).LastWriteTimeUtc -gt (Get-Item $McpExe).LastWriteTimeUtc))) {
    & $CscExe /nologo /target:exe /optimize+ /out:"$McpExe" /r:System.Web.Extensions.dll "$McpSrc"
}

$scanPorts = @($Port) + @(11443..11449 | Where-Object { $_ -ne $Port })
$alive = $false
foreach ($cand in $scanPorts) {
    try {
        $h = Invoke-RestMethod -Uri "http://127.0.0.1:$cand/health" -TimeoutSec 1 -ErrorAction Stop
        if ($h -and $h.ok -and $h.service -eq "cli-bridge") {
            $Port = $cand
            $alive = $true
            break
        }
    } catch {}
}

$PortFile = Join-Path $LogsDir "cli_bridge.port"
$PidFile = Join-Path $LogsDir "cli_bridge.pid"
if (-not $alive) {
    foreach ($cand in $scanPorts) {
        $inUse = Get-NetTCPConnection -LocalPort $cand -State Listen -ErrorAction SilentlyContinue
        if (-not $inUse) { $Port = $cand; break }
    }
    $p = Start-Process -FilePath $DaemonExe `
        -ArgumentList "--mod-root", "`"$ModRoot`"", "--port", "$Port" `
        -WorkingDirectory $ModRoot -WindowStyle Hidden -PassThru
    $p.Id | Set-Content -Path $PidFile -Force
    "$Port" | Set-Content -Path $PortFile -Force
    for ($i = 0; $i -lt 30; $i++) {
        try {
            $h = Invoke-RestMethod -Uri "http://127.0.0.1:$Port/health" -TimeoutSec 1 -ErrorAction Stop
            if ($h -and $h.ok -and $h.service -eq "cli-bridge") { $alive = $true; break }
        } catch {}
        Start-Sleep -Milliseconds 200
    }
    if (-not $alive) { throw "cli-bridge daemon failed to listen on http://127.0.0.1:$Port" }
}
"$Port" | Set-Content -Path $PortFile -Force
Write-Host "[cli-bridge] Ready on http://127.0.0.1:$Port" -ForegroundColor Green
