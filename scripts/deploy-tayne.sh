#!/usr/bin/env bash
set -euo pipefail

# Deploy the latest branch commit into a working tree on tayne and restart router.
APP_DIR="${APP_DIR:-/srv/home-network-brain/app}"
BRANCH="${BRANCH:-main}"
REMOTE="${REMOTE:-origin}"
LOG_DIR="${LOG_DIR:-${APP_DIR}/.logs}"
PID_FILE="${PID_FILE:-${APP_DIR}/.router.pid}"
DEPLOY_COMMIT="${DEPLOY_COMMIT:-}"

info() {
  echo "info: deploy-tayne: $*"
}

error() {
  echo "error: deploy-tayne: $*" >&2
}

if [[ ! -d "${APP_DIR}/.git" ]]; then
  error "missing git repo at ${APP_DIR}"
  exit 1
fi

if ! command -v node >/dev/null 2>&1; then
  error "node is required on tayne to start router.js"
  exit 1
fi

mkdir -p "${LOG_DIR}"

info "fetching ${REMOTE}/${BRANCH}"
git -C "${APP_DIR}" fetch --prune "${REMOTE}"
git -C "${APP_DIR}" checkout "${BRANCH}"
git -C "${APP_DIR}" reset --hard "${REMOTE}/${BRANCH}"

deployed_rev="$(git -C "${APP_DIR}" rev-parse --short HEAD)"
if [[ -n "${DEPLOY_COMMIT}" ]]; then
  info "deploy triggered by commit ${DEPLOY_COMMIT}"
fi
info "deployed revision ${deployed_rev} on branch ${BRANCH}"

chmod +x "${APP_DIR}/scripts"/*.sh || true
chmod +x "${APP_DIR}/services/test-service/run.sh" || true

if [[ -f "${PID_FILE}" ]]; then
  old_pid="$(cat "${PID_FILE}" || true)"
  if [[ -n "${old_pid}" ]] && kill -0 "${old_pid}" >/dev/null 2>&1; then
    info "stopping previous router pid ${old_pid}"
    kill "${old_pid}" >/dev/null 2>&1 || true
  fi
fi

info "starting router"
cd "${APP_DIR}"
nohup node router.js >>"${LOG_DIR}/router.log" 2>&1 &
new_pid="$!"
echo "${new_pid}" > "${PID_FILE}"

info "router started with pid ${new_pid}"
