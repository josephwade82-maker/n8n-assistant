# n8n Assistant troubleshooting

## n8n says it cannot connect to the sandbox

Check:

1. `./n8n_setup.sh verify` on the sandbox host returns `{"status":"ok"}`.
2. `N8N_SANDBOX_SERVICE_URL` uses the sandbox host's LAN IP and port `3200`, not `sandbox-api` unless n8n is in the same Compose project.
3. `N8N_SANDBOX_SERVICE_API_KEY` in n8n matches `N8N_SANDBOX_SERVICE_API_KEY` (and `SANDBOX_API_KEYS`) in the sandbox `.env`.
4. The firewall on the sandbox host lets the Umbrel host reach TCP port 3200.
5. The labels `app_proxy` and other Umbrel login pages do not protect port 3200. Keep port 3200 on the LAN only.

## n8n Assistant is missing from Instance settings

Check:

1. You are signed in as an instance owner or admin.
2. `N8N_DISABLED_MODULES` does not include `instance-ai` or `agents`.
3. On self-hosted Business and Enterprise plans, use n8n 3.6.0 or later.
4. Restart n8n after changing environment variables.

## Skills are missing

- Skills need n8n 2.45.0 or later.
- On older self-hosted versions, set the feature flags `136_skill_sync` and `130_attach_skills_to_assistant` to `true` in `N8N_FEATURE_FLAG_OVERRIDES` and restart n8n.
- Keep other feature flag values in the same JSON object.
- Skills need agents, n8n Assistant, or instance-level MCP access to be on.

## Collections are missing

- Collections need n8n 3.7.0 or later. The Umbrel n8n app at 2.50.16 does not have them.
- On n8n 3.7 or later, set `N8N_KNOWLEDGE_COLLECTIONS_ENABLED=true` if n8n has not turned them on yet.
- Collections need a configured sandbox to upload files and to let agents search them.
- Only agents read collections. n8n Assistant does not read collections yet.

## n8n test workflow fails with ENOTFOUND umbrel.local

n8n runs in a container. Use `http://wo4-ollama_ollama_1:11434` inside Umbrel. Use `umbrel.local` only from a browser or another device on the LAN.

## Model output is cut off or tool calls loop

The WO4 uses a 3072-token context. Shorten the system prompt, limit tool output, use one or two tools per Agent, and keep memory small. If free RAM is below about 1 GB, lower the Ollama context to 2048.

## Sandbox host runs out of memory

The bundled runner uses Docker-in-Docker and needs at least 4 GB RAM and 2 vCPUs. Move it to a dedicated host. Do not run it beside Ollama on the WO4.
