#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd -- "${SCRIPT_DIR}/.." && pwd)"
cd "${REPO_ROOT}"

error() {
  echo "error: bootstrap-workspace: $*" >&2
}

info() {
  echo "info: bootstrap-workspace: $*"
}

ensure_watcher_running() {
  if pgrep -f "[w]atch-workspace.sh" >/dev/null 2>&1; then
    info "workspace watcher already running"
    return 0
  fi

  local log_file="${HOME}/.cache/home-workspace/watch-workspace.log"
  mkdir -p "$(dirname -- "${log_file}")"

  nohup ./scripts/watch-workspace.sh >>"${log_file}" 2>&1 &
  info "started workspace watcher in background (pid $!)"
}

STATE_FILE="${WORKSPACE_BOOTSTRAP_STATE:-$HOME/.cache/home-workspace/bootstrap-v1.done}"
mkdir -p "$(dirname -- "${STATE_FILE}")"

# Always ensure scripts are executable.
chmod +x ./scripts/*.sh

if [[ -f "${STATE_FILE}" ]]; then
  ensure_watcher_running
  info "already initialized for this machine (${STATE_FILE})"
  exit 0
fi

if command -v inotifywait >/dev/null 2>&1 || command -v entr >/dev/null 2>&1; then
  ensure_watcher_running
  info "watch dependency already present"
  date -Iseconds > "${STATE_FILE}"
  exit 0
fi

install_ok=0

if command -v apt-get >/dev/null 2>&1; then
  if sudo -n true >/dev/null 2>&1; then
    info "installing inotify-tools via apt-get"
    sudo apt-get update
    sudo apt-get install -y inotify-tools
    install_ok=1
  else
    error "apt-get found but passwordless sudo unavailable; cannot auto-install inotify-tools"
  fi
elif command -v dnf >/dev/null 2>&1; then
  if sudo -n true >/dev/null 2>&1; then
    info "installing inotify-tools via dnf"
    sudo dnf install -y inotify-tools
    install_ok=1
  else
    error "dnf found but passwordless sudo unavailable; cannot auto-install inotify-tools"
  fi
elif command -v yum >/dev/null 2>&1; then
  if sudo -n true >/dev/null 2>&1; then
    info "installing inotify-tools via yum"
    sudo yum install -y inotify-tools
    install_ok=1
  else
    error "yum found but passwordless sudo unavailable; cannot auto-install inotify-tools"
  fi
elif command -v pacman >/dev/null 2>&1; then
  if sudo -n true >/dev/null 2>&1; then
    info "installing inotify-tools via pacman"
    sudo pacman -Sy --noconfirm inotify-tools
    install_ok=1
  else
    error "pacman found but passwordless sudo unavailable; cannot auto-install inotify-tools"
  fi
elif command -v brew >/dev/null 2>&1; then
  info "installing entr via brew"
  brew install entr
  install_ok=1
else
  error "no supported package manager found for auto-install"
fi

if command -v inotifywait >/dev/null 2>&1 || command -v entr >/dev/null 2>&1; then
  ensure_watcher_running
  info "watch dependency is ready"
  date -Iseconds > "${STATE_FILE}"
  exit 0
fi

if [[ "${install_ok}" -eq 1 ]]; then
  error "auto-install command finished but dependency is still missing"
else
  error "continuing without live watcher dependency; polling fallback will be used"
fi

ensure_watcher_running

exit 0
