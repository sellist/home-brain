#!/usr/bin/env bash
set -euo pipefail

service_name="unknown"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --service)
      service_name="${2:-unknown}"
      shift 2
      ;;
    *)
      shift
      ;;
  esac
done

payload="$(cat)"
escaped_payload="${payload//"/\\\"}"

printf '{"service":"%s","adapter":"script","received":%s}\n' "${service_name}" "${payload:-\"\"}"
