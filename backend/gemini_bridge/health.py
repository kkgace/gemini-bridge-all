"""Local nonce health, public /mcp probe, and joint serve+tunnel supervision."""
from __future__ import annotations

import http.client
import json
import os
import signal
import ssl
import subprocess
import time
import urllib.error
import urllib.request
from pathlib import Path
from urllib.parse import urlsplit

from . import __version__
from .settings import read_json, state_dir, write_json

DEFAULT_INTERVAL = 15.0
FAIL_THRESHOLD = 2
STARTUP_GRACE_SECONDS = 25.0


def _now():
    return time.strftime("%Y-%m-%d %H:%M:%S")


def probe_local(directory, *, timeout=2.0):
    directory = Path(directory)
    try:
        runtime = read_json(directory / "runtime.json", {})
    except (OSError, ValueError):
        return {"ok": False, "side": "serve", "reason": "runtime.json is unreadable"}
    if not isinstance(runtime, dict) or not runtime:
        return {"ok": False, "side": "serve", "reason": "runtime.json missing or empty"}
    port = runtime.get("port")
    nonce = runtime.get("nonce")
    origin = runtime.get("origin")
    if not isinstance(port, int) or not nonce or not origin:
        return {"ok": False, "side": "serve", "reason": "runtime.json missing port, nonce, or origin"}
    connection = http.client.HTTPConnection("127.0.0.1", port, timeout=timeout)
    try:
        connection.request("GET", "/healthz", headers={"X-Gemini-Bridge-Check": str(nonce)})
        reply = connection.getresponse()
        body = reply.read(16)
        enforcement = reply.getheader("X-Gemini-Bridge-Enforcement")
        catalog = reply.getheader("X-Gemini-Bridge-Catalog")
        if reply.status != 200 or body != b"ready\n":
            return {
                "ok": False, "side": "serve",
                "reason": f"local /healthz returned HTTP {reply.status}",
                "port": port, "origin": origin,
            }
        if enforcement != "v1" or catalog != origin:
            return {
                "ok": False, "side": "serve",
                "reason": "local /healthz nonce check failed",
                "port": port, "origin": origin,
            }
        return {
            "ok": True, "side": "serve", "reason": "local /healthz ready",
            "port": port, "origin": origin, "version": __version__,
        }
    except (OSError, http.client.HTTPException) as exc:
        return {"ok": False, "side": "serve", "reason": f"local /healthz unreachable: {exc}", "port": port}
    finally:
        connection.close()


def probe_public(origin, *, timeout=10.0):
    origin = (origin or "").rstrip("/")
    parsed = urlsplit(origin)
    if parsed.scheme != "https" or not parsed.hostname:
        return {"ok": False, "side": "tunnel", "reason": f"public origin must be https://... (got {origin!r})"}
    url = origin + "/mcp"
    request = urllib.request.Request(url, method="GET", headers={"Cache-Control": "no-store"})
    context = ssl.create_default_context()
    try:
        with urllib.request.urlopen(request, timeout=timeout, context=context) as response:
            status = getattr(response, "status", None) or response.getcode()
            www = response.headers.get("WWW-Authenticate")
            return {
                "ok": False, "side": "tunnel",
                "reason": f"public /mcp expected 401, got HTTP {status}",
                "status": status, "www_authenticate": www,
            }
    except urllib.error.HTTPError as exc:
        www = exc.headers.get("WWW-Authenticate") if exc.headers else None
        if exc.code == 401 and www:
            return {
                "ok": True, "side": "tunnel",
                "reason": "public /mcp returned 401 with WWW-Authenticate",
                "status": 401, "www_authenticate": www,
            }
        return {
            "ok": False, "side": "tunnel",
            "reason": f"public /mcp expected 401/WWW-Authenticate, got HTTP {exc.code}",
            "status": exc.code, "www_authenticate": www,
        }
    except (urllib.error.URLError, TimeoutError, OSError, ssl.SSLError) as exc:
        return {"ok": False, "side": "tunnel", "reason": f"public /mcp unreachable: {exc}"}


def _windows_processes():
    completed = subprocess.run(
        [
            "powershell.exe", "-NoProfile", "-NonInteractive", "-Command",
            "Get-CimInstance Win32_Process | Select-Object ProcessId,ParentProcessId,Name,CommandLine | ConvertTo-Json -Compress",
        ],
        check=False, capture_output=True, text=True, timeout=20,
    )
    if completed.returncode != 0 or not completed.stdout.strip():
        return []
    try:
        payload = json.loads(completed.stdout)
    except json.JSONDecodeError:
        return []
    if isinstance(payload, dict):
        payload = [payload]
    rows = []
    for item in payload:
        rows.append({
            "pid": int(item.get("ProcessId") or 0),
            "ppid": int(item.get("ParentProcessId") or 0),
            "name": item.get("Name") or "",
            "cmdline": item.get("CommandLine") or "",
        })
    return rows


def _posix_processes():
    completed = subprocess.run(
        ["ps", "-ax", "-o", "pid=,ppid=,comm=,args="],
        check=False, capture_output=True, text=True, timeout=10,
    )
    rows = []
    for raw in (completed.stdout or "").splitlines():
        parts = raw.strip().split(None, 3)
        if len(parts) < 4:
            continue
        rows.append({
            "pid": int(parts[0]),
            "ppid": int(parts[1]),
            "name": parts[2],
            "cmdline": parts[3],
        })
    return rows


def list_processes():
    try:
        return _windows_processes() if os.name == "nt" else _posix_processes()
    except (OSError, subprocess.TimeoutExpired, ValueError):
        return []


def normalize_cmdline(cmd):
    """Treat quoted Windows argv tokens the same as unquoted ones."""
    text = (cmd or "").replace('"', " ").replace("'", " ")
    return " ".join(text.lower().split())


def _has_flag(cmd, flag):
    token = flag.lower()
    padded = f" {cmd} "
    return f" {token} " in padded or f" {token}=" in padded


def find_serve_pids(processes, port):
    port_token = str(port)
    found = []
    for row in processes:
        cmd = normalize_cmdline(row.get("cmdline") or "")
        name = (row.get("name") or "").lower()
        if "health --supervise" in cmd or "ssh-tunnel" in cmd:
            continue
        serve_like = (
            ("gemini_bridge.cli" in cmd and " serve " in f" {cmd} ")
            or ("gemini-bridge" in cmd and " serve " in f" {cmd} ")
            or (name in {"gemini-bridge.exe", "gemini-bridge"} and " serve " in f" {cmd} ")
        )
        if serve_like and (
            f"--port {port_token}" in cmd or f"--port={port_token}" in cmd or port_token in cmd
        ):
            found.append(row["pid"])
    return found


def find_tunnel_pids(processes, ssh_host):
    host = (ssh_host or "").lower()
    found = []
    for row in processes:
        cmd = normalize_cmdline(row.get("cmdline") or "")
        name = (row.get("name") or "").lower()
        if "ssh-tunnel" in cmd and (not host or host in cmd):
            found.append(row["pid"])
            continue
        ssh_like = name in {"ssh", "ssh.exe"} or cmd.startswith("ssh ") or "\\ssh.exe" in cmd or "/ssh" in cmd
        if not ssh_like:
            continue
        if not _has_flag(cmd, "-n"):
            continue
        if host and host not in cmd:
            continue
        found.append(row["pid"])
    return found


def pid_alive(pid):
    if not pid:
        return False
    if os.name == "nt":
        completed = subprocess.run(
            ["tasklist", "/FI", f"PID eq {int(pid)}", "/FO", "CSV", "/NH"],
            check=False, capture_output=True, text=True, timeout=10,
        )
        return str(pid) in (completed.stdout or "")
    try:
        os.kill(int(pid), 0)
        return True
    except OSError:
        return False


def terminate_pid(pid):
    pid = int(pid)
    if os.name == "nt":
        subprocess.run(["taskkill", "/PID", str(pid), "/T"], check=False, capture_output=True, timeout=15)
        if pid_alive(pid):
            subprocess.run(["taskkill", "/PID", str(pid), "/T", "/F"], check=False, capture_output=True, timeout=15)
        return
    try:
        os.kill(pid, signal.SIGTERM)
    except OSError:
        return
    deadline = time.time() + 5
    while time.time() < deadline:
        if not pid_alive(pid):
            return
        time.sleep(0.1)
    try:
        os.kill(pid, signal.SIGKILL)
    except OSError:
        pass


def listening_pid(port):
    port = int(port)
    if os.name == "nt":
        completed = subprocess.run(
            [
                "powershell.exe", "-NoProfile", "-NonInteractive", "-Command",
                f"(Get-NetTCPConnection -State Listen -LocalPort {port} -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty OwningProcess)",
            ],
            check=False, capture_output=True, text=True, timeout=15,
        )
        text = (completed.stdout or "").strip()
        return int(text) if text.isdigit() else None
    completed = subprocess.run(
        ["ss", "-tlnp"],
        check=False, capture_output=True, text=True, timeout=10,
    )
    needle = f":{port} "
    for line in (completed.stdout or "").splitlines():
        if needle not in line.replace("\t", " "):
            continue
        marker = "pid="
        if marker in line:
            digits = []
            for ch in line.split(marker, 1)[1]:
                if ch.isdigit():
                    digits.append(ch)
                else:
                    break
            if digits:
                return int("".join(digits))
    return None


def joint_snapshot(directory, origin, port, ssh_host, *, processes=None):
    processes = list_processes() if processes is None else processes
    local = probe_local(directory)
    public = probe_public(origin) if origin else {"ok": False, "side": "tunnel", "reason": "origin missing"}
    serve_pids = find_serve_pids(processes, port)
    tunnel_pids = find_tunnel_pids(processes, ssh_host)
    listen = listening_pid(port)
    serve_alive = bool(serve_pids) or (listen is not None and local.get("ok"))
    tunnel_alive = bool(tunnel_pids)
    return {
        "local": local,
        "public": public,
        "servePids": serve_pids,
        "tunnelPids": tunnel_pids,
        "listenPid": listen,
        "serveAlive": serve_alive,
        "tunnelAlive": tunnel_alive,
        "runtimePort": local.get("port"),
        "port": port,
        "origin": origin,
        "sshHost": ssh_host,
    }


def decide_restart(snapshot, *, local_failures, public_failures, threshold=FAIL_THRESHOLD):
    """Return (side, reason) for the failed component, or (None, healthy-reason)."""
    local_ok = bool(snapshot["local"].get("ok"))
    public_ok = bool(snapshot["public"].get("ok"))
    serve_alive = bool(snapshot.get("serveAlive"))
    tunnel_alive = bool(snapshot.get("tunnelAlive"))
    runtime_port = snapshot["local"].get("port")
    expected_port = snapshot.get("port")
    if runtime_port and expected_port and int(runtime_port) != int(expected_port):
        return "serve", f"runtime.json port {runtime_port} does not match expected port {expected_port}"
    if not serve_alive:
        return "serve", "serve process is not running"
    if not local_ok:
        if local_failures >= threshold:
            return "serve", snapshot["local"].get("reason") or "local /healthz failed"
        return None, snapshot["local"].get("reason") or "local /healthz failed"
    if not tunnel_alive:
        return "tunnel", "tunnel process is not running"
    if not public_ok:
        if public_failures >= threshold:
            return "tunnel", snapshot["public"].get("reason") or "public /mcp check failed"
        return None, snapshot["public"].get("reason") or "public /mcp check failed"
    return None, "serve and tunnel healthy"


def append_log(path, message):
    if path is None:
        print(message, flush=True)
        return
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("a", encoding="utf-8", errors="replace") as handle:
        handle.write(f"[{_now()}] {message}\n")


def write_status_file(path, payload):
    if path is None:
        return
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    write_json(path, payload)


def run_supervisor(
    directory,
    origin,
    port,
    ssh_host,
    *,
    log_file=None,
    status_file=None,
    interval=DEFAULT_INTERVAL,
    stop_event=None,
    once=False,
):
    directory = Path(directory)
    local_failures = 0
    public_failures = 0
    started = time.monotonic()
    while True:
        snapshot = joint_snapshot(directory, origin, port, ssh_host)
        local_ok = bool(snapshot["local"].get("ok"))
        public_ok = bool(snapshot["public"].get("ok"))
        local_failures = 0 if local_ok else local_failures + 1
        public_failures = 0 if public_ok else public_failures + 1
        in_grace = (time.monotonic() - started) < STARTUP_GRACE_SECONDS
        side, reason = decide_restart(
            snapshot,
            local_failures=0 if in_grace else local_failures,
            public_failures=0 if in_grace else public_failures,
        )
        payload = {
            "checkedAt": _now(),
            "ok": side is None and local_ok and public_ok,
            "action": side,
            "reason": reason,
            "snapshot": snapshot,
        }
        write_status_file(status_file, payload)
        if side and not in_grace:
            pids = snapshot["servePids"] if side == "serve" else snapshot["tunnelPids"]
            append_log(log_file, f"health: {side} unhealthy ({reason}); restarting {side}")
            if not pids:
                append_log(log_file, f"health: no {side} PID found to restart; loop/service manager should relaunch it")
            for pid in pids:
                terminate_pid(pid)
            started = time.monotonic()
            local_failures = 0
            public_failures = 0
        elif side is None and local_ok and public_ok:
            append_log(log_file, "health: serve and tunnel healthy")
        else:
            append_log(log_file, f"health: waiting ({reason})")
        if once:
            return payload
        if stop_event is not None:
            if stop_event.wait(interval):
                return payload
        else:
            time.sleep(interval)


def default_status_path(directory=None):
    root = Path(directory) if directory is not None else state_dir()
    return root / "logs" / "health-status.json"
