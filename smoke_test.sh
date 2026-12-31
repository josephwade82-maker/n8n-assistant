#!/usr/bin/env bash
# End-to-end smoke test against the running sandbox API.
# Checks DNS (unless --skip-dns), health, create, exec, and delete.
# Exit 0: pass. Exit 1: failure. Exit 3: no free sandbox capacity.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")"

ENV_FILE=.env
read_env() {
  [ -f "$ENV_FILE" ] || return 0
  sed -n "s/^$1=//p" "$ENV_FILE" | tail -n 1
}

require_cmd() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "Missing command: $1. Install it first." >&2
    exit 1
  fi
}

SKIP_DNS=0
if [ "${1:-}" = "--skip-dns" ]; then
  SKIP_DNS=1
elif [ -n "${1:-}" ]; then
  echo "Usage: ./smoke_test.sh [--skip-dns]" >&2
  exit 2
fi

require_cmd curl
require_cmd jq

PORT="${SANDBOX_API_PORT:-$(read_env SANDBOX_API_PORT)}"
PORT="${PORT:-3200}"
HOSTNAME="${SANDBOX_HOSTNAME:-$(read_env SANDBOX_HOSTNAME)}"
HOSTNAME="${HOSTNAME:-vmservice.local}"
TLS="${SANDBOX_TLS:-$(read_env SANDBOX_TLS)}"
TLS="${TLS:-0}"
API_KEY="${N8N_SANDBOX_SERVICE_API_KEY:-$(read_env N8N_SANDBOX_SERVICE_API_KEY)}"

if [ -z "$API_KEY" ]; then
  echo "Missing N8N_SANDBOX_SERVICE_API_KEY. Run ./n8n_setup.sh init." >&2
  exit 1
fi

if [ "$SKIP_DNS" != "1" ] && [ -f check_dns.sh ]; then
  if ! bash ./check_dns.sh; then
    echo "FAIL: DNS check failed. Fix the record above, or run on the n8n host with the host IP." >&2
    exit 1
  fi
fi

BIND="${SANDBOX_API_BIND:-$(read_env SANDBOX_API_BIND)}"
case "$BIND" in
  ""|0.0.0.0|::) CONNECT_IP=127.0.0.1 ;;
  *) CONNECT_IP="$BIND" ;;
esac

CURL=(curl -sS --max-time 60)
if [ "$TLS" = "1" ]; then
  CURL+=(-k --resolve "$HOSTNAME:$PORT:$CONNECT_IP")
  BASE="https://$HOSTNAME:$PORT"
else
  BASE="http://$CONNECT_IP:$PORT"
fi

TMP_DIR="$(mktemp -d)"
SID=""

cleanup() {
  local rc=$?
  trap - EXIT INT TERM
  if [ -n "$SID" ]; then
    "${CURL[@]}" -o /dev/null -X DELETE "$BASE/sandboxes/$SID" \
      -H "X-Api-Key: $API_KEY" >/dev/null 2>&1 || true
  fi
  rm -rf "$TMP_DIR"
  exit "$rc"
}
trap cleanup EXIT INT TERM

echo "Checking sandbox API at $BASE ..."
HEALTH="$("${CURL[@]}" "$BASE/healthz" | tr -d '[:space:]')"
if [ "$HEALTH" != '{"status":"ok"}' ]; then
  echo "FAIL: health returned '$HEALTH'." >&2
  exit 1
fi
echo "OK: health"

HTTP_CODE="$("${CURL[@]}" -o "$TMP_DIR/create.json" -w '%{http_code}' \
  -X POST "$BASE/sandboxes" \
  -H "X-Api-Key: $API_KEY" \
  -H 'Content-Type: application/json' \
  -d '{"ephemeral":true}' || true)"
if [ "$HTTP_CODE" = "503" ]; then
  echo "SKIP: no free sandbox capacity. Another sandbox may be running."
  exit 3
fi
if [ "$HTTP_CODE" != "200" ] && [ "$HTTP_CODE" != "201" ]; then
  echo "FAIL: create sandbox returned HTTP ${HTTP_CODE:-none}." >&2
  cat "$TMP_DIR/create.json" >&2 || true
  exit 1
fi
SID="$(jq -r '.id // empty' "$TMP_DIR/create.json")"
if [ -z "$SID" ]; then
  echo "FAIL: create sandbox reply has no id." >&2
  exit 1
fi
echo "OK: created sandbox $SID"

ATTEMPT=0
GOT_EXIT=""
while [ "$ATTEMPT" -lt 3 ]; do
  ATTEMPT=$((ATTEMPT + 1))
  HTTP_CODE="$("${CURL[@]}" -o "$TMP_DIR/exec.ndjson" -w '%{http_code}' \
    -X POST "$BASE/sandboxes/$SID/executions" \
    -H "X-Api-Key: $API_KEY" \
    -H 'Content-Type: application/json' \
    -d "$(jq -cn --arg c 'echo n8n-smoke-ok' '{command:$c,timeout_ms:20000}')" || true)"
  if [ "$HTTP_CODE" = "200" ] &&
    jq -se 'map(select(.type=="exit")) | length > 0' "$TMP_DIR/exec.ndjson" >/dev/null 2>&1; then
    GOT_EXIT="$(jq -rse 'map(select(.type=="exit")) | last | .exit_code // -1' "$TMP_DIR/exec.ndjson")"
    break
  fi
  sleep 1
done

STDOUT="$(jq -rse 'map(select(.type=="stdout")) | map(.data) | join("")' "$TMP_DIR/exec.ndjson" 2>/dev/null || true)"
STDOUT="$(printf '%s' "$STDOUT" | tr -d '\r\n' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')"
if [ "$GOT_EXIT" != "0" ] || [ "$STDOUT" != "n8n-smoke-ok" ]; then
  echo "FAIL: exec got '$STDOUT' (exit ${GOT_EXIT:-none}), want 'n8n-smoke-ok' (exit 0)." >&2
  exit 1
fi
echo "OK: exec returned n8n-smoke-ok"

echo "Smoke test passed."
