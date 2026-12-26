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

usage() {
    cat <<'EOF'
Usage: setup-macos-fixed-domain.sh --origin <https://sub.example.com> --ssh-host <ssh-alias> [options]

Options:
  --origin <url>        Public HTTPS origin configured on your reverse proxy (required, e.g. https://br-mac.example.com)
  --ssh-host <alias>    Host alias in ~/.ssh/config with RemoteForward (required, e.g. gemini-vps)
  --port <port>         Local serve port matching SSH RemoteForward & Nginx upstream (default: 47645)
  --project <path>      Optional project directory to register as the default workspace
  --web                 Also install optional headless web preview plugin (plugins/web)
  --with-cloudflared    Also download cloudflared (skipped by default in fixed-domain mode)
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
        --help|-h)
            usage; exit 0 ;;
        *)
            echo "Unknown option: $1" >&2
            usage >&2
            exit 1 ;;
    esac
done

[[ "$(uname -s)" == "Darwin" ]] || { echo "This script is for macOS only." >&2; exit 1; }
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

INSTALL_DIR="${GEMINI_BRIDGE_INSTALL_DIR:-$HOME/Library/Application Support/Gemini Bridge/install}"
BIN_DIR="${GEMINI_BRIDGE_BIN_DIR:-$HOME/.local/bin}"
CHROME_HOST_MANIFEST="$HOME/Library/Application Support/Google/Chrome/NativeMessagingHosts/com.geminibridge.host.json"

# 1. Install gemini-bridge from local source checkout (dependencies fetched online via uv/pip)
BOOTSTRAP_ARGS=(--source-dir "$REPO_ROOT")
$INSTALL_WEB && BOOTSTRAP_ARGS+=(--web)
$WITH_CLOUDFLARED || BOOTSTRAP_ARGS+=(--skip-cloudflared)

log "Installing gemini-bridge from $REPO_ROOT ..."
set +e
bash "$REPO_ROOT/scripts/bootstrap.sh" "${BOOTSTRAP_ARGS[@]}"
BOOTSTRAP_RC=$?
set -e

GEMINI_BRIDGE_BIN="$INSTALL_DIR/venv/bin/gemini-bridge"
if [[ -x "$INSTALL_DIR/venv/bin/python" ]]; then
    "$INSTALL_DIR/venv/bin/python" - "$PORT" "$SSH_HOST" <<'PY'
import sys
from gemini_bridge.fixed_domain import require_forward_port
require_forward_port(int(sys.argv[1]), sys.argv[2])
PY
fi
if ((BOOTSTRAP_RC != 0)); then
    if [[ -x "$GEMINI_BRIDGE_BIN" && -f "$CHROME_HOST_MANIFEST" ]]; then
        warn "bootstrap.sh exited with $BOOTSTRAP_RC (commonly caused by macOS TCC on Microsoft Edge folder); Chrome host and CLI are ready, continuing."
    else
        echo "bootstrap.sh failed (exit $BOOTSTRAP_RC) and installation is incomplete." >&2
        exit "$BOOTSTRAP_RC"
    fi
fi

# 2. Copy unpacked Chromium extension to ~/Documents/gemini-bridge-extension for easy loading
EXT_SRC="$INSTALL_DIR/extension/chromium"
EXT_DOC="$HOME/Documents/gemini-bridge-extension"
if [[ -d "$EXT_SRC" ]]; then
    if mkdir -p "$EXT_DOC" 2>/dev/null && cp -R "$EXT_SRC/." "$EXT_DOC/" 2>/dev/null; then
        log "Copied Chromium extension to: $EXT_DOC"
    else
        warn "Could not copy extension to $EXT_DOC (check macOS Documents permission). You can still load from: $EXT_SRC"
    fi
fi

# 3. Optionally register default project
if [[ -n "$PROJECT_DIR" ]]; then
    log "Registering default project: $PROJECT_DIR"
    "$GEMINI_BRIDGE_BIN" add "$PROJECT_DIR" --default
fi

# 4. Render launchd plists
LAUNCH_AGENTS_DIR="$HOME/Library/LaunchAgents"
LOGS_DIR="$HOME/Library/Logs"
mkdir -p "$LAUNCH_AGENTS_DIR" "$LOGS_DIR"

SERVE_PLIST="$LAUNCH_AGENTS_DIR/com.local.gemini-bridge.serve.plist"
TUNNEL_PLIST="$LAUNCH_AGENTS_DIR/com.local.gemini-bridge.tunnel.plist"
HEALTH_PLIST="$LAUNCH_AGENTS_DIR/com.local.gemini-bridge.health.plist"

DEFAULT_PATH="$BIN_DIR:$HOME/.npm-global/bin:/opt/homebrew/opt/python@3.12/libexec/bin:/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

python3 - "$SCRIPT_DIR/com.local.gemini-bridge.serve.plist.template" "$SERVE_PLIST" \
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

python3 - "$SCRIPT_DIR/com.local.gemini-bridge.tunnel.plist.template" "$TUNNEL_PLIST" \
    "$GEMINI_BRIDGE_BIN" "$SSH_HOST" "$HOME" "$DEFAULT_PATH" <<'PY'
import pathlib, sys
src, dst, bin_path, ssh_host, home, path_env = sys.argv[1:7]
text = pathlib.Path(src).read_text(encoding="utf-8")
for k, v in (
    ("__GEMINI_BRIDGE_BIN__", bin_path),
    ("__SSH_HOST__", ssh_host),
    ("__HOME__", home),
    ("__PATH__", path_env),
):
    text = text.replace(k, v)
pathlib.Path(dst).write_text(text, encoding="utf-8")
PY

python3 - "$SCRIPT_DIR/com.local.gemini-bridge.health.plist.template" "$HEALTH_PLIST" \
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

plutil -lint "$SERVE_PLIST" "$TUNNEL_PLIST" "$HEALTH_PLIST"

# 5. Bootstrap LaunchAgents
UID_NUM="$(id -u)"
launchctl bootout "gui/$UID_NUM/com.local.gemini-bridge.health" 2>/dev/null || true
launchctl bootout "gui/$UID_NUM/com.local.gemini-bridge.tunnel" 2>/dev/null || true
launchctl bootout "gui/$UID_NUM/com.local.gemini-bridge.serve" 2>/dev/null || true
launchctl bootstrap "gui/$UID_NUM" "$SERVE_PLIST"
launchctl bootstrap "gui/$UID_NUM" "$TUNNEL_PLIST"
launchctl bootstrap "gui/$UID_NUM" "$HEALTH_PLIST"

sleep 3
log "Current LaunchAgent status:"
launchctl list | grep "com.local.gemini-bridge" || true

printf '\n============================================================\n'
printf '  Gemini Bridge fixed-domain setup complete!\n'
printf '============================================================\n'
printf '  MCP URL:    %s/mcp\n' "$ORIGIN"
printf '  Local port: 127.0.0.1:%s\n' "$PORT"
printf '  SSH host:   %s\n' "$SSH_HOST"
printf '  Extension:  %s\n' "${EXT_DOC}"
printf '  Logs:       %s/gemini-bridge-*.err.log\n\n' "$LOGS_DIR"
printf 'Next steps:\n'
printf '  1. In Chrome: open chrome://extensions -> Developer mode -> Load unpacked -> select:\n'
printf '       %s\n' "$EXT_DOC"
printf '  2. In Gemini Web: open https://gemini.google.com/apps -> Connected Apps -> Custom\n'
printf '     Paste: %s/mcp (leave Client ID / Client Secret empty)\n' "$ORIGIN"
printf '  3. Run: %s approve <PAIRING_CODE>\n' "$BIN_DIR/gemini-bridge"
printf '  4. Verify anytime: %s/manage.sh verify %s\n\n' "$SCRIPT_DIR" "$ORIGIN"
