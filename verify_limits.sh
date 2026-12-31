#!/usr/bin/env bash
# Create a temporary sandbox and check its live CPU, memory, and disk limits.
# Exit 0: limits match. Exit 1: limits failed or test failed. Exit 3: no free
# sandbox capacity (another sandbox is running).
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

BIND="${SANDBOX_API_BIND:-$(read_env SANDBOX_API_BIND)}"
case "$BIND" in
  ""|0.0.0.0|::) CONNECT_IP=127.0.0.1 ;;
  *) CONNECT_IP="$BIND" ;;
esac

CURL=(curl -sS --max-time 90)
if [ "$TLS" = "1" ]; then
  # Local check: connect to this host, use the public name for TLS SNI, and
  # skip certificate checks because Caddy uses a local CA.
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

create_sandbox() {
  local http_code
  http_code="$("${CURL[@]}" -o "$TMP_DIR/create.json" -w '%{http_code}' \
    -X POST "$BASE/sandboxes" \
    -H "X-Api-Key: $API_KEY" \
    -H 'Content-Type: application/json' \
    -d '{"ephemeral":true}' || true)"
  if [ "$http_code" = "503" ]; then
    echo "SKIP: no free sandbox capacity. Another sandbox may be running."
    exit 3
  fi
  if [ "$http_code" != "200" ] && [ "$http_code" != "201" ]; then
    echo "FAIL: create sandbox returned HTTP ${http_code:-none}." >&2
    cat "$TMP_DIR/create.json" >&2 || true
    exit 1
  fi
  SID="$(jq -r '.id // empty' "$TMP_DIR/create.json")"
  if [ -z "$SID" ]; then
    echo "FAIL: create sandbox reply has no id." >&2
    exit 1
  fi
}

exec_cmd() {
  local command="$1" timeout_ms="${2:-20000}" attempt=0 http_code
  while [ "$attempt" -lt 3 ]; do
    attempt=$((attempt + 1))
    http_code="$("${CURL[@]}" -o "$TMP_DIR/exec.ndjson" -w '%{http_code}' \
      -X POST "$BASE/sandboxes/$SID/executions" \
      -H "X-Api-Key: $API_KEY" \
      -H 'Content-Type: application/json' \
      -d "$(jq -cn --arg c "$command" --argjson t "$timeout_ms" '{command:$c,timeout_ms:$t}')" || true)"
    if [ "$http_code" = "200" ] &&
      jq -se 'map(select(.type=="exit")) | length > 0' "$TMP_DIR/exec.ndjson" >/dev/null 2>&1; then
      return 0
    fi
    sleep 1
  done
  return 1
}

exec_stdout() {
  jq -rse 'map(select(.type=="stdout")) | map(.data) | join("")' "$TMP_DIR/exec.ndjson"
}

exec_exit_code() {
  jq -rse 'map(select(.type=="exit")) | last | .exit_code // -1' "$TMP_DIR/exec.ndjson"
}

FAILED=0

check_command() {
  local label="$1" command="$2" expected="$3" timeout_ms="${4:-20000}"
  local out rc
  if ! exec_cmd "$command" "$timeout_ms"; then
    echo "FAIL: $label: exec failed or timed out." >&2
    FAILED=1
    return
  fi
  rc="$(exec_exit_code)"
  out="$(exec_stdout | tr -s '[:space:]' ' ' | sed 's/^ //; s/ $//')"
  if [ "$rc" = "0" ] && [ "$out" = "$expected" ]; then
    echo "OK: $label: $out"
  else
    echo "FAIL: $label: got '$out' (exit $rc), want '$expected'." >&2
    FAILED=1
  fi
}

create_sandbox

# These commands run inside the sandbox, not in this shell.
# shellcheck disable=SC2016
CPU_CMD='if [ -r /sys/fs/cgroup/cpu.max ]; then cat /sys/fs/cgroup/cpu.max; else printf "%s %s\n" "$(cat /sys/fs/cgroup/cpu/cpu.cfs_quota_us 2>/dev/null)" "$(cat /sys/fs/cgroup/cpu/cpu.cfs_period_us 2>/dev/null)"; fi'
MEM_CMD='if [ -r /sys/fs/cgroup/memory.max ]; then cat /sys/fs/cgroup/memory.max; else cat /sys/fs/cgroup/memory/memory.limit_in_bytes; fi'
# shellcheck disable=SC2016
DISK_CMD='if command -v fallocate >/dev/null 2>&1; then fallocate -l 4300M /tmp/n8n-limit-test >/dev/null 2>&1 && rc=0 || rc=$?; else dd if=/dev/zero of=/tmp/n8n-limit-test bs=1M count=4300 >/dev/null 2>&1 && rc=0 || rc=$?; fi; rm -f /tmp/n8n-limit-test; if [ "$rc" -ne 0 ]; then echo disk-limit-ok; else echo disk-limit-missing; fi'

check_command "CPU limit (2 cores)" "$CPU_CMD" "200000 100000"
check_command "Memory limit (4 GB)" "$MEM_CMD" "4294967296"
check_command "Disk limit (4 GB writable)" "$DISK_CMD" "disk-limit-ok" 60000

if [ "$FAILED" -ne 0 ]; then
  echo "Sandbox limits check failed." >&2
  exit 1
fi

echo "Sandbox limits: 2 CPU cores, 4 GB RAM, 4 GB disk."
