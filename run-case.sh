#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"

# Terminal colors
if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
    GREEN='\033[1;32m'
    RED='\033[1;31m'
    CYAN='\033[1;36m'
    RESET='\033[0m'
else
    GREEN=''
    RED=''
    CYAN=''
    RESET=''
fi

fail() {
    printf '%b[FAIL]%b %s\n' "$RED" "$RESET" "$1" >&2
    exit 2
}

usage() {
    echo "Usage:"
    echo "  $0 CASE_ID [URL] [--strict]"
    echo "      [--timeout SECONDS] [--plan FILE]"
}

if [[ "${1:-}" == "--help" || $# -eq 0 ]]; then
    usage
    exit 0
fi

case_id="$1"
shift

target=""
timeout=300
strict=false
plan_path=""
args=()

# Validate case ID
if [[ ! "$case_id" =~ ^[a-zA-Z0-9_-]+$ ]]; then
    fail "Invalid case ID."
fi

case_file=".hercules/cases/$case_id.json"

if [[ ! -f "workspace/$case_file" ]]; then
    fail "Case not found: $case_id"
fi

# Process optional arguments
while [[ $# -gt 0 ]]; do

    case "$1" in

        --strict)
            strict=true
            shift
            ;;

        --timeout)
            timeout="${2:-}"

            if [[ ! "$timeout" =~ ^[1-9][0-9]*$ ]]; then
                fail "Invalid timeout."
            fi

            shift 2
            ;;

        --plan)

            [[ -n "${2:-}" ]] \
                || fail "Missing plan file."

            workspace_root="$(realpath workspace)"

            plan_path="$(
                realpath -e "workspace/$2"
            )" || fail "Plan file not found."

            [[ -f "$plan_path" ]] \
                || fail "Invalid plan file."

            [[ "$plan_path" == "$workspace_root/"* ]] \
                || fail "Plan must be inside workspace."

            plan_path="${plan_path#"$workspace_root/"}"

            shift 2
            ;;

        http://*|https://*)

            [[ -z "$target" ]] \
                || fail "Only one target URL is supported."

            target="$1"
            shift
            ;;

        *)
            fail "Unknown argument: $1"
            ;;

    esac

done

# Build Hercules arguments
if [[ -n "$target" ]]; then
    args+=(--base-url "$target")
fi

if [[ "$strict" == true ]]; then
    args+=(--strict)
fi

if [[ -n "$plan_path" ]]; then
    args+=(--plan "$plan_path")
fi

# Create report directory
stamp="$(date -u +%Y%m%dT%H%M%SZ)-$$"
out="workspace/reports/$stamp-$case_id"

mkdir -p "$out"

# Display run settings
printf '\n%bHEIMDALL | TEST EXECUTION%b\n' "$CYAN" "$RESET"

echo "------------------------------------------------"
printf '%-18s %s\n' "Case:" "$case_id"
printf '%-18s %s\n' "Strict:" "$strict"
printf '%-18s %s\n' "Step timeout:" "${timeout}s"
printf '%-18s %s\n' "Target:" "${target:-Case default}"
printf '%-18s %s\n' "Plan:" "${plan_path:-Automatic}"
printf '%-18s %s\n' "Reports:" "$out"
echo "------------------------------------------------"

# Execute test and preserve original result
if docker compose exec -T -w /work hercules \
    hercules run "$case_file" \
    --mode pure \
    --step-timeout-s "$timeout" \
    --json "${args[@]}" \
    > "$out/result.json" \
    2> "$out/run.log"; then

    rc=0

else

    rc=$?

fi

# Save exit code
printf '%s\n' "$rc" > "$out/exit-code.txt"

# Display execution log
echo
echo "EXECUTION LOG"
echo "------------------------------------------------"

if [[ -s "$out/run.log" ]]; then
    tail -n 30 "$out/run.log"
fi

# Display structured result
echo
echo "TEST RESULT"
echo "------------------------------------------------"

if [[ -s "$out/result.json" ]]; then

    python3 - "$out/result.json" <<'PY' || true
import json
import sys

with open(sys.argv[1], encoding="utf-8") as file:
    data = json.load(file)

for key in ("status", "run_id", "case_id"):
    print(f"{key:15}: {data.get(key, 'N/A')}")
PY

fi

echo
echo "Exit code: $rc"
echo "Reports: $out"
echo "Evidence: workspace/.hercules/runs/"

# Final result
if [[ "$rc" -eq 0 ]]; then

    printf '\n%b[ OK ] Hercules returned a successful exit code.%b\n' \
        "$GREEN" "$RESET"

else

    printf '\n%b[FAIL] Hercules returned exit code %s.%b\n' \
        "$RED" "$rc" "$RESET"

fi

exit "$rc"
