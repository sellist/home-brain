#!/usr/bin/env bash
set -euo pipefail

# Run this on tayne to install a post-receive hook in the bare git repo.
BARE_REPO="${BARE_REPO:-/srv/git/home-network-brain.git}"
APP_DIR="${APP_DIR:-/srv/home-network-brain/app}"
BRANCH="${BRANCH:-main}"

info() {
  echo "info: install-tayne-hook: $*"
}

error() {
  echo "error: install-tayne-hook: $*" >&2
}

if [[ ! -d "${BARE_REPO}" ]]; then
  error "bare repo not found at ${BARE_REPO}"
  error "create it first: git init --bare ${BARE_REPO}"
  exit 1
fi

if [[ ! -d "${APP_DIR}/.git" ]]; then
  error "app checkout not found at ${APP_DIR}"
  error "create it first: git clone ${BARE_REPO} ${APP_DIR}"
  exit 1
fi

HOOK_FILE="${BARE_REPO}/hooks/post-receive"

cat > "${HOOK_FILE}" <<'HOOK'
#!/usr/bin/env bash
set -euo pipefail

APP_DIR="${APP_DIR:-/srv/home-network-brain/app}"
BRANCH="${BRANCH:-main}"
DEPLOY_SCRIPT="${APP_DIR}/scripts/deploy-tayne.sh"

while read -r oldrev newrev refname; do
  if [[ "${refname}" == "refs/heads/${BRANCH}" ]]; then
    APP_DIR="${APP_DIR}" BRANCH="${BRANCH}" "${DEPLOY_SCRIPT}"
  fi
done
HOOK

chmod +x "${HOOK_FILE}"
info "installed ${HOOK_FILE}"
