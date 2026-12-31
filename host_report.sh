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
mkdir -p "$(dirname "$LOG_FILE")"

TMP_DIR="$(mktemp -d)"
RAW_LOG="$TMP_DIR/raw.log"
cleanup() {
  rm -rf "$TMP_DIR"
}
trap cleanup EXIT INT TERM
umask 077

# Run one check and record the command, time, output, and exit code.
run_check() {
  local label="$1"
  shift
  local rc=0 start
  start="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  {
    echo "=== $label ==="
    echo "command: $*"
    echo "started: $start"
  } >> "$RAW_LOG"
  set +e
  "$@" >> "$RAW_LOG" 2>&1
  rc=$?
  set -e
  {
    echo "exit_code: $rc"
    echo ""
  } >> "$RAW_LOG"
  local result
  case "$rc" in
    0) result="PASS: $label" ;;
    3) result="SKIP: $label (no free sandbox capacity)" ;;
    *) result="FAIL: $label (exit $rc)" ;;
  esac
  echo "$result"
  echo "$result" >> "$TMP_DIR/summary"
  return "$rc"
}

: > "$TMP_DIR/summary"
OVERALL=0
run_check "n8n_setup.sh verify" bash ./n8n_setup.sh verify || {
  rc=$?
  [ "$rc" -eq 3 ] || OVERALL=1
}
run_check "smoke_test.sh" bash ./smoke_test.sh || {
  rc=$?
  [ "$rc" -eq 3 ] || OVERALL=1
}
run_check "verify_limits.sh" bash ./verify_limits.sh || {
  rc=$?
  [ "$rc" -eq 3 ] || OVERALL=1
}

# Build the list of secret values from .env.
SECRETS_FILE="$TMP_DIR/secrets"
if [ -f .env ]; then
  awk -F= '
    /^[A-Za-z_][A-Za-z0-9_]*=/ {
      key = $1
      val = substr($0, length(key) + 2)
      if (toupper(key) ~ /(KEY|TOKEN|SECRET|PASSWORD|PASS)$/ && val != "") {
        print val
      }
    }
  ' .env > "$SECRETS_FILE"
else
  : > "$SECRETS_FILE"
fi
if [ ! -s "$SECRETS_FILE" ]; then
  echo "# no secrets" > "$SECRETS_FILE"
fi

# Replace secret values, auth headers, and URL credentials with [REDACTED].
awk '
  function redact(line, value, placeholder,    out, pos) {
    out = ""
    while ((pos = index(line, value)) > 0) {
      out = out substr(line, 1, pos - 1) placeholder
      line = substr(line, pos + length(value))
    }
    return out line
  }
  # Replace the token after a matched header name ("X-Api-Key: abc" -> "[REDACTED]").
  function redact_header(line, name,    low, pos, start, end) {
    low = tolower(line)
    while ((pos = index(low, name)) > 0) {
      start = pos + length(name)
      while (start <= length(line) && substr(line, start, 1) ~ /[[:space:]]/) start++
      if (substr(line, start, 1) == ":") {
        start++
        while (start <= length(line) && substr(line, start, 1) ~ /[[:space:]]/) start++
        if (start <= length(line)) {
          line = substr(line, 1, start - 1) "[REDACTED]"
          break
        } else {
          break
        }
      } else {
        break
      }
    }
    return line
  }
  FNR == NR {
    if (substr($0, 1, 1) != "#" && $0 != "") secrets[++count] = $0
    next
  }
  {
    line = $0
    for (i = 1; i <= count; i++) {
      line = redact(line, secrets[i], "[REDACTED]")
    }
    line = redact_header(line, "x-api-key")
    line = redact_header(line, "authorization")
    # URL credentials: scheme://user:pass@host
    sub(/:\/\/[^\/@[:space:]]+:[^\/@[:space:]]+@/, "://[REDACTED]@", line)
    print line
  }
' "$SECRETS_FILE" "$RAW_LOG" > "$LOG_FILE"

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
  cat "$LOG_FILE"
} > "$TMP_DIR/final.log"
mv "$TMP_DIR/final.log" "$LOG_FILE"
chmod 600 "$LOG_FILE"

echo "Saved report: $LOG_FILE"
echo "Review the file before you share it. It can contain host IPs and names."
if [ "$OVERALL" -ne 0 ]; then
  exit 1
fi
