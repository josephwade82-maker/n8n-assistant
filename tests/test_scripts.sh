#!/usr/bin/env bash
# Local and CI tests for the scripts. No real Docker daemon or sandbox is used.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="$(mktemp -d)"
API_PID=""
cleanup() {
  if [ -n "$API_PID" ]; then
    kill "$API_PID" 2>/dev/null || true
    wait "$API_PID" 2>/dev/null || true
  fi
  rm -rf "$WORK"
}
trap cleanup EXIT INT TERM

for command_name in curl jq python3; do
  if ! command -v "$command_name" >/dev/null 2>&1; then
    echo "Missing test command: $command_name" >&2
    exit 1
  fi
done

cp -a "$SCRIPT_DIR/." "$WORK/repo"
rm -rf "$WORK/repo/.git"
cd "$WORK/repo"
chmod +x n8n_setup.sh check_dns.sh smoke_test.sh verify_limits.sh backup.sh watchdog.sh firewall-ufw.sh firecracker/setup-firecracker.sh

FAKE_BIN="$WORK/fake-bin"
mkdir -p "$FAKE_BIN"

cat > "$FAKE_BIN/getent" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = "ahostsv4" ]; then
  case "${FAKE_DNS_MODE:-ok}" in
    ok) echo "${FAKE_DNS_IP:-192.0.2.10} STREAM ${2:-vmservice.local}" ;;
    wrong) echo "192.0.2.99 STREAM ${2:-vmservice.local}" ;;
    missing) exit 2 ;;
  esac
fi
exit 2
EOF
chmod +x "$FAKE_BIN/getent"

cat > "$FAKE_BIN/docker" <<'EOF'
#!/usr/bin/env bash
echo "docker $*" >> "${FAKE_DOCKER_LOG:-/dev/null}"
case "${1:-}" in
  info) exit 0 ;;
  compose)
    if printf '%s\n' "$@" | grep -qx 'logs'; then
      if printf '%s\n' "$@" | grep -q 'sandbox-runner-1'; then
        echo 'disk quota enforcement: ENABLED (pool 6G, per-sandbox 4096M)'
      else
        echo 'runner registered'
      fi
    fi
    exit 0
    ;;
  volume) exit 0 ;;
  run)
    HOST_BACKUP=""
    PREV=""
    for arg in "$@"; do
      if [ "$PREV" = "-v" ]; then
        case "$arg" in
          *:/backup|*:/backup:ro) HOST_BACKUP="${arg%%:/backup*}" ;;
        esac
      fi
      PREV="$arg"
    done
    if printf '%s ' "$@" | grep -q 'tar -czf' && [ -n "$HOST_BACKUP" ]; then
      mkdir -p "$HOST_BACKUP"
      echo "fake backup" > "$HOST_BACKUP/backup-test.tar.gz"
    fi
    exit 0
    ;;
esac
exit 0
EOF
chmod +x "$FAKE_BIN/docker"

echo "== DNS checks =="
PATH="$FAKE_BIN:$PATH" FAKE_DNS_MODE=ok FAKE_DNS_IP=192.0.2.10 \
  bash ./check_dns.sh vmservice.local 192.0.2.10 >/dev/null
set +e
DNS_WRONG="$(PATH="$FAKE_BIN:$PATH" FAKE_DNS_MODE=wrong \
  bash ./check_dns.sh vmservice.local 192.0.2.10 2>&1)"
DNS_WRONG_RC=$?
DNS_MISSING="$(PATH="$FAKE_BIN:$PATH" FAKE_DNS_MODE=missing \
  bash ./check_dns.sh vmservice.local 192.0.2.10 2>&1)"
DNS_MISSING_RC=$?
set -e
if [ "$DNS_WRONG_RC" -ne 1 ] || ! grep -q 'Add an A record' <<< "$DNS_WRONG"; then
  echo "FAIL: wrong-IP DNS output is wrong." >&2
  exit 1
fi
if [ "$DNS_MISSING_RC" -ne 1 ] || ! grep -q 'does not resolve' <<< "$DNS_MISSING"; then
  echo "FAIL: missing-name DNS output is wrong." >&2
  exit 1
fi
echo "OK: check_dns.sh"

cat > "$WORK/mock_api.py" <<'PY'
import json
import os
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PORT = int(sys.argv[1])


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def send_json(self, code, obj):
        data = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        if self.path == "/healthz":
            self.send_json(200, {"status": "ok"})
        else:
            self.send_json(404, {"error": "not_found"})

    def do_POST(self):
        length = int(self.headers.get("Content-Length", "0") or 0)
        raw = self.rfile.read(length) if length else b""
        if self.path == "/sandboxes":
            if os.environ.get("MOCK_NO_CAPACITY") == "1":
                self.send_json(503, {"error": "no_capacity"})
                return
            self.send_json(201, {"id": "sbx-test-1", "ephemeral": True})
        elif self.path.startswith("/sandboxes/") and self.path.endswith("/executions"):
            command = json.loads(raw).get("command", "")
            if "cpu.max" in command:
                output = "200000 100000\n"
            elif "memory.max" in command:
                output = "4294967296\n"
            elif "fallocate" in command or "dd if=/dev/zero" in command:
                output = "disk-limit-ok\n"
            elif "n8n-smoke-ok" in command:
                output = "n8n-smoke-ok\n"
            else:
                output = "ok\n"
            body = (
                json.dumps({"type": "stdout", "data": output})
                + "\n"
                + json.dumps({"type": "exit", "exit_code": 0})
                + "\n"
            ).encode()
            self.send_response(200)
            self.send_header("Content-Type", "application/x-ndjson")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
        else:
            self.send_json(404, {"error": "not_found"})

    def do_DELETE(self):
        self.send_response(204)
        self.end_headers()


ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
PY

PORT="$(python3 - <<'PY'
import socket
sock = socket.socket()
sock.bind(("127.0.0.1", 0))
print(sock.getsockname()[1])
sock.close()
PY
)"

python3 "$WORK/mock_api.py" "$PORT" &
API_PID=$!
for _ in $(seq 1 30); do
  if [ "$(curl -sS --max-time 1 "http://127.0.0.1:$PORT/healthz" 2>/dev/null || true)" = '{"status":"ok"}' ]; then
    break
  fi
  sleep 0.2
done

echo "== Setup script checks =="
bash ./n8n_setup.sh init >/dev/null
[ -f .env ]
[ "$(stat -c '%a' .env)" = "600" ]
sed -i \
  -e "s/^SANDBOX_API_PORT=.*/SANDBOX_API_PORT=$PORT/" \
  -e "s/^SANDBOX_API_BIND=.*/SANDBOX_API_BIND=127.0.0.1/" \
  -e "s/^VERIFY_SANDBOX_LIMITS=.*/VERIFY_SANDBOX_LIMITS=0/" \
  .env
if ! grep -q '^VERIFY_SANDBOX_LIMITS=0$' .env; then
  echo "VERIFY_SANDBOX_LIMITS=0" >> .env
fi

DOCKER_LOG="$WORK/docker.log"
UP_OUT="$(PATH="$FAKE_BIN:$PATH" FAKE_DOCKER_LOG="$DOCKER_LOG" \
  FAKE_DNS_MODE=ok FAKE_DNS_IP=127.0.0.1 \
  bash ./n8n_setup.sh up 2>&1)"
if ! grep -q "http://vmservice.local:$PORT" <<< "$UP_OUT"; then
  echo "FAIL: up output does not show the n8n URL." >&2
  printf '%s\n' "$UP_OUT" >&2
  exit 1
fi
API_KEY_VALUE="$(sed -n 's/^N8N_SANDBOX_SERVICE_API_KEY=//p' .env)"
if grep -qF "$API_KEY_VALUE" <<< "$UP_OUT"; then
  echo "FAIL: up output leaked the API key." >&2
  exit 1
fi
echo "OK: n8n_setup.sh up (fake Docker)"

PATH="$FAKE_BIN:$PATH" FAKE_DOCKER_LOG="$DOCKER_LOG" \
  FAKE_DNS_MODE=ok FAKE_DNS_IP=127.0.0.1 \
  bash ./n8n_setup.sh verify >/dev/null
echo "OK: n8n_setup.sh verify (fake Docker)"

VERIFY_OUT="$(PATH="$FAKE_BIN:$PATH" FAKE_DOCKER_LOG="$DOCKER_LOG" \
  FAKE_DNS_MODE=ok FAKE_DNS_IP=127.0.0.1 VERIFY_SANDBOX_LIMITS=1 \
  bash ./n8n_setup.sh verify 2>&1)"
if ! grep -q 'Sandbox limits: 2 CPU cores, 4 GB RAM, 4 GB disk.' <<< "$VERIFY_OUT"; then
  echo "FAIL: verify did not run the sandbox limits check." >&2
  printf '%s\n' "$VERIFY_OUT" >&2
  exit 1
fi
echo "OK: n8n_setup.sh verify runs live limits check (mock API)"

echo "== Smoke and limits scripts =="
PATH="$FAKE_BIN:$PATH" FAKE_DNS_MODE=ok FAKE_DNS_IP=127.0.0.1 \
  bash ./smoke_test.sh >/dev/null
bash ./verify_limits.sh >/dev/null
echo "OK: smoke_test.sh and verify_limits.sh (mock API)"

echo "== Watchdog and backup =="
PATH="$FAKE_BIN:$PATH" FAKE_DOCKER_LOG="$DOCKER_LOG" \
  WATCHDOG_MIN_FREE_GB=1 bash ./watchdog.sh >/dev/null
PATH="$FAKE_BIN:$PATH" FAKE_DOCKER_LOG="$DOCKER_LOG" \
  bash ./backup.sh backup "$WORK/backup-test.tar.gz" >/dev/null
[ -f "$WORK/backup-test.tar.gz" ]
PATH="$FAKE_BIN:$PATH" FAKE_DOCKER_LOG="$DOCKER_LOG" \
  bash ./backup.sh restore "$WORK/backup-test.tar.gz" >/dev/null
echo "OK: watchdog.sh, backup.sh"

echo "== Host report =="
REPORT_FILE="$WORK/host-report.log"
PATH="$FAKE_BIN:$PATH" FAKE_DOCKER_LOG="$DOCKER_LOG" \
  FAKE_DNS_MODE=ok FAKE_DNS_IP=127.0.0.1 \
  bash ./host_report.sh "$REPORT_FILE" >/dev/null
[ -f "$REPORT_FILE" ]
[ "$(stat -c '%a' "$REPORT_FILE")" = "600" ]
for expected in \
  'PASS: n8n_setup.sh verify' \
  'Sandbox limits: 2 CPU cores, 4 GB RAM, 4 GB disk.' \
  'exit_code: 0'; do
  if ! grep -qF "$expected" "$REPORT_FILE"; then
    echo "FAIL: host report is missing: $expected" >&2
    exit 1
  fi
done
if grep -qF "$API_KEY_VALUE" "$REPORT_FILE"; then
  echo "FAIL: host report leaked the API key." >&2
  exit 1
fi

# Check redaction of secret values and auth headers in command output.
cp ./smoke_test.sh "$WORK/smoke_test.real.sh"
cat > ./smoke_test.sh <<'EOF'
#!/usr/bin/env bash
api_key="$(sed -n 's/^N8N_SANDBOX_SERVICE_API_KEY=//p' .env)"
echo "X-Api-Key: $api_key"
echo "Authorization: Bearer abc123"
echo "value=$api_key"
echo "https://user:pass@example.test/path"
exit 0
EOF
PATH="$FAKE_BIN:$PATH" FAKE_DOCKER_LOG="$DOCKER_LOG" \
  FAKE_DNS_MODE=ok FAKE_DNS_IP=127.0.0.1 \
  bash ./host_report.sh "$REPORT_FILE" >/dev/null
cp "$WORK/smoke_test.real.sh" ./smoke_test.sh
if grep -qF "$API_KEY_VALUE" "$REPORT_FILE" || grep -qF 'abc123' "$REPORT_FILE" ||
  grep -qF 'user:pass@' "$REPORT_FILE"; then
  echo "FAIL: host report did not redact a secret." >&2
  exit 1
fi
for expected in 'X-Api-Key: [REDACTED]' 'Authorization: [REDACTED]' '://[REDACTED]@'; do
  if ! grep -qF "$expected" "$REPORT_FILE"; then
    echo "FAIL: host report redaction is missing: $expected" >&2
    exit 1
  fi
done
echo "OK: host_report.sh"

echo "== Firecracker dry run =="
grep -q 'VCPUS=2' <<< "$(bash ./firecracker/setup-firecracker.sh --dry-run)"
echo "OK: firecracker/setup-firecracker.sh --dry-run"

echo "All script tests passed."
