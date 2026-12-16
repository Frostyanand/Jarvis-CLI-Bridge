# Jarvis CLI Bridge (`Jarvis-CLI-Bridge`)

Standalone, policy-compliant async escalation bridge that lets any headless agent, orchestrator, or terminal user delegate complex, long-horizon tasks (20–40+ minutes or multi-hour runs) to official first-party CLIs — **Claude Code (`claude`)**, **OpenAI Codex (`codex`)**, and **Google Antigravity (`agy`)** — with **real-time streaming** and **zero token scraping or OAuth spoofing**.

## Why CLI Bridge?
- **No MCP Timeouts on Long Tasks**: Synchronous `tools/call` requests time out after ~60–300s. `cli-bridge` returns a `job_id` immediately (`< 1s`) and runs the CLI in an async worker, streaming normalized NDJSON events (`text_delta`, `tool_call`, `tool_result`, `thinking`, `diagnostic`, `completed`, `error`) to disk (`events.jsonl`), HTTP SSE (`/v1/jobs/<id>/events`), and cursor-based MCP polling (`check_cli_task`).
- **Clean Auth Separation**: Strips custom router/proxy overrides (`ANTHROPIC_BASE_URL`, `ANTHROPIC_AUTH_TOKEN`, `CLAUDE_CONFIG_DIR`, `OPENAI_BASE_URL`) from the child environment so each official CLI uses your native OS login session cleanly.
- **Zero-Coupling Architecture**: Works completely standalone or as an `on_demand` microservice under `Jarvis-Automation-Fabric` (`modules/cli-bridge/`), with automatic `managed-worker` JarvisCore lease keepalives so Core never idle-evicts an active long job.
- **Safe Prompt & Process Handling**: Passes prompts over UTF-8 (no-BOM) `stdin` (never shell-interpolated args), tracks `git_head_before`, enforces `JARVIS_NATIVE_CLI_DEPTH` recursion protection, and kills the full child process tree on cancellation.

## Permission Tiers (`permission_mode`)
- `workspace` (**Default**): Autonomous work confined to the target workspace (`claude` `acceptEdits`, `codex` `--sandbox workspace-write -a never`, `agy` `--mode auto --sandbox`). Master/caller handles moving staged deliverables out afterward.
- `read_only`: Non-destructive inspection (`claude` `dontAsk` read-only tools, `codex` `--sandbox read-only -a never`, `agy` `--mode default --sandbox`).
- `elevated`: Explicit opt-in for cross-directory moves or unrestricted host operations (`claude` `bypassPermissions` + `--add-dir`, `codex` `--sandbox danger-full-access -a never`, `agy` `--dangerously-skip-permissions`).

## Prerequisites
Install and sign into any of the official CLIs you want to use:
- **Claude Code**: `claude` (sign in interactively via `/login`)
- **OpenAI Codex**: `npm install -g @openai/codex` then `codex login`
- **Google Antigravity**: `irm https://antigravity.google/cli/install.ps1 | iex` then `agy`

## Quick Start
```powershell
.\SETUP.bat      # Compiles bin\cli-bridge.exe & bin\cli-bridge-mcp.exe using built-in .NET 4.x csc.exe
.\START.bat      # Starts background HTTP/SSE supervisor on http://127.0.0.1:11443
.\RUN_TASK.bat   # Interactive or CLI task runner with live terminal streaming
.\CHECK.bat      # Checks daemon status and detected claude / codex / agy binaries
.\STOP.bat       # Stops the daemon
```

## MCP Tools (`MCP_SERVER.bat`)
- `cli_backends_status` — Inspect detected `claude`, `codex`, `agy` binaries & active job counts
- `submit_cli_task` — Start async task (`backend`, `prompt`, `workspace`, `permission_mode`, optional `model`, `effort`, `session_id`, `timeout_sec`) -> returns `job_id` immediately
- `check_cli_task` — Cursor-based (`after_seq`, optional `wait_sec=0..25` long-poll) status, elapsed runtime, `session_id`, usage, and incremental streamed events
- `resume_cli_task` — Continue an existing session captured by `job_id`
- `cancel_cli_task` — Terminate a running job and its child process tree cleanly
- `list_cli_tasks` — List active and historical CLI jobs
