#!/usr/bin/env bash
# Set up the Firecracker runner and sandbox API on one Ubuntu host.
# Each sandbox is a real Firecracker microVM with 2 vCPUs, 4 GB RAM, and a
# 4 GB writable root filesystem (fixed at snapshot build time).
#
# Requirements: Ubuntu 22.04/24.04 amd64, root, /dev/kvm, nested KVM off,
# Docker, Docker Compose v2, and an XFS data volume with reflink=1 mounted at
# /srv/firecracker.
#
# Usage: sudo ./firecracker/setup-firecracker.sh [--dry-run]
# Run from anywhere. --dry-run prints the steps and changes nothing.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
ROOT_DIR="$PWD"

if [ "${1:-}" = "--dry-run" ]; then
  cat <<'EOF'
Firecracker setup plan (dry run):
  1. Check Ubuntu amd64, root, /dev/kvm, Docker, and XFS reflink on /srv/firecracker.
  2. Create .env with ./n8n_setup.sh init if it is missing.
  3. Download the Firecracker golden-build bundle for N8N_SANDBOX_VERSION.
  4. Install the Firecracker host packages, kernel, and runtime directories.
  5. Build the root filesystem with FIRECRACKER_ROOTFS_SIZE_MB=4096.
  6. Build the golden snapshot with VCPUS=2 and MEM_MIB=4096.
  7. Create local mTLS certificates in .tls (API name: sandbox-api, control: localhost).
  8. Start sandbox-api on host port 3200 with firecracker/compose.api.yml.
  9. Write .firecracker/runner.env with capacity 1, 2 vCPUs, and 4 GB RAM.
 10. Install and start systemd unit n8n-sandbox-firecracker.service.
 11. Print the health URL and the next steps for n8n.
EOF
  exit 0
fi

if [ "${1:-}" != "" ]; then
  echo "Usage: sudo ./firecracker/setup-firecracker.sh [--dry-run]" >&2
  exit 2
fi

if [ "$(id -u)" -ne 0 ]; then
  echo "Run this script with sudo." >&2
  exit 1
fi

if [ ! -e /dev/kvm ]; then
  echo "Missing /dev/kvm. Firecracker needs KVM on the host." >&2
  exit 1
fi

if [ "$(uname -s)" != "Linux" ] || [ "$(uname -m)" != "x86_64" ]; then
  echo "Firecracker needs a Linux amd64 host." >&2
  exit 1
fi

if [ -r /etc/os-release ]; then
  # shellcheck disable=SC1091
  . /etc/os-release
  if [ "${ID:-}" != "ubuntu" ]; then
    echo "Firecracker setup is written for Ubuntu 22.04/24.04. Current OS: ${PRETTY_NAME:-unknown}." >&2
    exit 1
  fi
fi

for command_name in curl jq tar openssl docker systemctl findmnt; do
  if ! command -v "$command_name" >/dev/null 2>&1; then
    echo "Missing command: $command_name. Install it first." >&2
    exit 1
  fi
done
if ! docker info >/dev/null 2>&1; then
  echo "Cannot connect to the Docker daemon. Start Docker and run again." >&2
  exit 1
fi
if ! docker compose version >/dev/null 2>&1; then
  echo "Missing Docker Compose v2." >&2
  exit 1
fi

# Data must be on one dedicated XFS filesystem with reflink=1.
mkdir -p /srv/firecracker/sandboxes
FSTYPE="$(findmnt -no FSTYPE --target /srv/firecracker 2>/dev/null || true)"
if [ "$FSTYPE" != "xfs" ]; then
  echo "/srv/firecracker must be on an XFS filesystem (found: ${FSTYPE:-unknown})." >&2
  echo "Mount a dedicated XFS volume there, for example:" >&2
  echo "  sudo mkfs.xfs /dev/<disk> && sudo mount /dev/<disk> /srv/firecracker" >&2
  exit 1
fi
if command -v xfs_info >/dev/null 2>&1; then
  if ! grep -q 'reflink=1' <<< "$(xfs_info /srv/firecracker 2>/dev/null || true)"; then
    echo "/srv/firecracker must be XFS with reflink=1. Recreate it with: mkfs.xfs -m reflink=1" >&2
    exit 1
  fi
fi

if [ ! -f .env ]; then
  bash ./n8n_setup.sh init
fi
set -a
# shellcheck disable=SC1091
. ./.env
set +a

VERSION="${N8N_SANDBOX_VERSION:-1.21.0}"
API_PORT="${SANDBOX_API_PORT:-3200}"
WORK_DIR="${FIRECRACKER_BUILD_DIR:-$ROOT_DIR/.firecracker-build}"
BUNDLE_TGZ="$WORK_DIR/firecracker-golden-build-${VERSION}.tar.gz"
BUILD_DIR="$WORK_DIR/firecracker-golden-build"
TLS_DIR="$ROOT_DIR/.tls"
RUNNER_DIR="$ROOT_DIR/.firecracker"

echo "1/8 Download the golden-build bundle for version $VERSION ..."
mkdir -p "$WORK_DIR"
if [ ! -f "$BUNDLE_TGZ" ]; then
  curl -fsSL --retry 3 -o "$BUNDLE_TGZ" \
    "https://github.com/n8n-io/n8n-sandbox-service/releases/download/service/v${VERSION}/firecracker-golden-build-${VERSION}.tar.gz"
fi
if [ ! -d "$BUILD_DIR" ]; then
  tar -xzf "$BUNDLE_TGZ" -C "$WORK_DIR"
fi
if [ ! -d "$BUILD_DIR" ]; then
  echo "Expected folder $BUILD_DIR after unpacking the bundle." >&2
  exit 1
fi

echo "2/8 Install Firecracker host packages and CI assets ..."
# install-runner-host.sh exits 3 when nested KVM is still on. Reboot then rerun.
(
  cd "$BUILD_DIR"
  ./scripts/install-runner-host.sh --download-ci-assets
)

echo "3/8 Build root filesystem with 4 GB disk ..."
(
  cd "$BUILD_DIR"
  # shellcheck source=/dev/null
  . /srv/firecracker/ci-assets/manifest.env
  SANDBOX_IMAGE="$(jq -r .sandbox_image.ref MANIFEST.json)"
  env \
    FIRECRACKER_CI_VMLINUX="$FIRECRACKER_CI_VMLINUX" \
    SANDBOX_IMAGE="$SANDBOX_IMAGE" \
    FIRECRACKER_ROOTFS_SIZE_MB=4096 \
    TEMPLATE_DIR=/srv/firecracker/template \
    ./scripts/build-rootfs-template.sh
)

echo "4/8 Build golden snapshot with 2 vCPUs and 4 GB RAM ..."
(
  cd "$BUILD_DIR"
  env VCPUS=2 MEM_MIB=4096 ./scripts/create-golden-snapshot.sh \
    --kernel /srv/firecracker/template/vmlinux \
    --ext4 /srv/firecracker/template/rootfs.ext4 \
    --daemon-bin ./bin/sandbox-daemon \
    --out /srv/firecracker/snapshots
)
ln -sfn snapshot_mem /srv/firecracker/snapshots/mem
ln -sfn snapshot_state /srv/firecracker/snapshots/state
chown root:root /srv/firecracker/template/vmlinux
chmod 0644 /srv/firecracker/template/vmlinux

echo "5/8 Create local mTLS certificates in .tls ..."
mkdir -p "$WORK_DIR"
BOOTSTRAP="$WORK_DIR/bootstrap-mtls.sh"
if [ ! -f "$BOOTSTRAP" ]; then
  curl -fsSL --retry 3 -o "$BOOTSTRAP" \
    https://raw.githubusercontent.com/n8n-io/n8n-sandbox-service/main/scripts/bootstrap-mtls.sh
fi
bash "$BOOTSTRAP" --out-dir "$TLS_DIR" --api-san sandbox-api --control-sans localhost --force

echo "6/8 Start sandbox-api with Docker Compose (host port $API_PORT) ..."
# shellcheck disable=SC2086
# Use the root .env for image and secrets, and firecracker/compose.api.yml for the API.
docker compose --env-file .env -f firecracker/compose.api.yml up -d

echo "7/8 Write runner environment and systemd unit ..."
mkdir -p "$RUNNER_DIR"
chmod 700 "$RUNNER_DIR"
RUNNER_ENV="$RUNNER_DIR/runner.env"

{
  echo "SANDBOX_RUNNER_ID=firecracker-1"
  echo "SANDBOX_RUNNER_LISTEN_ADDR=127.0.0.1:8081"
  echo "SANDBOX_RUNNER_HTTP_BASE_URL=https://localhost:8081"
  echo "SANDBOX_RUNNER_DATA_DIR=/srv/firecracker/sandboxes"
  echo "SANDBOX_RUNNER_CAPACITY_TOTAL=1"
  echo "SANDBOX_RUNNER_VOLUME_CACHE_MAX_BYTES=2147483648"
  echo "SANDBOX_RUNNER_API_GRPC_ADDR=127.0.0.1:9090"
  echo "SANDBOX_RUNNER_API_KEYS=${SANDBOX_API_RUNNER_API_KEY}"
  echo "SANDBOX_RUNNER_REGISTRATION_TOKEN=${SANDBOX_API_RUNNER_REGISTRATION_TOKEN}"
  echo "SANDBOX_RUNNER_REGISTRATION_GRPC_CA_FILE=/tls/runner/ca.crt"
  echo "SANDBOX_RUNNER_REGISTRATION_GRPC_CERT_FILE=/tls/runner/grpc-client.crt"
  echo "SANDBOX_RUNNER_REGISTRATION_GRPC_KEY_FILE=/tls/runner/grpc-client.key"
  echo "SANDBOX_RUNNER_REGISTRATION_GRPC_SERVER_NAME=sandbox-api"
  echo "SANDBOX_RUNNER_CONTROL_GRPC_LISTEN_ADDR=127.0.0.1:9091"
  echo "SANDBOX_RUNNER_CONTROL_GRPC_ADVERTISE_ADDR=127.0.0.1:9091"
  echo "SANDBOX_RUNNER_CONTROL_GRPC_TLS_CERT_FILE=/tls/runner/control-grpc-server.crt"
  echo "SANDBOX_RUNNER_CONTROL_GRPC_TLS_KEY_FILE=/tls/runner/control-grpc-server.key"
  echo "SANDBOX_RUNNER_CONTROL_GRPC_TLS_CLIENT_CA_FILE=/tls/runner/ca.crt"
} > "$RUNNER_ENV"
chmod 600 "$RUNNER_ENV"

SERVICE_FILE=/etc/systemd/system/n8n-sandbox-firecracker.service
cat > "$SERVICE_FILE" <<EOF
[Unit]
Description=n8n sandbox Firecracker runner
After=docker.service network-online.target
Requires=docker.service
Wants=network-online.target

[Service]
Restart=unless-stopped
ExecStartPre=-/usr/bin/docker rm -f n8n-sandbox-firecracker
ExecStart=/usr/bin/docker run --rm --name n8n-sandbox-firecracker \\
  --network host --privileged \\
  --env-file $RUNNER_ENV \\
  -v /srv/firecracker:/srv/firecracker \\
  -v /srv/jailer:/srv/jailer \\
  -v /dev/kvm:/dev/kvm \\
  -v $TLS_DIR/runner:/tls/runner:ro \\
  n8nio/n8n-sandbox-service-runner-firecracker:${VERSION}
ExecStop=/usr/bin/docker stop n8n-sandbox-firecracker

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
docker pull "n8nio/n8n-sandbox-service-runner-firecracker:${VERSION}"
systemctl enable --now n8n-sandbox-firecracker.service

echo "8/8 Wait for the runner and check health ..."
HEALTH=""
for _ in $(seq 1 30); do
  HEALTH="$(curl -fsS --max-time 3 "http://127.0.0.1:${API_PORT}/healthz" 2>/dev/null | tr -d '[:space:]' || true)"
  if [ "$HEALTH" = '{"status":"ok"}' ]; then
    break
  fi
  sleep 2
done
if [ "$HEALTH" != '{"status":"ok"}' ]; then
  echo "Sandbox API is not healthy yet. Check:" >&2
  echo "  docker logs sandbox-api" >&2
  echo "  journalctl -u n8n-sandbox-firecracker -n 100" >&2
  exit 1
fi

RUNNER_READY=0
for _ in $(seq 1 60); do
  if curl -fsSk --max-time 3 https://127.0.0.1:8081/readyz >/dev/null 2>&1; then
    RUNNER_READY=1
    break
  fi
  sleep 2
done
if [ "$RUNNER_READY" != "1" ]; then
  echo "Runner did not answer https://127.0.0.1:8081/readyz in 120 seconds." >&2
  echo "Check: journalctl -u n8n-sandbox-firecracker -n 100" >&2
  exit 1
fi

cat <<EOF

Firecracker sandbox API is running on host port ${API_PORT}.
Each sandbox is a real microVM with 2 vCPUs, 4 GB RAM, and a 4 GB root disk.

Check the runner:
  curl -fsSk https://127.0.0.1:8081/readyz
  docker logs sandbox-api | grep -i runner

Use the same n8n environment values as README.md, with:
  N8N_SANDBOX_SERVICE_URL=http://vmservice.local:${API_PORT}
  N8N_SANDBOX_SERVICE_API_KEY=<value from .env>

Run on this host later:
  ./smoke_test.sh
EOF
