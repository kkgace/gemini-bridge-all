#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd -- "$SCRIPT_DIR/../.." && pwd)"

ORIGIN=""
SSH_HOST=""
PORT="47645"
PROJECT_DIR=""
INSTALL_WEB=false
WITH_CLOUDFLARED=false
ENABLE_LINGER=false

usage() {
    cat <<'EOF'
Usage: setup-linux-fixed-domain.sh --origin <https://sub.example.com> --ssh-host <ssh-alias> [options]

Options:
  --origin <url>        Public HTTPS origin configured on your reverse proxy (required, e.g. https://br-linux.example.com)
  --ssh-host <alias>    Host alias in ~/.ssh/config with RemoteForward (required, e.g. gemini-vps)
  --port <port>         Local serve port matching SSH RemoteForward & Nginx upstream (default: 47645)
  --project <path>      Optional project directory to register as the default workspace
  --web                 Also install optional headless web preview plugin (plugins/web)
  --with-cloudflared    Also download cloudflared (skipped by default in fixed-domain mode)
  --linger              Run loginctl enable-linger "$USER" so services keep running after logout
  --help, -h            Show this help message
EOF
}

while (($# > 0)); do
    case "$1" in
        --origin)
            (($# >= 2)) || { echo "--origin requires a value." >&2; exit 1; }
            ORIGIN="${2%/}"; shift 2 ;;
        --ssh-host)
            (($# >= 2)) || { echo "--ssh-host requires a value." >&2; exit 1; }
            SSH_HOST="$2"; shift 2 ;;
        --port)
            (($# >= 2)) || { echo "--port requires a value." >&2; exit 1; }
            PORT="$2"; shift 2 ;;
        --project)
            (($# >= 2)) || { echo "--project requires a path." >&2; exit 1; }
            PROJECT_DIR="$2"; shift 2 ;;
        --web)
            INSTALL_WEB=true; shift ;;
        --with-cloudflared)
            WITH_CLOUDFLARED=true; shift ;;
        --linger)
            ENABLE_LINGER=true; shift ;;
        --help|-h)
            usage; exit 0 ;;
        *)
            echo "Unknown option: $1" >&2
            usage >&2
            exit 1 ;;
    esac
done

[[ "$(uname -s)" == "Linux" ]] || { echo "This script is for Linux only." >&2; exit 1; }
[[ -n "$ORIGIN" ]] || { echo "Missing required --origin." >&2; usage >&2; exit 1; }
[[ "$ORIGIN" == https://* ]] || { echo "--origin must start with https:// (got: $ORIGIN)" >&2; exit 1; }
[[ -n "$SSH_HOST" ]] || { echo "Missing required --ssh-host." >&2; usage >&2; exit 1; }
[[ "$PORT" =~ ^[0-9]+$ ]] || { echo "--port must be a number (got: $PORT)" >&2; exit 1; }
(( PORT >= 1024 && PORT <= 65535 )) || { echo "--port must be between 1024 and 65535 (got: $PORT)" >&2; exit 1; }

if [[ -n "$PROJECT_DIR" && ! -d "$PROJECT_DIR" ]]; then
    echo "Project directory does not exist: $PROJECT_DIR" >&2
    exit 1
fi

log() { printf '[setup] %s\n' "$*"; }
warn() { printf '[setup] WARN: %s\n' "$*" >&2; }

INSTALL_DIR="${GEMINI_BRIDGE_INSTALL_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/gemini-bridge}"
BIN_DIR="${GEMINI_BRIDGE_BIN_DIR:-$HOME/.local/bin}"

# 1. Install gemini-bridge from local source checkout (dependencies fetched online via uv/pip)
BOOTSTRAP_ARGS=(--source-dir "$REPO_ROOT")
$INSTALL_WEB && BOOTSTRAP_ARGS+=(--web)
$WITH_CLOUDFLARED || BOOTSTRAP_ARGS+=(--skip-cloudflared)

log "Installing gemini-bridge from $REPO_ROOT ..."
bash "$REPO_ROOT/scripts/bootstrap.sh" "${BOOTSTRAP_ARGS[@]}"

GEMINI_BRIDGE_BIN="$INSTALL_DIR/venv/bin/gemini-bridge"
[[ -x "$GEMINI_BRIDGE_BIN" ]] || { echo "Missing gemini-bridge binary at $GEMINI_BRIDGE_BIN" >&2; exit 1; }
"$INSTALL_DIR/venv/bin/python" - "$PORT" "$SSH_HOST" <<'PY'
import sys
from gemini_bridge.fixed_domain import require_forward_port
require_forward_port(int(sys.argv[1]), sys.argv[2])
PY

# 2. Copy unpacked Chromium extension to ~/Documents/gemini-bridge-extension if ~/Documents exists
EXT_SRC="$INSTALL_DIR/extension/chromium"
EXT_PATH_HINT="$EXT_SRC"
if [[ -d "$EXT_SRC" && -d "$HOME/Documents" ]]; then
    EXT_DOC="$HOME/Documents/gemini-bridge-extension"
    if mkdir -p "$EXT_DOC" 2>/dev/null && cp -R "$EXT_SRC/." "$EXT_DOC/" 2>/dev/null; then
        EXT_PATH_HINT="$EXT_DOC"
        log "Copied Chromium extension to: $EXT_DOC"
    fi
fi

# 3. Optionally register default project
if [[ -n "$PROJECT_DIR" ]]; then
    log "Registering default project: $PROJECT_DIR"
    "$GEMINI_BRIDGE_BIN" add "$PROJECT_DIR" --default
fi

# 4. Render systemd --user service units
USER_SYSTEMD_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
mkdir -p "$USER_SYSTEMD_DIR"

SERVE_UNIT="$USER_SYSTEMD_DIR/gemini-bridge-serve.service"
TUNNEL_UNIT="$USER_SYSTEMD_DIR/gemini-bridge-tunnel.service"
HEALTH_UNIT="$USER_SYSTEMD_DIR/gemini-bridge-health.service"
DEFAULT_PATH="$BIN_DIR:$HOME/.npm-global/bin:/usr/local/bin:/usr/bin:/bin"
STATE_LOG_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/gemini-bridge/logs"
mkdir -p "$STATE_LOG_DIR"
TUNNEL_LOG="$STATE_LOG_DIR/tunnel.log"
HEALTH_LOG="$STATE_LOG_DIR/health.log"
HEALTH_STATUS="$STATE_LOG_DIR/health-status.json"

python3 - "$SCRIPT_DIR/gemini-bridge-serve.service.template" "$SERVE_UNIT" \
    "$GEMINI_BRIDGE_BIN" "$PORT" "$ORIGIN" "$SSH_HOST" "$HOME" "$DEFAULT_PATH" <<'PY'
import pathlib, sys
src, dst, bin_path, port, origin, ssh_host, home, path_env = sys.argv[1:9]
text = pathlib.Path(src).read_text(encoding="utf-8")
for k, v in (
    ("__GEMINI_BRIDGE_BIN__", bin_path),
    ("__PORT__", port),
    ("__ORIGIN__", origin),
    ("__SSH_HOST__", ssh_host),
    ("__HOME__", home),
    ("__PATH__", path_env),
):
    text = text.replace(k, v)
pathlib.Path(dst).write_text(text, encoding="utf-8")
PY

python3 - "$SCRIPT_DIR/gemini-bridge-tunnel.service.template" "$TUNNEL_UNIT" \
    "$GEMINI_BRIDGE_BIN" "$SSH_HOST" "$TUNNEL_LOG" <<'PY'
import pathlib, sys
src, dst, bin_path, ssh_host, tunnel_log = sys.argv[1:6]
text = pathlib.Path(src).read_text(encoding="utf-8")
for k, v in (
    ("__GEMINI_BRIDGE_BIN__", bin_path),
    ("__SSH_HOST__", ssh_host),
    ("__TUNNEL_LOG__", tunnel_log),
):
    text = text.replace(k, v)
pathlib.Path(dst).write_text(text, encoding="utf-8")
PY

python3 - "$SCRIPT_DIR/gemini-bridge-health.service.template" "$HEALTH_UNIT" \
    "$GEMINI_BRIDGE_BIN" "$PORT" "$ORIGIN" "$SSH_HOST" "$HOME" "$DEFAULT_PATH" "$HEALTH_LOG" "$HEALTH_STATUS" <<'PY'
import pathlib, sys
src, dst, bin_path, port, origin, ssh_host, home, path_env, health_log, health_status = sys.argv[1:11]
text = pathlib.Path(src).read_text(encoding="utf-8")
for k, v in (
    ("__GEMINI_BRIDGE_BIN__", bin_path),
    ("__PORT__", port),
    ("__ORIGIN__", origin),
    ("__SSH_HOST__", ssh_host),
    ("__HOME__", home),
    ("__PATH__", path_env),
    ("__HEALTH_LOG__", health_log),
    ("__HEALTH_STATUS__", health_status),
):
    text = text.replace(k, v)
pathlib.Path(dst).write_text(text, encoding="utf-8")
PY

# 5. Reload and start user systemd units
systemctl --user daemon-reload
systemctl --user enable --now gemini-bridge-serve.service gemini-bridge-tunnel.service gemini-bridge-health.service

if $ENABLE_LINGER; then
    if command -v loginctl >/dev/null 2>&1; then
        loginctl enable-linger "$USER" || warn "loginctl enable-linger failed (may require sudo or polkit)."
    else
        warn "loginctl not found; skipping --linger."
    fi
fi

sleep 2
log "Current systemd user service status:"
systemctl --user --no-pager --full status gemini-bridge-serve.service gemini-bridge-tunnel.service gemini-bridge-health.service || true

printf '\n============================================================\n'
printf '  Gemini Bridge fixed-domain setup complete (Linux)!\n'
printf '============================================================\n'
printf '  MCP URL:    %s/mcp\n' "$ORIGIN"
printf '  Local port: 127.0.0.1:%s\n' "$PORT"
printf '  SSH host:   %s\n' "$SSH_HOST"
printf '  Extension:  %s\n\n' "$EXT_PATH_HINT"
printf 'Next steps:\n'
printf '  1. In Chrome/Chromium/Edge: open chrome://extensions -> Developer mode -> Load unpacked -> select:\n'
printf '       %s\n' "$EXT_PATH_HINT"
printf '  2. In Gemini Web: open https://gemini.google.com/apps -> Connected Apps -> Custom\n'
printf '     Paste: %s/mcp (leave Client ID / Client Secret empty)\n' "$ORIGIN"
printf '  3. Run: %s approve <PAIRING_CODE>\n' "$BIN_DIR/gemini-bridge"
printf '  4. Manage anytime: %s/manage.sh status | logs | verify %s\n\n' "$SCRIPT_DIR" "$ORIGIN"
