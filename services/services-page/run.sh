#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
services_dir="$(cd "${script_dir}/.." && pwd)"
template_path="${script_dir}/index.html"

if [[ ! -f "${template_path}" ]]; then
  printf '{"status":500,"body":{"error":"missing template","path":"%s"}}\n' "${template_path}"
  exit 0
fi

mapfile -t service_dirs < <(find "${services_dir}" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' | sort)

rows=""
for name in "${service_dirs[@]}"; do
  rows+="<li><code>${name}</code></li>"
done

if [[ -z "${rows}" ]]; then
  rows="<li><em>No services found</em></li>"
fi

template="$(cat "${template_path}")"
html="${template//\{\{SERVICE_ROWS\}\}/${rows}}"

json_escape() {
  local value="$1"
  value="${value//\\/\\\\}"
  value="${value//\"/\\\"}"
  value="${value//$'\n'/\\n}"
  value="${value//$'\r'/}"
  printf '%s' "${value}"
}

escaped_html="$(json_escape "${html}")"
printf '{"status":200,"headers":{"content-type":"text/html; charset=utf-8"},"body":"%s"}\n' "${escaped_html}"
