#!/usr/bin/env bash
set -euo pipefail

# ---------------------------------------------------------------------------
# deploy-pi-kiosk.sh
# Deploys this repo to a Raspberry Pi and installs the kiosk autostart service.
#
# Usage:
#   ./client/deploy-pi-kiosk.sh [--secrets /path/to/.secrets] [pi_user@pi_host]
#
# Defaults:
#   PI_HOST      - required (set env var or pass as positional arg)
#   PI_USER      - pi  (override with env var)
#   PI_APP_DIR   - /home/pi/home-network-brain
#   SECRETS_FILE - .secrets (relative to repo root, if it exists)
# ---------------------------------------------------------------------------

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# --- Argument parsing -------------------------------------------------------
POSITIONAL=()
SECRETS_ARG=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --secrets)
      SECRETS_ARG="${2:?--secrets requires a file path}"
      shift 2
      ;;
    -*)
      echo "Unknown option: $1" >&2
      echo "Usage: $0 [--secrets /path/to/.secrets] [pi_user@pi_host]" >&2
      exit 1
      ;;
    *)
      POSITIONAL+=("$1")
      shift
      ;;
  esac
done

# --- Resolve connection target ----------------------------------------------
if [[ ${#POSITIONAL[@]} -gt 0 ]]; then
  PI_TARGET="${POSITIONAL[0]}"
  if [[ "$PI_TARGET" == *@* ]]; then
    PI_USER="${PI_TARGET%%@*}"
    PI_HOST="${PI_TARGET##*@}"
  else
    PI_HOST="$PI_TARGET"
    PI_USER="${PI_USER:-pi}"
  fi
else
  PI_HOST="${PI_HOST:?Set PI_HOST or pass pi_user@pi_host as first argument}"
  PI_USER="${PI_USER:-pi}"
fi

PI_APP_DIR="${PI_APP_DIR:-/home/${PI_USER}/home-network-brain}"

# --- Resolve secrets file ---------------------------------------------------
# Priority: --secrets arg > env SECRETS_FILE > repo-root .secrets
if [[ -n "$SECRETS_ARG" ]]; then
  SECRETS_FILE="$(realpath "$SECRETS_ARG")"
elif [[ -n "${SECRETS_FILE:-}" ]]; then
  SECRETS_FILE="$(realpath "${SECRETS_FILE}")"
elif [[ -f "${REPO_ROOT}/.secrets" ]]; then
  SECRETS_FILE="${REPO_ROOT}/.secrets"
else
  SECRETS_FILE=""
fi

if [[ -n "$SECRETS_FILE" && ! -f "$SECRETS_FILE" ]]; then
  echo "Secrets file not found: ${SECRETS_FILE}" >&2
  exit 1
fi

# --- Sanity checks ----------------------------------------------------------
if ! command -v rsync >/dev/null 2>&1; then
  echo "rsync is required on this machine. Install it and retry." >&2
  exit 1
fi

echo "--- deploy-pi-kiosk ---"
echo "Target : ${PI_USER}@${PI_HOST}:${PI_APP_DIR}"
echo "Secrets: ${SECRETS_FILE:-none}"
echo ""

# --- Ensure remote directory exists -----------------------------------------
ssh "${PI_USER}@${PI_HOST}" "mkdir -p '${PI_APP_DIR}'"

# --- Sync repo to Pi (exclude secrets and git history) ---------------------
rsync -az --delete \
  --exclude='.git/' \
  --exclude='.secrets' \
  --exclude='node_modules/' \
  --exclude='.logs/' \
  --exclude='*.pid' \
  "${REPO_ROOT}/" \
  "${PI_USER}@${PI_HOST}:${PI_APP_DIR}/"

echo "Repo synced."

# --- Copy secrets file to Pi ------------------------------------------------
if [[ -n "$SECRETS_FILE" ]]; then
  scp "$SECRETS_FILE" "${PI_USER}@${PI_HOST}:${PI_APP_DIR}/.secrets"
  ssh "${PI_USER}@${PI_HOST}" "chmod 600 '${PI_APP_DIR}/.secrets'"
  echo "Secrets copied."
fi

# --- Make scripts executable on Pi ------------------------------------------
ssh "${PI_USER}@${PI_HOST}" \
  "chmod +x '${PI_APP_DIR}/client/open-home-kiosk.sh' '${PI_APP_DIR}/client/start-kiosk-client.sh' '${PI_APP_DIR}/client/setup-kiosk-autostart.sh'"

# --- Run autostart installer on Pi ------------------------------------------
echo "Installing kiosk autostart service on Pi..."
if [[ -n "$SECRETS_FILE" ]]; then
  REMOTE_SECRETS="${PI_APP_DIR}/.secrets"
  ssh -t "${PI_USER}@${PI_HOST}" \
    "sudo SECRETS_FILE='${REMOTE_SECRETS}' '${PI_APP_DIR}/client/setup-kiosk-autostart.sh'"
else
  ssh -t "${PI_USER}@${PI_HOST}" \
    "sudo '${PI_APP_DIR}/client/setup-kiosk-autostart.sh'"
fi

echo ""
echo "Done. Kiosk service installed and will start on next boot."
echo "Check status: ssh ${PI_USER}@${PI_HOST} systemctl status home-kiosk.service"
