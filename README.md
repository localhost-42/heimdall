# HEIMDALL

Autonomous AI agents for end-to-end testing of graphical client-side systems.
Self-hosted, built by Yoav Segev.

HEIMDALL uses Hercules 2.3.1 for browser automation and testing against a
configurable OpenAI-compatible AI model. **Bifrost** is its built-in web gateway:
a stable browser URL with automatic native Hercules sign-in.

## Run

Requirements: Linux, Docker Engine, Docker Compose V2, and Python 3.

```bash
cp .env.example .env
# Edit .env with your model endpoint, model ID, and authentication mode.
chmod 600 .env
./start.sh
```

For authenticated models, provide `MODEL_API_KEY` through your environment
or private `.env`. For an endpoint without authentication, use `LLM_AUTH=none`.
The first online startup builds Bifrost Auth and pulls missing images.

Open **http://localhost:7000/** on the host. For remote access on a trusted
testing LAN, set the following in `.env` (replace the example server IP):

```dotenv
HEIMDALL_BIND=0.0.0.0
HEIMDALL_PORT=7000
HERCULES_DAEMON_ALLOWED_HOSTS=localhost,127.0.0.1,192.168.1.10
```

Then use `http://192.168.1.10:7000/` from another computer.
Allowed hosts are server addresses in the URL, not client IP addresses.

**Open access:** Bifrost grants a shared Hercules session to anyone who can
reach it. Keep this deployment on a trusted testing network; do not publish
it on the public internet. Docker's published ports may bypass ordinary
UFW INPUT rules. For untrusted clients use authenticated HTTPS access and
review the daemon's Host/Origin policy.

## Commands

```bash
./start.sh --demo                           # Start including the sample application
./run-case.sh navigation --strict          # Run a saved E2E case
docker compose ps                          # Service health
docker compose logs -f bifrost bifrost-auth # Gateway logs
./stop.sh                                  # Stop without deleting volumes
```

Bifrost is part of the same Compose project; no separate startup is needed.
The main script initializes its private credential, starts the services,
runs Hercules Doctor and verifies automatic browser sign-in and REST API.
Reports are saved under `workspace/reports/`, with test evidence under
`workspace/.hercules/runs/`.

## Updating an existing deployment

Finish active tests before maintenance. Back up your workspace and local
configuration. After pulling the new version:

```bash
./start.sh --recreate
```

Routine unchanged starts preserve containers. Changed service configuration
requires an explicit `--recreate`, which may interrupt tests. Rebuild
Bifrost Auth after code/dependency changes with
`./start.sh --rebuild-bifrost --recreate`.

If upgrading from an earlier separately named Gateway, stop that old stack
with its original Compose file before replacing it; do not use `down -v`.
The existing `.env`, cases, model settings, evidence and named volumes are
not changed by installing Bifrost. Review the first startup and test a case
from an actual browser before relying on it in production.

## Offline installation

On an online Docker host of the same architecture:

```bash
docker build -t heimdall/bifrost-auth:1.0.0 bifrost
docker pull testzeus/hercules:2.3.1
docker pull nginx:1.28-alpine
docker pull python:3.13-slim
docker save -o heimdall-images.tar heimdall/bifrost-auth:1.0.0 testzeus/hercules:2.3.1 nginx:1.28-alpine python:3.13-slim
```

Load this archive at the destination with `docker load -i heimdall-images.tar`
and run `./start.sh --offline` (add `--recreate` for an existing deployment
during maintenance). Offline mode disables pulling/building, not all network
traffic. Configure the local model and `EGRESS_POLICY=local` separately.

## Bifrost internals

- `bifrost/app.py`: async ASGI service; bounded native sign-in and readiness.
- `bifrost/bootstrap.py`: atomic private credential initialization, readiness
  check and full authenticated HTTP startup probe; host-side standard library.
- `bifrost/nginx.conf`: public reverse proxy, streaming and WebSocket support,
  login rate limits and query-free access records.
- `bifrost/Dockerfile`, `requirements.txt`, `.dockerignore`: non-root runtime
  image with pinned dependencies and secret-free build context.
- `bifrost/test_bifrost.py`: regression tests (mock daemon/Compose and real
  Uvicorn socket).

The default topology is single-host and open access, intended for trusted
small teams, not high availability or tenant isolation. A session may expire;
reload the UI to sign in again. Crash restart does not guarantee recovery of
interrupted tests. Health checks monitor the native daemon, not continuous
GPU inference. Monitor disk space, service health, and keep backups. Log
rotation affects stdout logs only; evidence files require their own policy.

Developer tests, in a Python virtual environment:
```bash
pip install -r bifrost/requirements.txt
python -m unittest discover -s bifrost -p 'test_*.py'
```
