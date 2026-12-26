"""Fixed-domain port checks, SSH RemoteForward parsing, and tunnel reconnect delay."""
from __future__ import annotations

import os
import re
import shutil
import subprocess
from pathlib import Path
from urllib.parse import urlsplit

FORWARD_FAILURE_RE = re.compile(r"remote port forwarding failed", re.IGNORECASE)
BASE_RECONNECT_SECONDS = 5
MAX_RECONNECT_SECONDS = 300
STABLE_TUNNEL_SECONDS = 60

_REMOTE_FORWARD_RE = re.compile(
    r"^(?:(?P<bind>\[[^\]]+\]|[^:]+):)?(?P<remote>\d+)\s+(?P<host>\[[^\]]+\]|[^:]+):(?P<local>\d+)$"
)


def is_https_origin(value):
    origin = (value or "").strip()
    if not origin:
        return False
    return urlsplit(origin).scheme == "https"


def find_ssh():
    found = shutil.which("ssh")
    if found:
        return found
    if os.name == "nt":
        windir = Path(os.environ.get("WINDIR", r"C:\Windows"))
        candidate = windir / "System32" / "OpenSSH" / "ssh.exe"
        if candidate.is_file():
            return str(candidate)
    return None


def parse_remote_forward(spec):
    """Return (remote_listen_port, local_dest_port) from one RemoteForward value."""
    text = " ".join(str(spec or "").split())
    match = _REMOTE_FORWARD_RE.fullmatch(text)
    if not match:
        raise ValueError(f"Unrecognized SSH RemoteForward value: {spec!r}")
    return int(match.group("remote")), int(match.group("local"))


def parse_ssh_g_forwards(text):
    forwards = []
    for raw in (text or "").splitlines():
        line = raw.strip()
        if not line.lower().startswith("remoteforward "):
            continue
        spec = line.split(None, 1)[1].strip()
        if spec.lower() in {"none", ""}:
            continue
        forwards.append(parse_remote_forward(spec))
    return forwards


def _ssh_config_path():
    override = (os.environ.get("GEMINI_BRIDGE_SSH_CONFIG") or "").strip()
    if override:
        return Path(override).expanduser()
    return Path.home() / ".ssh" / "config"


def _host_matches(patterns, host):
    host = host.lower()
    matched = False
    for pattern in patterns:
        token = pattern.lower()
        negated = token.startswith("!")
        if negated:
            token = token[1:]
        if token == "*" or token == host or (
            "*" in token and re.fullmatch(token.replace(".", r"\.").replace("*", ".*"), host)
        ):
            if negated:
                return False
            matched = True
    return matched


def parse_ssh_config_forwards(text, host):
    """Collect RemoteForward entries from matching Host blocks. Include is not expanded."""
    forwards = []
    current_hosts = ["*"]
    active = True
    for raw in (text or "").splitlines():
        line = raw.split("#", 1)[0].strip()
        if not line:
            continue
        key, _, value = line.partition(" ")
        key_l = key.lower()
        value = value.strip()
        if key_l == "host":
            current_hosts = value.split()
            active = _host_matches(current_hosts, host)
            continue
        if key_l == "match":
            active = False
            continue
        if active and key_l == "remoteforward" and value:
            forwards.append(parse_remote_forward(value))
    return forwards


def ssh_remote_forwards(host, *, ssh_exe=None, config_text=None, runner=None):
    host = (host or "").strip()
    if not host:
        raise ValueError("SSH host alias is required to check RemoteForward.")
    if config_text is not None:
        return parse_ssh_config_forwards(config_text, host)
    exe = ssh_exe or find_ssh()
    run = runner or subprocess.run
    if exe:
        try:
            completed = run(
                [exe, "-G", host],
                check=False,
                capture_output=True,
                text=True,
                timeout=10,
            )
        except (OSError, subprocess.TimeoutExpired):
            completed = None
        if completed is not None and completed.returncode == 0:
            return parse_ssh_g_forwards(completed.stdout)
    path = _ssh_config_path()
    try:
        text = path.read_text(encoding="utf-8")
    except OSError as exc:
        raise ValueError(f"Cannot read SSH config for host {host!r}: {exc}") from exc
    return parse_ssh_config_forwards(text, host)


def require_forward_port(port, host, *, forwards=None, **kwargs):
    """Fail unless serve port matches the SSH RemoteForward used by the fixed domain."""
    entries = list(forwards) if forwards is not None else ssh_remote_forwards(host, **kwargs)
    if not entries:
        raise ValueError(
            f"forward mismatch: SSH host {host!r} has no RemoteForward; "
            f"fixed-domain serve needs RemoteForward 127.0.0.1:{port} 127.0.0.1:{port}."
        )
    matched = [item for item in entries if item[1] == port]
    if not matched:
        rendered = ", ".join(f"{remote}->{local}" for remote, local in entries)
        raise ValueError(
            f"forward mismatch: serve port {port} does not match SSH RemoteForward "
            f"for host {host!r} ({rendered})."
        )
    remote, local = matched[0]
    if remote != local:
        raise ValueError(
            f"forward mismatch: SSH RemoteForward for host {host!r} maps remote port {remote} "
            f"to local port {local}; fixed-domain mode requires the same port on both sides."
        )
    return remote, local


def is_forward_failure(text):
    return bool(FORWARD_FAILURE_RE.search(text or ""))


def reconnect_delay_after_exit(consecutive_forward_failures, *, forward_failed, ran_seconds, base=BASE_RECONNECT_SECONDS, cap=MAX_RECONNECT_SECONDS):
    """Return (delay_seconds, updated_consecutive_failures)."""
    if ran_seconds >= STABLE_TUNNEL_SECONDS and not forward_failed:
        return base, 0
    if not forward_failed:
        return base, 0
    failures = consecutive_forward_failures + 1
    delay = min(base * (2 ** (failures - 1)), cap)
    return delay, failures


def classify_serve_failure(text, *, missing_interpreter=False):
    blob = text or ""
    lowered = blob.lower()
    if missing_interpreter or "missing interpreter" in lowered or "is not recognized" in lowered:
        return "missing interpreter"
    if "lock conflict" in lowered or "instance lock" in lowered:
        return "lock conflict"
    if "bad origin" in lowered or "https origin" in lowered or "loopback url" in lowered:
        return "bad origin"
    if "forward mismatch" in lowered:
        return "forward mismatch"
    if (
        "port conflict" in lowered
        or "address already in use" in lowered
        or "only one usage of each socket address" in lowered
        or "winerror 10048" in lowered
        or "winerror 10013" in lowered
        or "[errno 98]" in lowered
        or "[errno 48]" in lowered
    ):
        return "port conflict"
    return "serve exited"


def format_cli_error(exc):
    text = str(exc)
    lowered = text.lower()
    if isinstance(exc, ValueError):
        if "instance lock" in lowered:
            return f"lock conflict: {text}"
        if "https origin" in lowered or "loopback url" in lowered:
            return f"bad origin: {text}"
        if text.startswith(("forward mismatch:", "lock conflict:", "bad origin:", "port conflict:")):
            return text
        return text
    winerr = getattr(exc, "winerror", None)
    errno_val = getattr(exc, "errno", None)
    if winerr in (10048, 10013) or errno_val in (98, 48) or "already in use" in lowered:
        return f"port conflict: {text}"
    return text
