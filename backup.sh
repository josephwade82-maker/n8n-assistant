#!/usr/bin/env bash
# Back up and restore the n8n sandbox Docker volumes.
# Usage:
#   ./backup.sh backup [--full] [archive.tar.gz]
#   ./backup.sh restore <archive.tar.gz>
#
# Default backup saves API state and TLS certificates.
# --full also saves the runner Docker data and disk-quota pool (may be large).
# The stack is stopped before backup and after restore is done, it stays stopped.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")"

ENV_FILE=.env
PROJECT=n8n-sandbox
VOL_API="${PROJECT}_sandbox-api-data"
VOL_TLS="${PROJECT}_sandbox-tls"
VOL_DOCKER="${PROJECT}_sandbox-runner-docker"
VOL_POOL="${PROJECT}_sandbox-runner-pool"
HELPER_IMAGE="${BACKUP_HELPER_IMAGE:-alpine:3.20}"

usage() {
  cat <<'EOF'
Usage:
  ./backup.sh backup [--full] [archive.tar.gz]
  ./backup.sh restore <archive.tar.gz>

backup   Stop the stack and write a .tar.gz file. Default name:
         backup-<UTC timestamp>.tar.gz in this folder.
         Default saves sandbox-api-data and sandbox-tls.
         --full adds sandbox-runner-docker and sandbox-runner-pool.
restore  Stop the stack and restore all volumes in the archive.
         Start the stack again with ./n8n_setup.sh up.
EOF
}

require_docker() {
  if ! command -v docker >/dev/null 2>&1; then
    echo "Missing command: docker. Install it first." >&2
    exit 1
  fi
  if ! docker info >/dev/null 2>&1; then
    echo "Cannot connect to the Docker daemon. Fix Docker access and run again." >&2
    exit 1
  fi
}

compose_down() {
  local tls
  tls="$(sed -n 's/^SANDBOX_TLS=//p' "$ENV_FILE" 2>/dev/null | tail -n 1 || true)"
  if [ "$tls" = "1" ]; then
    docker compose -f compose.yml -f compose.tls.yml down --remove-orphans
  else
    docker compose down --remove-orphans
  fi
}

absolute_dir() {
  local dir
  dir="$(cd "$1" && pwd)"
  printf '%s' "$dir"
}

cmd="${1:-}"
case "$cmd" in
  backup)
    shift
    FULL=0
    ARCHIVE=""
    while [ "$#" -gt 0 ]; do
      case "$1" in
        --full) FULL=1 ;;
        -h|--help) usage; exit 0 ;;
        -*) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
        *) ARCHIVE="$1" ;;
      esac
      shift
    done

    require_docker
    if [ ! -f "$ENV_FILE" ]; then
      echo "Missing $ENV_FILE. Run ./n8n_setup.sh init first." >&2
      exit 1
    fi
    if [ -z "$ARCHIVE" ]; then
      ARCHIVE="backup-$(date -u +%Y%m%dT%H%M%SZ).tar.gz"
    fi
    mkdir -p "$(dirname "$ARCHIVE")"
    OUT_DIR="$(absolute_dir "$(dirname "$ARCHIVE")")"
    BASE="$(basename "$ARCHIVE")"

    echo "Stopping the stack for a consistent backup ..."
    compose_down

    MOUNTS=(
      -v "$VOL_API:/vol/sandbox-api-data:ro"
      -v "$VOL_TLS:/vol/sandbox-tls:ro"
    )
    if [ "$FULL" = "1" ]; then
      MOUNTS+=(
        -v "$VOL_DOCKER:/vol/sandbox-runner-docker:ro"
        -v "$VOL_POOL:/vol/sandbox-runner-pool:ro"
      )
      echo "Full backup: includes runner Docker data and disk pool."
    fi

    docker volume create "$VOL_API" >/dev/null
    docker volume create "$VOL_TLS" >/dev/null
    if [ "$FULL" = "1" ]; then
      docker volume create "$VOL_DOCKER" >/dev/null
      docker volume create "$VOL_POOL" >/dev/null
    fi

    docker run --rm "${MOUNTS[@]}" -v "$OUT_DIR:/backup" "$HELPER_IMAGE" \
      tar -czf "/backup/$BASE" -C /vol .
    echo "Backup written to $OUT_DIR/$BASE"
    echo "Start the stack again with: ./n8n_setup.sh up"
    ;;

  restore)
    shift
    if [ "$#" -ne 1 ]; then
      usage >&2
      exit 2
    fi
    ARCHIVE="$1"
    if [ ! -f "$ARCHIVE" ]; then
      echo "Archive not found: $ARCHIVE" >&2
      exit 1
    fi
    require_docker
    if [ ! -f "$ENV_FILE" ]; then
      echo "Missing $ENV_FILE. Run ./n8n_setup.sh init first." >&2
      exit 1
    fi
    OUT_DIR="$(absolute_dir "$(dirname "$ARCHIVE")")"
    BASE="$(basename "$ARCHIVE")"

    echo "Stopping the stack before restore ..."
    compose_down

    for vol in "$VOL_API" "$VOL_TLS" "$VOL_DOCKER" "$VOL_POOL"; do
      docker volume create "$vol" >/dev/null
    done

    docker run --rm \
      -v "$VOL_API:/vol/sandbox-api-data" \
      -v "$VOL_TLS:/vol/sandbox-tls" \
      -v "$VOL_DOCKER:/vol/sandbox-runner-docker" \
      -v "$VOL_POOL:/vol/sandbox-runner-pool" \
      -v "$OUT_DIR:/backup:ro" \
      "$HELPER_IMAGE" \
      tar -xzf "/backup/$BASE" -C /vol
    echo "Restore done from $OUT_DIR/$BASE"
    echo "Start the stack with: ./n8n_setup.sh up"
    ;;

  -h|--help|help|"")
    usage
    ;;

  *)
    usage >&2
    exit 2
    ;;
esac
