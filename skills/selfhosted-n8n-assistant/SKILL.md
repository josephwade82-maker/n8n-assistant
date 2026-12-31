---
name: selfhosted-n8n-assistant
description: Use when setting up, checking, or troubleshooting self-hosted n8n Assistant, its n8n sandbox service, model provider connection, or needed environment variables.
---

# Self-hosted n8n Assistant

Use these rules when you configure or check n8n Assistant on a self-hosted n8n instance.

## What it needs

1. A model provider: an API key for Anthropic, OpenAI, or OpenRouter, or a custom OpenAI-compatible endpoint with `N8N_INSTANCE_AI_MODEL_URL`.
2. A sandbox: `N8N_INSTANCE_AI_SANDBOX_ENABLED=true`. For self-hosting, use the n8n sandbox service in this project (`N8N_INSTANCE_AI_SANDBOX_PROVIDER=n8n-sandbox`).
3. The `instance-ai` and `agents` modules loaded. Do not list them in `N8N_DISABLED_MODULES`.

## Sandbox safety and size

- The Compose runner (`sandbox-runner-1`) is privileged and runs Docker-in-Docker. Treat it as root on its host.
- Run the sandbox stack on a separate Linux Docker host with Docker Compose v2.
- The Docker runner creates sandbox containers, not full virtual machines. For a real VM, use the Firecracker runner with `VCPUS=2`, `MEM_MIB=4096`, and `FIRECRACKER_ROOTFS_SIZE_MB=4096` at snapshot build time. For stronger container isolation, use Sysbox on Kubernetes; it is not a VM.
- In this setup, one sandbox gets 2 CPU cores, 4 GB RAM, and a 4 GB writable disk. Tune `SANDBOX_RUNNER_DEFAULT_CPU_PERCENT`, `SANDBOX_RUNNER_DEFAULT_MEMORY_MB`, `SANDBOX_RUNNER_DEFAULT_DISK_QUOTA_MB`, and `SANDBOX_RUNNER_CAPACITY_TOTAL` in `.env` to match the host.
- For more sandboxes, raise `SANDBOX_RUNNER_CAPACITY_TOTAL` and `SANDBOX_RUNNER_DISK_QUOTA_POOL_SIZE_GB` together. Pool GB must cover `4 × capacity × 1.2`; host RAM needs 4 GB per sandbox plus runner overhead.
- Never expose the sandbox runner or the sandbox API to the internet. Allow TCP port 3200 only from the n8n host on the LAN. Bind the API to the host LAN IP and use a firewall rule (`firewall-ufw.sh` on UFW).
- TLS is optional: `SANDBOX_TLS=1` runs Caddy on port 3200 with a local CA. n8n must trust `caddy-root.crt` via `NODE_EXTRA_CA_CERTS` and use `https://vmservice.local:3200`.
- Web search is optional: SearXNG via `./n8n_setup.sh search up` with `N8N_INSTANCE_AI_SEARXNG_URL=http://vmservice.local:8081`, or `INSTANCE_AI_BRAVE_SEARCH_API_KEY` (no `N8N_` prefix; Brave wins if both are set).
- Do not put the model API key in the sandbox `.env`. Keep it in n8n settings.

## Network name and port

- Remote n8n uses `http://vmservice.local:3200`.
- `vmservice.local` must resolve to the Docker host's LAN IP on the n8n host. Use a LAN DNS record or a hosts entry. Docker does not publish this name to other machines.
- The host publishes TCP port 3200. Use port 3200 in the n8n URL.

## Environment values

The n8n side needs:

```text
N8N_INSTANCE_AI_ENABLED=true
N8N_INSTANCE_AI_SANDBOX_ENABLED=true
N8N_INSTANCE_AI_SANDBOX_PROVIDER=n8n-sandbox
N8N_SANDBOX_SERVICE_URL=http://vmservice.local:3200
N8N_SANDBOX_SERVICE_API_KEY=<same value as SANDBOX_API_KEYS in sandbox .env>
N8N_INSTANCE_AI_MODEL=anthropic/claude-sonnet-5-5
N8N_INSTANCE_AI_MODEL_API_KEY=<model provider API key>
```

Optional values:

- Skills on older self-hosted n8n: `N8N_FEATURE_FLAG_OVERRIDES` with `"136_skill_sync":true` and `"130_attach_skills_to_assistant":true`.
- Collections on n8n 3.7 or later: `N8N_KNOWLEDGE_COLLECTIONS_ENABLED=true` when feature flags are off.
- Instance context on older n8n: `N8N_FEATURE_FLAG_OVERRIDES` with `"114_instance_activity_context":true`.

Put all feature flags in one JSON object. Do not set `N8N_FEATURE_FLAG_OVERRIDES` twice.

## Checks

- Sandbox health: `curl http://<sandbox-host>:3200/healthz` returns `{"status":"ok"}`.
- Runner registration: `docker compose logs sandbox-api` shows the runner.
- Disk quota: `docker compose logs sandbox-runner-1` shows `disk quota enforcement: ENABLED`.
- `./n8n_setup.sh verify` runs health, runner, quota, DNS, `smoke_test.sh` (create, exec, delete), and `verify_limits.sh` (cgroup 2 CPU / 4 GB RAM / 4 GB disk). If the only sandbox slot is busy, these checks skip; do not treat a skip as a failure.
- `./watchdog.sh` checks health, runner registration, quota, and free disk. `./backup.sh backup --full` saves volumes after stopping the stack.
- n8n can resolve `vmservice.local` and reach `http://vmservice.local:3200/healthz` from its container.
- The sandbox API key in n8n matches `SANDBOX_API_KEYS` in the sandbox `.env`.
- Sign in as owner or admin, then open **Instance settings > Assistant** and finish the prompts. Send a test message from a project.

## Version notes

- Skills need n8n 2.45.0 or later. Import from GitHub needs 2.47.0 or later.
- Collections need n8n 3.7.0 or later. Only agents read collections. n8n Assistant does not read collections yet.
- The n8n sandbox service image tag is the release number without `v`, for example `service/v1.21.0` is image tag `1.21.0`.
