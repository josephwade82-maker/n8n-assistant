#!/usr/bin/env bash
# Run the host checks and save the output to a timestamped log file.
# Secret values from .env and common auth headers are redacted.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")"

usage() {
  cat <<'EOF'
Usage: ./host_report.sh [log-file]

Runs these checks and saves their output to a text file:
  ./n8n_setup.sh verify
  ./smoke_test.sh
  ./verify_limits.sh

Default log file: reports/host-report-YYYYMMDD-HHMMSS.log
Secret values from .env are replaced with [REDACTED].
The script never prints secret values.

Options:
  -h, --help  Show this help.

Exit 0: all checks passed or were skipped (no free sandbox slot).
Exit 1: a check failed. The log still has all output.
EOF
}

case "${1:-}" in
  -h|--help|help)
    usage
    exit 0
    ;;
esac

if [ "$#" -gt 1 ]; then
  usage >&2
  exit 2
fi

STAMP="$(date -u +%Y%m%d-%H%M%S)"
LOG_FILE="${1:-reports/host-report-$STAMP.log}"

umask 077
mkdir -p "$(dirname "$LOG_FILE")"

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

# Run one check and record the command, time, output, and exit code.
OVERALL=0
run_check() {
  local label="$1"
  shift
  local rc=0 start result
  start="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  {
    echo "=== $label ==="
    echo "command: $*"
    echo "started: $start"
  } >> "$TMP_DIR/raw.log"
  set +e
  "$@" >> "$TMP_DIR/raw.log" 2>&1
  rc=$?
  set -e
  {
    echo "exit_code: $rc"
    echo ""
  } >> "$TMP_DIR/raw.log"
  case "$rc" in
    0) result="PASS: $label" ;;
    3) result="SKIP: $label (no free sandbox capacity)" ;;
    *) result="FAIL: $label (exit $rc)"; OVERALL=1 ;;
  esac
  echo "$result"
  echo "$result" >> "$TMP_DIR/summary"
}

run_check "n8n_setup.sh verify" bash ./n8n_setup.sh verify
run_check "smoke_test.sh" bash ./smoke_test.sh
run_check "verify_limits.sh" bash ./verify_limits.sh

# Replace secret values from .env, auth header values, and URL credentials.
ENV_FILE=.env
[ -f .env ] || ENV_FILE=/dev/null
awk '
  function redact(line, value, placeholder,    out, pos) {
    out = ""
    while ((pos = index(line, value)) > 0) {
      out = out substr(line, 1, pos - 1) placeholder
      line = substr(line, pos + length(value))
    }
    return out line
  }
  FILENAME == ARGV[1] {
    if (/^[A-Za-z_][A-Za-z0-9_]*=/) {
      key = $0
      sub(/=.*/, "", key)
      val = substr($0, length(key) + 2)
      if (toupper(key) ~ /(KEY|TOKEN|SECRET|PASSWORD|PASS)$/ && val != "") {
        secrets[++count] = val
      }
    }
    next
  }
  {
    line = $0
    for (i = 1; i <= count; i++) {
      line = redact(line, secrets[i], "[REDACTED]")
    }
    low = tolower(line)
    if (match(low, /(x-api-key|authorization)[[:space:]]*:/)) {
      line = substr(line, 1, RSTART + RLENGTH - 1) " [REDACTED]"
    }
    # URL credentials: scheme://user:pass@host
    sub(/:\/\/[^\/@[:space:]]+:[^\/@[:space:]]+@/, "://[REDACTED]@", line)
    print line
  }
' "$ENV_FILE" "$TMP_DIR/raw.log" > "$TMP_DIR/redacted.log"

{
  echo "host report"
  echo "created_utc: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "hostname: $(hostname 2>/dev/null || echo unknown)"
  echo "kernel: $(uname -sr 2>/dev/null || echo unknown)"
  echo "secrets: secret values from .env are replaced with [REDACTED]"
  echo ""
  echo "=== Summary ==="
  cat "$TMP_DIR/summary"
  echo ""
  cat "$TMP_DIR/redacted.log"
} > "$LOG_FILE"
chmod 600 "$LOG_FILE"

echo "Saved report: $LOG_FILE"
echo "Review the file before you share it. It can contain host IPs and names."
if [ "$OVERALL" -ne 0 ]; then
  exit 1
fi
