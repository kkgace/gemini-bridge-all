#!/usr/bin/env bash
set -euo pipefail

UID_NUM="$(id -u)"
SERVE_LABEL="com.local.gemini-bridge.serve"
TUNNEL_LABEL="com.local.gemini-bridge.tunnel"
HEALTH_LABEL="com.local.gemini-bridge.health"
SERVE_PLIST="$HOME/Library/LaunchAgents/$SERVE_LABEL.plist"
TUNNEL_PLIST="$HOME/Library/LaunchAgents/$TUNNEL_LABEL.plist"
HEALTH_PLIST="$HOME/Library/LaunchAgents/$HEALTH_LABEL.plist"

usage() {
    cat <<'EOF'
Usage: manage.sh <command> [args]

Commands:
  status                 Show launchctl status and local listening port
  logs                   Tail serve & tunnel stderr logs
  start                  Load/start both LaunchAgents
  stop                   Stop and unload both LaunchAgents
  restart                Restart both LaunchAgents
  verify <origin_url>    Test public HTTPS /mcp and OAuth metadata endpoints
EOF
}

cmd="${1:-}"
case "$cmd" in
    status)
        launchctl list | grep -E "PID|$SERVE_LABEL|$TUNNEL_LABEL|$HEALTH_LABEL" || echo "No Gemini Bridge LaunchAgents loaded."
        echo "--- Local listeners ---"
        lsof -nP -iTCP:47645-47655 -sTCP:LISTEN 2>/dev/null || echo "No local listeners on 47645-47655."
        ;;
    logs)
        tail -n 30 -f "$HOME/Library/Logs/gemini-bridge-serve.err.log" "$HOME/Library/Logs/gemini-bridge-tunnel.log" "$HOME/Library/Logs/gemini-bridge-health.log"
        ;;
    start)
        launchctl bootstrap "gui/$UID_NUM" "$SERVE_PLIST"
        launchctl bootstrap "gui/$UID_NUM" "$TUNNEL_PLIST"
        launchctl bootstrap "gui/$UID_NUM" "$HEALTH_PLIST"
        sleep 2
        launchctl list | grep "com.local.gemini-bridge" || true
        ;;
    stop)
        launchctl bootout "gui/$UID_NUM/$HEALTH_LABEL" 2>/dev/null || true
        launchctl bootout "gui/$UID_NUM/$TUNNEL_LABEL" 2>/dev/null || true
        launchctl bootout "gui/$UID_NUM/$SERVE_LABEL" 2>/dev/null || true
        echo "Stopped $SERVE_LABEL, $TUNNEL_LABEL, and $HEALTH_LABEL."
        ;;
    restart)
        launchctl bootout "gui/$UID_NUM/$HEALTH_LABEL" 2>/dev/null || true
        launchctl bootout "gui/$UID_NUM/$TUNNEL_LABEL" 2>/dev/null || true
        launchctl bootout "gui/$UID_NUM/$SERVE_LABEL" 2>/dev/null || true
        sleep 1
        launchctl bootstrap "gui/$UID_NUM" "$SERVE_PLIST"
        launchctl bootstrap "gui/$UID_NUM" "$TUNNEL_PLIST"
        launchctl bootstrap "gui/$UID_NUM" "$HEALTH_PLIST"
        sleep 3
        launchctl list | grep "com.local.gemini-bridge" || true
        ;;
    verify)
        ORIGIN="${2:-}"
        ORIGIN="${ORIGIN%/}"
        [[ "$ORIGIN" == https://* ]] || { echo "Usage: manage.sh verify https://your-domain.example" >&2; exit 1; }
        echo "=== GET $ORIGIN/mcp (expect 401 with resource_metadata) ==="
        curl -sS -i --max-time 10 "$ORIGIN/mcp" | head -n 15
        echo "=== GET $ORIGIN/.well-known/oauth-protected-resource/mcp (expect 200) ==="
        curl -sS -i --max-time 10 "$ORIGIN/.well-known/oauth-protected-resource/mcp" | head -n 15
        ;;
    --help|-h|"")
        usage
        [[ -n "$cmd" ]] && exit 0 || exit 1
        ;;
    *)
        echo "Unknown command: $cmd" >&2
        usage >&2
        exit 1
        ;;
esac
