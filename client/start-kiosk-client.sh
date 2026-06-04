#!/usr/bin/env bash
set -euo pipefail

APP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SECRETS_FILE="${SECRETS_FILE:-/etc/default/home-kiosk-secrets}"

# Fallback for manual runs inside the repo checkout.
if [[ ! -f "${SECRETS_FILE}" && -f "${APP_DIR}/.secrets" ]]; then
  SECRETS_FILE="${APP_DIR}/.secrets"
fi

if [[ -f "${SECRETS_FILE}" ]]; then
  set -a
  # shellcheck disable=SC1090
  source "${SECRETS_FILE}"
  set +a
fi

exec "${APP_DIR}/client/open-home-kiosk.sh"
