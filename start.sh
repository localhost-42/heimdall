#!/usr/bin/env bash
set -Eeuo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")"

VERSION="0.2.0"
START_TIME=$SECONDS
WARNINGS=0

# Color only in interactive terminals.
if [[ -t 1 && -z "${NO_COLOR:-}" && "${TERM:-}" != dumb ]]; then
    CYAN=$'\033[1;36m'
    GREEN=$'\033[1;32m'
    YELLOW=$'\033[1;33m'
    RED=$'\033[1;31m'
    GRAY=$'\033[0;90m'
    RESET=$'\033[0m'
else
    CYAN='' GREEN='' YELLOW='' RED='' GRAY='' RESET=''
fi

line() {
    printf '%s----------------------------------------------------------------%s\n' "$GRAY" "$RESET"
}
section() {
    printf '\n%s%s%s\n' "$CYAN" "$1" "$RESET"
    line
}
info() { printf '%s[INFO]%s %s\n' "$CYAN" "$RESET" "$1"; }
ok()   { printf '%s[ OK ]%s %s\n' "$GREEN" "$RESET" "$1"; }
warn() {
    WARNINGS=$((WARNINGS + 1))
    printf '%s[WARN]%s %s\n' "$YELLOW" "$RESET" "$1"
}
error() { printf '%s[FAIL]%s %s\n' "$RED" "$RESET" "$1" >&2; }
fail() {
    error "$1"
    error "HEIMDALL startup aborted."
    exit "${2:-1}"
}
unexpected_error() {
    local rc="$1" lineno="$2"
    error "Unexpected failure at line $lineno (exit code $rc)."
    error "HEIMDALL startup aborted."
    exit "$rc"
}
trap 'unexpected_error "$?" "$LINENO"' ERR
trap 'fail "Interrupted." 130' INT
trap 'fail "Terminated." 143' TERM

banner() {
    printf '\n%s' "$CYAN"
    cat <<'BANNER'
                 _   _ _____ ___ __  __ ____    _    _     _
  .=========.   | | | | ____|_ _|  \/  |  _ \  / \  | |   | |
 /           \  | |_| |  _|  | || |\/| | | | |/ _ \ | |   | |
|   /-----\   | |  _  | |___ | || |  | | |_| / ___ \| |___| |___
|  <  (O)  >  | |_| |_|_____|___|_|  |_|____/_/   \_\_____|_____|
|   \-----/   |
 \           /   Built by Yoav Segev
  \         /
   \_______/     AI-Powered End-to-End Testing Platform
       V
BANNER
    printf '%s%s                 Self-Hosted Edition | v%s%s\n\n' \
        "$RESET" "$GRAY" "$VERSION" "$RESET"
    line
}

usage() {
    printf 'Usage: %s [--demo] [--offline] [--rebuild-bifrost] [--recreate] [--help]\n' "$0"
    printf '  --offline          Use already loaded images only.\n'
    printf '  --rebuild-bifrost  Rebuild the Auth image from repository source (requires dependencies).\n'
    printf '  --recreate         Apply changes/recreate during maintenance; can interrupt active tests.\n'
}

DEMO_ENABLED=false
OFFLINE=false
REBUILD_BIFROST=false
RECREATE=false
COMPOSE=(docker compose)
while (( $# )); do
    case "$1" in
        --demo) DEMO_ENABLED=true ;;
        --offline) OFFLINE=true ;;
        --rebuild-bifrost) REBUILD_BIFROST=true ;;
        --recreate) RECREATE=true ;;
        --help|-h) banner; usage; exit 0 ;;
        *) usage; fail "Unknown option." 2 ;;
    esac
    shift
done
if [[ "$OFFLINE" == true && "$REBUILD_BIFROST" == true ]]; then
    fail "--offline and --rebuild-bifrost cannot be combined."
fi
if [[ "$DEMO_ENABLED" == true ]]; then COMPOSE+=(--profile demo); fi
banner

# 01 - Prerequisites
section "[01/07] SYSTEM PREREQUISITES"
command -v docker >/dev/null 2>&1 || fail "Docker is not installed."
ok "Docker is installed"
docker info >/dev/null 2>&1 || fail "Docker engine is unavailable or permission was denied."
ok "Docker engine is reachable"
docker compose version >/dev/null 2>&1 || fail "Docker Compose V2 is not available."
ok "Docker Compose is available"
command -v python3 >/dev/null 2>&1 || fail "Python 3 is not installed."
ok "Python 3 is available"
# The selected CLI options require a Compose release that implements --wait.
compose_help="$(docker compose up --help)" || fail "Unable to read Docker Compose options."
for option in --wait --wait-timeout --pull --force-recreate --no-recreate --no-build; do
    [[ "$compose_help" == *"$option"* ]] || fail "Compose does not support $option; update Docker Compose V2."
done
ok "Required Docker Compose options are available"
command -v flock >/dev/null 2>&1 || fail "flock is required (Ubuntu util-linux)."
[[ -d bifrost ]] || fail "Bifrost directory is missing."
# Serialize concurrent start.sh processes; never delete this lock file.
exec 9>bifrost/.start.lock
flock -n 9 || fail "Another HEIMDALL startup is already in progress."


# 02 - Environment (literal dotenv values, not executable Bash)
section "[02/07] ENVIRONMENT CONFIGURATION"
if [[ ! -f .env ]]; then
    [[ -f .env.example ]] || fail "Both .env and .env.example are missing."
    (umask 077; cp -- .env.example .env)
    chmod 600 .env
    info "Created .env from .env.example."
    fail "Configure the AI endpoint in .env and run start.sh again."
fi
if [[ "$(stat -c '%a' .env 2>/dev/null || true)" != 600 ]]; then
    warn ".env permissions are not 600; use chmod 600 .env if it contains credentials."
fi

# Only recognized configuration names can be imported. Values are NUL-delimited;
# no eval, source, temporary credentials file, or shell command expansion.
# External variables take precedence (including MODEL_API_KEY).
mapfile -d '' -t dotenv_rows < <(python3 - <<'PY'
import re
import sys
from pathlib import Path

allowed = {
    "LLM_PROVIDER", "LLM_BASE_URL", "LLM_MODEL", "LLM_AUTH",
    "LLM_TIER", "LLM_TIMEOUT", "LLM_REQUEST_PARAMS", "EGRESS_POLICY",
    "MODEL_API_KEY", "HEIMDALL_BIND", "HEIMDALL_PORT",
    "HERCULES_DAEMON_ALLOWED_HOSTS",
}
line_pattern = re.compile(r"^\s*(?:export\s+)?([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*)$")

def literal_value(raw):
    if not raw:
        return ""
    if raw[0] not in ("'", '"'):
        return re.split(r"\s+#", raw, maxsplit=1)[0].rstrip()
    quote = raw[0]
    out = []
    i = 1
    while i < len(raw):
        ch = raw[i]
        if ch == quote:
            tail = raw[i + 1:].strip()
            if tail and not tail.startswith("#"):
                raise ValueError("unexpected characters after quoted value")
            return "".join(out)
        if ch == "\\" and i + 1 < len(raw):
            following = raw[i + 1]
            escapes = {"\\": "\\", '"': '"', "n": "\n", "r": "\r", "t": "\t"}
            if quote == "'" and following == "'":
                out.append("'")
                i += 2
                continue
            if quote == '"' and following in escapes:
                out.append(escapes[following])
                i += 2
                continue
        out.append(ch)
        i += 1
    raise ValueError("unterminated quoted value")

try:
    values = {}
    for n, line in enumerate(Path(".env").read_text(encoding="utf-8-sig").splitlines(), 1):
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        match = line_pattern.fullmatch(line)
        if not match:
            raise ValueError(f"line {n}: expected NAME=value")
        name, raw = match.groups()
        if name not in allowed:
            continue
        try:
            val = literal_value(raw)
        except ValueError as exc:
            raise ValueError(f"line {n}: {exc}") from None
        if "\x00" in val or "\n" in val or "\r" in val:
            raise ValueError(f"line {n}: multiline or NUL value is unsupported")
        if name in values:
            raise ValueError(f"line {n}: duplicate setting {name}")
        values[name] = val
    for name, value in values.items():
        sys.stdout.buffer.write(name.encode() + b"\0" + value.encode() + b"\0")
    sys.stdout.buffer.write(b"__HEIMDALL_ENV_COMPLETE__\0")
except (OSError, UnicodeError, ValueError) as exc:
    # Do not print any raw dotenv lines: they may contain keys.
    print(f"Environment file error: {exc}", file=sys.stderr)
    sys.exit(1)
PY
)
row_count=${#dotenv_rows[@]}
if (( row_count < 1 || (row_count - 1) % 2 != 0 )); then
    fail "Unable to parse .env."
fi
[[ "${dotenv_rows[row_count-1]}" == "__HEIMDALL_ENV_COMPLETE__" ]] \
    || fail "Unable to parse .env."
for (( i=0; i<row_count-1; i+=2 )); do
    name="${dotenv_rows[i]}"
    value="${dotenv_rows[i+1]}"
    if [[ ! -v "$name" ]]; then
        export "$name=$value"
    fi
done
unset dotenv_rows value name row_count i
ok "Environment loaded without executing shell code"

export LLM_AUTH="${LLM_AUTH:-required}"
export LLM_TIER="${LLM_TIER:-floor}"
export LLM_TIMEOUT="${LLM_TIMEOUT:-300}"
export LLM_REQUEST_PARAMS="${LLM_REQUEST_PARAMS:-}"
if [[ -z "$LLM_REQUEST_PARAMS" ]]; then
    export LLM_REQUEST_PARAMS='{}'
fi
export EGRESS_POLICY="${EGRESS_POLICY:-local}"
export HEIMDALL_BIND="${HEIMDALL_BIND:-127.0.0.1}"
export HEIMDALL_PORT="${HEIMDALL_PORT:-7000}"
export HERCULES_DAEMON_ALLOWED_HOSTS="${HERCULES_DAEMON_ALLOWED_HOSTS:-localhost,127.0.0.1}"

for name in LLM_PROVIDER LLM_BASE_URL LLM_MODEL; do
    [[ -n "${!name:-}" && "${!name}" != CHANGE_ME ]] \
        || fail "Configure $name in .env (or the environment)."
    export "$name"
done

case "$LLM_AUTH" in
    required)
        [[ -n "${MODEL_API_KEY:-}" ]] || fail "MODEL_API_KEY is required; set it in the environment or .env. No interactive prompt is used."
        export MODEL_API_KEY
        ok "Model credentials are available (value not printed)"
        ;;
    none)
        # Empty exported value also overrides a key in Compose's .env parser.
        export MODEL_API_KEY=''
        info "Model authentication is disabled"
        ;;
    *) fail "LLM_AUTH must be required or none." ;;
esac

# Validate values before writing config or printing the endpoint.
UI_SETTINGS="$(python3 - <<'PY'
import ipaddress
import json
import os
import re
from urllib.parse import urlsplit

env = os.environ
try:
    u = urlsplit(env["LLM_BASE_URL"])
    if (u.scheme not in ("http", "https") or not u.hostname
            or u.username is not None or u.password is not None
            or u.query or u.fragment
            or any(ch.isspace() or ord(ch) < 32 for ch in env["LLM_BASE_URL"])):
        raise ValueError("LLM_BASE_URL must be an HTTP(S) URL without credentials, query or fragment")
    if u.port is not None and not 1 <= u.port <= 65535:
        raise ValueError("invalid model endpoint port")
    if env["LLM_TIER"] not in {"auto", "floor", "standard", "recommended", "comfortable"}:
        raise ValueError("invalid LLM_TIER")
    if env["EGRESS_POLICY"] not in {"local", "hybrid"}:
        raise ValueError("invalid EGRESS_POLICY")
    if not re.fullmatch(r"[1-9][0-9]*", env["LLM_TIMEOUT"]):
        raise ValueError("LLM_TIMEOUT must be a positive integer")
    if not re.fullmatch(r"[1-9][0-9]*", env["HEIMDALL_PORT"]) or not 1 <= int(env["HEIMDALL_PORT"]) <= 65535:
        raise ValueError("HEIMDALL_PORT must be between 1 and 65535")
    # The existing compose.yaml port mapping is IPv4 based.
    bind = str(ipaddress.IPv4Address(env["HEIMDALL_BIND"]))
    params = json.loads(env["LLM_REQUEST_PARAMS"])
    if not isinstance(params, dict):
        raise ValueError("LLM_REQUEST_PARAMS must be a JSON object")
    forbidden = {"api_key", "apikey", "authorization", "access_token", "headers", "token", "password"}
    def check_keys(obj):
        if isinstance(obj, dict):
            for key, val in obj.items():
                if key.lower().replace("-", "_") in forbidden:
                    raise ValueError("do not put credentials in LLM_REQUEST_PARAMS")
                check_keys(val)
        elif isinstance(obj, list):
            for val in obj:
                check_keys(val)
    check_keys(params)
    for var in ("LLM_MODEL", "LLM_PROVIDER"):
        if any(ord(c) < 32 for c in env[var]):
            raise ValueError(f"invalid {var}")
    hosts = [h.strip() for h in env["HERCULES_DAEMON_ALLOWED_HOSTS"].split(",") if h.strip()]
    for host in hosts:
        if not re.fullmatch(r"[A-Za-z0-9](?:[A-Za-z0-9.\-]*[A-Za-z0-9])?", host):
            raise ValueError("ALLOWED_HOSTS must contain comma-separated IPv4 addresses or host names, with no scheme, port, or wildcard")
    external = [h for h in hosts if h.lower() not in ("localhost", "127.0.0.1")]
    bind_is_loopback = ipaddress.IPv4Address(bind).is_loopback
    probe_host = "127.0.0.1" if bind == "0.0.0.0" else bind
    if bind_is_loopback:
        public_host = "localhost" if bind == "127.0.0.1" else bind
    elif bind in external:
        public_host = bind
    elif external:
        public_host = external[0]
    elif bind == "0.0.0.0":
        public_host = "localhost"
    else:
        raise ValueError("Add the server IP or browser host name to HERCULES_DAEMON_ALLOWED_HOSTS")
    print(probe_host)
    print(public_host)
except (ValueError, TypeError) as exc:
    print(f"Configuration error: {exc}", file=__import__("sys").stderr)
    raise SystemExit(1)
PY
)" || fail "Model or Web UI configuration validation failed."
PROBE_HOST="${UI_SETTINGS%%$'\n'*}"
PUBLIC_HOST="${UI_SETTINGS#*$'\n'}"
WEB_UI="http://$PUBLIC_HOST:$HEIMDALL_PORT"
ok "Model and Web UI settings validated"
if [[ "$HEIMDALL_BIND" == "0.0.0.0" && "$PUBLIC_HOST" == localhost ]]; then
    warn "Remote clients need the server IP or DNS name in HERCULES_DAEMON_ALLOWED_HOSTS."
fi
if [[ "$HEIMDALL_BIND" != 127.* ]]; then
    warn "Web UI binds to a non-loopback address. Use a trusted network or authenticated HTTPS proxy."
fi
if [[ "$EGRESS_POLICY" == hybrid ]]; then
    warn "Hybrid egress permits remote model endpoints. Verify that test data may be sent there."
fi

printf '  %-13s %s\n' "Provider:" "$LLM_PROVIDER" "Model:" "$LLM_MODEL" \
    "Endpoint:" "$LLM_BASE_URL" "Tier:" "$LLM_TIER" \
    "Timeout:" "${LLM_TIMEOUT}s" "Egress:" "$EGRESS_POLICY" \
    "Web UI:" "$WEB_UI" "Demo:" "$DEMO_ENABLED"

# 03 - Workspace
section "[03/07] WORKSPACE INITIALIZATION"
mkdir -p workspace/.hercules/cases workspace/reports \
    || fail "Unable to create workspace directories."
[[ -w workspace/.hercules && -w workspace/reports ]] \
    || fail "Workspace or reports directory is not writable by the host user."
if [[ "$DEMO_ENABLED" == true ]]; then
    [[ -f demo/server.py && -f demo/index.html ]] || fail "Demo files are missing."
fi
ok "Workspace directories are available to the host user"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)-$$"
DOCTOR_LOG="workspace/reports/startup-${STAMP}-doctor.log"
BIFROST_LOG="workspace/reports/startup-${STAMP}-bifrost.json"
(umask 077; : > "$DOCTOR_LOG") || fail "Unable to create Doctor report."
chmod 600 "$DOCTOR_LOG"
(umask 077; : > "$BIFROST_LOG") || fail "Unable to create Bifrost report."
chmod 600 "$BIFROST_LOG"

# 04 - Configuration
section "[04/07] HERCULES CONFIGURATION"
CONFIG_STAGE="$(mktemp workspace/.hercules/.config-stage.XXXXXX)" || fail "Unable to stage configuration."
trap 'rm -f -- "$CONFIG_STAGE"' EXIT
if ! python3 - "$CONFIG_STAGE" <<'PY'
import json
import os
import sys
from pathlib import Path
from urllib.parse import urlsplit

e = os.environ
config = {
    "llm": {
        "provider": e["LLM_PROVIDER"],
        "model": e["LLM_MODEL"],
        "base_url": e["LLM_BASE_URL"],
        "tier": e["LLM_TIER"],
        "request_timeout_s": int(e["LLM_TIMEOUT"]),
        "request_params": json.loads(e["LLM_REQUEST_PARAMS"]),
    },
    "decider": {"backend": "local"},
    "egress": {
        "policy": e["EGRESS_POLICY"],
        "local_hosts": [urlsplit(e["LLM_BASE_URL"]).hostname] if e["EGRESS_POLICY"] == "local" else [],
    },
    "telemetry": {"enabled": False},
    "plan": {"strict": False},
}
if e["LLM_AUTH"] == "required":
    config["llm"]["api_key_env"] = "MODEL_API_KEY"
path = Path(sys.argv[1])
with path.open("w", encoding="utf-8") as f:
    json.dump(config, f, indent=2)
    f.write("\n")
    f.flush()
    os.fsync(f.fileno())
with path.open(encoding="utf-8") as f:
    if json.load(f) != config:
        raise ValueError("generated configuration verification failed")
path.chmod(0o644)
PY
then
    fail "Hercules configuration generation failed."
fi
ok "Configuration generated and syntax validated"
info "Strict mode is OFF by default; enable it per test run."

# 05 - Deployment
section "[05/07] CONTAINER DEPLOYMENT"
for file in app.py bootstrap.py nginx.conf Dockerfile requirements.txt; do
    [[ -f "bifrost/$file" ]] || fail "Bifrost file missing: $file"
done
python3 bifrost/bootstrap.py init || fail "Bifrost service credential initialization failed."
ok "Bifrost service credential verified (value not printed)"
HEIMDALL_CONFIG_REVISION="$(sha256sum "$CONFIG_STAGE" | cut -d' ' -f1)" || fail "Unable to hash staged config."
export HEIMDALL_CONFIG_REVISION
HEIMDALL_BIFROST_REVISION="$(sha256sum bifrost/nginx.conf | cut -d' ' -f1)" || fail "Unable to hash Bifrost config."
export HEIMDALL_BIFROST_REVISION
"${COMPOSE[@]}" config --quiet || fail "Invalid Docker Compose configuration."
ok "Docker Compose configuration is valid"

# A normal start is deliberately non-destructive. Compare Compose config hashes
# before replacing the live config or rebuilding any container. The actual
# --no-recreate flag is an additional safeguard for unchanged deployments.
if [[ "$RECREATE" != true ]]; then
    services=(hercules bifrost-auth bifrost)
    if [[ "$DEMO_ENABLED" == true ]]; then services+=(qa-demo); fi
    desired_hashes="$("${COMPOSE[@]}" config --hash "*")" || fail "Unable to obtain Compose service hashes."
    for service in "${services[@]}"; do
        expected="$(awk -v name="$service" '$1==name {print $2}' <<< "$desired_hashes")"
        [[ "$expected" =~ ^[0-9a-f]{64}$ ]] || fail "Cannot verify configuration for $service; update Compose V2 or use --recreate in a maintenance window."
        existing="$("${COMPOSE[@]}" ps --all -q "$service")" || fail "Unable to inspect existing $service service."
        if [[ -n "$existing" ]]; then
            [[ "$existing" != *$'\n'* ]] || fail "Unexpected multiple $service containers."
            current="$(docker inspect --format '{{index .Config.Labels "com.docker.compose.config-hash"}}' "$existing")" || fail "Unable to read existing service configuration."
            if [[ "$current" != "$expected" ]]; then
                fail "Configuration changed for $service. No containers were recreated; run ./start.sh --recreate during a maintenance window."
            fi
            if [[ "$service" == bifrost-auth && "$REBUILD_BIFROST" == true ]]; then
                fail "An Auth container already exists; use --rebuild-bifrost --recreate during a maintenance window."
            fi
        fi
    done
    ok "Existing services match the requested configuration; no forced recreation"
fi

# Build only when the versioned custom image is absent or explicitly requested.
if [[ "$REBUILD_BIFROST" == true ]] || ! docker image inspect heimdall/bifrost-auth:1.0.0 >/dev/null 2>&1; then
    [[ "$OFFLINE" != true ]] || fail "Bifrost Auth image is missing. Import the offline image archive."
    info "Building the versioned Bifrost Auth image..."
    "${COMPOSE[@]}" build bifrost-auth || fail "Bifrost Auth build failed."
fi
docker image inspect heimdall/bifrost-auth:1.0.0 >/dev/null 2>&1 || fail "Bifrost Auth image is unavailable."
ok "Bifrost Auth image is available"

# Only now publish the staged configuration; leave unchanged files untouched.
if [[ ! -f workspace/.hercules/config.yaml ]] || ! cmp -s "$CONFIG_STAGE" workspace/.hercules/config.yaml; then
    mv -f -- "$CONFIG_STAGE" workspace/.hercules/config.yaml || fail "Unable to publish Hercules config."
fi
pull_policy=missing
if [[ "$OFFLINE" == true ]]; then pull_policy=never; fi
up_args=(-d --pull "$pull_policy" --no-build --wait --wait-timeout 180)
if [[ "$RECREATE" == true ]]; then
    warn "Maintenance restart explicitly selected; active runs may be interrupted."
    up_args+=(--force-recreate)
else
    info "Starting services without recreating existing containers."
    up_args+=(--no-recreate)
fi
show_container_logs() {
    # Native logs may include short-lived login URLs on errors. Do not dump them
    # into startup output; the operator can inspect them locally when needed.
    info "Inspect locally: docker compose logs --tail 30 $1"
}
if ! "${COMPOSE[@]}" up "${up_args[@]}"; then
    show_container_logs bifrost-auth
    show_container_logs bifrost
    show_container_logs hercules
    fail "Container deployment failed."
fi
check_container() {
    local service="$1" container_id status health
    container_id="$("${COMPOSE[@]}" ps -q "$service")" || fail "Unable to find $service."
    [[ -n "$container_id" && "$container_id" != *$'\n'* ]] || fail "Expected one running $service container."
    status="$(docker inspect --format '{{.State.Status}}' "$container_id")" || fail "Unable to inspect $service."
    if [[ "$status" != running ]]; then
        if [[ "$service" != hercules ]]; then show_container_logs "$service"; fi
        fail "$service container state is $status."
    fi
    health="$(docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "$container_id")" || fail "Unable to inspect $service health."
    case "$health" in
        healthy) ok "$service container is running and healthy" ;;
        none)
            [[ "$service" == qa-demo ]] || fail "$service has no healthcheck."
            ok "$service container is running (HTTP check follows)" ;;
        *) fail "$service health status is $health." ;;
    esac
}
check_container hercules
check_container bifrost-auth
check_container bifrost
if ! "${COMPOSE[@]}" exec -T bifrost nginx -t; then
    fail "Nginx configuration validation failed."
fi
ok "Nginx configuration verified inside the running container"
if [[ "$DEMO_ENABLED" == true ]]; then
    check_container qa-demo
fi
"${COMPOSE[@]}" ps

# Check the actual UID inside Hercules, not just host-side permissions.
# Do not change permissions or ownership on the user's behalf.
if ! "${COMPOSE[@]}" exec -T -w /work hercules python - "$LLM_AUTH" <<'PY'
import json
import os
import sys
import tempfile
from pathlib import Path

root = Path("/work/.hercules")
with (root / "config.yaml").open(encoding="utf-8") as f:
    config = json.load(f)
if config.get("plan", {}).get("strict") is not False:
    raise SystemExit("Run-specific Strict mode must remain the default")
if os.getenv("HERCULES_PLAN_STRICT", "").lower() not in ("", "0", "false", "off", "no"):
    raise SystemExit("Remove global HERCULES_PLAN_STRICT override")
if sys.argv[1] == "required" and not os.environ.get("MODEL_API_KEY"):
    raise SystemExit("MODEL_API_KEY was not passed through Docker Compose")
if sys.argv[1] == "none" and os.environ.get("MODEL_API_KEY"):
    raise SystemExit("Unexpected MODEL_API_KEY inside unauthenticated container")
for directory in (root, root / "cases", root / "runs", root / "explore"):
    if directory.exists():
        with tempfile.NamedTemporaryFile(prefix=".heimdall-write-", dir=directory):
            pass
PY
then
    fail "Container configuration or write check failed. Check workspace ownership (default container UID 1000) and Compose environment settings."
fi
ok "Hercules can read settings and write to its workspace"

# 06 - Doctor
section "[06/07] HEALTH CHECKS"
info "Running Hercules Doctor..."
if "${COMPOSE[@]}" exec -T -w /work hercules hercules doctor --no-cache 2>&1 | tee "$DOCTOR_LOG"; then
    :
else
    rc=$?
    info "Health check report: $DOCTOR_LOG"
    fail "Hercules Doctor or report writing failed (exit $rc)." "$rc"
fi
# 2.3.1 emits explicit reachability and model checks; don't infer success
# from a zero exit status alone if these aren't present.
if ! grep -Eiq '^[[:space:]]*ok[[:space:]]+reachable([[:space:]]|$)' "$DOCTOR_LOG" \
    || ! grep -Eiq '^[[:space:]]*ok[[:space:]]+model([[:space:]]|$)' "$DOCTOR_LOG"; then
    fail "Doctor did not explicitly confirm endpoint reachability and the configured model."
fi
if grep -Eiq '^[[:space:]]*Result:[[:space:]]+(FAIL|ERROR)' "$DOCTOR_LOG"; then
    fail "Doctor reported a failed result."
fi
ok "Doctor verified model endpoint reachability and model availability"
if grep -Eiq '^[[:space:]]*(Result:[[:space:]]+WARN|WARN[[:space:]])' "$DOCTOR_LOG"; then
    warn "Doctor completed with warnings; review $DOCTOR_LOG."
elif grep -Eiq '^[[:space:]]*Result:[[:space:]]+(OK|PASS|PASSED)([[:space:]]|$)' "$DOCTOR_LOG"; then
    ok "Doctor completed successfully"
else
    warn "Doctor exited successfully but its final summary was not recognized."
fi
[[ -s "$DOCTOR_LOG" ]] || fail "Doctor report is empty."
ok "Health check report saved"

# 07 - Web interface
section "[07/07] WEB INTERFACE"
info "Checking Bifrost automatic sign-in on the published port..."
if ! python3 bifrost/bootstrap.py probe "$PROBE_HOST" "$HEIMDALL_PORT" "$PUBLIC_HOST" 2>&1 | tee "$BIFROST_LOG"; then
    show_container_logs bifrost-auth
    fail "Bifrost automatic sign-in failed. Check the browser host and service logs."
fi
ok "Bifrost issued a native session and the authenticated Web UI responded"
if [[ "$DEMO_ENABLED" == true ]]; then
    info "Checking demo application..."
    python3 -c 'import urllib.request; r=urllib.request.urlopen("http://127.0.0.1:8080/", timeout=5); assert r.status == 200; r.close()' \
        || fail "Demo HTTP check failed."
    ok "Demo application is responding"
fi
check_container hercules
check_container bifrost-auth
check_container bifrost

# Final summary
echo
line
if (( WARNINGS > 0 )); then
    printf '\n%s              HEIMDALL IS ONLINE WITH WARNINGS%s\n\n' "$YELLOW" "$RESET"
else
    printf '\n%s                  HEIMDALL IS ONLINE%s\n\n' "$GREEN" "$RESET"
fi
line
printf '%sSYSTEM%s\n' "$CYAN" "$RESET"
printf '  %-20s %s\n' "Version:" "$VERSION" \
    "Startup duration:" "$((SECONDS - START_TIME))s" "Warnings:" "$WARNINGS"
printf '\n%sAI ENGINE%s\n' "$CYAN" "$RESET"
printf '  %-20s %s\n' "Provider:" "$LLM_PROVIDER" "Model:" "$LLM_MODEL" \
    "Endpoint:" "$LLM_BASE_URL" "Egress policy:" "$EGRESS_POLICY" \
    "Strict default:" "OFF" "Telemetry (configured):" "Disabled"
printf '\n%sACCESS POINTS%s\n' "$CYAN" "$RESET"
printf '  %-20s %s\n' "Web UI:" "$WEB_UI" "Bifrost:" "Automatic sign-in (trusted network only)"
if [[ "$DEMO_ENABLED" == true ]]; then
    printf '  %-20s %s\n' "Demo application:" "http://localhost:8080 (server only)"
fi
printf '\n%sREPORTS AND EVIDENCE%s\n' "$CYAN" "$RESET"
printf '  %-20s %s\n' "Reports:" "workspace/reports/" \
    "Evidence:" "workspace/.hercules/runs/" "Exploration:" "workspace/.hercules/explore/" \
    "Doctor report:" "$DOCTOR_LOG" "Bifrost report:" "$BIFROST_LOG"
printf '\n%sUSEFUL COMMANDS%s\n' "$CYAN" "$RESET"
printf '  %-20s %s\n' "Stop:" "./stop.sh" \
    "Run a test:" "./run-case.sh CASE_ID" \
    "Strict test:" "./run-case.sh CASE_ID --strict" \
    "View logs:" "docker compose logs -f bifrost bifrost-auth hercules"

# Repeat the exact same branding, including author's credit, as the last output.
banner
