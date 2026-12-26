"""SSH reverse-tunnel reconnect loop with exponential backoff on forward failure."""
from __future__ import annotations

import os
import subprocess
import time
from pathlib import Path

from .fixed_domain import find_ssh, is_forward_failure, reconnect_delay_after_exit
from .health import append_log

SSH_TUNNEL_ARGS = (
    "-N", "-T",
    "-o", "BatchMode=yes",
    "-o", "ConnectTimeout=10",
    "-o", "ServerAliveInterval=15",
    "-o", "ServerAliveCountMax=3",
    "-o", "ExitOnForwardFailure=yes",
)


def rotate_log(path, max_bytes=5 * 1024 * 1024):
    path = Path(path)
    try:
        if path.exists() and path.stat().st_size > max_bytes:
            bak = path.with_name(path.name + ".1")
            if bak.exists():
                bak.unlink()
            path.replace(bak)
    except OSError:
        pass


def run_ssh_tunnel_loop(ssh_host, log_file, *, ssh_exe=None, stop_event=None, popen=None, sleeper=None):
    ssh_host = (ssh_host or "").strip()
    if not ssh_host:
        raise ValueError("SSH host alias is required.")
    log_path = Path(log_file)
    log_path.parent.mkdir(parents=True, exist_ok=True)
    exe = ssh_exe or find_ssh()
    if not exe:
        append_log(log_path, "Failure: missing interpreter: OpenSSH ssh executable not found")
        raise ValueError("missing interpreter: OpenSSH ssh executable not found")
    launch = popen or subprocess.Popen
    sleep = sleeper or time.sleep
    consecutive = 0
    while True:
        if stop_event is not None and stop_event.is_set():
            return 0
        rotate_log(log_path)
        cmd = [exe, *SSH_TUNNEL_ARGS, ssh_host]
        append_log(log_path, "Starting: " + " ".join(cmd))
        started = time.monotonic()
        output_chunks = []
        rc = -1
        try:
            popen_kwargs = {
                "stdin": subprocess.DEVNULL,
                "stdout": subprocess.PIPE,
                "stderr": subprocess.STDOUT,
            }
            if os.name == "nt":
                popen_kwargs["creationflags"] = getattr(subprocess, "CREATE_NO_WINDOW", 0)
            proc = launch(cmd, **popen_kwargs)
            assert proc.stdout is not None
            with log_path.open("a", encoding="utf-8", errors="replace") as out:
                while True:
                    chunk = proc.stdout.read(4096)
                    if not chunk:
                        break
                    text = chunk.decode("utf-8", "replace") if isinstance(chunk, (bytes, bytearray)) else str(chunk)
                    output_chunks.append(text)
                    out.write(text)
                    if not text.endswith("\n"):
                        out.write("\n")
            rc = proc.wait()
        except OSError as exc:
            append_log(log_path, f"Launch error: {exc}")
            output_chunks.append(str(exc))
            rc = -1
        ran = time.monotonic() - started
        blob = "".join(output_chunks)
        forward_failed = is_forward_failure(blob)
        delay, consecutive = reconnect_delay_after_exit(
            consecutive, forward_failed=forward_failed, ran_seconds=ran,
        )
        reason = "remote port forwarding failed" if forward_failed else f"ssh exited with code {rc}"
        append_log(log_path, f"SSH tunnel {reason}; reconnecting in {delay}s...")
        if stop_event is not None:
            if stop_event.wait(delay):
                return rc
        else:
            sleep(delay)
