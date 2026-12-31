#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"

docker compose --profile demo down

echo "HEIMDALL stopped."
echo "Local data and test results were preserved."
