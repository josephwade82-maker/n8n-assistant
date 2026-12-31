#!/usr/bin/env bash
# Check that SANDBOX_HOSTNAME resolves to the Docker host's LAN IP.
# Shows the exact DNS record, hosts line, or extra_hosts fix on failure.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")"

usage() {
  cat <<'EOF'
Usage: ./check_dns.sh [hostname] [expected-ip]

  hostname     Name to check. Default: SANDBOX_HOSTNAME in .env, or vmservice.local.
  expected-ip  IP the name must resolve to. Default: SANDBOX_API_BIND if it is a
               specific IP, or this host's default LAN IP.

Run on the Docker host with no arguments. To check from the n8n host, pass the
Docker host's LAN IP as the second argument.
EOF
}

if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]; then
  usage
  exit 0
fi

ENV_FILE=.env
read_env() {
  [ -f "$ENV_FILE" ] || return 0
  sed -n "s/^$1=//p" "$ENV_FILE" | tail -n 1
}

host_lan_ip() {
  local ip=""
  if command -v ip >/dev/null 2>&1; then
    ip="$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for (i=1; i<=NF; i++) if ($i=="src") { print $(i+1); exit }}' || true)"
  fi
  if [ -z "$ip" ] && command -v hostname >/dev/null 2>&1; then
    ip="$(hostname -I 2>/dev/null | awk '{print $1}' || true)"
  fi
  printf '%s' "$ip"
}

NAME="${1:-$(read_env SANDBOX_HOSTNAME)}"
NAME="${NAME:-vmservice.local}"

if [ -n "${2:-}" ]; then
  EXPECTED="$2"
elif [ -n "${EXPECTED_IP:-}" ]; then
  EXPECTED="$EXPECTED_IP"
else
  BIND="$(read_env SANDBOX_API_BIND)"
  case "$BIND" in
    ""|0.0.0.0|::) EXPECTED="$(host_lan_ip)" ;;
    *) EXPECTED="$BIND" ;;
  esac
fi

if [ -z "$EXPECTED" ]; then
  echo "Cannot find this host's LAN IP. Pass it as the second argument:" >&2
  echo "  ./check_dns.sh $NAME <docker-host-LAN-IP>" >&2
  exit 2
fi

RESOLVED=""
if command -v getent >/dev/null 2>&1; then
  RESOLVED="$(getent ahostsv4 "$NAME" 2>/dev/null | awk '{print $1}' | sort -u || true)"
  if [ -z "$RESOLVED" ]; then
    RESOLVED="$(getent hosts "$NAME" 2>/dev/null | awk '{print $1}' | sort -u || true)"
  fi
fi

show_fix() {
  cat <<EOF
Fix it with one of these:
  Add an A record on your LAN DNS server:
    Name:   $NAME
    Type:   A
    Value:  $EXPECTED

  Or add this line to /etc/hosts on the n8n host:
    $EXPECTED $NAME

  Or, if n8n runs in a container, add this to the n8n container's extra_hosts setting:
    $NAME:$EXPECTED

Then run this check again. From the n8n host, pass the Docker host IP:
    ./check_dns.sh $NAME $EXPECTED
EOF
}

if [ -n "$RESOLVED" ] && printf '%s\n' "$RESOLVED" | grep -qxF "$EXPECTED"; then
  echo "OK: $NAME resolves to $EXPECTED."
  exit 0
fi

if [ -n "$RESOLVED" ]; then
  echo "FAIL: $NAME resolves to $(printf '%s' "$RESOLVED" | tr '\n' ' '), not $EXPECTED." >&2
else
  echo "FAIL: $NAME does not resolve." >&2
fi
show_fix >&2
exit 1
