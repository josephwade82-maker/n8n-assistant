# Self-hosted n8n Assistant reference

Source: https://docs.n8n.io/deploy/host-n8n/configure-n8n/set-up-n8n-assistant

## What n8n Assistant needs

1. A model provider: API key for Anthropic, OpenAI, or OpenRouter, or an account with Google Vertex AI, Amazon Bedrock, or Microsoft Foundry. A local or custom OpenAI-compatible endpoint works with `N8N_INSTANCE_AI_MODEL_URL`.
2. A sandbox. For self-hosting, the n8n sandbox service uses `sandbox-api`, `sandbox-runner-1`, and `sandbox-certs` containers.
3. The `instance-ai` and `agents` modules. Both load by default unless `N8N_DISABLED_MODULES` includes them.

## Sandbox warning

The bundled sandbox runner runs with `privileged: true` and Docker-in-Docker. Code that escapes the sandbox reaches the host. The docs say to run it on a dedicated host or VM with nothing else on it, for development and testing. For production, the docs recommend the n8n sandbox service with Sysbox runners on Kubernetes, or Daytona as a managed sandbox.

Choice for this setup: run the bundled sandbox stack on a separate Docker host on the LAN, with no other workloads on it. The n8n host (Umbrel) never runs the sandbox. Use Kubernetes with Sysbox when you need strong isolation and no third party. Use Daytona when you accept that a third party processes the workflow data used in the sandbox.

Do not run the bundled sandbox on the WO4 with Ollama. The WO4 has 8 GB system RAM plus 8 GB UMA VRAM, and the sandbox stack asks for at least 4 GB RAM and 2 vCPUs by itself.

## Manual sandbox steps

1. Run the sandbox stack on a separate Docker host: `./n8n_setup.sh up`.
2. Point n8n at it:

```text
N8N_INSTANCE_AI_SANDBOX_ENABLED=true
N8N_INSTANCE_AI_SANDBOX_PROVIDER=n8n-sandbox
N8N_SANDBOX_SERVICE_URL=http://<sandbox-host>:3200
N8N_SANDBOX_SERVICE_API_KEY=<matches SANDBOX_API_KEYS on the sandbox API>
```

3. Add the model settings, then restart n8n.
4. Open **Instance settings > Assistant**, enable n8n Assistant if it is off, and finish the prompts.
5. Send a test message from a project.

## Environment variables

| Variable | Use |
| --- | --- |
| `N8N_INSTANCE_AI_ENABLED` | `true` turns n8n Assistant on. `false` turns it off. |
| `N8N_INSTANCE_AI_MODEL` | Provider and model, for example `anthropic/claude-sonnet-5-5`. |
| `N8N_INSTANCE_AI_MODEL_API_KEY` | API key for the selected provider. |
| `N8N_INSTANCE_AI_MODEL_URL` | Base URL for a custom OpenAI-compatible endpoint. |
| `N8N_INSTANCE_AI_MODEL_API_FORMAT` | `chat` uses Chat Completions only. `auto` tries Responses first. |
| `N8N_INSTANCE_AI_SANDBOX_ENABLED` | `true` lets Assistant run code in the sandbox. |
| `N8N_INSTANCE_AI_SANDBOX_PROVIDER` | `n8n-sandbox` or `daytona`. |
| `N8N_SANDBOX_SERVICE_URL` | URL of the sandbox API, reachable from n8n. |
| `N8N_SANDBOX_SERVICE_API_KEY` | Must match `SANDBOX_API_KEYS` on the sandbox API. |
| `N8N_INSTANCE_AI_SEARXNG_URL` | Optional SearXNG URL for web search. |
| `INSTANCE_AI_BRAVE_SEARCH_API_KEY` | Optional Brave Search key. No `N8N_` prefix. |

Do not store current secret values in a collection or document. Keep them in app settings.

## Skills and context

- Skills use the Agent Skills format: a folder with `SKILL.md` and optional Markdown files in `references/`. n8n does not run skill scripts.
- Manage skills in **Instance settings > Context > Skills**.
- Skills need n8n 2.45.0 or later. Import from GitHub needs 2.47.0 or later.
- Collections hold files that agents in a project can search. Collections need n8n 3.7.0 or later and a configured sandbox.
- Only agents read collections. n8n Assistant and MCP clients do not read collections yet.
- Uploaded files can be CSV, Markdown, PDF, or TXT. Limit: 25 MB per file, 10 files per upload, 1.5 GB per collection.

## Checks

```sh
curl http://<sandbox-host>:3200/healthz
docker compose logs sandbox-api | grep -i runner
```

The health check returns `{"status":"ok"}`.

## Versions checked

- n8n latest release seen on 2026-12-31: `n8n@3.7.9`.
- n8n sandbox service latest release seen on 2026-12-31: `service/v1.21.0` (image tag `1.21.0`, without the `v`).
- Umbrel n8n app installed on the WO4: `2.50.16`. It supports skills but not Collections (needs 3.7.0 or later).
