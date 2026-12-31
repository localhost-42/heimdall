#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"

# Load environment variables
set -a
source .env
set +a

# Validate required variables
: "${GPU_HOST:?GPU_HOST is missing}"
: "${GPU_PORT:?GPU_PORT is missing}"
: "${VLLM_MODEL:?VLLM_MODEL is missing}"

# Temporary dummy value for unauthenticated vLLM
export VLLM_API_KEY="${VLLM_API_KEY:-$(cat /proc/sys/kernel/random/uuid)}"

# Generate Hercules configuration
envsubst '${GPU_HOST} ${GPU_PORT} ${VLLM_MODEL}' \
  < workspace/.hercules/config.template.yaml \
  > workspace/.hercules/config.yaml

chmod 644 workspace/.hercules/config.yaml

echo "Hercules configuration generated."
echo "Model: $VLLM_MODEL"
echo "Endpoint: http://$GPU_HOST:$GPU_PORT/v1"

# Validate Docker Compose
docker compose config --quiet

# Start containers
docker compose up -d --force-recreate

docker compose ps
