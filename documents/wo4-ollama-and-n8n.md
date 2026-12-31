# Ollama (WO4) and n8n reference

This page describes the Ollama (WO4) app on the PELADN WO4 Umbrel and how n8n uses it.

## Addresses

- From n8n and other apps on the same Umbrel: `http://wo4-ollama_ollama_1:11434`.
- OpenAI-compatible base URL from n8n: `http://wo4-ollama_ollama_1:11434/v1`.
- From other devices on the LAN: `http://umbrel.local:11435` or `http://192.168.100.59:11435`.
- Port `11434` is the Ollama container port inside Umbrel. Port `11435` is the host port through the Umbrel app proxy.

n8n runs in a container. It cannot resolve `umbrel.local`. Use the container name inside Umbrel.

## Login and origins

- Port `11435` has no Umbrel login, so API clients can stay connected and keep Ollama active. Keep port `11435` on the local network only and do not forward it on the router.
- Apps on Umbrel use the internal URL `http://wo4-ollama_ollama_1:11434`.
- `OLLAMA_ORIGINS` lists only `http://umbrel.local:11435`, `http://192.168.100.59:11435`, `http://localhost:11435`, and `http://127.0.0.1:11435`.

## Model and memory

- Model used for tests: `qwen3:4b` (Q4_K_M, 2.32 GiB file).
- GPU: Vega 7 iGPU through Vulkan (`Vulkan0`, AMD Radeon Graphics RADV RENOIR). All 37/37 layers run on the GPU.
- Context: `OLLAMA_CONTEXT_LENGTH=3072`.
- Limits: `OLLAMA_MAX_LOADED_MODELS=1`, `OLLAMA_NUM_PARALLEL=1`, `OLLAMA_KEEP_ALIVE=10m`.
- At 3072 context: KV cache 432 MiB, model buffer 2375.91 MiB, Vulkan compute buffer 78.01 MiB. Total GPU memory is about 2.9 GB.
- Near-limit test: 2934 prompt tokens plus 64 output tokens, 3000 of 3072 tokens used, `truncated = 0`, about 3.48 GiB RAM free after the run.
- Busy-apps stress test (1.5 GiB extra RAM busy): no truncation, about 0.93 GiB RAM free. If free RAM drops below about 1 GB, set `OLLAMA_CONTEXT_LENGTH=2048` in the app settings and restart the app.

## n8n AI Agent with Ollama and MCP

- Add an AI Agent node.
- Connect the Ollama Chat Model node with the Ollama credential Base URL `http://wo4-ollama_ollama_1:11434` and model `qwen3:4b`.
- To use MCP tools, connect the MCP Client Tool node to the Agent.
- Ollama does not connect to MCP servers itself and has no sub-agent manager. n8n runs the MCP client and tool loop.
- Keep tool output small for the 3072 context. Return only needed fields, limit list size, and summarize long text.
- Add one or two tools per Agent.
