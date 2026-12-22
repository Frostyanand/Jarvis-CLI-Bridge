"""The "browser" permission mode: an expert gets our MCP server and nothing else.

Compiles the daemon to a temp folder, points every CLI at a stub that writes down its arguments, and asks for
jobs over HTTP. No real CLI and no model is started.   python -m unittest tests/test_browser_mode.py
"""
import json
import socket
import subprocess
import tempfile
import time
import unittest
import urllib.error
import urllib.request
from pathlib import Path

SOURCE = Path(__file__).resolve().parents[1] / "scripts" / "src" / "CliBridgeDaemon.cs"
CSC = Path(r"C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe")


class BrowserMode(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory(ignore_cleanup_errors=True)
        root = Path(cls.tmp.name)
        cls.module = root / "modules" / "cli-bridge"
        (cls.module / "config").mkdir(parents=True)
        (cls.module / "bin").mkdir()
        cls.jobs = root / "workspaces" / "browser-operator" / "jobs"
        cls.job = cls.jobs / "job1"
        cls.job.mkdir(parents=True)
        cls.mcp = cls.job / "mcp.json"
        cls.mcp.write_text('{"mcpServers": {}}', encoding="utf-8")
        cls.outside = root / "outside.json"
        cls.outside.write_text("{}", encoding="utf-8")
        cls.seen = root / "seen.txt"
        stub = root / "stub.cmd"
        stub.write_text(f'@echo off\r\necho %*>>"{cls.seen}"\r\n', encoding="ascii")
        exe = cls.module / "bin" / "daemon.exe"
        subprocess.run([str(CSC), "/nologo", "/target:exe", f"/out:{exe}", "/r:System.Web.Extensions.dll",
                        str(SOURCE)], check=True, capture_output=True)
        with socket.socket() as s:
            s.bind(("127.0.0.1", 0))
            cls.port = s.getsockname()[1]
        (cls.module / "config" / "cli_bridge.json").write_text(json.dumps(
            {"port": cls.port, "core_url": "http://127.0.0.1:9",
             "binary_overrides": {"claude": str(stub), "codex": str(stub), "agy": str(stub)}}), encoding="utf-8")
        cls.proc = subprocess.Popen([str(exe), "--mod-root", str(cls.module)], stdout=subprocess.DEVNULL,
                                    stderr=subprocess.DEVNULL)
        for _ in range(100):
            try:
                cls.call("GET", "/health")
                return
            except OSError:
                time.sleep(0.1)
        raise RuntimeError("daemon did not start")

    @classmethod
    def tearDownClass(cls):
        cls.proc.kill()
        cls.proc.wait()
        cls.tmp.cleanup()

    @classmethod
    def call(cls, method, path, body=None):
        request = urllib.request.Request(f"http://127.0.0.1:{cls.port}{path}", method=method,
                                         data=None if body is None else json.dumps(body).encode(),
                                         headers={"content-type": "application/json"})
        try:
            with urllib.request.urlopen(request, timeout=20) as r:
                return r.status, json.loads(r.read())
        except urllib.error.HTTPError as e:
            return e.code, json.loads(e.read())

    def submit(self, backend="claude", mode="browser", workspace=None, **extra):
        body = {"backend": backend, "prompt": "hi", "workspace": str(workspace or self.job), "permission_mode": mode}
        return self.call("POST", "/v1/jobs", body | extra)

    def arguments(self, **kwargs):
        self.seen.unlink(missing_ok=True)
        status, reply = self.submit(**kwargs)
        self.assertEqual(status, 200 if status == 200 else status, reply)
        self.assertTrue(reply["ok"], reply)
        for _ in range(100):
            if self.seen.exists() and self.seen.stat().st_size:
                return self.seen.read_text(errors="replace")
            time.sleep(0.1)
        self.fail("the CLI was never started")

    def test_claude_gets_our_server_and_no_built_in_tools(self):
        args = self.arguments(mcp_config=str(self.mcp))
        self.assertIn("--strict-mcp-config --mcp-config", args)
        self.assertIn('--tools ""', args)
        self.assertIn('--setting-sources ""', args)
        self.assertIn("--permission-mode dontAsk --allowedTools mcp__jarvis_browser", args)
        for forbidden in ("Bash", "Edit", "Write", "bypassPermissions", "--add-dir", "acceptEdits"):
            self.assertNotIn(forbidden, args)

    def test_a_config_outside_the_job_folders_is_refused(self):
        for bad in (str(self.outside), str(self.jobs / ".." / ".." / ".." / "outside.json"), "", str(self.job / "no.json")):
            status, reply = self.submit(mcp_config=bad)
            self.assertEqual(status, 400, (bad, reply))

    def test_the_workspace_must_be_a_job_folder(self):
        status, reply = self.submit(mcp_config=str(self.mcp), workspace=self.module)
        self.assertEqual(status, 400, reply)

    def test_nothing_may_widen_it(self):
        for extra in ({"extra_dirs": ["C:\\"]}, {"inherit_mcp": True}, {"elevated": True}, {"agent": "x"}):
            status, reply = self.submit(mcp_config=str(self.mcp), **extra)
            self.assertEqual(status, 400, (extra, reply))

    def test_clis_that_have_not_been_proved_are_refused(self):
        for backend in ("codex", "agy"):
            status, reply = self.submit(backend=backend, mcp_config=str(self.mcp))
            self.assertEqual((status, reply["error"]), (409, "unsupported_in_browser_mode"))

    def test_the_other_modes_are_unchanged(self):
        args = self.arguments(mode="read_only")
        self.assertIn("--permission-mode dontAsk --allowedTools Read,Glob,Grep", args)
        self.assertNotIn("--tools", args)


if __name__ == "__main__":
    unittest.main()
