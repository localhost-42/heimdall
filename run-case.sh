#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

case_id="${1:-}"
target="${2:-}"

if [[ ! "$case_id" =~ ^[a-zA-Z0-9_-]+$ ]]; then
  echo "Usage: bash run-case.sh CASE_ID [http://target]" >&2
  exit 2
fi
if [[ ! -f "workspace/.hercules/cases/$case_id.json" ]]; then
  echo "Case not found: $case_id" >&2
  exit 2
fi

args=()
if [[ -n "$target" ]]; then
  if [[ "$target" != http://* && "$target" != https://* ]]; then
    echo "Target must start with http:// or https://" >&2
    exit 2
  fi
  args+=(--base-url "$target")
fi

stamp="$(date -u +%Y%m%dT%H%M%SZ)-$$"
out="workspace/reports/$stamp-$case_id"
mkdir -p "$out"

set +e
docker compose exec -T -w /work hercules hercules run \
  ".hercules/cases/$case_id.json" \
  --mode pure --egress local --step-timeout-s 300 \
  --json "${args[@]}" \
  > "$out/result.json" 2> "$out/run.log"
rc=$?
set -e

printf '%s\n' "$rc" > "$out/exit-code.txt"
printf 'Case: %s\nExit code: %s\nReports: %s\n' "$case_id" "$rc" "$out"
if [[ -s "$out/run.log" ]]; then
  tail -n 20 "$out/run.log"
fi
if [[ -s "$out/result.json" ]]; then
  jq '{status, run_id, case_id}' "$out/result.json" 2>/dev/null || true
fi
exit "$rc"
