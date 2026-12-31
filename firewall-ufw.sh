#!/usr/bin/env bash
# Allow TCP port 3200 on this host only from the n8n host IP, using UFW.
# Run with sudo: sudo ./firewall-ufw.sh <n8n-host-IP> [port]
set -euo pipefail

usage() {
  echo "Usage: sudo ./firewall-ufw.sh <n8n-host-IP> [port]" >&2
  echo "Example: sudo ./firewall-ufw.sh 192.168.100.50 3200" >&2
}

if [ "$(id -u)" -ne 0 ]; then
  echo "Run this script with sudo." >&2
  usage
  exit 1
fi

if [ "$#" -lt 1 ] || [ "$#" -gt 2 ]; then
  usage
  exit 2
fi

N8N_IP="$1"
PORT="${2:-3200}"

if ! grep -Eq '^([0-9]{1,3}\.){3}[0-9]{1,3}$' <<< "$N8N_IP"; then
  echo "Invalid IPv4 address: $N8N_IP" >&2
  exit 2
fi
if ! grep -Eq '^[1-9][0-9]{0,4}$' <<< "$PORT" || [ "$PORT" -gt 65535 ]; then
  echo "Invalid port: $PORT" >&2
  exit 2
fi
if ! command -v ufw >/dev/null 2>&1; then
  echo "ufw is not installed. See README.md for an nftables or firewalld rule." >&2
  exit 1
fi

echo "Allowing TCP port $PORT only from $N8N_IP ..."
ufw allow from "$N8N_IP" to any port "$PORT" proto tcp comment 'n8n sandbox API'
echo
if grep -q 'Default: allow (incoming)' <<< "$(ufw status verbose)"; then
  echo "Warning: UFW allows all incoming ports by default." >&2
  echo "Set a deny default after you allow your SSH port, for example:" >&2
  echo "  sudo ufw allow from <your-IP> to any port 22 proto tcp" >&2
  echo "  sudo ufw default deny incoming" >&2
fi
echo "Current rules:"
ufw status numbered
