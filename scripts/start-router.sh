#!/usr/bin/env bash
set -euo pipefail

APP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SECRETS_FILE="${SECRETS_FILE:-${APP_DIR}/.secrets}"

if [[ -f "${SECRETS_FILE}" ]]; then
  set -a
  # shellcheck disable=SC1090
  source "${SECRETS_FILE}"
  set +a
fi

ROUTER_HOST="${ROUTER_HOST:-${HOST:-127.0.0.1}}"
ROUTER_PORT="${ROUTER_PORT:-${PORT:-8080}}"

export HOST="${ROUTER_HOST}"
export PORT="${ROUTER_PORT}"

exec node "${APP_DIR}/router/index.js"
