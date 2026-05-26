#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd -- "${SCRIPT_DIR}/.." && pwd)"
cd "${REPO_ROOT}"

if [[ -z "$(git status --porcelain)" ]]; then
  echo "No staged or unstaged changes. Nothing to commit."
  exit 0
fi

echo "Select commit type:"
PS3="Enter choice (or Ctrl+C to cancel): "
select type in feat fix chore docs refactor test perf style build ci revert custom; do
  if [[ -n "${type:-}" ]]; then
    break
  fi
  echo "Invalid choice."
done

if [[ "${type}" == "custom" ]]; then
  read -r -p "Custom type: " type
fi

if [[ -z "${type}" ]]; then
  echo "Commit type cannot be empty."
  exit 1
fi

read -r -p "Commit message summary: " summary
if [[ -z "${summary}" ]]; then
  echo "Commit summary cannot be empty."
  exit 1
fi

read -r -p "Stage all changes and commit now? [y/N]: " confirm
if [[ ! "${confirm}" =~ ^[Yy]$ ]]; then
  echo "Cancelled."
  exit 0
fi

git add -A
git commit -m "${type}: ${summary}"

echo "Commit created."
