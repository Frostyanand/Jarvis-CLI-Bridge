using System;
using System.Collections;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Net;
using System.Text;
using System.Threading;
using System.Web.Script.Serialization;

namespace CliBridgeMcp
{
    internal static class JsonUtil
    {
        private static JavaScriptSerializer CreateSer()
        {
            var js = new JavaScriptSerializer();
            js.MaxJsonLength = 64 * 1024 * 1024;
            return js;
        }

        public static Dictionary<string, object> ParseDict(string json)
        {
            try
            {
                if (string.IsNullOrWhiteSpace(json)) return null;
                return CreateSer().DeserializeObject(json) as Dictionary<string, object>;
            }
            catch { return null; }
        }

        public static string Serialize(object obj) { return CreateSer().Serialize(obj); }

        public static string Str(Dictionary<string, object> d, string k, string defVal = "")
        {
            if (d == null || !d.ContainsKey(k) || d[k] == null) return defVal;
            return Convert.ToString(d[k]);
        }

        public static int Int(Dictionary<string, object> d, string k, int defVal = 0)
        {
            if (d == null || !d.ContainsKey(k) || d[k] == null) return defVal;
            try { return Convert.ToInt32(d[k]); } catch { return defVal; }
        }

        public static bool Bool(Dictionary<string, object> d, string k, bool defVal = false)
        {
            if (d == null || !d.ContainsKey(k) || d[k] == null) return defVal;
            try
            {
                if (d[k] is bool) return (bool)d[k];
                return string.Equals(Convert.ToString(d[k]), "true", StringComparison.OrdinalIgnoreCase);
            }
            catch { return defVal; }
        }

        public static Dictionary<string, object> Dict(Dictionary<string, object> d, string k)
        {
            if (d == null || !d.ContainsKey(k) || d[k] == null) return null;
            return d[k] as Dictionary<string, object>;
        }
    }

    internal static class Program
    {
        private static string _modRoot = "";
        private static string _daemonUrlOverride = "";
        private static readonly object _writeLock = new object();

        static int Main(string[] args)
        {
            ServicePointManager.Expect100Continue = false;
            string exeDir = Path.GetDirectoryName(typeof(Program).Assembly.Location) ?? Environment.CurrentDirectory;
            _modRoot = Path.GetFullPath(Path.Combine(exeDir, ".."));

            for (int i = 0; i < args.Length; i++)
            {
                if (args[i] == "--mod-root" && i + 1 < args.Length) _modRoot = Path.GetFullPath(args[++i]);
                else if (args[i] == "--url" && i + 1 < args.Length) _daemonUrlOverride = args[++i].TrimEnd('/');
            }

            Console.InputEncoding = new UTF8Encoding(false);
            Console.OutputEncoding = new UTF8Encoding(false);

            string line;
            while ((line = Console.ReadLine()) != null)
            {
                if (string.IsNullOrWhiteSpace(line)) continue;
                HandleRpcLine(line);
            }
            return 0;
        }

        private static void WriteRpc(object payload)
        {
            string json = JsonUtil.Serialize(payload);
            lock (_writeLock)
            {
                Console.Out.WriteLine(json);
                Console.Out.Flush();
            }
        }

        private static void WriteRpcResult(object id, object result)
        {
            WriteRpc(new Dictionary<string, object> { { "jsonrpc", "2.0" }, { "id", id }, { "result", result } });
        }

        private static void WriteRpcError(object id, int code, string msg)
        {
            WriteRpc(new Dictionary<string, object>
            {
                { "jsonrpc", "2.0" },
                { "id", id },
                { "error", new Dictionary<string, object> { { "code", code }, { "message", msg } } }
            });
        }

        private static void HandleRpcLine(string line)
        {
            var req = JsonUtil.ParseDict(line);
            if (req == null) return;
            object id = req.ContainsKey("id") ? req["id"] : null;
            string method = JsonUtil.Str(req, "method", "");
            var parms = JsonUtil.Dict(req, "params") ?? new Dictionary<string, object>();

            if (method == "notifications/initialized" || method == "initialized") return;
            if (id == null) return;

            try
            {
                if (method == "initialize")
                {
                    string pv = JsonUtil.Str(parms, "protocolVersion", "2024-11-05");
                    WriteRpcResult(id, new Dictionary<string, object>
                    {
                        { "protocolVersion", pv },
                        { "capabilities", new Dictionary<string, object> { { "tools", new Dictionary<string, object>() } } },
                        { "serverInfo", new Dictionary<string, object> { { "name", "jarvis-cli-bridge-mcp" }, { "version", "1.0.0" } } }
                    });
                    return;
                }
                if (method == "ping")
                {
                    WriteRpcResult(id, new Dictionary<string, object>());
                    return;
                }
                if (method == "tools/list")
                {
                    WriteRpcResult(id, new Dictionary<string, object> { { "tools", BuildToolList() } });
                    return;
                }
                if (method == "tools/call")
                {
                    string toolName = JsonUtil.Str(parms, "name", "").Trim();
                    var args = JsonUtil.Dict(parms, "arguments") ?? new Dictionary<string, object>();
                    WriteRpcResult(id, ExecuteToolCall(toolName, args));
                    return;
                }
                WriteRpcError(id, -32601, "Method not found: " + method);
            }
            catch (Exception ex)
            {
                WriteRpcError(id, -32000, ex.Message);
            }
        }

        private static string HttpRequest(string url, string method, string jsonBody, int timeoutMs, out int status)
        {
            status = 0;
            try
            {
                var req = (HttpWebRequest)WebRequest.Create(url);
                req.Method = method;
                req.Timeout = timeoutMs;
                req.ReadWriteTimeout = timeoutMs;
                req.Proxy = null;
                req.Accept = "application/json";
                if (jsonBody != null)
                {
                    byte[] b = Encoding.UTF8.GetBytes(jsonBody);
                    req.ContentType = "application/json; charset=utf-8";
                    req.ContentLength = b.Length;
                    using (var s = req.GetRequestStream()) s.Write(b, 0, b.Length);
                }
                using (var resp = (HttpWebResponse)req.GetResponse())
                using (var sr = new StreamReader(resp.GetResponseStream(), Encoding.UTF8))
                {
                    status = (int)resp.StatusCode;
                    return sr.ReadToEnd();
                }
            }
            catch (WebException wex)
            {
                if (wex.Response is HttpWebResponse)
                {
                    using (var r = (HttpWebResponse)wex.Response)
                    using (var sr = new StreamReader(r.GetResponseStream(), Encoding.UTF8))
                    {
                        status = (int)r.StatusCode;
                        return sr.ReadToEnd();
                    }
                }
                return wex.Message;
            }
            catch (Exception ex)
            {
                return ex.Message;
            }
        }

        private static string DiscoverRunningDaemon()
        {
            if (!string.IsNullOrEmpty(_daemonUrlOverride))
            {
                if (IsHealthyBridge(_daemonUrlOverride)) return _daemonUrlOverride;
                return "";
            }
            var candidates = new List<string>();
            string portFile = Path.Combine(_modRoot, "logs", "cli_bridge.port");
            if (File.Exists(portFile))
            {
                string raw = (File.ReadAllText(portFile, Encoding.UTF8) ?? "").Trim();
                int p;
                if (int.TryParse(raw, out p) && p > 0) candidates.Add("http://127.0.0.1:" + p);
            }
            for (int p = 11443; p <= 11449; p++)
            {
                string u = "http://127.0.0.1:" + p;
                if (!candidates.Contains(u)) candidates.Add(u);
            }
            foreach (string u in candidates)
            {
                if (IsHealthyBridge(u)) return u;
            }
            return "";
        }

        private static bool IsHealthyBridge(string baseUrl)
        {
            int st;
            string body = HttpRequest(baseUrl + "/health", "GET", null, 1200, out st);
            if (st != 200) return false;
            var d = JsonUtil.ParseDict(body);
            return d != null && JsonUtil.Bool(d, "ok") && JsonUtil.Str(d, "service") == "cli-bridge";
        }

        private static string EnsureDaemonUrl()
        {
            string url = DiscoverRunningDaemon();
            if (!string.IsNullOrEmpty(url)) return url;

            // Try JarvisCore on-demand service wake first if present
            int cst;
            string cbody = HttpRequest("http://127.0.0.1:11440/v1/services/cli-bridge/ensure", "POST", "{}", 15000, out cst);
            if (cst == 200)
            {
                var cd = JsonUtil.ParseDict(cbody);
                string ep = cd != null ? JsonUtil.Str(cd, "endpoint_url") : "";
                if (!string.IsNullOrEmpty(ep) && IsHealthyBridge(ep.TrimEnd('/'))) return ep.TrimEnd('/');
            }

            // Fallback: spawn bin/cli-bridge.exe directly
            string exePath = Path.Combine(_modRoot, "bin", "cli-bridge.exe");
            if (File.Exists(exePath))
            {
                var psi = new ProcessStartInfo(exePath, "--mod-root \"" + _modRoot + "\"")
                {
                    WorkingDirectory = _modRoot,
                    UseShellExecute = false,
                    CreateNoWindow = true
                };
                Process.Start(psi);
                for (int i = 0; i < 30; i++)
                {
                    Thread.Sleep(200);
                    url = DiscoverRunningDaemon();
                    if (!string.IsNullOrEmpty(url)) return url;
                }
            }
            return "";
        }

        private static Dictionary<string, object> ToolResult(string text, bool isError = false)
        {
            return new Dictionary<string, object>
            {
                { "isError", isError },
                { "content", new object[] { new Dictionary<string, object> { { "type", "text" }, { "text", text } } } }
            };
        }

        private static Dictionary<string, object> ExecuteToolCall(string toolName, Dictionary<string, object> args)
        {
            string url = EnsureDaemonUrl();
            if (string.IsNullOrEmpty(url))
            {
                return ToolResult("cli-bridge daemon could not start or respond. Run modules\\cli-bridge\\SETUP.bat first.", true);
            }

            int st;
            if (toolName == "cli_backends_status")
            {
                string r = HttpRequest(url + "/health", "GET", null, 5000, out st);
                return ToolResult(r, st >= 400 || st == 0);
            }

            if (toolName == "submit_cli_task")
            {
                var payload = new Dictionary<string, object>
                {
                    { "backend", JsonUtil.Str(args, "backend") },
                    { "prompt", JsonUtil.Str(args, "prompt") },
                    { "workspace", JsonUtil.Str(args, "workspace") },
                    { "permission_mode", JsonUtil.Str(args, "permission_mode", "workspace") }
                };
                foreach (string opt in new[] { "model", "effort", "agent", "session_id", "json_schema", "append_system_prompt" })
                {
                    string v = JsonUtil.Str(args, opt);
                    if (!string.IsNullOrEmpty(v)) payload[opt] = v;
                }
                if (args.ContainsKey("extra_dirs")) payload["extra_dirs"] = args["extra_dirs"];
                if (args.ContainsKey("timeout_sec")) payload["timeout_sec"] = JsonUtil.Int(args, "timeout_sec", 14400);
                if (args.ContainsKey("inherit_mcp")) payload["inherit_mcp"] = JsonUtil.Bool(args, "inherit_mcp", false);

                string r = HttpRequest(url + "/v1/jobs", "POST", JsonUtil.Serialize(payload), 15000, out st);
                return ToolResult(r, st >= 400 || st == 0);
            }

            if (toolName == "check_cli_task")
            {
                string jobId = JsonUtil.Str(args, "job_id").Trim();
                if (string.IsNullOrEmpty(jobId)) return ToolResult("{\"ok\":false,\"error\":\"job_id is required\"}", true);
                int afterSeq = JsonUtil.Int(args, "after_seq", 0);
                int limit = JsonUtil.Int(args, "limit", 60);
                int waitSec = Math.Max(0, Math.Min(25, JsonUtil.Int(args, "wait_sec", 0)));
                string q = string.Format("/v1/jobs/{0}?after_seq={1}&limit={2}&wait_sec={3}",
                    Uri.EscapeDataString(jobId), afterSeq, limit, waitSec);
                string r = HttpRequest(url + q, "GET", null, (waitSec + 10) * 1000, out st);
                return ToolResult(r, st >= 400 || st == 0);
            }

            if (toolName == "resume_cli_task")
            {
                string jobId = JsonUtil.Str(args, "job_id").Trim();
                if (string.IsNullOrEmpty(jobId)) return ToolResult("{\"ok\":false,\"error\":\"job_id is required\"}", true);
                var payload = new Dictionary<string, object> { { "prompt", JsonUtil.Str(args, "prompt") } };
                string pm = JsonUtil.Str(args, "permission_mode");
                if (!string.IsNullOrEmpty(pm)) payload["permission_mode"] = pm;
                if (args.ContainsKey("extra_dirs")) payload["extra_dirs"] = args["extra_dirs"];
                if (args.ContainsKey("timeout_sec")) payload["timeout_sec"] = JsonUtil.Int(args, "timeout_sec", 14400);
                string r = HttpRequest(url + "/v1/jobs/" + Uri.EscapeDataString(jobId) + "/resume", "POST", JsonUtil.Serialize(payload), 15000, out st);
                return ToolResult(r, st >= 400 || st == 0);
            }

            if (toolName == "cancel_cli_task")
            {
                string jobId = JsonUtil.Str(args, "job_id").Trim();
                if (string.IsNullOrEmpty(jobId)) return ToolResult("{\"ok\":false,\"error\":\"job_id is required\"}", true);
                string r = HttpRequest(url + "/v1/jobs/" + Uri.EscapeDataString(jobId) + "/cancel", "POST", "{}", 10000, out st);
                return ToolResult(r, st >= 400 || st == 0);
            }

            if (toolName == "list_cli_tasks")
            {
                string r = HttpRequest(url + "/v1/jobs", "GET", null, 5000, out st);
                return ToolResult(r, st >= 400 || st == 0);
            }

            return ToolResult("Unknown tool: " + toolName, true);
        }

        private static Dictionary<string, object> SchemaProp(string type, string desc, string[] enumVals = null)
        {
            var d = new Dictionary<string, object> { { "type", type }, { "description", desc } };
            if (enumVals != null) d["enum"] = enumVals;
            return d;
        }

        private static object[] BuildToolList()
        {
            return new object[]
            {
                new Dictionary<string, object>
                {
                    { "name", "cli_backends_status" },
                    { "description", "Check installation/readiness of official claude, codex, and agy CLIs plus active background job counts." },
                    { "inputSchema", new Dictionary<string, object> { { "type", "object" }, { "properties", new Dictionary<string, object>() } } }
                },
                new Dictionary<string, object>
                {
                    { "name", "submit_cli_task" },
                    { "description", "Launch an asynchronous, streaming headless task on official Claude Code (claude), OpenAI Codex (codex), or Antigravity (agy) CLI. Returns job_id immediately so Master can poll/stream long tasks (20 mins to hours) via check_cli_task. Defaults to workspace-scoped permissions." },
                    { "inputSchema", new Dictionary<string, object>
                    {
                        { "type", "object" },
                        { "required", new[] { "backend", "prompt", "workspace" } },
                        { "properties", new Dictionary<string, object>
                        {
                            { "backend", SchemaProp("string", "Target official CLI backend.", new[] { "claude", "codex", "agy" }) },
                            { "prompt", SchemaProp("string", "Full task instruction passed safely via stdin.") },
                            { "workspace", SchemaProp("string", "Absolute path to the task working directory.") },
                            { "permission_mode", SchemaProp("string", "Execution sandbox: 'workspace' (default: workspace-confined autonomous edits; Master moves deliverables elsewhere), 'read_only' (inspection only), or 'elevated' (explicit opt-in for cross-directory moves / full permissions).", new[] { "workspace", "read_only", "elevated" }) },
                            { "extra_dirs", new Dictionary<string, object> { { "type", "array" }, { "items", new Dictionary<string, object> { { "type", "string" } } }, { "description", "Optional extra directory paths (e.g. when elevated or inspecting adjacent dirs)." } } },
                            { "model", SchemaProp("string", "Optional CLI model slug override.") },
                            { "effort", SchemaProp("string", "Optional reasoning effort (e.g. low, medium, high, xhigh).") },
                            { "agent", SchemaProp("string", "Optional agent name supported by claude/agy.") },
                            { "session_id", SchemaProp("string", "Optional existing session_id/conversation_id/thread_id to resume.") },
                            { "timeout_sec", SchemaProp("integer", "Max wall-clock runtime seconds (default 14400 = 4 hours; 0 = unlimited).") }
                        }}
                    }}
                },
                new Dictionary<string, object>
                {
                    { "name", "check_cli_task" },
                    { "description", "Check status, elapsed runtime, session_id, usage, final result, and incremental normalized stream events since after_seq for a submitted CLI task." },
                    { "inputSchema", new Dictionary<string, object>
                    {
                        { "type", "object" },
                        { "required", new[] { "job_id" } },
                        { "properties", new Dictionary<string, object>
                        {
                            { "job_id", SchemaProp("string", "Job ID returned by submit_cli_task or resume_cli_task.") },
                            { "after_seq", SchemaProp("integer", "Return events with seq > after_seq (cursor for incremental streaming). Default 0.") },
                            { "limit", SchemaProp("integer", "Maximum events per poll (default 60).") },
                            { "wait_sec", SchemaProp("integer", "Optional long-poll wait in seconds (0..25) until new events arrive or job finishes. Default 0.") }
                        }}
                    }}
                },
                new Dictionary<string, object>
                {
                    { "name", "resume_cli_task" },
                    { "description", "Send a follow-up prompt continuing an existing CLI session captured by an earlier job_id." },
                    { "inputSchema", new Dictionary<string, object>
                    {
                        { "type", "object" },
                        { "required", new[] { "job_id", "prompt" } },
                        { "properties", new Dictionary<string, object>
                        {
                            { "job_id", SchemaProp("string", "Prior job_id whose session_id should be resumed.") },
                            { "prompt", SchemaProp("string", "Follow-up task prompt.") },
                            { "permission_mode", SchemaProp("string", "Optional permission mode override for the resumed step.", new[] { "workspace", "read_only", "elevated" }) },
                            { "timeout_sec", SchemaProp("integer", "Optional wall-clock timeout override in seconds.") }
                        }}
                    }}
                },
                new Dictionary<string, object>
                {
                    { "name", "cancel_cli_task" },
                    { "description", "Terminate a running CLI job and its child process tree cleanly." },
                    { "inputSchema", new Dictionary<string, object>
                    {
                        { "type", "object" },
                        { "required", new[] { "job_id" } },
                        { "properties", new Dictionary<string, object> { { "job_id", SchemaProp("string", "Running job_id to cancel.") } } }
                    }}
                },
                new Dictionary<string, object>
                {
                    { "name", "list_cli_tasks" },
                    { "description", "List all active and historical CLI escalation jobs." },
                    { "inputSchema", new Dictionary<string, object> { { "type", "object" }, { "properties", new Dictionary<string, object>() } } }
                }
            };
        }
    }
}
