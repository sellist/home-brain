#!/usr/bin/env bash
set -euo pipefail

SERVICE_NAME="home-kiosk.service"
SERVICE_PATH="/etc/systemd/system/${SERVICE_NAME}"
ENV_PATH="/etc/default/home-kiosk"
# Secrets are written to a separate file so they aren't shown in env or logs.
SECRETS_DEST="/etc/default/home-kiosk-secrets"
AUTOSTART_DIR_NAME=".config/autostart"
DESKTOP_FILE_NAME="home-kiosk.desktop"
ENABLE_DESKTOP_AUTOSTART="${ENABLE_DESKTOP_AUTOSTART:-0}"

if [[ "${1:-}" == "--uninstall" ]]; then
  if [[ "$EUID" -ne 0 ]]; then
    echo "Run uninstall with sudo: sudo $0 --uninstall" >&2
    exit 1
  fi

  TARGET_USER="${KIOSK_USER:-${SUDO_USER:-pi}}"
  TARGET_HOME="$(getent passwd "$TARGET_USER" | cut -d: -f6 || true)"
  DESKTOP_FILE=""
  if [[ -n "${TARGET_HOME}" ]]; then
    DESKTOP_FILE="${TARGET_HOME}/${AUTOSTART_DIR_NAME}/${DESKTOP_FILE_NAME}"
  fi

  systemctl disable --now "$SERVICE_NAME" 2>/dev/null || true
  rm -f "$SERVICE_PATH" "$ENV_PATH" "$SECRETS_DEST"
  if [[ -n "$DESKTOP_FILE" ]]; then
    rm -f "$DESKTOP_FILE"
  fi
  systemctl daemon-reload
  echo "Removed ${SERVICE_NAME}, ${ENV_PATH}, ${SECRETS_DEST}, and desktop autostart file."  
  exit 0
fi

if [[ "$EUID" -ne 0 ]]; then
  echo "Run with sudo: sudo $0" >&2
  exit 1
fi

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LAUNCH_SCRIPT="${REPO_ROOT}/client/open-home-kiosk.sh"
CLIENT_START_SCRIPT="${REPO_ROOT}/client/start-kiosk-client.sh"

# Source caller-supplied secrets file so KIOSK_USER and ROUTER_URL can come
# from .secrets rather than needing to be set as env vars each time.
SECRETS_SRC="${SECRETS_FILE:-}"
if [[ -n "${SECRETS_SRC}" && -f "${SECRETS_SRC}" ]]; then
  set -a
  # shellcheck disable=SC1090
  source "${SECRETS_SRC}"
  set +a
fi

TARGET_USER="${KIOSK_USER:-${SUDO_USER:-pi}}"
TARGET_HOME="$(getent passwd "$TARGET_USER" | cut -d: -f6 || true)"
TARGET_URL="${ROUTER_URL:-http://localhost:8080/home}"

if [[ -z "$TARGET_HOME" ]]; then
  echo "Unable to find home directory for user '$TARGET_USER'." >&2
  exit 1
fi

AUTOSTART_DIR="${TARGET_HOME}/${AUTOSTART_DIR_NAME}"
DESKTOP_FILE="${AUTOSTART_DIR}/${DESKTOP_FILE_NAME}"

if [[ ! -f "$LAUNCH_SCRIPT" ]]; then
  echo "Missing launcher script at ${LAUNCH_SCRIPT}." >&2
  exit 1
fi

if [[ ! -f "$CLIENT_START_SCRIPT" ]]; then
  echo "Missing client startup script at ${CLIENT_START_SCRIPT}." >&2
  exit 1
fi

chmod +x "$LAUNCH_SCRIPT"
chmod +x "$CLIENT_START_SCRIPT"

# Write non-secret runtime env for the systemd unit.
cat >"$ENV_PATH" <<EOF
DISPLAY=:0
XAUTHORITY=${TARGET_HOME}/.Xauthority
SECRETS_FILE=${SECRETS_DEST}
EOF
chmod 644 "$ENV_PATH"

# Write secrets (including ROUTER_URL) to a tightly-permissioned file.
cat >"$SECRETS_DEST" <<EOF
ROUTER_URL=${TARGET_URL}
EOF
chown "$TARGET_USER:$TARGET_USER" "$SECRETS_DEST"
chmod 600 "$SECRETS_DEST"
if [[ -n "${SECRETS_SRC:-}" && -f "${SECRETS_SRC}" ]]; then
  # Append any extra keys from the supplied .secrets that aren't already set.
  grep -v '^\s*#' "${SECRETS_SRC}" | grep -v '^\s*$' >> "$SECRETS_DEST" || true
fi

cat >"$SERVICE_PATH" <<EOF
[Unit]
Description=Home Router Kiosk Launcher
After=network-online.target graphical.target display-manager.service
Wants=network-online.target

[Service]
Type=simple
User=${TARGET_USER}
Group=${TARGET_USER}
EnvironmentFile=${ENV_PATH}
EnvironmentFile=-${SECRETS_DEST}
ExecStartPre=/bin/bash -lc 'for i in {1..60}; do [[ -S /tmp/.X11-unix/X0 ]] && exit 0; sleep 1; done; exit 1'
ExecStart=${CLIENT_START_SCRIPT}
Restart=on-failure
RestartSec=5

[Install]
WantedBy=graphical.target
EOF

if [[ "${ENABLE_DESKTOP_AUTOSTART}" == "1" ]]; then
  mkdir -p "$AUTOSTART_DIR"
  chown "$TARGET_USER:$TARGET_USER" "$AUTOSTART_DIR"

  # Optional desktop-session fallback for Raspberry Pi OS sessions.
  cat >"$DESKTOP_FILE" <<EOF
[Desktop Entry]
Type=Application
Name=Home Kiosk
Comment=Launch home router kiosk on desktop login
Exec=/bin/bash -lc 'SECRETS_FILE=${SECRETS_DEST} ${CLIENT_START_SCRIPT}'
Terminal=false
X-GNOME-Autostart-enabled=true
X-LXDE-Autostart=true
EOF
  chmod 644 "$DESKTOP_FILE"
  chown "$TARGET_USER:$TARGET_USER" "$DESKTOP_FILE"
else
  rm -f "$DESKTOP_FILE"
fi

systemctl daemon-reload
systemctl enable "$SERVICE_NAME"
systemctl restart "$SERVICE_NAME"

echo "Installed ${SERVICE_NAME}."
echo "Boot/start target URL: ${TARGET_URL}"
echo "Secrets written to: ${SECRETS_DEST} (mode 600)"
if [[ "${ENABLE_DESKTOP_AUTOSTART}" == "1" ]]; then
  echo "Desktop autostart file: ${DESKTOP_FILE}"
else
  echo "Desktop autostart disabled (set ENABLE_DESKTOP_AUTOSTART=1 to enable)."
fi
echo "Service status: systemctl status ${SERVICE_NAME}"
echo "If kiosk still does not start, enable Desktop autologin for ${TARGET_USER}."
echo "To uninstall: sudo ${REPO_ROOT}/client/setup-kiosk-autostart.sh --uninstall"
