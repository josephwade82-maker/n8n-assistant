# Self-hosted n8n sandbox reference

Source: https://docs.n8n.io/deploy/host-n8n/configure-n8n/set-up-n8n-assistant

## What n8n Assistant needs

1. A model provider: an API key for Anthropic, OpenAI, or OpenRouter, or a
   custom OpenAI-compatible endpoint with `N8N_INSTANCE_AI_MODEL_URL`.
2. A sandbox. This stack runs the n8n sandbox service with `sandbox-api`,
   `sandbox-runner-1`, and `sandbox-certs` containers.
3. The `instance-ai` and `agents` modules. Both load by default unless
   `N8N_DISABLED_MODULES` includes them.

## Sandbox

The bundled Docker runner is privileged and uses Docker-in-Docker. Run it only
on a dedicated Linux Docker host. For production with stronger isolation, the
n8n docs recommend Kubernetes with Sysbox or Daytona.

The Docker runner creates a sandbox container per session. It does not create a
full virtual machine. Docker containers are the bundled development and testing
path. For a real VM per sandbox, use the Firecracker runner, which builds
microVMs with fixed `VCPUS`, `MEM_MIB`, and rootfs size. For the
n8n-recommended production option, use Sysbox on Kubernetes; it gives stronger
container isolation without `privileged: true`, but it is not a VM. See
`real-vm-options.md` for the 2-core, 4 GB settings for Firecracker and Sysbox.

In this Docker runner setup, each sandbox container gets:

| Resource | Value | Variable |
| --- | --- | --- |
| CPU | 2 cores | `SANDBOX_RUNNER_DEFAULT_CPU_PERCENT=200` |
| Memory | 4 GB | `SANDBOX_RUNNER_DEFAULT_MEMORY_MB=4096` |
| Writable disk | 4 GB | `SANDBOX_RUNNER_DEFAULT_DISK_QUOTA_MB=4096` |
| Concurrent sandboxes | 1 | `SANDBOX_RUNNER_CAPACITY_TOTAL=1` |

The disk limit needs a loopback XFS quota pool. The runner creates it on the
`sandbox-runner-pool` volume. Check the runner logs for
`disk quota enforcement: ENABLED`.

Remote n8n reaches the sandbox API at `http://vmservice.local:3200`. The host
publishes TCP port 3200 for the sandbox API. Add a DNS record (or hosts entry
on the n8n host) that points `vmservice.local` to the Docker host's LAN IP.

Optional extras in this repo:

- TLS: set `SANDBOX_TLS=1` in `.env` to run Caddy on port 3200 with a local CA.
  Use `https://vmservice.local:3200` in n8n and trust the Caddy root cert.
- Web search: `./n8n_setup.sh search up` starts SearXNG on port 8081. Set
  `N8N_INSTANCE_AI_SEARXNG_URL=http://vmservice.local:8081` in n8n, or use
  Brave with `INSTANCE_AI_BRAVE_SEARCH_API_KEY` (Brave wins if both are set).
- More capacity: raise `SANDBOX_RUNNER_CAPACITY_TOTAL` and the disk-quota pool
  together. The pool must cover `4 GB × capacity × 1.2`, and the host needs
  4 GB RAM per extra sandbox plus runner overhead.
- Hardening: use `firewall-ufw.sh` and set `SANDBOX_API_BIND` to the host LAN
  IP. Keep port 3200 on the LAN only.
- Operations: `backup.sh` backs up named volumes, `watchdog.sh` checks health,
  runner, quota, and free disk, and `verify_limits.sh` proves the 2 CPU / 4 GB
  RAM / 4 GB disk limits inside a temporary sandbox.

## n8n environment variables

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

- Custom OpenAI-compatible endpoint: set `N8N_INSTANCE_AI_MODEL_URL=https://<host>/v1`
  and `N8N_INSTANCE_AI_MODEL=openai/<model>`. Set
  `N8N_INSTANCE_AI_MODEL_API_FORMAT=chat` if the endpoint has no Responses API.
- Skills on older self-hosted n8n: `N8N_FEATURE_FLAG_OVERRIDES` with
  `"136_skill_sync":true` and `"130_attach_skills_to_assistant":true`.
- Collections on n8n 3.7 or later: `N8N_KNOWLEDGE_COLLECTIONS_ENABLED=true`
  when feature flags are off.
- Instance context on older n8n: `N8N_FEATURE_FLAG_OVERRIDES` with
  `"114_instance_activity_context":true`.

Do not set `N8N_FEATURE_FLAG_OVERRIDES` twice. Put all flags in one JSON object.
Do not list `instance-ai` or `agents` in `N8N_DISABLED_MODULES`.

## Checks

```sh
curl http://<sandbox-host>:3200/healthz
docker compose logs sandbox-api | grep -i runner
docker compose logs sandbox-runner-1 | grep -i "disk quota"
```

The health check returns `{"status":"ok"}`.

## Skills and collections

- Skills use the Agent Skills format: a folder with `SKILL.md`.
- Manage skills in **Instance settings > Context > Skills**.
- Skills need n8n 2.45.0 or later. Import from GitHub needs 2.47.0 or later.
- Collections need n8n 3.7.0 or later and a configured sandbox. Only agents read
  collections. n8n Assistant does not read collections yet.
- Collection limits: CSV, Markdown, PDF, and TXT; 25 MB per file; 10 files per
  upload; 1.5 GB per collection.

## Versions checked

- n8n latest release seen on 2026-12-31: `n8n@3.7.9`.
- n8n sandbox service latest release seen on 2026-12-31: `service/v1.21.0`
  (image tag `1.21.0`, without the `v`).
- Sandbox resource variables come from the n8n sandbox service configuration
  docs: https://github.com/n8n-io/n8n-sandbox-service/blob/main/docs/configuration.md
