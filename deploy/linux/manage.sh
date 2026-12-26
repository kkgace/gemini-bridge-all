#!/usr/bin/env bash
set -euo pipefail

SERVE_UNIT="gemini-bridge-serve.service"
TUNNEL_UNIT="gemini-bridge-tunnel.service"
HEALTH_UNIT="gemini-bridge-health.service"

usage() {
    cat <<'EOF'
Usage: manage.sh <command> [args]

Commands:
  status                 Show systemd --user status and local listening port
  logs                   Follow journalctl logs for serve & tunnel services
  start                  Start both user services
  stop                   Stop both user services
  restart                Restart both user services
  verify <origin_url>    Test public HTTPS /mcp and OAuth metadata endpoints
EOF
}

cmd="${1:-}"
case "$cmd" in
    status)
        systemctl --user --no-pager --full status "$SERVE_UNIT" "$TUNNEL_UNIT" "$HEALTH_UNIT" || true
        echo "--- Local listeners ---"
        if command -v ss >/dev/null 2>&1; then
            ss -tlnp | grep -E "4764[5-9]|4765[0-5]" || echo "No local listeners on 47645-47655."
        else
            lsof -nP -iTCP:47645-47655 -sTCP:LISTEN 2>/dev/null || echo "No local listeners on 47645-47655."
        fi
        ;;
    logs)
        journalctl --user -u "$SERVE_UNIT" -u "$TUNNEL_UNIT" -u "$HEALTH_UNIT" -n 50 -f
        ;;
    start)
        systemctl --user start "$SERVE_UNIT" "$TUNNEL_UNIT" "$HEALTH_UNIT"
        sleep 2
        systemctl --user --no-pager status "$SERVE_UNIT" "$TUNNEL_UNIT" "$HEALTH_UNIT" || true
        ;;
    stop)
        systemctl --user stop "$HEALTH_UNIT" "$TUNNEL_UNIT" "$SERVE_UNIT"
        echo "Stopped $SERVE_UNIT, $TUNNEL_UNIT, and $HEALTH_UNIT."
        ;;
    restart)
        systemctl --user restart "$SERVE_UNIT" "$TUNNEL_UNIT" "$HEALTH_UNIT"
        sleep 2
        systemctl --user --no-pager status "$SERVE_UNIT" "$TUNNEL_UNIT" "$HEALTH_UNIT" || true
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
