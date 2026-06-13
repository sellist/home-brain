#!/usr/bin/env bash

set -euo pipefail

if [[ "${EUID}" -ne 0 ]]; then
	echo "Please run as root (sudo)."
	echo "Example: sudo ./6_Zigbee.sh"
	exit 1
fi

if ! command -v docker >/dev/null 2>&1; then
	echo "Docker is not installed. Run setup/debian13/1_basics.sh first."
	exit 1
fi

if ! docker compose version >/dev/null 2>&1; then
	echo "Docker Compose plugin is required. Run setup/debian13/1_basics.sh first."
	exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
SECRETS_FILE="${SECRETS_FILE:-${REPO_ROOT}/.secrets}"

if [[ -f "${SECRETS_FILE}" ]]; then
	set -a
	# shellcheck disable=SC1090
	source "${SECRETS_FILE}"
	set +a
fi

require_setting() {
	local setting_name="$1"
	if [[ -z "${!setting_name:-}" ]]; then
		echo "Missing required setting: ${setting_name}"
		echo "Set it in ${SECRETS_FILE} before running this script."
		exit 1
	fi
}

Z2M_DIR="/opt/zigbee2mqtt"
DATA_DIR="${Z2M_DIR}/data"
COMPOSE_FILE="${Z2M_DIR}/docker-compose.yml"
CFG_FILE="${DATA_DIR}/configuration.yaml"
UDEV_RULE="/etc/udev/rules.d/99-zigbee-sonoff.rules"
DEVICE_LINK="/dev/zigbee-sonoff"

require_setting MQTT_SERVER
require_setting MQTT_USER
require_setting MQTT_PASSWORD
require_setting Z2M_PORT
require_setting MQTT_NETWORK

detect_sonoff_device() {
	if [[ -d /dev/serial/by-id ]]; then
		local found
		found="$(ls -1 /dev/serial/by-id 2>/dev/null | grep -Ei 'sonoff|itead|zigbee' | head -n1 || true)"
		if [[ -n "${found}" ]]; then
			readlink -f "/dev/serial/by-id/${found}"
			return 0
		fi
	fi

	local tty_device
	for tty_device in /dev/ttyUSB* /dev/ttyACM*; do
		if [[ -e "${tty_device}" ]]; then
			echo "${tty_device}"
			return 0
		fi
	done

	return 1
}

echo "Detecting SONOFF Zigbee dongle..."
REAL_DEVICE="$(detect_sonoff_device || true)"

if [[ -z "${REAL_DEVICE}" ]]; then
	echo "No Zigbee USB serial device found."
	echo "Plug in the SONOFF Zigbee 3.0 USB Dongle Plus-E, then re-run this script."
	exit 1
fi

echo "Found Zigbee device: ${REAL_DEVICE}"

echo "Configuring persistent udev symlink: ${DEVICE_LINK}"
cat > "${UDEV_RULE}" <<EOF
SUBSYSTEM=="tty", ATTRS{idVendor}=="10c4", ATTRS{idProduct}=="ea60", SYMLINK+="zigbee-sonoff", GROUP="dialout", MODE="0660"
SUBSYSTEM=="tty", ATTRS{idVendor}=="1a86", ATTRS{idProduct}=="55d4", SYMLINK+="zigbee-sonoff", GROUP="dialout", MODE="0660"
EOF

udevadm control --reload-rules
udevadm trigger
sleep 2

if [[ ! -e "${DEVICE_LINK}" ]]; then
	echo "Warning: ${DEVICE_LINK} was not created yet. Using detected path ${REAL_DEVICE} for now."
	DEVICE_PATH="${REAL_DEVICE}"
else
	DEVICE_PATH="${DEVICE_LINK}"
fi

mkdir -p "${DATA_DIR}"

echo "Writing Zigbee2MQTT configuration at ${CFG_FILE}"
cat > "${CFG_FILE}" <<EOF
homeassistant:
  enabled: true
frontend:
  enabled: true
  port: 8080
mqtt:
  server: ${MQTT_SERVER}
  user: ${MQTT_USER}
  password: ${MQTT_PASSWORD}
serial:
  port: ${DEVICE_PATH}
  adapter: ember
advanced:
  log_level: debug
version: 5
EOF

echo "Creating Docker Compose stack at ${COMPOSE_FILE}"
cat > "${COMPOSE_FILE}" <<EOF
services:
  zigbee2mqtt:
    image: koenkk/zigbee2mqtt:latest
    container_name: zigbee2mqtt
    restart: unless-stopped
    volumes:
      - ${DATA_DIR}:/app/data
      - /run/udev:/run/udev:ro
    ports:
      - "${Z2M_PORT}:8080"
    devices:
      - "${DEVICE_PATH}:${DEVICE_PATH}"
    environment:
      - TZ=UTC
EOF

echo "Starting Zigbee2MQTT container..."
docker compose -f "${COMPOSE_FILE}" up -d

echo "Connecting Zigbee2MQTT to MQTT network ${MQTT_NETWORK}..."
docker network connect "${MQTT_NETWORK}" zigbee2mqtt 2>/dev/null || true

echo
echo "=========================================="
echo "Zigbee gateway setup complete"
echo "Dongle path: ${DEVICE_PATH}"
echo "Zigbee2MQTT frontend: http://$(hostname -I | awk '{print $1}'):${Z2M_PORT}"
echo
echo "Next steps:"
echo "1) In Home Assistant, add MQTT integration if not already configured."
echo "2) Confirm MQTT credentials in ${CFG_FILE}."
echo "3) Open Zigbee2MQTT UI and allow join when pairing devices."
echo "4) For OpenHAB, connect to the same MQTT broker/topics."
echo "=========================================="
