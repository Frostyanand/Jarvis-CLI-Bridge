param(
    [switch]$ForceBuild
)

$ErrorActionPreference = "Stop"
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$ModRoot = (Resolve-Path "$ScriptDir\..").Path
$BinDir = Join-Path $ModRoot "bin"
$LogsDir = Join-Path $ModRoot "logs"
$CfgDir = Join-Path $ModRoot "config"
foreach ($d in @($BinDir, $LogsDir, $CfgDir)) {
    if (-not (Test-Path $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
}

$CscExe = @(
    "C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe",
    "C:\Windows\Microsoft.NET\Framework\v4.0.30319\csc.exe"
) | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $CscExe) { throw ".NET Framework 4.x csc.exe not found." }

Write-Host "=== Setup: Jarvis Native CLI Bridge Module ===" -ForegroundColor Cyan

$DaemonSrc = Join-Path $ScriptDir "src\CliBridgeDaemon.cs"
$DaemonExe = Join-Path $BinDir "cli-bridge.exe"
if ($ForceBuild -or -not (Test-Path $DaemonExe) -or ((Get-Item $DaemonSrc).LastWriteTimeUtc -gt (Get-Item $DaemonExe).LastWriteTimeUtc)) {
    Write-Host "Compiling cli-bridge.exe..." -ForegroundColor Yellow
    & $CscExe /nologo /target:exe /optimize+ /out:"$DaemonExe" /r:System.Web.Extensions.dll "$DaemonSrc"
    if ($LASTEXITCODE -ne 0) { throw "Failed compiling CliBridgeDaemon.cs" }
}
Write-Host "  [OK] cli-bridge.exe ready." -ForegroundColor Green

$McpSrc = Join-Path $ScriptDir "src\CliBridgeMcp.cs"
$McpExe = Join-Path $BinDir "cli-bridge-mcp.exe"
if ($ForceBuild -or -not (Test-Path $McpExe) -or ((Get-Item $McpSrc).LastWriteTimeUtc -gt (Get-Item $McpExe).LastWriteTimeUtc)) {
    Write-Host "Compiling cli-bridge-mcp.exe..." -ForegroundColor Yellow
    & $CscExe /nologo /target:exe /optimize+ /out:"$McpExe" /r:System.Web.Extensions.dll "$McpSrc"
    if ($LASTEXITCODE -ne 0) { throw "Failed compiling CliBridgeMcp.cs" }
}
Write-Host "  [OK] cli-bridge-mcp.exe ready." -ForegroundColor Green

# Seed config/cli_bridge.json from example if absent
$CfgPath = Join-Path $CfgDir "cli_bridge.json"
$ExampleCfg = Join-Path $CfgDir "cli_bridge.example.json"
if (-not (Test-Path $CfgPath) -and (Test-Path $ExampleCfg)) {
    Copy-Item $ExampleCfg $CfgPath -Force
    Write-Host "  [OK] Initialized default config/cli_bridge.json" -ForegroundColor Green
}

Write-Host "`nCLI Bridge setup complete." -ForegroundColor Green
