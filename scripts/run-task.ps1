param(
    [ValidateSet("claude", "codex", "agy", "")]
    [string]$Backend = "",
    [string]$Workspace = "",
    [string]$Prompt = "",
    [ValidateSet("workspace", "read_only", "elevated")]
    [string]$PermissionMode = "workspace",
    [string[]]$ExtraDirs = @(),
    [string]$Model = "",
    [string]$Effort = "",
    [string]$ResumeSessionId = "",
    [int]$TimeoutSec = 14400,
    [switch]$Detach
)

$ErrorActionPreference = "Stop"
[System.Net.WebRequest]::DefaultWebProxy = $null
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$ModRoot = (Resolve-Path "$ScriptDir\..").Path

& (Join-Path $ScriptDir "start.ps1") | Out-Null

$portFile = Join-Path $ModRoot "logs\cli_bridge.port"
$port = 11443
if (Test-Path $portFile) {
    $rawP = (Get-Content $portFile -Raw).Trim()
    if ($rawP -match '^\d+$') { $port = [int]$rawP }
}
$BaseUrl = "http://127.0.0.1:$port"

if (-not $Backend) {
    $beInfo = Invoke-RestMethod -Uri "$BaseUrl/api/backends" -TimeoutSec 3
    Write-Host "`nAvailable CLI Backends:" -ForegroundColor Cyan
    foreach ($k in @("claude", "codex", "agy")) {
        $b = $beInfo.backends.$k
        $st = if ($b.installed) { "READY ($($b.path))" } else { "NOT FOUND" }
        $col = if ($b.installed) { "Green" } else { "DarkYellow" }
        Write-Host ("  - {0,-6} : {1}" -f $k, $st) -ForegroundColor $col
    }
    $Backend = (Read-Host "`nSelect backend [claude / codex / agy]").Trim().ToLowerInvariant()
}

if (-not $Workspace) {
    $Workspace = (Read-Host "Target workspace directory [Enter = current directory]").Trim()
    if (-not $Workspace) { $Workspace = (Get-Location).Path }
}
$Workspace = $Workspace.Trim('"')
if (-not (Test-Path $Workspace)) { throw "Workspace path not found: $Workspace" }

if (-not $Prompt) {
    $Prompt = Read-Host "Task prompt"
}
if ([string]::IsNullOrWhiteSpace($Prompt)) { throw "Prompt cannot be empty." }

$body = @{
    backend         = $Backend
    prompt          = $Prompt
    workspace       = (Resolve-Path $Workspace).Path
    permission_mode = $PermissionMode
    timeout_sec     = $TimeoutSec
}
if ($ExtraDirs.Count -gt 0) { $body["extra_dirs"] = $ExtraDirs }
if ($Model) { $body["model"] = $Model }
if ($Effort) { $body["effort"] = $Effort }
if ($ResumeSessionId) { $body["session_id"] = $ResumeSessionId }

$sub = Invoke-RestMethod -Uri "$BaseUrl/v1/jobs" -Method Post -Body ($body | ConvertTo-Json -Depth 6) -ContentType "application/json; charset=utf-8" -TimeoutSec 10
if (-not $sub.ok) { throw "Failed submitting job: $($sub.error)" }

$jobId = $sub.job_id
Write-Host "`n[cli-bridge] Job started: $jobId | backend=$Backend | mode=$PermissionMode" -ForegroundColor Cyan
Write-Host "[cli-bridge] Workspace : $($sub.workspace)" -ForegroundColor DarkGray
Write-Host "[cli-bridge] Events log: $($sub.events_path)`n" -ForegroundColor DarkGray

if ($Detach) {
    Write-Output ($sub | ConvertTo-Json -Depth 5)
    exit 0
}

$cursor = 0
$inlineText = $false
try {
    while ($true) {
        $poll = Invoke-RestMethod -Uri "$BaseUrl/v1/jobs/${jobId}?after_seq=$cursor&limit=100&wait_sec=2" -TimeoutSec 15
        if ($poll.events) {
            foreach ($ev in $poll.events) {
                if ([int]$ev.seq -gt $cursor) { $cursor = [int]$ev.seq }
                $k = [string]$ev.kind
                if ($k -eq "text_delta") {
                    $txt = [string]$ev.data.text
                    if ($txt) {
                        Write-Host -NoNewline $txt
                        $inlineText = $true
                    }
                } elseif ($k -eq "tool_call" -or $k -eq "tool_result" -or $k -eq "subagent") {
                    if ($inlineText) { Write-Host ""; $inlineText = $false }
                    Write-Host "[$k] $($ev.summary)" -ForegroundColor DarkCyan
                } elseif ($k -eq "session" -or $k -eq "started") {
                    if ($inlineText) { Write-Host ""; $inlineText = $false }
                    Write-Host "[$k] $($ev.summary)" -ForegroundColor DarkGray
                } elseif ($k -eq "diagnostic") {
                    if ($inlineText) { Write-Host ""; $inlineText = $false }
                    Write-Host "[diag] $($ev.summary)" -ForegroundColor DarkYellow
                } elseif ($k -eq "error") {
                    if ($inlineText) { Write-Host ""; $inlineText = $false }
                    Write-Host "[error] $($ev.summary)" -ForegroundColor Red
                } elseif ($k -eq "completed") {
                    if ($inlineText) { Write-Host ""; $inlineText = $false }
                    Write-Host "`n[completed] $($ev.summary)" -ForegroundColor Green
                }
            }
        }
        if ($poll.status -in @("completed", "failed", "canceled", "timed_out")) {
            if ($inlineText) { Write-Host "" }
            Write-Host "`n--- Summary ---" -ForegroundColor Cyan
            Write-Host "Job ID     : $jobId"
            Write-Host "Status     : $($poll.status) (exit=$($poll.exit_code), elapsed=$($poll.elapsed_sec)s)"
            if ($poll.session_id) { Write-Host "Session ID : $($poll.session_id)" }
            if ($poll.error) { Write-Host "Error      : $($poll.error)" -ForegroundColor Red }
            if ($poll.result_text -and $cursor -le 3) {
                Write-Host "`n$($poll.result_text)"
            }
            if ($poll.status -ne "completed") { exit 1 }
            exit 0
        }
    }
} finally {
    # Leaving Ctrl+C non-destructive by default; print job handle so caller can check or cancel explicitly.
}
