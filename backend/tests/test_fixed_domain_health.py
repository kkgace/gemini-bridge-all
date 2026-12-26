"""Fixed-domain port checks, tunnel backoff, health probes, and failure classification."""
from __future__ import annotations

from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import tempfile
import threading
import unittest
from unittest.mock import patch
from urllib.error import HTTPError

from gemini_bridge.fixed_domain import (
    classify_serve_failure,
    format_cli_error,
    parse_remote_forward,
    parse_ssh_config_forwards,
    parse_ssh_g_forwards,
    reconnect_delay_after_exit,
    require_forward_port,
)
from gemini_bridge.health import decide_restart, find_serve_pids, find_tunnel_pids, probe_local, probe_public
from gemini_bridge.settings import write_json


class _HealthzHandler(BaseHTTPRequestHandler):
    nonce = "nonce-ok"
    origin = "https://bridge.example"

    def log_message(self, *_args):
        return

    def do_GET(self):
        if self.path != "/healthz":
            self.send_error(404)
            return
        check = self.headers.get("X-Gemini-Bridge-Check") or ""
        self.send_response(200)
        self.send_header("Content-Type", "text/plain")
        if check == self.nonce:
            self.send_header("X-Gemini-Bridge-Enforcement", "v1")
            self.send_header("X-Gemini-Bridge-Catalog", self.origin)
        self.end_headers()
        self.wfile.write(b"ready\n")


class FixedDomainPortTests(unittest.TestCase):
    def test_parse_remote_forward_variants(self):
        self.assertEqual(parse_remote_forward("47645 127.0.0.1:47645"), (47645, 47645))
        self.assertEqual(parse_remote_forward("127.0.0.1:47646 127.0.0.1:47646"), (47646, 47646))

    def test_ssh_g_and_config_parsers(self):
        dump = "hostname example\nremoteforward 127.0.0.1:47646 127.0.0.1:47646\n"
        self.assertEqual(parse_ssh_g_forwards(dump), [(47646, 47646)])
        config = """
Host other
    RemoteForward 127.0.0.1:47645 127.0.0.1:47645
Host gemini-vps
    HostName 203.0.113.10
    RemoteForward 127.0.0.1:47646 127.0.0.1:47646
"""
        self.assertEqual(parse_ssh_config_forwards(config, "gemini-vps"), [(47646, 47646)])

    def test_require_forward_port_rejects_mismatch(self):
        require_forward_port(47646, "gemini-vps", forwards=[(47646, 47646)])
        with self.assertRaisesRegex(ValueError, "forward mismatch"):
            require_forward_port(47645, "gemini-vps", forwards=[(47646, 47646)])
        with self.assertRaisesRegex(ValueError, "no RemoteForward"):
            require_forward_port(47645, "gemini-vps", forwards=[])

    def test_cli_run_rejects_ssh_forward_mismatch_before_bind(self):
        from types import SimpleNamespace
        from gemini_bridge import cli

        args = SimpleNamespace(
            command="serve", mode="serve", auth="oauth", origin="https://example.com",
            tunnel_token=None, port=47645, ssh_host="gemini-vps",
            no_plugins=True, plugin=None, enable_power=False,
        )
        with (
            tempfile.TemporaryDirectory() as tmp,
            patch("gemini_bridge.cli.require_forward_port", side_effect=ValueError("forward mismatch: serve port 47645")),
        ):
            with self.assertRaisesRegex(ValueError, "forward mismatch"):
                cli.run(Path(tmp), args)


class TunnelBackoffTests(unittest.TestCase):
    def test_forward_failure_backs_off_exponentially_and_caps(self):
        delay, failures = reconnect_delay_after_exit(0, forward_failed=True, ran_seconds=1)
        self.assertEqual((delay, failures), (5, 1))
        delay, failures = reconnect_delay_after_exit(failures, forward_failed=True, ran_seconds=1)
        self.assertEqual((delay, failures), (10, 2))
        delay, failures = reconnect_delay_after_exit(failures, forward_failed=True, ran_seconds=1)
        self.assertEqual((delay, failures), (20, 3))
        delay, failures = reconnect_delay_after_exit(20, forward_failed=True, ran_seconds=1)
        self.assertEqual(delay, 300)
        delay, failures = reconnect_delay_after_exit(4, forward_failed=False, ran_seconds=1)
        self.assertEqual((delay, failures), (5, 0))
        delay, failures = reconnect_delay_after_exit(4, forward_failed=False, ran_seconds=90)
        self.assertEqual((delay, failures), (5, 0))


class FailureClassificationTests(unittest.TestCase):
    def test_classifies_windows_loop_failures(self):
        self.assertEqual(classify_serve_failure("missing interpreter: C:\\missing.exe", missing_interpreter=True), "missing interpreter")
        self.assertEqual(classify_serve_failure("gemini-bridge: lock conflict: Cannot acquire the instance lock."), "lock conflict")
        self.assertEqual(classify_serve_failure("gemini-bridge: bad origin: Use an HTTPS origin without an additional path"), "bad origin")
        self.assertEqual(classify_serve_failure("OSError: [WinError 10048] only one usage of each socket address"), "port conflict")
        self.assertEqual(classify_serve_failure("gemini-bridge: forward mismatch: serve port 47645"), "forward mismatch")

    def test_format_cli_error_prefixes(self):
        self.assertTrue(format_cli_error(ValueError("Cannot acquire the instance lock. Stop the running Gemini Bridge service first.")).startswith("lock conflict:"))
        self.assertTrue(format_cli_error(ValueError("Use an HTTPS origin without an additional path, or the local loopback URL.")).startswith("bad origin:"))
        err = OSError(10048, "Address already in use")
        err.winerror = 10048
        self.assertTrue(format_cli_error(err).startswith("port conflict:"))


class HealthProbeTests(unittest.TestCase):
    def test_local_healthz_requires_nonce_headers(self):
        server = ThreadingHTTPServer(("127.0.0.1", 0), _HealthzHandler)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        port = server.server_address[1]
        try:
            with tempfile.TemporaryDirectory() as tmp:
                state = Path(tmp)
                write_json(state / "runtime.json", {
                    "port": port, "origin": _HealthzHandler.origin, "nonce": "wrong",
                })
                bad = probe_local(state)
                self.assertFalse(bad["ok"])
                write_json(state / "runtime.json", {
                    "port": port, "origin": _HealthzHandler.origin, "nonce": _HealthzHandler.nonce,
                })
                good = probe_local(state)
                self.assertTrue(good["ok"])
        finally:
            server.shutdown()
            server.server_close()

    def test_public_mcp_expects_401_and_www_authenticate(self):
        class FakeHTTPError(HTTPError):
            def __init__(self, code, headers):
                super().__init__("https://bridge.example/mcp", code, "denied", headers, None)

        headers_ok = {"WWW-Authenticate": 'Bearer realm="mcp"'}
        with patch("gemini_bridge.health.urllib.request.urlopen", side_effect=FakeHTTPError(401, headers_ok)):
            result = probe_public("https://bridge.example")
        self.assertTrue(result["ok"])

        with patch("gemini_bridge.health.urllib.request.urlopen", side_effect=FakeHTTPError(401, {})):
            result = probe_public("https://bridge.example")
        self.assertFalse(result["ok"])

        with patch("gemini_bridge.health.urllib.request.urlopen", side_effect=FakeHTTPError(502, headers_ok)):
            result = probe_public("https://bridge.example")
        self.assertFalse(result["ok"])

    def test_joint_decision_restarts_failed_side(self):
        healthy = {
            "local": {"ok": True, "port": 47646, "reason": "local /healthz ready"},
            "public": {"ok": True, "reason": "public /mcp returned 401 with WWW-Authenticate"},
            "serveAlive": True, "tunnelAlive": True, "port": 47646,
        }
        self.assertEqual(decide_restart(healthy, local_failures=0, public_failures=0)[0], None)

        serve_down = dict(healthy, local={"ok": False, "reason": "local /healthz unreachable"}, serveAlive=False)
        self.assertEqual(decide_restart(serve_down, local_failures=2, public_failures=0)[0], "serve")

        public_down = dict(healthy, public={"ok": False, "reason": "public /mcp unreachable"})
        self.assertEqual(decide_restart(public_down, local_failures=0, public_failures=1)[0], None)
        side, reason = decide_restart(public_down, local_failures=0, public_failures=2)
        self.assertEqual(side, "tunnel")
        self.assertIn("public /mcp", reason)

        mismatch = dict(healthy, local={"ok": True, "port": 54321, "reason": "ready"})
        self.assertEqual(decide_restart(mismatch, local_failures=0, public_failures=0)[0], "serve")


class ProcessMatchTests(unittest.TestCase):
    def test_finds_quoted_and_unquoted_serve_processes(self):
        processes = [
            {
                "pid": 11,
                "name": "gemini-bridge.exe",
                "cmdline": r'"C:\GeminiBridge\install\venv\Scripts\gemini-bridge.exe" "serve" "--port" "47646" "--origin" "https://bridge.example"',
            },
            {
                "pid": 12,
                "name": "python.exe",
                "cmdline": r"C:\Python312\python.exe -u -m gemini_bridge.cli serve --port 47646 --origin https://bridge.example",
            },
            {
                "pid": 13,
                "name": "gemini-bridge.exe",
                "cmdline": r'"C:\GeminiBridge\install\venv\Scripts\gemini-bridge.exe" "health" "--supervise" "--port" "47646"',
            },
            {
                "pid": 14,
                "name": "gemini-bridge.exe",
                "cmdline": r'"C:\GeminiBridge\install\venv\Scripts\gemini-bridge.exe" "serve" "--port" "47645"',
            },
        ]
        self.assertEqual(find_serve_pids(processes, 47646), [11, 12])

    def test_finds_quoted_and_unquoted_ssh_tunnel_processes(self):
        processes = [
            {
                "pid": 21,
                "name": "ssh.exe",
                "cmdline": r'"C:\Windows\System32\OpenSSH\ssh.exe" "-N" "-T" "-o" "BatchMode=yes" "hk-tunnel-gemini"',
            },
            {
                "pid": 22,
                "name": "ssh.exe",
                "cmdline": "ssh.exe -N -T -o BatchMode=yes hk-tunnel-gemini",
            },
            {
                "pid": 23,
                "name": "python.exe",
                "cmdline": r'"C:\Python312\python.exe" "-m" "gemini_bridge.cli" "ssh-tunnel" "--ssh-host" "hk-tunnel-gemini"',
            },
            {
                "pid": 24,
                "name": "ssh.exe",
                "cmdline": r'"C:\Windows\System32\OpenSSH\ssh.exe" "-N" "-T" "other-host"',
            },
            {
                "pid": 25,
                "name": "ssh.exe",
                "cmdline": r'"C:\Windows\System32\OpenSSH\ssh.exe" "hk-tunnel-gemini"',
            },
        ]
        self.assertEqual(find_tunnel_pids(processes, "hk-tunnel-gemini"), [21, 22, 23])


class DeployScriptContractTests(unittest.TestCase):
    def test_windows_scripts_keep_plain_text_and_health_supervisor(self):
        root = Path(__file__).resolve().parents[2]
        serve = (root / "deploy/windows/run-serve-loop.ps1").read_text(encoding="utf-8")
        tunnel = (root / "deploy/windows/run-tunnel-loop.ps1").read_text(encoding="utf-8")
        health = (root / "deploy/windows/run-health-loop.ps1").read_text(encoding="utf-8")
        manage = (root / "deploy/windows/manage.ps1").read_text(encoding="utf-8")
        common = (root / "deploy/windows/loop-common.ps1").read_text(encoding="utf-8")
        self.assertNotIn("2>&1 | Out-File", serve)
        self.assertNotIn("2>&1 | Out-File", tunnel)
        self.assertIn("Invoke-LoggedNative", serve)
        self.assertIn("Get-TunnelReconnectDelay", tunnel)
        self.assertIn("'health', '--supervise'", health)
        self.assertIn("GeminiBridge-Health", manage)
        self.assertIn("Get-NormalizedCommandLine", manage)
        self.assertIn(r"(^|\s)-N(\s|$)", manage)
        self.assertIn("last-verify.json", manage)
        self.assertIn("missing interpreter", common)
        self.assertIn("port conflict", common)
        self.assertIn("lock conflict", common)
        self.assertIn("bad origin", common)


if __name__ == "__main__":
    unittest.main()
