#!/usr/bin/env bash
set -euo pipefail

# Run this on remote to install a post-receive hook in the bare git repo.
BARE_REPO="${BARE_REPO:-/srv/git/home-network-brain.git}"
APP_DIR="${APP_DIR:-/srv/home-network-brain/app}"
BRANCH="${BRANCH:-main}"
SECRETS_FILE="${SECRETS_FILE:-${APP_DIR}/.secrets}"
DEPLOY_BRANCHES="${DEPLOY_BRANCHES:-main develop}"

info() {
  echo "info: install-server-hook: $*"
}

error() {
  echo "error: install-server-hook: $*" >&2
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

BARE_REPO="${GIT_DIR:-/srv/git/home-network-brain.git}"

# Clear hook-specific git vars so deploy script operates on APP_DIR checkout.
unset GIT_DIR
unset GIT_WORK_TREE

APP_DIR="${APP_DIR:-/srv/home-network-brain/app}"
BRANCH="${BRANCH:-main}"
SECRETS_FILE="${SECRETS_FILE:-${APP_DIR}/.secrets}"
DEPLOY_BRANCHES="${DEPLOY_BRANCHES:-main develop}"
DEPLOY_SCRIPT="${APP_DIR}/scripts/deploy-server.sh"
ZERO_SHA="0000000000000000000000000000000000000000"

if [[ -f "${SECRETS_FILE}" ]]; then
  set -a
  # shellcheck disable=SC1090
  source "${SECRETS_FILE}"
  set +a
fi

while read -r oldrev newrev refname; do
  for branch in ${DEPLOY_BRANCHES}; do
    if [[ "${refname}" == "refs/heads/${branch}" ]]; then
      # Ignore branch-delete events; deploy only on actual commit updates.
      if [[ "${newrev}" == "${ZERO_SHA}" ]]; then
        continue
      fi

      if ! git --git-dir="${BARE_REPO}" cat-file -e "${newrev}:scripts/deploy-server.sh" 2>/dev/null; then
        echo "error: post-receive: missing scripts/deploy-server.sh in commit ${newrev}" >&2
        continue
      fi

      APP_DIR="${APP_DIR}" BRANCH="${branch}" DEPLOY_COMMIT="${newrev}" \
        bash <(git --git-dir="${BARE_REPO}" show "${newrev}:scripts/deploy-server.sh")
      break
    fi
  done
done
HOOK

chmod +x "${HOOK_FILE}"
info "installed ${HOOK_FILE}"
