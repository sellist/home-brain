#!/usr/bin/env bash
set -euo pipefail

# Regenerate only the "folders" array in .code-workspace while preserving all
# other keys (settings, extensions, launch, tasks, etc.).
WORKSPACE_FILE="${1:-.code-workspace}"

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd -- "${SCRIPT_DIR}/.." && pwd)"
WORKSPACE_PATH="${REPO_ROOT}/${WORKSPACE_FILE}"

error() {
  echo "error: update-workspace: $*" >&2
}

if [[ ! -f "${WORKSPACE_PATH}" ]]; then
  printf '{\n  "folders": [],\n  "settings": {}\n}\n' > "${WORKSPACE_PATH}"
fi


paths=".\n"

if command -v jq >/dev/null 2>&1; then
  folders_json="$(printf "%b" "${paths}" | jq -Rsc 'split("\\n") | map(select(length > 0)) | unique | map({path: .})')"
  tmp_file="$(mktemp)"
  trap 'rm -f "${tmp_file}"' EXIT

  jq --argjson folders "${folders_json}" '.folders = $folders' "${WORKSPACE_PATH}" > "${tmp_file}"

  if cmp -s "${tmp_file}" "${WORKSPACE_PATH}"; then
    echo "No workspace changes needed: ${WORKSPACE_FILE}"
    exit 0
  fi

  mv "${tmp_file}" "${WORKSPACE_PATH}"
  echo "Updated workspace folders in ${WORKSPACE_FILE}"
  exit 0
fi

if command -v python3 >/dev/null 2>&1; then
  PATHS_TEXT="$(printf "%b" "${paths}")" python3 - "${WORKSPACE_PATH}" <<'PY'
import json
import os
import sys

workspace_path = sys.argv[1]
raw_paths = os.environ.get("PATHS_TEXT", "").splitlines()
seen = set()
folders = []
for path in raw_paths:
    path = path.strip()
    if not path or path in seen:
        continue
    seen.add(path)
    folders.append({"path": path})

with open(workspace_path, "r", encoding="utf-8") as f:
    current_text = f.read()
    data = json.loads(current_text)

data["folders"] = folders
new_text = json.dumps(data, indent=2) + "\n"

if current_text == new_text:
    print(f"No workspace changes needed: {workspace_path.split('/')[-1]}")
    raise SystemExit(0)

with open(workspace_path, "w", encoding="utf-8") as f:
    f.write(new_text)

print(f"Updated workspace folders in {workspace_path.split('/')[-1]}")
PY
  exit 0
fi

error "missing dependency: install jq or python3 to update ${WORKSPACE_FILE}"
exit 1
