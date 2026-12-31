#!/usr/bin/env bash
set -Eeuo pipefail

cd "$(dirname "$0")"

VERSION="0.1.0"
START_TIME=$SECONDS

# ======================================================
# Terminal colors
# ======================================================

if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
    CYAN='\033[1;36m'
    GREEN='\033[1;32m'
    YELLOW='\033[1;33m'
    RED='\033[1;31m'
    GRAY='\033[0;90m'
    WHITE='\033[1;37m'
    RESET='\033[0m'
else
    CYAN=''
    GREEN=''
    YELLOW=''
    RED=''
    GRAY=''
    WHITE=''
    RESET=''
fi

# ======================================================
# Logging functions
# ======================================================

line() {
    printf '%b%s%b\n' "$GRAY" \
        "----------------------------------------------------------------" \
        "$RESET"
}

section() {
    echo
    printf '%b%s%b\n' "$CYAN" "$1" "$RESET"
    line
}

info() {
    printf '%b[INFO]%b %s\n' "$CYAN" "$RESET" "$1"
}

ok() {
    printf '%b[ OK ]%b %s\n' "$GREEN" "$RESET" "$1"
}

warn() {
    printf '%b[WARN]%b %s\n' "$YELLOW" "$RESET" "$1"
}

error() {
    printf '%b[FAIL]%b %s\n' "$RED" "$RESET" "$1" >&2
}

fail() {
    echo
    error "$1"
    error "HEIMDALL startup aborted."
    exit 1
}

unexpected_error() {
    local rc=$?

    error "Unexpected startup error (exit code: $rc)."
    error "HEIMDALL startup aborted."

    exit "$rc"
}

trap unexpected_error ERR

# ======================================================
# Branding
# ======================================================

banner() {

    printf '%b' "$CYAN"

    cat <<'BANNER'

                 _   _ _____ ___ __  __ ____    _    _     _
  .=========.   | | | | ____|_ _|  \/  |  _ \  / \  | |   | |
 /           \  | |_| |  _|  | || |\/| | | | |/ _ \ | |   | |
|   /-----\   | |  _  | |___ | || |  | | |_| / ___ \| |___| |___
|  <  (O)  >  | |_| |_|_____|___|_|  |_|____/_/   \_\_____|_____|
|   \-----/   |
 \           /   B U I L T  B Y  Y O A V  S E G E V
  \         /
   \_______/     AI-Powered End-to-End Testing Platform
       V

BANNER

    printf '%b' "$RESET"

    printf '%b                 Self-Hosted Edition | v%s%b\n' \
        "$GRAY" "$VERSION" "$RESET"

    echo
    line
}

banner

# ======================================================
# Process arguments
# ======================================================

DEMO_ENABLED=false
COMPOSE=(docker compose)

case "${1:-}" in
    --demo)
        DEMO_ENABLED=true
        COMPOSE+=(--profile demo)
        ;;

    "")
        ;;

    *)
        fail "Usage: ./start.sh [--demo]"
        ;;
esac

# ======================================================
# 01 - Check system prerequisites
# ======================================================

section "[01/07] SYSTEM PREREQUISITES"

if command -v docker >/dev/null 2>&1; then
    ok "Docker is installed"
else
    fail "Docker is not installed."
fi

if docker info >/dev/null 2>&1; then
    ok "Docker engine is reachable"
else
    fail "Docker engine is unavailable or permission was denied."
fi

if docker compose version >/dev/null 2>&1; then
    ok "Docker Compose is available"
else
    fail "Docker Compose V2 is not installed."
fi

if command -v python3 >/dev/null 2>&1; then
    ok "Python 3 is available"
else
    fail "Python 3 is not installed."
fi

# ======================================================
# 02 - Load and validate environment
# ======================================================

section "[02/07] ENVIRONMENT CONFIGURATION"

if [[ ! -f .env ]]; then

    if [[ ! -f .env.example ]]; then
        fail "Both .env and .env.example are missing."
    fi

    cp .env.example .env
    chmod 600 .env

    warn "Created .env from .env.example"

    fail "Configure your AI endpoint in .env and run start.sh again."

fi

# External environment key takes precedence
INHERITED_KEY="${MODEL_API_KEY:-}"

set -a

if ! source .env; then
    set +a
    fail "Unable to load .env."
fi

set +a

if [[ -n "$INHERITED_KEY" ]]; then
    export MODEL_API_KEY="$INHERITED_KEY"
fi

unset INHERITED_KEY

ok "Environment loaded"

# Default configuration
export LLM_AUTH="${LLM_AUTH:-required}"
export LLM_TIER="${LLM_TIER:-floor}"
export LLM_TIMEOUT="${LLM_TIMEOUT:-300}"
export LLM_REQUEST_PARAMS="${LLM_REQUEST_PARAMS:-}"

if [[ -z "$LLM_REQUEST_PARAMS" ]]; then
    export LLM_REQUEST_PARAMS='{}'
fi
export EGRESS_POLICY="${EGRESS_POLICY:-local}"

export HEIMDALL_BIND="${HEIMDALL_BIND:-127.0.0.1}"
export HEIMDALL_PORT="${HEIMDALL_PORT:-7373}"

# Required variables
[[ -n "${LLM_PROVIDER:-}" ]] \
    || fail "LLM_PROVIDER is missing."

[[ -n "${LLM_BASE_URL:-}" ]] \
    || fail "LLM_BASE_URL is missing."

[[ -n "${LLM_MODEL:-}" ]] \
    || fail "LLM_MODEL is missing."

[[ "$LLM_MODEL" != "CHANGE_ME" ]] \
    || fail "Configure LLM_MODEL in .env."

# Model authentication
case "$LLM_AUTH" in

    required)

        if [[ -z "${MODEL_API_KEY:-}" ]]; then
            fail "MODEL_API_KEY is missing. Supply it via the environment or .env."
        fi

        export MODEL_API_KEY

        ok "Model credentials are available"
        ;;

    none)

        unset MODEL_API_KEY

        info "Model authentication is disabled"
        ;;

    *)

        fail "LLM_AUTH must be required or none."
        ;;

esac

# Validate model settings
if ! python3 <<'PY'
import os
import json
from urllib.parse import urlsplit

env = os.environ

url = urlsplit(env["LLM_BASE_URL"])

if (
    url.scheme not in ("http", "https")
    or not url.hostname
    or url.username
    or url.password
    or url.query
    or url.fragment
):
    raise SystemExit("Invalid LLM_BASE_URL")

if env["EGRESS_POLICY"] not in ("local", "hybrid"):
    raise SystemExit("Invalid EGRESS_POLICY")

if env["LLM_TIER"] not in (
    "auto",
    "floor",
    "standard",
    "recommended",
    "comfortable"
):
    raise SystemExit("Invalid LLM_TIER")

if int(env["LLM_TIMEOUT"]) <= 0:
    raise SystemExit("LLM_TIMEOUT must be positive")

port = int(env["HEIMDALL_PORT"])

if not 1 <= port <= 65535:
    raise SystemExit("Invalid HEIMDALL_PORT")

params = json.loads(
    env.get("LLM_REQUEST_PARAMS", "{}")
)

if not isinstance(params, dict):
    raise SystemExit(
        "LLM_REQUEST_PARAMS must be a JSON object"
    )
PY
then
    fail "Model configuration validation failed."
fi

ok "Model configuration validated"

echo

printf '  %-13s %s\n' "Provider:" "$LLM_PROVIDER"
printf '  %-13s %s\n' "Model:" "$LLM_MODEL"
printf '  %-13s %s\n' "Endpoint:" "$LLM_BASE_URL"
printf '  %-13s %s\n' "Tier:" "$LLM_TIER"
printf '  %-13s %s\n' "Timeout:" "${LLM_TIMEOUT}s"
printf '  %-13s %s\n' "Egress:" "$EGRESS_POLICY"
printf '  %-13s %s\n' "Demo:" "$DEMO_ENABLED"

# ======================================================
# 03 - Initialize workspace
# ======================================================

section "[03/07] WORKSPACE INITIALIZATION"

if ! mkdir -p \
    workspace/.hercules/cases \
    workspace/reports; then

    fail "Unable to create workspace directories."
fi

if [[ ! -w workspace/.hercules ]]; then
    fail "Hercules workspace is not writable."
fi

if [[ ! -w workspace/reports ]]; then
    fail "Reports directory is not writable."
fi

ok "Workspace directories exist"
ok "Workspace is writable"

STAMP="$(date -u +%Y%m%dT%H%M%SZ)-$$"

DOCTOR_LOG="workspace/reports/startup-${STAMP}-doctor.log"

# ======================================================
# 04 - Generate Hercules configuration
# ======================================================

section "[04/07] HERCULES CONFIGURATION"

info "Generating runtime configuration..."

if ! python3 <<'PY'
import os
import json
from pathlib import Path
from urllib.parse import urlsplit

env = os.environ

base_url = env["LLM_BASE_URL"]
parsed = urlsplit(base_url)
policy = env["EGRESS_POLICY"]

config = {
    "llm": {
        "provider": env["LLM_PROVIDER"],
        "model": env["LLM_MODEL"],
        "base_url": base_url,
        "tier": env["LLM_TIER"],
        "request_timeout_s": int(
            env["LLM_TIMEOUT"]
        ),
        "request_params": json.loads(
            env["LLM_REQUEST_PARAMS"]
        )
    },

    "decider": {
        "backend": "local"
    },

    "egress": {
        "policy": policy,
        "local_hosts": (
            [parsed.hostname]
            if policy == "local"
            else []
        )
    },

    "telemetry": {
        "enabled": False
    }
}

config["plan"] = {"strict": False}

if env.get("MODEL_API_KEY"):
    config["llm"]["api_key_env"] = "MODEL_API_KEY"

path = Path("workspace/.hercules/config.yaml")

# Write atomically
tmp = path.with_suffix(".tmp")

tmp.write_text(
    json.dumps(config, indent=2) + "\n",
    encoding="utf-8"
)

tmp.chmod(0o644)
tmp.replace(path)

# Verify the generated file can be parsed
with path.open(encoding="utf-8") as file:
    json.load(file)
PY
then
    fail "Hercules configuration generation failed."
fi

[[ -s workspace/.hercules/config.yaml ]] \
    || fail "Generated configuration is missing or empty."

ok "Configuration generated successfully"
ok "Generated configuration syntax validated"

# ======================================================
# 05 - Docker deployment
# ======================================================

section "[05/07] CONTAINER DEPLOYMENT"

info "Validating Docker Compose..."

if "${COMPOSE[@]}" config --quiet; then
    ok "Docker Compose configuration is valid"
else
    fail "Invalid Docker Compose configuration."
fi

info "Checking images and starting containers..."

if ! "${COMPOSE[@]}" up -d \
    --pull missing \
    --force-recreate \
    --wait \
    --wait-timeout 120; then

    docker compose logs --tail 30 hercules || true

    fail "Container deployment failed."
fi

check_container() {

    local service="$1"
    local container_id
    local state

    container_id="$(
        "${COMPOSE[@]}" ps -q "$service"
    )" || fail "Unable to find service: $service"

    [[ -n "$container_id" ]] \
        || fail "Container not found: $service"

    state="$(
        docker inspect \
            --format '{{.State.Status}}' \
            "$container_id"
    )" || fail "Unable to inspect container: $service"

    if [[ "$state" != "running" ]]; then

        "${COMPOSE[@]}" logs --tail 30 \
            "$service" || true

        fail "$service container is in state: $state"

    fi

    ok "$service container is running"
}

check_container hercules

if [[ "$DEMO_ENABLED" == true ]]; then
    check_container qa-demo
fi

echo
"${COMPOSE[@]}" ps

# ======================================================
# 06 - Hercules health checks
# ======================================================

section "[06/07] HEALTH CHECKS"

info "Running Hercules Doctor..."
echo

if docker compose exec -T -w /work hercules \
    hercules doctor --no-cache \
    2>&1 | tee "$DOCTOR_LOG"; then

    echo

    if grep -Eq '^Result:[[:space:]]+WARN' "$DOCTOR_LOG"; then

        warn "Doctor completed with warnings."
        info "No fatal health check failure was reported."

    else

        ok "Hercules Doctor completed successfully"

    fi

else

    error "Hercules Doctor reported a failure."
    info "Health check report: $DOCTOR_LOG"

    fail "Health checks failed."

fi

ok "Health check report saved"

# ======================================================
# 07 - Check web interface
# ======================================================

section "[07/07] WEB INTERFACE"

info "Waiting for the web interface to respond..."

if ! python3 <<'PY'
import os
import time
import urllib.request
import urllib.error

host = os.environ.get(
    "HEIMDALL_BIND",
    "127.0.0.1"
)

if host == "0.0.0.0":
    host = "127.0.0.1"
elif host == "::":
    host = "::1"

if ":" in host:
    host = f"[{host}]"

port = os.environ.get(
    "HEIMDALL_PORT",
    "7373"
)

url = f"http://{host}:{port}/"

opener = urllib.request.build_opener(
    urllib.request.ProxyHandler({})
)

for attempt in range(1, 31):

    try:
        response = opener.open(
            url,
            timeout=2
        )

        if 200 <= response.status < 400:
            print(
                f"Web UI responded with HTTP "
                f"{response.status}"
            )

            response.close()
            raise SystemExit(0)

    except urllib.error.HTTPError as exc:

        if exc.code == 401:
            print("Web UI responded: authentication required")
            raise SystemExit(0)

        print(
            f"Attempt {attempt}/30: "
            f"HTTP {exc.code}"
        )

    except (OSError, urllib.error.URLError) as exc:

        print(
            f"Attempt {attempt}/30: "
            f"waiting for server..."
        )

    time.sleep(2)

raise SystemExit("Web UI is not responding")
PY
then

    docker compose logs --tail 30 hercules || true

    fail "HEIMDALL web interface is unavailable."

fi

ok "Web interface is responding"

# Optional demo health check
if [[ "$DEMO_ENABLED" == true ]]; then

    info "Checking demo application..."

    if python3 <<'PY'
import urllib.request

opener = urllib.request.build_opener(
    urllib.request.ProxyHandler({})
)

with opener.open(
    "http://127.0.0.1:8080/",
    timeout=10
) as response:

    if response.status != 200:
        raise SystemExit("Demo HTTP check failed")

    print("Demo application responded with HTTP 200")
PY
    then

        ok "Demo application is responding"

    else

        fail "Demo application is unavailable."

    fi

fi

# Verify the container stayed running
check_container hercules

# Generate login link
info "Generating one-time UI login link..."

if ! LOGIN_OUTPUT="$(
    docker compose exec -T -w /work hercules \
        hercules ui --print 2>&1
)"; then

    printf '%s\n' "$LOGIN_OUTPUT"

    fail "Unable to generate the UI login link."

fi

if [[ "$LOGIN_OUTPUT" != *"/login?"* ]]; then
    printf '%s\n' "$LOGIN_OUTPUT"
    fail "Hercules did not return a login link."
fi

ok "UI login link generated"

# ======================================================
# Final dashboard
# ======================================================

ELAPSED=$((SECONDS - START_TIME))

echo
line

printf '%b' "$GREEN"

cat <<'READY'

              HEIMDALL IS ONLINE

READY

printf '%b' "$RESET"

line

UI_HOST="$HEIMDALL_BIND"

if [[ "$UI_HOST" == "0.0.0.0" ]]; then
    UI_HOST="localhost"
elif [[ "$UI_HOST" == "::" ]]; then
    UI_HOST="[::1]"
elif [[ "$UI_HOST" == *:* ]]; then
    UI_HOST="[$UI_HOST]"
fi

WEB_UI="http://${UI_HOST}:${HEIMDALL_PORT}"

# Deployment details

printf '%bSYSTEM%b\n' "$CYAN" "$RESET"

printf '  %-20s %s\n' "Status:" "ONLINE"
printf '  %-20s %s\n' "Version:" "$VERSION"
printf '  %-20s %s\n' "Startup duration:" "${ELAPSED}s"

echo

# AI configuration

printf '%bAI ENGINE%b\n' "$CYAN" "$RESET"

printf '  %-20s %s\n' "Provider:" "$LLM_PROVIDER"
printf '  %-20s %s\n' "Model:" "$LLM_MODEL"
printf '  %-20s %s\n' "Endpoint:" "$LLM_BASE_URL"
printf '  %-20s %s\n' "Egress policy:" "$EGRESS_POLICY"
printf '  %-20s %s\n' "Telemetry:" "Disabled"

echo

# Access points

printf '%bACCESS POINTS%b\n' "$CYAN" "$RESET"

printf '  %-20s %s\n' "Web UI:" "$WEB_UI"

if [[ "$DEMO_ENABLED" == true ]]; then
    printf '  %-20s %s\n' \
        "Demo application:" \
        "http://localhost:8080"
fi

echo

# Storage locations

printf '%bREPORTS AND EVIDENCE%b\n' "$CYAN" "$RESET"

printf '  %-20s %s\n' \
    "Reports:" \
    "workspace/reports/"

printf '  %-20s %s\n' \
    "Evidence:" \
    "workspace/.hercules/runs/"

printf '  %-20s %s\n' \
    "Exploration:" \
    "workspace/.hercules/explore/"

printf '  %-20s %s\n' \
    "Doctor report:" \
    "$DOCTOR_LOG"

echo

# Login link

printf '%bLOGIN LINK%b\n' "$CYAN" "$RESET"

printf '%s\n' "$LOGIN_OUTPUT"

if [[ "$HEIMDALL_PORT" != "7373" ]]; then
    warn "Use external port $HEIMDALL_PORT in the login URL."
fi

echo

# Useful commands

printf '%bUSEFUL COMMANDS%b\n' "$CYAN" "$RESET"

printf '  %-20s %s\n' \
    "Stop:" \
    "./stop.sh"

printf '  %-20s %s\n' \
    "Run a test:" \
    "./run-case.sh CASE_ID"

printf '  %-20s %s\n' \
    "View logs:" \
    "docker compose logs -f hercules"

printf '  %-20s %s\n' \
    "New login link:" \
    "docker compose exec hercules hercules ui --print"

echo
line

printf '%bPowered by TestZeus Hercules%b\n' \
    "$GRAY" "$RESET"

line

