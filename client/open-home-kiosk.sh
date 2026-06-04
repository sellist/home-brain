#!/usr/bin/env bash
set -euo pipefail

# Load secrets file if present (set SECRETS_FILE to override the default path).
SECRETS_FILE="${SECRETS_FILE:-/etc/default/home-kiosk-secrets}"
if [[ -f "${SECRETS_FILE}" ]]; then
  set -a
  # shellcheck disable=SC1090
  source "${SECRETS_FILE}"
  set +a
fi

# Default to the local router home view. Override with ROUTER_URL if needed.
URL="${ROUTER_URL:-http://localhost:8080/home}"

# Wait for X display readiness when running under desktop/systemd startup.
if [[ -n "${DISPLAY:-}" ]] && command -v xset >/dev/null 2>&1; then
  for _ in {1..30}; do
    if xset q >/dev/null 2>&1; then
      break
    fi
    sleep 1
  done
fi

# Disable power saving and screen blanking for kiosk behavior.
if [[ -n "${DISPLAY:-}" ]] && command -v xset >/dev/null 2>&1; then
  xset s off || true
  xset -dpms || true
  xset s noblank || true
fi

# Hide mouse cursor after inactivity when available.
if [[ -n "${DISPLAY:-}" ]] && command -v unclutter >/dev/null 2>&1; then
  unclutter -idle 0.5 -root >/dev/null 2>&1 &
fi

# Use Chromium on Raspberry Pi (package can expose either command name).
if command -v chromium-browser >/dev/null 2>&1; then
  BROWSER="chromium-browser"
elif command -v chromium >/dev/null 2>&1; then
  BROWSER="chromium"
else
  echo "Error: Chromium is not installed. Install chromium-browser first." >&2
  exit 1
fi

exec "$BROWSER" \
  --kiosk \
  --start-fullscreen \
  --incognito \
  --noerrdialogs \
  --disable-infobars \
  --disable-session-crashed-bubble \
  --check-for-update-interval=31536000 \
  "$URL"
