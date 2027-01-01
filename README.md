<div align="center">

# HEIMDALL

**AI-powered end-to-end testing for self-hosted and isolated environments**

**v0.3.0** · Self-Hosted Edition · Built by **Yoav Segev**

```text
              _   _ _____ ___ __  __ ____    _    _     _
   .-----.   | | | | ____|_ _|  \/  |  _ \  / \  | |   | |
  /  /-\  \  | |_| |  _|  | || |\/| | | | |/ _ \ | |   | |
 |  < O >  | |  _  | |___ | || |  | | |_| / ___ \| |___| |___
  \  \-/  /  |_| |_|_____|___|_|  |_|____/_/   \_\_____|_____|
   '-----'
                     Built by Yoav Segev
```

**Local AI · Browser automation · REST API testing · Exploratory QA · Evidence and reporting**

[Quick start](#quick-start) · [Configuration](#configuration) · [Web interface](#web-interface) · [CLI](#command-line-interface) · [Offline deployment](#offline-deployment)

[Architecture](#architecture) · [Troubleshooting](#troubleshooting) · [Version history](#version-history)

</div>

---

## Overview

HEIMDALL is a self-hosted AI testing platform. It helps developers and QA teams test web applications and REST APIs on their own servers, including in networks without internet access.

You can tell the agent what to test in plain language. You can also give it a list of steps and expected results, or let it explore an approved test application and look for possible bugs. It uses a real browser, saves evidence and reports what happened.

HEIMDALL combines [TestZeus Hercules](https://github.com/test-zeus-ai/testzeus-hercules), Playwright, Docker Compose, an AI model server and **Bifrost**, its built-in web gateway. Hercules provides the test engine and the Web UI. HEIMDALL makes them easier to install, configure and use on your own servers.

### Guide map

| If you want to... | Read |
| --- | --- |
| Understand how HEIMDALL works | [Architecture](#architecture) and [requirements](#requirements) |
| Install from scratch | [Quick start](#quick-start) |
| Connect an AI model or set up remote access | [Configuration](#configuration) |
| Test an application using the browser interface | [Web interface](#web-interface) |
| Let the agent look for bugs | [Exploratory testing](#exploratory-testing) |
| Try the built-in sample application | [Demo application](#the-included-demo-application) |
| Run a case from a terminal or CI | [Command-line interface](#command-line-interface) |
| Install on a network without internet | [Offline deployment](#offline-deployment) |
| Understand results and files | [Reports](#reports-evidence-and-persistence) and [repository layout](#repository-layout) |
| Learn how the gateway works | [Bifrost](#bifrost-implementation-details) |
| Fix a problem | [Troubleshooting](#troubleshooting) |
| Read the project changes | [Version history](#version-history) |

### What you can do

| Capability | Description |
| --- | --- |
| Scripted E2E testing | Write natural-language steps describing actions and expected results. |
| Regression testing | Re-run saved scenarios and review expected versus actual behavior. |
| Browser automation | Navigate pages, fill fields, click controls and inspect the application through Playwright. |
| REST API testing | Send explicit HTTP requests and verify status codes and JSON values. |
| Exploratory testing | Give the agent a clear task and time limit to investigate an application and report possible bugs it can repeat. |
| Evidence collection | See screenshots, page information, AI decisions, results and video when recorded. |
| Stable Web UI | Connect to Bifrost at a fixed host address rather than manually generating a sign-in link for every new browser. |
| Local AI | Use a compatible model endpoint running on your own machine or GPU server. |
| Offline operation | Prepare the software and Docker images, then install them in a network without internet. |
| CLI and CI/CD | Run saved JSON cases from scripts and use the exit code and saved reports. |

> [!IMPORTANT]
> A passed test does not prove the whole application is correct. An AI agent can also report a bug that is not real. Read the evidence and the expected result before you decide whether a bug is confirmed.

### Common terms

| Term | Simple meaning |
| --- | --- |
| Self-hosted | The system runs on servers that you control. |
| E2E (end-to-end) | A test of a real user flow, such as opening a page, submitting a form and checking the result. |
| Test case | The steps to run, with expected results. |
| Assertion | A check that proves an expected result, such as an API status of 200. |
| Plan | The actions and checks that Hercules prepares for a test. |
| Model endpoint | The API address where the AI model accepts requests. |
| Context window | How much text the model can process in one request, including its answer. |
| Docker image | A package of software and dependencies. |
| Container | A running instance of an image. |
| Daemon | A background service that stays running. |
| Gateway | A service that receives requests and sends them to another service. |
| Offline / air-gapped | A network without internet access. |
| Telemetry | Usage information sent to the software provider. Disabled by default here. |
| Egress | Network access from the system to other destinations. |

## Architecture

```mermaid
flowchart TD
    USER["Tester / developer"] -->|"HTTP :7000 (configurable)"| BF["Bifrost / Nginx :8080"]
    BF -->|"Native sign-in"| AUTH["Bifrost Auth / ASGI :8081"]
    BF -->|"UI, API and live streams"| H["Hercules container / daemon :7373"]
    AUTH -->|"Private daemon API"| H
    CLI["Optional CLI / CI job"] -->|"docker compose exec"| H
    H -->|"OpenAI-compatible API /v1"| LLM["AI model server"]
    H --> PW["Playwright browser"]
    PW --> APP["Application under test"]
    H -->|"Explicit API steps"| API["Application REST API"]
    APP --> API
    H --> DATA["Workspace / cases, history, evidence"]
    START["start.sh / .env"] -->|"Generated config.yaml"| DATA
    DEMO["Optional qa-demo :8080"] -. "Example target" .-> APP
```

### Components and responsibilities

| Component | Responsibility |
| --- | --- |
| **HEIMDALL** | Deployment, configuration, environment management at startup, health checks, packaging, and a convenient entry point. |
| **Hercules 2.3.1** | Native Web UI, daemon, test-case parsing, planning, AI decisions, assertions, exploratory testing and evidence. |
| **Playwright** | Controls the real browser. The model selects or interprets actions; Playwright performs supported browser operations. |
| **AI model server** | Interprets natural-language steps, contributes to planning and decisions, and assesses observations when AI is required. |
| **Bifrost** | Nginx reverse proxy that exposes one stable Web UI address and forwards supported HTTP and live connections. |
| **Bifrost Auth** | Small Python ASGI service that requests native Hercules sign-in links on behalf of a browser. It does not run individual test cases. |
| **Docker Compose** | Starts and connects the services and manages persistent volumes. |
| **QA demo** | Optional, intentionally buggy frontend and Python REST backend used for installation verification and training. |
| **SQLite and workspace files** | Store native daemon run history, environment definitions, test cases and evidence. |

### Network and ports

The application under test is independent of HEIMDALL. The browser in the Hercules container must be able to reach that application's frontend and any backend addresses used by it.

| Service | Address inside Docker | Published address |
| --- | --- | --- |
| Bifrost | `bifrost:8080` | `HEIMDALL_BIND:HEIMDALL_PORT` (defaults to `127.0.0.1:7000`) |
| Hercules | `hercules:7373` | Not published directly in the bundled Compose file |
| Bifrost Auth | `bifrost-auth:8081` | Not published directly |
| Demo | `qa-demo:8080` | `127.0.0.1:8080` when the demo profile is enabled |
| Model server | External to this Compose stack | Your configured `LLM_BASE_URL` |

The `default` Docker network connects Hercules to the demo. The additional `bifrost-net` connects the gateway, auth service and Hercules. The gateway network is **not** an air-gap firewall. To reach an external app or model, the network route, DNS, firewall and login settings must allow it.

> [!CAUTION]
> Bifrost provides automatic access on a trusted testing network, not separate logins or isolated workspaces for different users. Anyone who can reach the published endpoint can obtain a Hercules UI session through the gateway. Never expose it directly to the public internet or an untrusted network. Use network restrictions and an HTTPS proxy with login when required.

## Requirements

### Before installing

| Requirement | Details |
| --- | --- |
| Operating system | Linux (Ubuntu is the documented installation method). A WSL2 environment with Docker Desktop integration can be used for development; verify its networking separately. |
| Docker Engine + Compose V2 | Use a Compose version supporting `up --wait`, `--wait-timeout`, `--pull`, `--no-build`, `--no-recreate` and `--force-recreate`. |
| Host tools | Bash, Python 3, Git, `flock` (util-linux), standard Linux core utilities. `curl` and `jq` are useful for diagnostics. |
| Model endpoint | An OpenAI-compatible model API that is reachable and has the requested model ID. |
| Browser | Chromium for the supported starter workflow. Check that the selected browser is present in the deployed image. |
| Network | Access from the Hercules container to the target application and model endpoint. |
| Storage | Adequate space for images, screenshots, video, run logs and history. |

The HEIMDALL host does not need a GPU if the AI model runs on a separate GPU server. For an initial deployment, use a VM with sufficient CPU and RAM for Docker and a browser; 16 GB RAM is a practical starting point for the floor tier, with a stronger machine recommended for many tests at once or large tests. Model-server GPU memory is a separate requirement that depends on the model size, its compression (quantization), context size and how many requests run at once.

### Install Docker on Ubuntu (internet-connected host)

If `docker info` and `docker compose version` already work, skip this subsection.

These commands install Docker Engine from the official Docker APT repository on a clean Ubuntu version that Docker supports. Check the [official Ubuntu installation instructions](https://docs.docker.com/engine/install/ubuntu/) if Docker or conflicting distro packages are already installed. Do not remove an existing production Docker installation without planning how to move your services and data.

```bash
sudo apt update
sudo apt install -y ca-certificates curl git python3 python3-venv util-linux jq

sudo install -m 0755 -d /etc/apt/keyrings
sudo curl -fsSL https://download.docker.com/linux/ubuntu/gpg \
  -o /etc/apt/keyrings/docker.asc
sudo chmod a+r /etc/apt/keyrings/docker.asc

sudo tee /etc/apt/sources.list.d/docker.sources >/dev/null <<APT
Types: deb
URIs: https://download.docker.com/linux/ubuntu
Suites: $(. /etc/os-release && echo "${UBUNTU_CODENAME:-$VERSION_CODENAME}")
Components: stable
Architectures: $(dpkg --print-architecture)
Signed-By: /etc/apt/keyrings/docker.asc
APT

sudo apt update
sudo apt install -y docker-ce docker-ce-cli containerd.io \
  docker-buildx-plugin docker-compose-plugin

sudo systemctl enable --now docker
```

Allow a trusted administrator account to operate Docker without using `sudo` on every command:

```bash
sudo usermod -aG docker "$USER"
```

Log out and back in (or run `newgrp docker` for a new shell), then verify:

```bash
docker info
docker compose version
docker run --rm hello-world
```

The last command downloads a small verification image and is intended only for the online preparation phase. Docker group membership gives nearly the same control of the server as root. Do not grant it to ordinary Web UI users. Run HEIMDALL consistently with the same deployment account rather than alternating between `root` and your user.

On Windows/WSL2 with Docker Desktop, enable WSL integration for the Ubuntu distribution in Docker Desktop. Docker Engine is already provided by Docker Desktop; a missing `docker.service` inside WSL is not itself evidence that Docker is unavailable. Validate `docker info` instead.

## Quick start

This section is for a new installation on a host with internet access and an already-running model server. For air-gapped installations, use [offline deployment](#offline-deployment) instead.

### 1. Download HEIMDALL

```bash
mkdir -p ~/projects
cd ~/projects
git clone https://github.com/localhost-42/heimdall.git
cd heimdall
```

### 2. Create your local environment configuration

```bash
cp .env.example .env
chmod 600 .env
nano .env
```

Replace the sample endpoint, model ID and authentication mode with your own. The [configuration section](#configuration) contains complete examples.

In Nano, use **Ctrl+O**, **Enter** to save and **Ctrl+X** to exit. Do not copy a real API key into a terminal command, chat or public documentation.

If `.env` is absent, `start.sh` can generate it from `.env.example` and stop with instructions to configure it. It does not invent an endpoint or request credentials interactively.

### 3. Start the platform

Start with the built-in demo:

```bash
bash start.sh --demo
```

Or start only the testing platform, without the demo:

```bash
bash start.sh
```

On the first online start, missing images are pulled and Bifrost Auth is built if necessary. The script generates a project configuration, starts Docker services, checks the model, and checks Bifrost's authenticated interface.

Expected successful startup ends with `HEIMDALL IS ONLINE` or `HEIMDALL IS ONLINE WITH WARNINGS`, and prints the Web UI URL, configured model and paths to reports. Warnings are not invisible: read them. A failed prerequisite or failed required startup check aborts startup; some containers may still exist and their logs can be inspected.

### 4. Open the interface

Default on the server itself: [http://localhost:7000/](http://localhost:7000/).

For a trusted LAN, configure `HEIMDALL_BIND` and `HERCULES_DAEMON_ALLOWED_HOSTS` using the [remote access example](#remote-web-access) and open the printed server IP from another computer.

### 5. Verify the installation

1. Open **Cases** and select **Backend health endpoint** (`api-health`).
2. Run it against the demo at `http://qa-demo:8080` when the demo is enabled.
3. Open **Minimal homepage smoke test** (`smoke-minimal`).
4. Choose **Chromium** in the Browser field for your Web UI environment/run.
5. Run it and check the actual evidence, not only the green status.
6. Try `navigation`, then `search-case` to exercise a known demo bug.

You may also run the first two checks from the terminal:

```bash
bash run-case.sh api-health
bash run-case.sh smoke-minimal
```

An API health pass is not a complete browser or model-quality test. The UI smoke test covers a different execution path.

## Configuration

### Where configuration lives

`.env.example` is the public starting point. `.env` is your private deployment configuration. It is never required to edit an old YAML template or build a different application for each model server.

At startup, `start.sh` reads the supported values from `.env` without running them as shell commands. Python checks the values, creates a temporary configuration file and saves it as `workspace/.hercules/config.yaml` when needed. Docker mounts `./workspace` at `/work` inside Hercules. The generated file is the active project configuration.

Supported variables already exported in the terminal take priority over values in `.env`. Use one consistent configuration source and unset old exported values when changing settings.

### Complete environment variable reference

| Variable | Example / default | Purpose |
| --- | --- | --- |
| `LLM_PROVIDER` | `openai-compatible` | Provider type used by Hercules to communicate with the model server. It is not the model name. |
| `LLM_BASE_URL` | `http://host.docker.internal:8000/v1` | OpenAI-compatible API base URL, reachable inside the container. Include the server's API prefix (usually `/v1`), not a specific chat-completions path. |
| `LLM_MODEL` | required, replace `CHANGE_ME` | Exact model ID exposed by the model server. |
| `LLM_AUTH` | `required` | `required`: use the private API key; `none`: no authentication. |
| `MODEL_API_KEY` | private; no default key | Secret for the configured endpoint; needed only when authentication is required. |
| `LLM_TIER` | `floor` | Hercules settings for context, memory use and parallel runs: `auto`, `floor`, `standard`, `recommended`, or `comfortable`, subject to engine compatibility. |
| `LLM_TIMEOUT` | `300` | Model request timeout in seconds, not a whole-test or step limit. |
| `LLM_REQUEST_PARAMS` | `'{}'` | Optional JSON object with parameters supported by the model server. Do not place credentials in it. |
| `EGRESS_POLICY` | `local` | Hercules policy: `local` for local model connectivity, or `hybrid` when you have permission to use a remote model. This is does not replace network-level isolation. |
| `HEIMDALL_BIND` | `127.0.0.1` | IPv4 host address on which the gateway is published. |
| `HEIMDALL_PORT` | `7000` | Fixed external Web UI port. |
| `HERCULES_DAEMON_ALLOWED_HOSTS` | `localhost,127.0.0.1` | Comma-separated server hostnames/IPs accepted in the browser URL. No schemes, ports, wildcard or paths. |

The current engine can use providers such as `vllm`, `ollama`, `lmstudio` and `openai-compatible` when the installed Hercules version supports them. HEIMDALL does not install or run any of these model servers automatically.

### If you do not have an AI model server yet

Choose a model server separately from HEIMDALL. For a new team, the easiest option may be an existing internal OpenAI-compatible API, because no model installation is needed on the HEIMDALL host. For your own model server, see the [Hercules local model guide](https://github.com/test-zeus-ai/testzeus-hercules/blob/main/docs/guide/getting-started.md), [vLLM documentation](https://docs.vllm.ai/) or [Ollama documentation](https://docs.ollama.com/). Select a model that supports the context size, structured responses and tools needed by the tests.

Once the model is running, get its base URL and model ID from the administrator (or the model list API). Test it independently. Then set the corresponding example below in HEIMDALL. In a closed network, arrange the model runtime and weights before deploying; internet-free HEIMDALL installation alone does not install AI.

For local egress, the startup script derives a host/IP allowlist entry from the model base URL. It must be a bare host, not the complete URL. The old GPU_HOST/GPU_PORT template is no longer needed.

### Example A: local vLLM server (Qwen, no API key)

This mirrors the successful GPU-server configuration used in development. The addresses are examples, not real customer settings. Replace both IP addresses with your actual servers.

```dotenv
# AI server
LLM_PROVIDER=vllm
LLM_BASE_URL=http://192.168.1.100:4142/v1
LLM_MODEL=Qwen/Qwen3-8B-AWQ

# Authentication
LLM_AUTH=none

# Model settings: only use parameters supported by the endpoint
LLM_TIER=floor
LLM_TIMEOUT=300
LLM_REQUEST_PARAMS='{"chat_template_kwargs":{"enable_thinking":false}}'

# Privacy
EGRESS_POLICY=local

# Web UI: substitute the HEIMDALL VM address
HEIMDALL_BIND=0.0.0.0
HEIMDALL_PORT=7000
HERCULES_DAEMON_ALLOWED_HOSTS=localhost,127.0.0.1,192.168.10.200
```

The model endpoint in this example is separate from the HEIMDALL VM. The browser would connect to `http://192.168.10.200:7000/`.

Qwen3-8B-AWQ was used with a context window of 16,384 tokens during development. The request parameter above disables thinking on compatible Qwen/vLLM chat templates; it does not work with every model. Remove it or change it when using another model.

For an unauthenticated server, you can check the model catalog from the Ubuntu host:

```bash
curl -fsS http://192.168.1.100:4142/v1/models | jq .
```

Look for the exact listed `id`. Check that the model server has enough context (for vLLM, this may be configured using `--max-model-len 16384`). A successful request from Ubuntu does not prove the container can connect; startup **Doctor** checks the actual Hercules endpoint.

### Example B: OpenAI-compatible endpoint requiring an API key

```dotenv
LLM_PROVIDER=openai-compatible
LLM_BASE_URL=https://model.example.internal/v1
LLM_MODEL=REPLACE_WITH_EXACT_MODEL_ID

LLM_AUTH=required

LLM_TIER=floor
LLM_TIMEOUT=300
LLM_REQUEST_PARAMS='{}'

EGRESS_POLICY=local

HEIMDALL_BIND=127.0.0.1
HEIMDALL_PORT=7000
HERCULES_DAEMON_ALLOWED_HOSTS=localhost,127.0.0.1
```

Add the private `MODEL_API_KEY` setting to your local `.env` using an editor, or use your organization's approved method for providing secrets. Never commit the resulting file. The startup script does not ask for a key and does not print the key in its normal startup output.

Only use `EGRESS_POLICY=hybrid` if the endpoint is remote and organizational policy explicitly permits sending test data to it. The current startup config still selects the configured model as the decision backend, and `run-case.sh` explicitly uses pure mode. Hybrid *egress policy* is not the same thing as activating Hercules' optional hosted decision model. A paid provider may charge for requests made by Doctor, planning, execution, verification or retries.

### Example C: Ollama or LM Studio on the Docker host

For a model service running on the same host as Docker, use the host gateway address rather than the container's own loopback:

```dotenv
LLM_PROVIDER=ollama
LLM_BASE_URL=http://host.docker.internal:11434/v1
LLM_MODEL=REPLACE_WITH_EXACT_MODEL_ID
LLM_AUTH=none
LLM_TIER=floor
LLM_TIMEOUT=300
LLM_REQUEST_PARAMS='{}'
EGRESS_POLICY=local
HEIMDALL_BIND=127.0.0.1
HEIMDALL_PORT=7000
HERCULES_DAEMON_ALLOWED_HOSTS=localhost,127.0.0.1
```

For LM Studio, use `LLM_PROVIDER=lmstudio` and its actual endpoint (often port 1234). Configure the model service to accept connections from the Docker bridge/host gateway while limiting access appropriately. It must be running and have the model installed beforehand.

Very small local models are useful for connectivity experiments but may be unreliable for structured outputs, element selection and semantic verification. Model weights alone are not enough to deploy an AI server; bring the model runtime, compatible drivers, weights, tokenizer and all required dependencies.

### Remote Web access

To make the interface available to trusted computers on your LAN, set:

```dotenv
HEIMDALL_BIND=0.0.0.0
HEIMDALL_PORT=7000
HERCULES_DAEMON_ALLOWED_HOSTS=localhost,127.0.0.1,192.168.10.200
```

Replace `192.168.10.200` with the HEIMDALL host IP. Use a static address or DHCP reservation if you need a stable URL. A DNS name can also be included in the allowed-host list. These values are browser destination hostnames, not a list of allowed client IPs.

Run `hostname -I` on Ubuntu to discover its addresses, then open the selected LAN address and port from your client.

For an existing deployment, apply changes after active tests finish:

```bash
bash start.sh --recreate
```

Docker published ports can bypass ordinary UFW INPUT rules. Do not rely only on `ufw allow/deny` or allowed-host headers as access control. Bind to the intended interface, use approved network/firewall controls for Docker forwarding, and verify access from trusted and untrusted networks. See [Docker packet filtering](https://docs.docker.com/engine/network/packet-filtering-firewalls/).

For an administrator-only remote session, keeping the loopback bind and using SSH forwarding is another option:

```bash
ssh -N -L 7000:127.0.0.1:7000 admin@192.168.10.200
```

Open `http://localhost:7000/` on the client while that tunnel is active.

### Strict mode and telemetry

The generated configuration defaults to `plan.strict: false`. Strict is off by default, but you can still turn it on for a test run. See the [Strict mode guide](#strict-mode-choose-how-to-verify).

Telemetry means sending usage information, such as run counts and error types, to the software provider. HEIMDALL disables it in both the generated configuration and the Docker Compose environment (`HERCULES_TELEMETRY=0`). Local egress adds Hercules' local policy. Turning telemetry off does not remove local screenshots, videos, reports or diagnostic logs.

Do not edit the generated configuration to persist deployment settings: `start.sh` may replace it on a later deployment. In the normal distribution, customize supported settings through `.env` and choose Strict per run. Additional engine configuration requires deliberate changes to the generator and validation.

## Web interface

Bifrost gives HEIMDALL a stable entry point to Hercules' native tester UI. It starts a browser session automatically; no separate `hercules ui` command or manually copied one-time sign-in link is needed for ordinary use.

Choose **Chromium** in the Browser dropdown in your saved environment or run settings. The supported starter workflow uses Playwright Chromium.

### UI areas

| UI area | Use |
| --- | --- |
| **Dashboard / home** | Check the overall testing workspace and links to the operational areas. |
| **Cases** | Browse, write, edit, validate and save test scenarios. |
| **Environments** | Define the target base URL, browser, viewport, optional environment variables and secret references. |
| **Runs** | Start tests, monitor execution, review plans, inspect failures and evidence. |
| **Explore** | Configure exploratory sessions and review candidate bugs in Findings. |
| **Models** | Inspect model and policy settings when offered by this version of the UI. Deployment configuration is managed through `.env`. |

The exact sidebar labels and options belong to Hercules 2.3.1, not a separate HEIMDALL frontend. They may differ across engine releases.

### 1. Add an application to test

You do not need to upload the application's source code to perform browser testing. It is sufficient to provide a reachable URL plus any necessary test credentials or data. If the UI calls a REST backend, that backend must also be reachable from the browser.

1. Open **Environments** and create an environment.
2. Give it a meaningful name, such as `staging`.
3. Set **Base URL**, for example `http://192.168.10.50:8080` or `https://qa.example.internal`.
4. Set **Browser** to **Chromium** (Playwright's build).
5. Set the viewport, for example `1280x800`.
6. Define optional variables and secret references as required by the test.
7. Save, then select this environment when launching the case.

Example target addresses:

| Target location | Base URL to use |
| --- | --- |
| Bundled demo service | `http://qa-demo:8080` |
| Another LAN server | `http://192.168.10.50:8080` |
| Internal DNS service | `https://qa.example.internal` |
| Service on the Docker host | `http://host.docker.internal:8080` (only if the service listens on a reachable host interface) |

A target address is not the model's `LLM_BASE_URL`. A URL beginning with `localhost` inside Hercules refers to the container itself, not automatically to your host. The test browser must resolve the frontend and the frontend's REST destinations correctly.

The demo is on a loopback-published host port by default; use the service name `qa-demo` in Hercules. To inspect the demo UI manually from another computer, use a separate authorized SSH tunnel or approved reverse proxy.

### 2. Create a test case

Open **Cases** and choose **Form case** or **Gherkin case**. The interface supports Gherkin scenarios and structured TestCase JSON, with form and JSON views where available.

- **Form:** edit steps and expected results in fields; recommended for a first manual case.
- **Gherkin:** describe behavior using Given/When/Then in a `.feature` file.
- **TestCase JSON:** structured representation suitable for precise review, version control and automation.

These formats represent a test scenario. They are not three independent tests merely because several editor tabs are visible.

A good case describes one user flow with specific expected behavior, clear preconditions and test data. Use exact UI labels and identify which element must be checked. In applications that use more than one language, preserve the actual UI labels. Natural-language steps are model-dependent; start with a language the chosen model handles reliably.

Example Form steps:

| Action | Expected result |
| --- | --- |
| Open "/" | The text "Welcome to HEIMDALL Demo." is visible. |
| Click the "Manage users" link | The URL contains "/users". |
| Check the users table | A visible entry named "Alice" is present. |
| Click the "Settings" link | The URL contains "/settings". |
| Click "Refresh status" | The text "Online" is visible. |
| Click the "Home" link | The home welcome message is visible. |

Avoid vague expectations such as "everything is correct" or "the page looks normal". Use one clear assertion per step when possible. If a condition refers to a table row, field value or count, say so explicitly and verify that the generated criterion really checks that condition.

### 3. Write a Gherkin scenario

```gherkin
@smoke
Feature: Demo navigation

  Scenario: Open users and return home
    Given I open "/"
    Then I should see "Welcome to HEIMDALL Demo."
    When I click the "Manage users" link
    Then I should see "Alice"
    When I click the "Home" link
    Then I should see "Welcome to HEIMDALL Demo."
```

Save the case and choose the saved demo environment, or provide a base URL when starting the run. The optional built-in examples may be internet-based; do not select those in an isolated deployment unless you have an approved, reachable replacement environment.

### 4. Write TestCase JSON

A minimal example using the same schema as the repository's smoke case:

```json
{
  "id": "smoke-minimal",
  "title": "Minimal homepage smoke test",
  "environment": {
    "base_url": "http://qa-demo:8080",
    "browser": "chromium",
    "viewport": "1280x800"
  },
  "steps": [
    {
      "action": "Open \"/\"",
      "expected": "The text \"Welcome to HEIMDALL Demo.\" is visible"
    }
  ]
}
```

Save new private cases locally. The normal Git ignore rules allow only the six specifically named public HEIMDALL demo JSON cases to be added automatically.

### 5. Test REST APIs directly

Browser tests validate real application flows. API tests are useful for explicit, lower-level assertions and diagnosis of backend behavior.

The included `api-health.json` uses this structured step:

```json
{
  "id": "api-health",
  "title": "Backend health endpoint",
  "environment": {"base_url": "http://qa-demo:8080"},
  "steps": [
    {
      "action": "Check backend health",
      "api": {
        "method": "GET",
        "path": "/api/health",
        "expect": {
          "status": 200,
          "json_path": [
            {"path": "$.status", "value": "ok"}
          ]
        }
      }
    }
  ]
}
```

A successful API assertion does not automatically prove that the graphical interface displays the correct information. Use both kinds of tests where appropriate.

### 6. Run and review a test

1. Select a saved case or create one.
2. Choose the intended environment and **Chromium**.
3. Choose Strict mode for the run if appropriate and available in the run form.
4. Start the run.
5. If a plan review is requested, examine the actual actions and your expected results and extra checks suggested by AI. Fix unclear expected results, approve the plan only when it matches the test, or reject it.
6. Monitor steps, screenshots, observations and model decisions.
7. When the test finishes, inspect the summary and the evidence for the failing or unverified step.

Some steps depend on previous steps: after an error or failure, later steps can be skipped. Do not interpret skipped work as passed. Use multiple independent cases when you need several unrelated checks to run even if one fails.

Plan review is a control point, not a human approval of application correctness.

### 7. Understand results

| Status | Interpretation |
| --- | --- |
| PASSED | The engine reported that the checks passed. Validate important assertions against their evidence. |
| FAILED | A test condition or the selected strict verdict policy failed. Inspect the failed assertion and the reason for the failure. |
| UNVERIFIED | The condition could not be verified with adequate evidence. A failure decision may incorporate an unverified step. |
| ERROR | An a problem occurred in the test engine, settings, model, browser or server. It is not automatically a product defect. |
| SKIPPED | A step did not run; it was not tested. |
| CANCELLED | The run stopped by cancellation or intervention. |

The detail view may include expected and actual values, screenshots, plan and criteria, decision inspector, model token counts, duration, and evidence links. Available artifacts depend on how far the browser reached and how the run was executed. A text-only model can still be used with DOM observations; Hercules may capture screenshots or videos as evidence even though that model cannot interpret images.

Runs started by the daemon (through the UI, API or a connected agent) appear in the native tester history. Foreground CLI runs still write evidence and a terminal result. Do not rely on direct CLI runs automatically appearing in the Web UI.

### Strict mode: choose how to verify

Hercules distinguishes requirements explicitly stated by the test author from extra expectations inferred by the model. In Strict mode, unmet inferred criteria and relevant plan-lint rules are treated more strictly. A model may infer an incorrect requirement, so Strict is not a substitute for precise assertions.

| Test style | Suggested approach |
| --- | --- |
| Free exploration | Strict OFF; human triage of findings. |
| First investigation of a changing UI | OFF, with careful review. |
| Regression with a reviewed plan | ON, with explicit expected behavior. |
| Reproduction of a suspected bug | ON where appropriate, with direct evidence. |
| Important rules that must always hold before release | Checks that can be proven by code, reviewed cases, and human approval where needed. |

Development uncovered two important cases:

- Case-insensitive search returned a false success when a general text match did not prove a row existed. Strict helped expose an unverified criterion, but a clearer check for the absence of "No users found" produced more useful negative-test evidence.
- Creating a user could succeed while Strict failed because an inferred requirement expected the Name field to retain its value after submit. The actual app intentionally clears it. The corrected case states the value before submit and the empty field afterward.

**Freedom in exploration. Precision in verification.** Neither turning Strict on nor selecting a stronger model makes all verdicts infallible.

## Exploratory testing

Exploratory testing searches within a scope rather than following only a fully specified case. It is a useful way to discover potential regressions and cases that were not anticipated.

### Start a session

1. Open **Explore** and create/start an exploration.
2. Select the target environment or a start case that establishes the necessary state.
3. Select a mission/scope and state what the agent should investigate.
4. Set a finite time budget, with the worker/explorer and reproduction settings available in the UI.
5. For the initial floor-tier deployment, begin with one explorer and a short session.
6. Monitor progress, then review the findings.

Example mission:

```text
Explore the HEIMDALL demo users page and settings page.
Check navigation, searches, empty and unusual but harmless form values,
validation messages, and whether created users remain after a page reload.
Only use the demo environment. Do not leave the specified base URL.
Record the exact actions, expected behavior, actual behavior and supporting
evidence for each suspected functional bug. Do not treat normal application
behavior as a bug. Avoid destructive operations outside the test data.
```

Use bounded sessions. There is no requirement for an unlimited exploration to prove that the system works; repeated time-boxed missions are easier to monitor and reproduce. Only test systems you are authorized to test, especially when the agent can click or submit forms.

### Review findings

| Decision | Use when |
| --- | --- |
| Real bug | You have verified the expected behavior, actual outcome and reproducibility. |
| Not a bug | The observed outcome is valid behavior or the expected outcome was wrong. |
| Can't reproduce | The proposed issue cannot be reliably reproduced. |
| Duplicate | It matches an existing finding. |

Open a finding to inspect its proposed severity, test steps, replay results, evidence and suggested test case. When supported, copy it as a GitHub, Jira, Linear or Markdown issue. Copying issue text is not the same as an automatic tracker integration.

Repeating the same result does not always prove a bug. The app might be working as designed. Check the real requirements before creating a ticket. Save a reviewed test case so you can check the bug again after it is fixed.

## The included demo application

Run it with:

```bash
bash start.sh --demo
```

The Python server exposes a small user-management website and a REST API. Initial data contains Alice and Bob. The backend stores users in process memory; restarting the demo service resets the data.

| Page/API | Purpose |
| --- | --- |
| `/` | Homepage and navigation. |
| `/users` | Add users and search the user list. |
| `/settings` | Display backend health/status. |
| `GET /api/health` | Return JSON health status. |
| `GET /api/users?q=...` | Return the filtered list of users. |
| `POST /api/users` | Create a user. |

Two bugs added on purpose make the demo useful for verification:

1. Empty user names are accepted instead of being rejected.
2. Search is case-sensitive; searching for lowercase `alice` fails to find Alice.

### Starter cases

| Case ID | Intent | Expected application behavior |
| --- | --- | --- |
| `api-health` | REST health check | Pass when API returns status 200 and `status: ok`. |
| `smoke-minimal` | Homepage smoke check | Pass when the homepage welcome text is visible. |
| `navigation` | Navigate through the main pages | Pass if navigation and backend status work. |
| `create-user` | Create Charlie | Pass when creation succeeds and the Name field clears. |
| `empty-name` | Validate an empty name | Designed to detect the intentional empty-name bug. |
| `search-case` | Case-insensitive search | Designed to detect the intentional case-sensitive search bug. |

The last two check the correct behavior. They should fail when the known demo bugs are detected. If a test for a known bug passes, check the evidence and the expected result. A green status does not prove the bug is fixed.

Repeated creation alters in-memory demo data. Finish all tests before resetting the demo:

```bash
docker compose --profile demo restart qa-demo
```

This resets the demo process, not Hercules' saved history. Use a separate test environment and test data for real products.

## Command-line interface

The Web UI is the main interactive interface. The optional CLI is included for automation, headless operation and CI/CD.

Run commands from the repository root unless a command explicitly states otherwise. Bash invocation does not require executable bits; direct `./script.sh` invocation does.

```bash
chmod +x start.sh stop.sh run-case.sh
```

### Start script

| Command | Effect |
| --- | --- |
| `bash start.sh` | Start HEIMDALL only. |
| `bash start.sh --demo` | Start HEIMDALL and the demo profile. |
| `bash start.sh --offline` | Use preloaded images; do not pull or build. |
| `bash start.sh --offline --demo` | Start with the preloaded demo image too. |
| `bash start.sh --recreate` | Apply changes through explicit recreation during maintenance. |
| `bash start.sh --rebuild-bifrost --recreate` | Rebuild the auth image and recreate services; dependency access is required for the build. |
| `bash start.sh --help` | Print supported startup options. |

Flags can be combined appropriately. If you want the demo running after maintenance, include `--demo` in that invocation. Do not combine `--offline` with `--rebuild-bifrost`. Unchanged startup avoids recreation of existing matching containers. The startup's configuration-hash checks intentionally require explicit maintenance for changed settings.

The script validates Docker and the host tools, parses configuration without executing it as shell code, creates working directories, stages the project config, verifies the Bifrost credential, builds the auth image if needed, starts services, checks health and workspace access, runs Hercules Doctor, verifies Bifrost's native session and prints a summary.

### Run a saved JSON case

```bash
bash run-case.sh --help
bash run-case.sh smoke-minimal
bash run-case.sh navigation
bash run-case.sh search-case --strict
bash run-case.sh navigation --timeout 600
```

Override the URL for an appropriate test against another installation of the same app:

```bash
bash run-case.sh navigation http://192.168.10.50:8080 --strict --timeout 600
```

The installed wrapper expects a root-level case ID containing letters, digits, underscores or hyphens and resolves it to `workspace/.hercules/cases/<CASE_ID>.json`. For a nested case or Gherkin, use the native engine or UI.

| Argument | Default | Meaning |
| --- | --- | --- |
| `CASE_ID` | required | JSON case filename without extension. |
| `URL` | the case's configured base URL | Optional single HTTP(S) target override. |
| `--strict` | off | Use strict plan/run verification for this invocation. |
| `--timeout SECONDS` | 300 | Step timeout passed to Hercules; not the whole-test duration. |
| `--plan FILE` | automatically planned | Use an existing compatible plan file inside `workspace/`, relative to that directory. |

Example of reusing an already reviewed plan, only if it exists and matches the test:

```bash
bash run-case.sh navigation --plan .hercules/plans/case-navigation.json --strict
```

The wrapper invokes the installed Hercules CLI in **pure mode**, passes the selected options, saves output files under `workspace/reports/`, and returns the original command's exit code. It inherits the deployment's generated policy. It does not independently start a new model server or rewrite the app under test.

### Native Hercules commands

Inspect the installed engine version/options instead of assuming features from a newer upstream release:

```bash
docker compose exec -T -w /work hercules hercules --help
docker compose exec -T -w /work hercules hercules run --help
docker compose exec -T -w /work hercules hercules doctor --no-cache
```

Run a case directly:

```bash
docker compose exec -T -w /work hercules hercules run \
  .hercules/cases/navigation.json \
  --mode pure --egress local --step-timeout-s 600
```

Example discovery and exploration CLI help, where supported by the installed release:

```bash
docker compose exec -T -w /work hercules hercules explore --help
docker compose exec -T -w /work hercules hercules explore start --help
```

The browser-based Explore workflow is the recommended first experience. Optional coding-agent/MCP integration is a separate advanced integration with Hercules; OpenCode is not a required runtime component of HEIMDALL v0.3.0 and is not automatically installed by these scripts. Inspect the installed engine's setup/init help before configuring a particular coding agent.

### CI/CD integration

The wrapper can be invoked from a trusted self-hosted runner that has access to the HEIMDALL checkout and its Docker Engine. For an external runner without direct Docker access, arrange an approved remote execution or daemon/API integration instead. Do not broadly expose the Docker socket or Bifrost to untrusted jobs.

Example GitLab CI job for an already installed HEIMDALL demo on a dedicated shell runner:

```yaml
heimdall-smoke:
  stage: test
  tags:
    - heimdall-shell
  script:
    - cd "$HEIMDALL_PROJECT_DIR"
    - bash run-case.sh api-health
    - bash run-case.sh smoke-minimal --strict
```

Configure `HEIMDALL_PROJECT_DIR` as a runner variable and supply private deployment configuration independently. Adapt the job to your target system. A nonzero exit code causes the normal CI script to fail. A known intentionally defective demo case is not a green smoke gate; use it in a separate negative-control validation. For production regressions, inspect statuses and unverified assertions explicitly rather than treating exit code alone as a complete quality rule.

### Stop, update and inspect

```bash
# Stop the stack without deleting named volumes or workspace data
bash stop.sh

# After a successful startup, see the container health/status
docker compose ps

# Read recent logs
docker compose logs --tail 50 hercules
docker compose logs --tail 50 bifrost-auth bifrost

# Follow live logs (Ctrl+C stops following, not the services)
docker compose logs -f hercules bifrost-auth bifrost
```

For an update, first finish active tests and back up the workspace and local configuration. Then pull the approved release:

```bash
git status
git pull --ff-only
bash start.sh --recreate
```

Use `--rebuild-bifrost --recreate` after auth code/dependency changes if required. Use the offline variant for a closed network after importing the approved new images and code. A routine change to the model or gateway settings may require recreation; follow the instructions printed by the startup script when it detects a change in the service settings.

Do not use `docker compose down -v` as the default stop command. That option deletes named volumes.

## Offline deployment

HEIMDALL is designed to operate without cloud AI when the necessary software, images, browser binaries, local AI server and target application are available inside the isolated environment. The installation must be prepared on a connected preparation machine first.

**Offline mode is a deployment flag, not a firewall.** `--offline` prevents startup image downloads and builds. `EGRESS_POLICY=local` is the testing engine's policy. Actual isolation must be enforced by the network and verified.

### Artifacts to prepare

| Artifact | Required? | Reason |
| --- | --- | --- |
| HEIMDALL repository release | Yes | Scripts, Compose configuration, gateway source and demo/cases. |
| `testzeus/hercules:2.3.1` | Yes | Test engine, native UI and its runtime. |
| `heimdall/bifrost-auth:1.0.0` | Yes | Build on staging and transfer the resulting custom image. |
| `nginx:1.28-alpine` | Yes | Gateway proxy. |
| `python:3.13-slim` | Yes if using demo | Demo runtime; also used as the connected Bifrost build base. |
| Docker Engine + Compose V2 and host tools | Yes | Install onto the offline host before startup using approved packages/media. |
| Chromium binaries and supporting OS libraries | Yes | Required for the chosen browser; verify the released Hercules image actually runs the starter cases. |
| Model server/runtime + weights | Yes, if no existing internal AI server | Provide separately, including compatible GPU drivers/runtime and model files. |
| External TLS trust chain and DNS records | As required | Configure internal trust and network access for the target and model. |

The auth image includes its installed Python dependencies after a successful build. You do not need PyPI access to start an already built and imported image. If you want to rebuild inside the isolated network instead, transfer the base image and an approved package mirror or complete wheelhouse plus all build prerequisites. The standard Dockerfile installs from package indexes, so the usual recommended process is to build outside and import the completed image.

### 1. Prepare an online preparation host

Use the same target CPU architecture (for example Linux amd64) and a compatible Docker Engine. Check `uname -m` on the destination. Clone the approved revision, inspect its contents, and do not use the live private workspace as the software package.

```bash
git clone https://github.com/localhost-42/heimdall.git
cd heimdall

docker pull testzeus/hercules:2.3.1
docker pull nginx:1.28-alpine
docker pull python:3.13-slim
docker build -t heimdall/bifrost-auth:1.0.0 bifrost
```

Verify the image tags:

```bash
docker image ls
docker image inspect --format '{{.RepoTags}} {{.Id}} {{.Os}}/{{.Architecture}}' \
  testzeus/hercules:2.3.1 heimdall/bifrost-auth:1.0.0 \
  nginx:1.28-alpine python:3.13-slim
```

Before transfer, start the connected preparation environment with its own local model. Run the demo smoke test **with Chromium selected in the frontend** and verify that the exact images you will export work. An engine healthcheck alone does not prove the browser binary is usable. Do not rely on modifications made only inside a running container: they are not included in `docker save` of the original image.

### 2. Export only the software and images

On the preparation host, from the checkout root:

```bash
bundle="$(realpath -m ../heimdall-offline)"
mkdir -p "$bundle"

# Includes tracked files from the selected commit, not the working .env.
git archive --format=tar.gz --prefix=heimdall/ \
  -o "$bundle/heimdall-source.tar.gz" HEAD

# Save the exact images that will be used in the closed network.
docker save -o "$bundle/heimdall-images.tar" \
  testzeus/hercules:2.3.1 \
  heimdall/bifrost-auth:1.0.0 \
  nginx:1.28-alpine \
  python:3.13-slim

(
  cd "$bundle"
  sha256sum heimdall-source.tar.gz heimdall-images.tar > SHA256SUMS
)
```

If you do not use the demo, the standalone Python runtime image can be omitted from the export, provided the auth image is already built and the demo profile is not selected. Record image IDs/digests and the source commit as part of the approved release inventory. Image tags can change; they do not always identify the same bytes.

Verify the source archive before moving it; Git excludes ignored files only if they have never been tracked or have been removed from the index. Never package a live secret-bearing `.env`, generated `config.yaml`, private environments, database, reports or test evidence for another customer. For a release, commit the updated documentation before making a Git archive.

### 3. Transfer to the isolated environment

Transfer through your organization's approved import procedure:

```text
heimdall-offline/
├── heimdall-source.tar.gz
├── heimdall-images.tar
└── SHA256SUMS
```

Bring the approved offline OS packages/install media for Docker, Python, Compose, Git (if needed), Bash and util-linux as a separate dependency bundle. Use an internal package mirror or collect the full package dependencies for the exact Ubuntu version and architecture during staging. Running the online apt/curl installation instructions on a truly disconnected machine will not work.

### 4. Verify and import on the destination

From the transferred bundle directory:

```bash
sha256sum -c SHA256SUMS
```

Only continue if verification succeeds. Ensure Docker is installed and running and you have the correct account permissions.

```bash
mkdir -p ~/projects
tar -xzf heimdall-source.tar.gz -C ~/projects
docker load -i heimdall-images.tar

cd ~/projects/heimdall
docker image ls
cp .env.example .env
chmod 600 .env
nano .env
```

Do not copy the example over an existing customer's `.env` during an update. Configure an approved internal model endpoint, exact model ID, authentication mode, local egress and the static Web UI hostname/IP.

### 5. Start without image downloads

```bash
bash start.sh --offline --demo
```

If the demo is not needed:

```bash
bash start.sh --offline
```

Confirm the reported model endpoint is local and telemetry is disabled. Open the Web UI, select **Chromium**, run `api-health` and `smoke-minimal`, then verify evidence and exercise a known failure. Confirm your intended firewall rules actually block unauthorized network destinations.

The built-in Hercules starter examples may refer to public websites. In the closed network, use your own internal app or the bundled `qa-demo`; do not run external examples expecting them to resolve.

### Offline upgrade

On the connected preparation host, repeat the build/export for the approved new revision and validate it. Import the images and source under your maintenance procedure. Preserve private configuration, existing workspace data and the Hercules named volume. Finish active tests and apply the new release with:

```bash
bash start.sh --offline --recreate
```

Add `--demo` if using it. If Bifrost Auth changes, build the new auth image on the preparation host, then load it on the destination. Do not use `--rebuild-bifrost` with `--offline`.

## Reports, evidence and persistence

The project separates software from runtime data.

| Location | Ownership/use |
| --- | --- |
| `workspace/reports/` | HEIMDALL startup Doctor/Bifrost diagnostics and CLI wrapper reports. |
| `workspace/.hercules/runs/` | Native Hercules execution artifacts such as run data, screenshots, observations and videos when recorded. |
| `workspace/.hercules/explore/` | Exploratory sessions, findings, proposed cases and evidence references. |
| `workspace/.hercules/history.db` | Native daemon's local SQLite run history and events. |
| `workspace/.hercules/envs/` | Saved target environments; can contain deployment-specific settings and references. |
| `workspace/.hercules/plans/` | Generated or reviewed plan artifacts; may be useful for repeat runs. |
| `workspace/.hercules/checkpoints/` | Run continuation/resume state. |
| `workspace/.hercules/run-inputs/` | Stored execution inputs; protect as runtime data. |
| `workspace/.hercules/cache/` | Cached engine resources and metadata; do not blindly delete offline dependencies. |
| `workspace/.hercules/seeded.json` | Upstream record of starter examples offered/seeded in this workspace. |
| `hercules-home` | Docker named volume for Hercules home-level local data. |
| `bifrost/.env` | Private daemon credential initialized by Bifrost; distinct from the project model `.env`. |

### Startup reports

For each startup, a timestamped Doctor log and Bifrost probe JSON are stored in `workspace/reports/`. Doctor checks endpoint/model compatibility and connectivity; Bifrost checks native session creation and the Web UI/API response. These reports describe startup health, not a guarantee that an arbitrary test will pass.

### CLI reports

```text
workspace/reports/<timestamp>-<case-id>/
├── result.json
├── run.log
└── exit-code.txt
```

The wrapper saves structured stdout, diagnostic stderr and the original Hercules exit code. Evidence remains in the native `.hercules/runs/` directory; it is not copied twice.

List recent files:

```bash
ls -lt workspace/reports | head
ls -lt workspace/.hercules/runs | head
du -sh workspace/reports workspace/.hercules/runs
```

For a UI run, use the run details to find the relevant run ID and open the associated evidence. Exact artifact filenames depend on the engine and run.

### SQLite (optional administration)

Inspect the history read-only if the file exists:

```bash
sqlite3 -readonly workspace/.hercules/history.db
```

Inside the SQLite prompt, enter these separately:

```sql
.tables
.schema
.headers on
.mode box
SELECT * FROM runs LIMIT 5;
.quit
```

The POC database exposed `runs` and `run_events` tables. Schema details are engine-specific. SQLite CLI is an optional host admin tool, not required to launch HEIMDALL.

### Backup and retention

Stop or finish active tests and the daemon before taking a simple filesystem backup. Protect the resulting backup because it may contain secrets, model and test data, session-related configuration and sensitive screenshots.

For a full recovery, preserve the project private `.env`, `workspace/`, Bifrost private credential if relevant to your recovery policy, and the Hercules named volume. Use a tested migration/backup approach for named volumes; copying only `history.db` is not a full backup. Never delete SQLite WAL files independently while the database is in use.

Docker stdout log rotation is configured at 20 MB per file, up to five files per service. That rotation does not manage run videos, screenshots, state files or reports. Monitor free disk space and define a retention/archive procedure appropriate to your organization; no automatic automatic evidence cleanup policy is assumed here.

## Repository layout

The intended release separates tracked source and public sample cases from generated files:

```text
heimdall/
├── .env.example                    # Public environment example
├── .gitignore                      # Excludes local secrets and runtime data
├── README.md                       # This document
├── compose.yaml                    # All Docker services, networks and volumes
├── start.sh                        # Environment validation, config and deployment
├── stop.sh                         # Stop services; preserve data
├── run-case.sh                     # Optional JSON-case CLI automation
├── bifrost/
│   ├── .dockerignore               # Limits build context, excludes private files
│   ├── Dockerfile                  # Builds Bifrost Auth
│   ├── requirements.txt           # Pinned Python dependencies
│   ├── app.py                     # Requests for native sessions and health checks
│   ├── bootstrap.py                # Credential initialization and startup probe
│   ├── nginx.conf                  # Gateway routing, proxying and streaming
│   └── test_bifrost.py              # Regression tests for gateway/bootstrap
├── demo/
│   ├── index.html                  # Sample frontend
│   └── server.py                   # Sample REST backend
└── workspace/
    └── .hercules/
        └── cases/
            ├── api-health.json
            ├── create-user.json
            ├── empty-name.json
            ├── navigation.json
            ├── search-case.json
            └── smoke-minimal.json
```

The six cases above are the public HEIMDALL demo suite. Hercules may also offer upstream **Pre-Seeded** examples. The repository snapshot reviewed for v0.3.0 also contains some public Hercules starter cases, two example environments and their seed record. They are optional. If you want to include them in the release, review them and explicitly allow them in Git. Otherwise remove them from Git tracking without deleting your local copies. Hercules may offer starter examples on the first start.

The following is a typical **runtime** layout, not a list of files to commit:

```text
heimdall/
├── .env                            # Private model and deployment settings
├── bifrost/
│   ├── .env                        # Private daemon credential
│   ├── .init.lock
│   └── .start.lock
└── workspace/
    ├── reports/
    └── .hercules/
        ├── config.yaml             # Generated by start.sh
        ├── cache/
        ├── cases/                  # Public demos + locally created cases
        ├── checkpoints/
        ├── envs/
        ├── explore/
        ├── history.db
        ├── plans/
        ├── run-inputs/
        ├── runs/
        └── seeded.json
```

Not all directories appear immediately; Hercules creates them as required. The old `config.template.yaml` and legacy GPU_HOST/GPU_PORT-specific deploy configuration are no longer required.

### Git hygiene

Never commit private deployment data. Current ignore rules exclude the workspace runtime by default and explicitly allow the six public demo JSON files. Git does not retroactively stop tracking previously committed files.

For maintainers, inspect tracked workspace content:

```bash
git ls-files workspace/.hercules/
git check-ignore -v workspace/.hercules/config.yaml
```

If converting a POC checkout into a clean distribution, review changes and back up important data first. To remove previously tracked runtime data without deleting the local files, then re-add the currently whitelisted public cases:

```bash
git rm -r --cached workspace/.hercules/
git add workspace/.hercules/
git status
git diff --cached --name-status
```

Commit only after confirming the intended changes. This removes old runtime files from the current Git tree, not from earlier commits. If any actual credentials were committed, revoke and replace them. Follow your organization's security process to remove the exposed secrets from Git history. Keep Docker archives and model weights in separate approved storage, not the source repo.

## Bifrost: implementation details

Bifrost is part of the HEIMDALL Compose project. It is not a separate frontend application or independent AI engine.

Its Nginx service accepts connections on the stable public port, preserves the correct upstream needs, proxies the native Hercules UI and API, and supports the gateway's live connection routes. When appropriate, the private auth service requests a native login link and returns the browser through the Hercules' own sign-in process. Existing browser sessions are reused by the native UI; if a session expires, reload the interface to initiate sign-in again.

| File | Responsibility |
| --- | --- |
| `bifrost/nginx.conf` | Public proxy routes, private/internal routing, rate limits, streaming/WebSocket forwarding and access logging without query strings. |
| `bifrost/app.py` | ASGI service for safe, bounded upstream sign-in operations and readiness. |
| `bifrost/bootstrap.py` | Create the private credential safely, check service readiness and verify the authenticated Web UI/API on startup. |
| `bifrost/Dockerfile` | Package and run the auth service as a non-root account. |
| `bifrost/requirements.txt` | Explicit pinned Python package dependencies. |
| `bifrost/.dockerignore` | Exclude local build-irrelevant files and secrets. |
| `bifrost/test_bifrost.py` | Exercise gateway behavior, secret initialization, probe and startup logic. |

The auth and gateway services use CPU/memory limits, read-only container file systems with temporary storage, reduced permissions and health checks. Those controls support safe operation but do not turn shared automatic sign-in into user authentication. Production teams must enforce appropriate access boundaries, TLS where required, backups and evidence retention.

### Dependency versions

| Component | Version or image tag |
| --- | --- |
| HEIMDALL | 0.3.0 |
| TestZeus Hercules | `testzeus/hercules:2.3.1` |
| Bifrost Auth image | `heimdall/bifrost-auth:1.0.0` |
| Nginx gateway | `nginx:1.28-alpine` |
| Python base image | `python:3.13-slim` |
| Bifrost libraries | The exact versions in `bifrost/requirements.txt` |
| Playwright / browser binaries | Bundled engine-compatible versions; use the selected Chromium build available in the deployment image |
| LLM provider/runtime | External, selected and versioned by the deployment owner |

The original POC observed Playwright 1.66.0 and Chromium revision 1259 in its Hercules image. Use the image you have installed to check the versions rather than assuming an installed Chromium build can be substituted across different Playwright versions. Tags such as slim/alpine can move. Record tested digests for a repeatable release.

### Development checks

Run the Bifrost regression suite on a development host with Python and package access:

```bash
python3 -m venv .venv
source .venv/bin/activate
python -m pip install -r bifrost/requirements.txt
python -m unittest discover -s bifrost -p 'test_*.py' -v
deactivate
```

These tests cover mocked daemon/Compose interactions and a real local Uvicorn socket. They are valuable regression checks, not proof that the real network, model and browser all work. All 18 tests in the reviewed suite passed during preparation. Real deployment testing is still required.

Check shell syntax separately:

```bash
bash -n start.sh
bash -n stop.sh
bash -n run-case.sh
```

## Troubleshooting

Begin with `docker compose ps`, the generated startup log, and a targeted service log. Diagnose the actual failed layer before reinstalling anything.

| Symptom | What to check |
| --- | --- |
| Docker permission denied | Ensure your administrator account has the intended Docker-group access and a fresh login. Avoid running startup as root to work around file ownership. |
| Container restarting/unhealthy | Inspect `docker compose logs --tail 50 hercules`. If Hercules cannot become healthy, dependent gateway services may not start. |
| Web UI unreachable | Check bind IP, external port, routing/firewall, `hostname -I`, Bifrost health and the URL's allowed host. |
| Native sign-in screen | Ensure you are going through Bifrost, not the private native port. Reload and inspect Bifrost Auth logs if needed. |
| Model list unavailable | Check host/port, `/v1`, model ID, API key mode and network access from Hercules. |
| `LLMUnavailable` | Check inference server availability, request timeouts, model warm-up and resource pressure. |
| `ContextBudgetExceeded` | Check that the selected Hercules tier matches the actual context supported by the model server. |
| `StructuredOutputError` | A model may produce invalid or truncated structured replies. Check model strength, structured-output support, context and server parameters; extra timeout alone may not solve this. |
| Model refuses images | A text-only model may still work from DOM/text observations. Do not assume screenshot interpretation is available. |
| Browser cannot launch | Confirm the target environment/run uses **Chromium** and the tested image contains that compatible executable. |
| False pass or false failure | Inspect the Playwright evidence, assertion source and plan. Rephrase precise expected outcomes, review inferred criteria, and choose Strict appropriately. |
| Test ends earlier than timeout | Step timeouts, model requests, internal retries and total run limits are separate. Inspect the actual error rather than only raising limits. |
| `history.db` PermissionError | Inspect ownership and mode of the bind-mounted workspace, DB and parent directory before changing permissions. |
| DB/history remains hidden | Native daemon history is separate from foreground CLI evidence. Open the run path or wrapper report for CLI runs. |
| Runtime files show on GitHub | Check `git ls-files`; already tracked ignored files need explicit removal from the index. |
| Offline missing image | Import the approved image with the correct tag/architecture; do not use rebuild mode in an offline deployment. |

### Check model and context

```bash
docker compose exec -T -w /work hercules hercules doctor --no-cache
```

Doctor may report warnings while exiting successfully. Check reachability, correct model, tool calling and structured output. An unknown effective context is not the same as a confirmed small context: check the server settings. An image warning for a text-only model is not automatically a fatal error.

The development baseline used a forced floor tier with a 16,384-token model context and one parallel run. Higher profiles can require more context/memory. Increase resources or simplify cases when budgets are exceeded; a larger model does not automatically guarantee accurate testing.

### Fix ownership without deleting evidence

If a failure reports `PermissionError: /work/.hercules/history.db`, do not delete the database or blindly apply `chmod 777`.

Inspect on the host:

```bash
id
ls -ld workspace workspace/.hercules
ls -ln workspace/.hercules/history.db
docker image inspect testzeus/hercules:2.3.1 --format '{{.Config.User}}'
```

Inspect container-side identity if Hercules is running long enough:

```bash
docker compose exec -T hercules id
```

A numeric UID/GID mismatch between the deployment host account and the non-root container account can prevent writes through the bind mount even when paths exist. Use an authorized, a suitable deployment account or file permissions/ACLs limited to the necessary folders that grants both intended users the needed access to directories and files. Confirm the actual UID and GID first; the tested image normally uses UID 1000, but that is not universal. Stop active services and back up important data before permission maintenance. Do not recursively change ownership of the entire repository, model files or all Docker volumes just to fix a single database.

If Git reports dubious repository ownership, inspect repository ownership separately from the writable Hercules workspace. Run Git and startup consistently as the deployment account. Do not disable Git's safety checks globally.

### Startup diagnostics

```bash
ls -lt workspace/reports | head
docker compose ps
docker compose logs --tail 50 hercules
docker compose logs --tail 50 bifrost-auth
docker compose logs --tail 50 bifrost
```

The Bifrost readiness check can be tested from the host using the configured port, for example:

```bash
curl -fsS http://127.0.0.1:7000/_bifrost/ready
```

If bound only to a non-loopback host IP, use the configured bind address instead. A readiness response alone is not a AI model responses or browser execution check.

## Operational and security considerations

This release targets self-hosted single-host deployments on a trusted network, including small teams. It is not advertised as a certified enterprise security platform, a high-availability cluster, or an independently authenticated multi-tenant service.

- Prefer a dedicated QA/staging system. Automated agents can submit forms, create records and change application state.
- Enforce appropriate access to the host and Web UI. An isolated network alone does not imply that all its users are trusted.
- Restrict reachable test targets and model destinations at the network level.
- Use test accounts with only the permissions they need, not production personal credentials.
- Do not send private company page data, secrets or screenshots to an external model without authorization.
- For important features, use reviewed cases and checks based on clear, measurable results. AI checks can be incomplete or incorrect.
- Monitor model response times, service health, disk space, backups and browser compatibility. A healthy container does not guarantee a successful test.
- Do not assume restart-policy recovery restores an interrupted run; review run status and resume/re-run when appropriate.
- Keep private `.env` files and runtime data out of Git, and protect backups.
- Review upstream licensing and component dependencies before redistribution. HEIMDALL integrates existing open-source components; do not claim a new license without a repository license decision.

## Version history

The versions below describe HEIMDALL, not the separate Hercules version. The history is based on the project commits and development work. It does not claim that each milestone has a published Git tag.

| Version / milestone | Period | Highlights |
| --- | --- | --- |
| Early POC (pre-release) | December 2026 | WSL2/Ubuntu experimentation, Docker, small Ollama model, sample frontend and REST API, first checks and evidence. |
| 0.1.0 | December 2026 | First reusable self-hosted bootstrap, Docker deployment, JSON cases, CLI execution, local configuration, model checks and reports. |
| 0.2.0 | December 2026 | Built-in Bifrost web gateway, fixed UI URL, native auto-sign-in, health checks, versioned auth build, offline image workflow and maintenance flags. |
| 0.3.0 | January 2027 | Cleaner repository and settings, removal of the old model template, revised demo checks, and clearer Web UI, online and offline instructions. |

### Early POC

- Validated the initial concept on Windows/WSL2 with Docker Desktop.
- Created a small web application with intentionally defective behavior to check whether an agent could find real problems.
- Tested a very small model through Ollama. It proved connectivity but produced context, timeout and structured-output challenges.
- Moved to a dedicated Ubuntu deployment with a LAN vLLM/Qwen GPU endpoint and 16k context.
- Collected evidence that AI-assisted workflows could execute on the demo, while recognizing false-positive/false-negative risks.

### v0.1.0 — Reusable local deployment

- Established the HEIMDALL project and bundled demo.
- Added local REST and graphical test cases.
- Introduced startup and stop scripts and direct CLI wrapper.
- Added model compatibility checks, report storage and optional Strict per invocation.
- Refactored model connection away from assumptions tied to only one GPU host.

### v0.2.0 — Bifrost

- Integrated Bifrost and its private native sign-in service into Docker Compose.
- Published a single stable Web UI address, leaving Hercules' daemon port private.
- Added health dependencies, startup session verification, controlled recreation, and explicit Bifrost Auth image rebuild.
- Added image-only offline startup support and retained a self-hosted model path.
- Hardened the proxy/auth containers and added regression tests.
- Kept the CLI wrapper for teams that need automation.

### v0.3.0 — Clean deployment and operation

- Uses generated `config.yaml` from generic `.env` settings rather than the obsolete vLLM-specific template.
- Preserves the configurable provider, endpoint, model and private key mechanism.
- Removes legacy plan/template/runtime files from the intended source distribution; keeps the six public demo cases.
- Refines the demonstration cases and supports focused positive/negative test verification.
- Documents Chromium selection in the Web UI, local/offline preparation, clear operating commands, Git hygiene, evidence and backup expectations.
- Keeps Strict off by default and telemetry disabled; allows Strict per appropriate test.
- Retains the gateway, health verification and optional CLI from previous releases.

The platform version is 0.3.0. Hercules remains at 2.3.1 and the Bifrost Auth image remains at 1.0.0. These are separate versions.

### Release acceptance checklist

Before distributing v0.3.0 to a new site:

- [ ] Verify the startup banner displays 0.3.0.
- [ ] Review the commit and tracked files; no model API key, private IP config, history or evidence is included.
- [ ] Install from scratch on a clean VM using only the checkout, documented prerequisites and a private `.env`.
- [ ] Confirm Docker services, Hercules Doctor and Bifrost session health.
- [ ] Run `api-health` and a Chromium smoke from the Web UI; confirm screenshots and results where recorded.
- [ ] Run an intentional negative-control case; investigate an unexpected pass.
- [ ] Stop and restart; confirm intended data persists.
- [ ] Test a fresh imported-image offline deployment using the same images, local model and internal demo.
- [ ] Verify access control, backup recovery, storage policy and model/server limits in the real environment.

## Documentation and credits

HEIMDALL was built by **Yoav Segev**. The project integrates the original work of the TestZeus Hercules, Playwright, Docker, Nginx, Python and model-server communities.

Project: <https://github.com/localhost-42/heimdall>

Useful references (upstream documentation may describe a newer release; prefer the bundled engine's help for exact CLI flags):

- [TestZeus Hercules repository](https://github.com/test-zeus-ai/testzeus-hercules)
- [Hercules: getting started and local models](https://github.com/test-zeus-ai/testzeus-hercules/blob/main/docs/guide/getting-started.md)
- [Hercules: tester UI quick start](https://github.com/test-zeus-ai/testzeus-hercules/blob/main/docs/guide/tester-ui-quick-start.md)
- [Hercules: running tests](https://github.com/test-zeus-ai/testzeus-hercules/blob/main/docs/guide/running-tests.md)
- [Hercules: plans and criteria](https://github.com/test-zeus-ai/testzeus-hercules/blob/main/docs/guide/plans.md)
- [Hercules: exploratory testing](https://github.com/test-zeus-ai/testzeus-hercules/blob/main/docs/guide/explore.md)
- [Hercules: modes and privacy](https://github.com/test-zeus-ai/testzeus-hercules/blob/main/docs/guide/modes-and-privacy.md)
- [Hercules: troubleshooting](https://github.com/test-zeus-ai/testzeus-hercules/blob/main/docs/guide/troubleshooting.md)
- [Playwright Python: browsers](https://playwright.dev/python/docs/browsers)
- [Docker Engine for Ubuntu](https://docs.docker.com/engine/install/ubuntu/)
- [Docker Linux post-installation](https://docs.docker.com/engine/install/linux-postinstall/)
- [Docker networking and firewall considerations](https://docs.docker.com/engine/network/packet-filtering-firewalls/)

---

<div align="center">

**HEIMDALL · Built by Yoav Segev**

Freedom in exploration. Precision in verification.

</div>
