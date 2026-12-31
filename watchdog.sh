#!/usr/bin/env bash
# Health watchdog for the n8n sandbox host.
# Checks API health, runner registration, disk quota, and free disk.
# Exit 0: all checks pass. Exit 1: at least one check failed.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")"

ENV_FILE=.env
read_env() {
  [ -f "$ENV_FILE" ] || return 0
  sed -n "s/^$1=//p" "$ENV_FILE" | tail -n 1
}

PORT="${SANDBOX_API_PORT:-$(read_env SANDBOX_API_PORT)}"
PORT="${PORT:-3200}"
HOSTNAME="${SANDBOX_HOSTNAME:-$(read_env SANDBOX_HOSTNAME)}"
HOSTNAME="${HOSTNAME:-vmservice.local}"
TLS="${SANDBOX_TLS:-$(read_env SANDBOX_TLS)}"
TLS="${TLS:-0}"
MIN_FREE_GB="${WATCHDOG_MIN_FREE_GB:-10}"
BIND="${SANDBOX_API_BIND:-$(read_env SANDBOX_API_BIND)}"
case "$BIND" in
  ""|0.0.0.0|::) CONNECT_IP=127.0.0.1 ;;
  *) CONNECT_IP="$BIND" ;;
esac

FAIL=0
ok() { echo "OK: $1"; }
bad() { echo "FAIL: $1" >&2; FAIL=1; }

health_url() {
  if [ "$TLS" = "1" ]; then
    printf '%s' "https://$HOSTNAME:$PORT/healthz"
  else
    printf '%s' "http://$CONNECT_IP:$PORT/healthz"
  fi
}

get_health() {
  if [ "$TLS" = "1" ]; then
    curl -ksS --max-time 10 --resolve "$HOSTNAME:$PORT:$CONNECT_IP" \
      "https://$HOSTNAME:$PORT/healthz" 2>/dev/null | tr -d '[:space:]' || true
  else
    curl -sS --max-time 10 "http://$CONNECT_IP:$PORT/healthz" 2>/dev/null | tr -d '[:space:]' || true
  fi
}

HEALTH="$(get_health)"
if [ "$HEALTH" = '{"status":"ok"}' ]; then
  ok "sandbox API is healthy at $(health_url)"
else
  bad "sandbox API health at $(health_url) returned '${HEALTH:-no reply}'"
fi

if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
  COMPOSE=(docker compose)
  if [ "$TLS" = "1" ]; then
    COMPOSE+=(-f compose.yml -f compose.tls.yml)
  fi
  API_LOGS="$("${COMPOSE[@]}" logs sandbox-api 2>/dev/null || true)"
  if printf '%s\n' "$API_LOGS" | grep -ci 'runner registered' >/dev/null; then
    ok "runner is registered"
  else
    bad "runner is not registered in sandbox-api logs"
  fi
  RUNNER_LOGS="$("${COMPOSE[@]}" logs sandbox-runner-1 2>/dev/null || true)"
  if printf '%s\n' "$RUNNER_LOGS" | grep -ci 'disk quota enforcement: ENABLED' >/dev/null; then
    ok "sandbox disk quota is enabled"
  else
    bad "sandbox disk quota is not confirmed (check docker compose logs sandbox-runner-1)"
  fi
else
  bad "cannot reach the Docker daemon"
fi

FREE_KB="$(df -Pk . | awk 'NR==2 {print $4}')"
if [ -n "$FREE_KB" ] && [ "$FREE_KB" -ge $((MIN_FREE_GB * 1024 * 1024)) ]; then
  ok "free disk is at least ${MIN_FREE_GB} GB"
else
  bad "free disk is below ${MIN_FREE_GB} GB"
fi

exit "$FAIL"
