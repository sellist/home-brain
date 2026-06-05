#!/usr/bin/env bash
set -euo pipefail

# Deploy the latest branch commit into a working tree on remote and restart router.
APP_DIR="${APP_DIR:-/srv/home-network-brain/app}"
SECRETS_FILE="${SECRETS_FILE:-${APP_DIR}/.secrets}"

if [[ -f "${SECRETS_FILE}" ]]; then
  set -a
  # shellcheck disable=SC1090
  source "${SECRETS_FILE}"
  set +a
fi

BRANCH="${BRANCH:-main}"
REMOTE="${REMOTE:-origin}"
LOG_DIR="${LOG_DIR:-${APP_DIR}/.logs}"
PID_FILE="${PID_FILE:-${APP_DIR}/.router.pid}"
DEPLOY_COMMIT="${DEPLOY_COMMIT:-}"
ROUTER_PORT="${ROUTER_PORT:-5643}"
ROUTER_HOST="${ROUTER_HOST:-0.0.0.0}"
ROUTER_ENTRYPOINT="router/index.js"
SERVER_START_SCRIPT="scripts/start-router.sh"

# When invoked from git hooks, these vars can point at the bare repo and break
# git commands that should run against APP_DIR.
unset GIT_DIR
unset GIT_WORK_TREE

info() {
  echo "info: deploy-server: $*"
}

error() {
  echo "error: deploy-server: $*" >&2
}

stop_router_processes() {
  if [[ -f "${PID_FILE}" ]]; then
    old_pid="$(cat "${PID_FILE}" || true)"
    if [[ -n "${old_pid}" ]] && kill -0 "${old_pid}" >/dev/null 2>&1; then
      info "stopping previous router pid ${old_pid}"
      kill "${old_pid}" >/dev/null 2>&1 || true
    fi
  fi

  # Clean up any stale router instances that might not be tracked in PID_FILE.
  stale_pids="$(pgrep -f 'node .*(router/index\.js|router\.js)' || true)"
  if [[ -n "${stale_pids}" ]]; then
    info "stopping stale router processes: ${stale_pids//$'\n'/ }"
    while IFS= read -r pid; do
      [[ -n "${pid}" ]] && kill "${pid}" >/dev/null 2>&1 || true
    done <<< "${stale_pids}"
  fi
}

if [[ ! -d "${APP_DIR}/.git" ]]; then
  error "missing git repo at ${APP_DIR}"
  exit 1
fi

if ! command -v node >/dev/null 2>&1; then
  error "node is required on the local server to start router/index.js"
  error "install it first, then push again:"
  error "  sudo apt-get update && sudo apt-get install -y nodejs npm"
  error "verify with: node -v && npm -v"
  exit 1
fi

mkdir -p "${LOG_DIR}"

info "fetching ${REMOTE}/${BRANCH}"
git -C "${APP_DIR}" fetch --prune "${REMOTE}"
git -C "${APP_DIR}" checkout "${BRANCH}"
git -C "${APP_DIR}" reset --hard "${REMOTE}/${BRANCH}"

if [[ ! -f "${APP_DIR}/${ROUTER_ENTRYPOINT}" ]]; then
  error "missing router entrypoint at ${APP_DIR}/${ROUTER_ENTRYPOINT}"
  exit 1
fi

if [[ ! -f "${APP_DIR}/${SERVER_START_SCRIPT}" ]]; then
  error "missing server startup script at ${APP_DIR}/${SERVER_START_SCRIPT}"
  exit 1
fi

deployed_rev="$(git -C "${APP_DIR}" rev-parse --short HEAD)"
if [[ -n "${DEPLOY_COMMIT}" ]]; then
  info "deploy triggered by commit ${DEPLOY_COMMIT}"
fi
info "deployed revision ${deployed_rev} on branch ${BRANCH}"

chmod +x "${APP_DIR}/scripts"/*.sh || true
chmod +x "${APP_DIR}/services/test-service/run.sh" || true

stop_router_processes

info "starting router via ${SERVER_START_SCRIPT} on ${ROUTER_HOST}:${ROUTER_PORT}"
cd "${APP_DIR}"
nohup env ROUTER_PORT="${ROUTER_PORT}" ROUTER_HOST="${ROUTER_HOST}" SECRETS_FILE="${SECRETS_FILE}" "${APP_DIR}/${SERVER_START_SCRIPT}" >>"${LOG_DIR}/router.log" 2>&1 &
new_pid="$!"
echo "${new_pid}" > "${PID_FILE}"

sleep 1
if ! kill -0 "${new_pid}" >/dev/null 2>&1; then
  error "router failed to stay running on port ${ROUTER_PORT}"
  error "check log: ${LOG_DIR}/router.log"
  tail -n 40 "${LOG_DIR}/router.log" || true
  exit 1
fi

info "router started with pid ${new_pid} on port ${ROUTER_PORT}"
