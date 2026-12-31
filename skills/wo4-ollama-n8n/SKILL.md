---
name: wo4-ollama-n8n
description: Use when a task builds or fixes n8n workflows, AI Agents, or MCP tools that call Ollama (WO4) on Umbrel, or when it needs the WO4 URLs, ports, context limits, or memory rules.
---

# Ollama (WO4) in n8n

Use these facts for Ollama (WO4) on the PELADN WO4 Umbrel.

## URLs and ports

- Inside Umbrel (n8n, agents, other app containers): `http://wo4-ollama_ollama_1:11434`.
- OpenAI-compatible URL inside Umbrel: `http://wo4-ollama_ollama_1:11434/v1`.
- From other devices on the LAN: `http://umbrel.local:11435` or `http://<umbrel-ip>:11435`. Port 11435 has no login. Keep it on the local network only.
- Inside a container, `umbrel.local` does not resolve. Do not use it.
- Port `11434` is the container port. Port `11435` is the host port through the Umbrel app proxy.
- For n8n's Ollama credential, set the Base URL to `http://wo4-ollama_ollama_1:11434`. Do not add `/v1` for the Ollama node.

## Limits and memory

- The app sets `OLLAMA_CONTEXT_LENGTH=3072`, `OLLAMA_MAX_LOADED_MODELS=1`, `OLLAMA_NUM_PARALLEL=1`, and `OLLAMA_KEEP_ALIVE=10m`.
- It runs one model and one request at a time on Vulkan0 (Vega 7 iGPU).
- If other apps run and free RAM drops below about 1 GiB, lower the context to `2048` in the app settings.
- At 3072 context, qwen3:4b uses about 2.9 GB of GPU memory and leaves about 3.5 GiB of system RAM free after a near-limit run.
- The last test sent 2934 prompt tokens, generated 64 tokens, used 3000 of 3072 tokens, and had no truncation.

## Tools and MCP

- Ollama has a tool-calling API but no MCP client and no sub-agent manager.
- In n8n, connect the AI Agent node to the Ollama Chat Model node and add the MCP Client Tool node.
- Keep tool output small for the 3072 context: return only needed fields, limit lists, shorten long text, and keep large data in n8n.
- Use one or two tools per Agent. Each tool description and result uses tokens.
- For sub-agent style work, call a second n8n workflow as a tool and return a short result.

## Security and secrets

- Never use `OLLAMA_ORIGINS="*"`. Keep the Umbrel host origins only.
- Port 11435 has no login by design, so keep it on the local network only. Do not forward it on the router.
- Keep API keys and passwords in n8n credentials or app settings. Do not put secrets in node text, prompts, or workflow JSON.
