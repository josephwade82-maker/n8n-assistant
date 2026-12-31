---
name: selfhosted-n8n-assistant
description: Use when setting up, checking, or troubleshooting self-hosted n8n Assistant, its n8n sandbox stack, model provider connection, or needed environment variables.
---

# Self-hosted n8n Assistant

Use these rules when you configure or check n8n Assistant on a self-hosted n8n instance.

## What it needs

1. A model provider: an API key for Anthropic, OpenAI, or OpenRouter, or a cloud provider account, or a custom OpenAI-compatible endpoint with `N8N_INSTANCE_AI_MODEL_URL`.
2. A sandbox: `N8N_INSTANCE_AI_SANDBOX_ENABLED=true`. For self-hosting, use the n8n sandbox service provided in this project (`N8N_INSTANCE_AI_SANDBOX_PROVIDER=n8n-sandbox`).
3. The `instance-ai` and `agents` modules loaded. Do not list them in `N8N_DISABLED_MODULES`.

## Sandbox safety

- The Compose runner (`sandbox-runner-1`) is privileged and runs Docker-in-Docker. Treat it as root on its host.
- Run the sandbox stack on a separate Linux host or VM with Docker Compose v2, at least 4 GB RAM, and 2 vCPUs.
- Do not run the sandbox runner on the WO4 with Ollama and other apps. It has 8 GB RAM shared with the GPU and needs a dedicated host.
- Never expose the sandbox runner or the sandbox API to the internet. Allow port 3200 only from the n8n host on the LAN.
- Do not put the model API key in the sandbox `.env`. Keep it in n8n app settings or the Assistant settings page.

## Environment values

The n8n side needs:

```text
N8N_INSTANCE_AI_ENABLED=true
N8N_INSTANCE_AI_SANDBOX_ENABLED=true
N8N_INSTANCE_AI_SANDBOX_PROVIDER=n8n-sandbox
N8N_SANDBOX_SERVICE_URL=http://<sandbox-host-LAN-IP>:3200
N8N_SANDBOX_SERVICE_API_KEY=<same value as SANDBOX_API_KEYS in sandbox .env>
N8N_INSTANCE_AI_MODEL=anthropic/claude-sonnet-5-5
N8N_INSTANCE_AI_MODEL_API_KEY=<model provider API key>
```

Optional values:

- Web search: `N8N_INSTANCE_AI_SEARXNG_URL=http://<sandbox-host-LAN-IP>:8081` or `INSTANCE_AI_BRAVE_SEARCH_API_KEY`.
- Skills on older self-hosted n8n: `N8N_FEATURE_FLAG_OVERRIDES` with `"136_skill_sync":true` and `"130_attach_skills_to_assistant":true`.
- Collections on n8n 3.7 or later: `N8N_KNOWLEDGE_COLLECTIONS_ENABLED=true` when feature flags are off.
- Instance context on older n8n: `N8N_FEATURE_FLAG_OVERRIDES` with `"114_instance_activity_context":true`.

Do not merge two different `N8N_FEATURE_FLAG_OVERRIDES` values. Put all flags in one JSON object.

## Checks

- Sandbox health: `curl http://<sandbox-host>:3200/healthz` returns `{"status":"ok"}`.
- Runner registration: `docker compose logs sandbox-api` shows the runner.
- n8n can reach the sandbox URL from inside its container. Local names such as `umbrel.local` do not work inside a container.
- The sandbox API key in n8n matches `SANDBOX_API_KEYS` in the sandbox `.env`.
- Sign in as owner or admin, then open **Instance settings > Assistant** and finish the prompts. Send a test message from a project.

## Version notes

- Skills need n8n 2.45.0 or later. Import from GitHub needs 2.47.0 or later.
- Collections need n8n 3.7.0 or later. Only agents read collections. n8n Assistant does not read collections yet.
- A local 4B model with a 3072-token context, such as qwen3:4b on the WO4, is too small for reliable n8n Assistant workflow building. Use a stronger hosted model for n8n Assistant, or build a small custom agent workflow with Ollama.
