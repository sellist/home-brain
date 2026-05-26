#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd -- "${SCRIPT_DIR}/.." && pwd)"
cd "${REPO_ROOT}"

if command -v inotifywait >/dev/null 2>&1; then
  echo "info: watch-workspace: using inotify backend" >&2
  ./scripts/update-workspace.sh
  while true; do
    if inotifywait -qq -r -e create -e delete -e moved_to -e moved_from \
      --exclude '(^|/)\.git/|(^|/)node_modules/|(^|/)\.vscode/' .; then
      ./scripts/update-workspace.sh
      continue
    fi

    # If inotify exits unexpectedly (for example watcher limits), degrade to
    # the next available strategy instead of silently exiting.
    status=$?
    if [[ ${status} -eq 130 ]]; then
      exit 0
    fi

    echo "warning: watch-workspace: inotifywait failed (exit ${status}); falling back" >&2
    break
  done
fi

if command -v entr >/dev/null 2>&1; then
  echo "info: watch-workspace: using entr backend" >&2
  ./scripts/update-workspace.sh
  find . -type d | entr -d ./scripts/update-workspace.sh
  exit 0
fi

echo "warning: watch-workspace: inotifywait/entr not found; using polling fallback" >&2
POLL_INTERVAL="${WORKSPACE_POLL_INTERVAL:-2}"
echo "info: watch-workspace: polling every ${POLL_INTERVAL}s" >&2

snapshot() {
  find . -type d \
    ! -path './.git*' \
    ! -path './node_modules*' \
    ! -path './.vscode*' \
    | sort | md5sum | awk '{print $1}'
}

./scripts/update-workspace.sh
last_state="$(snapshot)"

while true; do
  sleep "${POLL_INTERVAL}"
  current_state="$(snapshot)"

  if [[ "${current_state}" != "${last_state}" ]]; then
    ./scripts/update-workspace.sh
    last_state="${current_state}"
  fi
done
