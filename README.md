# Self-hosted n8n Assistant setup

This folder holds a self-hosted setup for **n8n Assistant**, based on the
official guide:
https://docs.n8n.io/deploy/host-n8n/configure-n8n/set-up-n8n-assistant

It focuses on the self-hosted sandbox path: run the n8n sandbox stack, point
your n8n instance at it, and add the model settings.

## Read this first

- **n8n Assistant is a built-in n8n feature, not an imported workflow.** You
  turn it on with environment variables and **Instance settings > Assistant**.
  The file `workflows/n8n_setup.json` is only a small check workflow for the
  Ollama (WO4) connection.
- **Do not run the sandbox stack on the WO4.** The bundled sandbox runner
  (`sandbox-runner-1`) is privileged and uses Docker-in-Docker, which is close
  to root on its host. The official docs ask for at least 4 GB RAM and 2 vCPUs
  and a dedicated host or VM. The WO4 has 8 GB RAM shared with Ollama and its
  GPU. Use a separate Linux host or VM with Docker Compose v2, or use the
  managed Daytona sandbox or a Kubernetes Sysbox setup from the official guide
  for production.
- **The n8n app on Umbrel is version 2.50.16.** It supports skills (2.45+), but
  not Collections (needs n8n 3.7.0+). Skills work in **Instance settings >
  Context > Skills**. Collections and the agent knowledge base need a newer
  n8n. See `documents/n8n-assistant-selfhosting.md`.
- **Ollama (WO4) port 11435 has no login.** This keeps API clients connected.
  Use the internal URL inside Umbrel. Keep port 11435 on the local network
  only.
- **Use a strong hosted model for n8n Assistant.** qwen3:4b with a 3072-token
  context on the WO4 is too small for reliable Assistant workflow building.
  A local OpenAI-compatible endpoint is possible, but it is not recommended
  for the built-in Assistant. Use Ollama in a small custom agent workflow
  instead.

## Where the sandbox comes from

The sandbox runs code and works with files for n8n Assistant and Agents. It
never runs on the n8n host (the Umbrel). Choose where it runs:

- **Our choice for this setup: the self-hosted sandbox stack on a separate
  Docker host.** It keeps workflow data in your network and needs no third
  party. It is the `compose.yml` stack in this folder. The official docs list
  the bundled stack as development and testing only, because its privileged
  runner gives weak isolation. Put it on a dedicated host or VM with no other
  workloads, keep it on the LAN, and do not put secrets in the sandboxes.
- **Daytona (managed sandbox):** easiest, production-grade, and needs no
  sandbox host. n8n sends the workflow data used in the sandbox to Daytona, a
  third party. Use it if that is acceptable and you do not want to run a
  sandbox host.
- **Kubernetes with Sysbox:** self-hosted production option from the n8n
  docs. Workflow data stays in your infrastructure and runners are not
  privileged. It needs a Kubernetes 1.32+ cluster and a dedicated Ubuntu node
  pool with Sysbox (4 CPUs and 4 GB RAM per node). Use it if you need strong
  isolation without a third party.

To switch to Daytona, skip `compose.yml`, `n8n_setup.sh`, and
`searxng-settings.yml`, and set these n8n environment variables instead:

```text
N8N_ENABLED_MODULES=instance-ai
N8N_INSTANCE_AI_SANDBOX_ENABLED=true
N8N_INSTANCE_AI_SANDBOX_PROVIDER=daytona
N8N_INSTANCE_AI_SANDBOX_IMAGE=daytonaio/sandbox:0.5.3-slim
DAYTONA_API_URL=https://app.daytona.io/api
DAYTONA_API_KEY=<your Daytona API key>
```

You also need a Daytona account and an LLM API key.

## Files

| Path | Use |
| --- | --- |
| `n8n_setup.sh` | Self-hosting setup workflow: makes `.env`, starts the sandbox stack, checks health, and prints the n8n settings to add. |
| `compose.yml` | Sandbox stack: `sandbox-certs`, `sandbox-api`, `sandbox-runner-1`, and optional `searxng`. |
| `.env.example` | Example secrets and bind settings. The script generates a real `.env`; `.env` is ignored by Git. |
| `searxng-settings.yml` | Turns on the JSON API that n8n web search needs. |
| `skills/` | Three Agent Skills in `SKILL.md` format: WO4 Ollama rules, self-hosted Assistant rules, and small-context agent design. |
| `documents/` | Markdown reference pages for collections or agent knowledge: WO4 and n8n, self-hosting, troubleshooting. |
| `datasets/` | CSV reference tables: WO4 facts, Assistant environment variables, and setup checks. |
| `workflows/n8n_setup.json` | Optional importable n8n workflow that tests `http://wo4-ollama_ollama_1:11434/api/tags`. |
| `workflows/n8n_sandbox_health.json` | Optional importable n8n workflow that checks the sandbox `/healthz` endpoint from n8n with a Header Auth credential. Run it before you enable the Assistant. |

## Self-hosted setup steps

### 1. Prepare a separate Docker host

Use a Linux machine or VM with Docker Engine, Docker Compose v2, `curl`, and
`openssl`. Give it at least 4 GB RAM and 2 vCPUs. Do not use the WO4.

Your user must be able to run `docker` without `sudo`. Run `docker info` to
check. If it says `permission denied`, add your user to the `docker` group,
then log out and sign in again:

```sh
sudo usermod -aG docker $USER
```

Copy this `n8n-assistant` folder to that host.

#### If you already ran the script with `sudo`

A `sudo` run can leave `.env` owned by `root`. Your user then cannot read
it, and the script uses wrong defaults or fails. Clean up the old run before
you start the stack without `sudo`.

1. Stop the stack from the same folder you used with `sudo`:

   ```sh
   sudo ./n8n_setup.sh down
   ```

   This removes the containers. The Docker volumes stay.

2. Find files in this folder that your user does not own:

   ```sh
   find . -not -user "$USER" -ls
   ```

   A common result is `.env` owned by `root`. Give your user ownership of the
   clone folder:

   ```sh
   sudo chown -R "$USER:$USER" .
   ```

   Run this only in the `n8n-assistant` folder. Do not run it on other
   folders.

3. Check for old containers from this stack:

   ```sh
   docker ps -a --filter label=com.docker.compose.project=n8n-sandbox
   ```

   If old containers remain, remove them:

   ```sh
   docker compose down --remove-orphans
   ```

   Containers belong to the Docker daemon, not to your Linux user. You can
   remove them as your user after you fix Docker access. Do not change files
   under `/var/lib/docker`.

4. Check that `.env` is owned by you and has mode `600`:

   ```sh
   ls -l .env
   ```

5. Start the stack without `sudo`:

   ```sh
   ./n8n_setup.sh up
   ```

### 2. Start the sandbox stack

```sh
chmod +x n8n_setup.sh
./n8n_setup.sh up
```

The script:

1. Checks that it can reach the Docker daemon and stops with a clear message
   if it cannot.
2. Creates `.env` with random secrets and mode `600` if `.env` does not exist.
3. Checks that `compose.yml` uses `SANDBOX_API_PORT` for the sandbox API port
   and that `.env` sets `SANDBOX_API_PORT` to a valid port. If not, it stops
   with a clear error before Compose starts.
4. Checks if any process listens on the sandbox host port before it starts
   Compose. If the port is not the healthy sandbox API, it stops and tells
   you to set `SANDBOX_API_PORT` in `.env`.
5. Starts `sandbox-certs`, `sandbox-api`, `sandbox-runner-1`, and `searxng`.
6. Waits for `http://127.0.0.1:<port>/healthz` to return `{"status":"ok"}`.
7. Waits up to 3 minutes for the runner to register in the `sandbox-api` logs.
8. Checks the health endpoint and runner log again.
9. Prints the n8n settings to add. It never prints secret values.

`SANDBOX_API_BIND=0.0.0.0` in the generated `.env` lets the Umbrel n8n app
reach the sandbox API on the LAN. Set it to the Docker host's LAN IP to narrow
the bind, or to `127.0.0.1` if n8n runs on the same host. Keep the sandbox API
port closed on your router and allow it in the host firewall only from the
Umbrel IP.

The default host port is `3200`. n8n uses this host port. The container still
listens on port `8080` inside Docker. If another app on the Docker host uses
port `3200`, set another port in `.env` and run `up` again:

```text
SANDBOX_API_PORT=3200
```

Then use that port in the n8n settings and check URLs.

Check the stack at any time:

```sh
./n8n_setup.sh verify
./n8n_setup.sh status
./n8n_setup.sh logs
```

Stop it with `./n8n_setup.sh down`. Volumes stay.

### 3. Add the n8n environment variables

In Umbrel, open the n8n app settings and add these custom environment
variables, then restart the n8n app. Fill the angle-bracket values.

```text
N8N_INSTANCE_AI_ENABLED=false
N8N_INSTANCE_AI_SANDBOX_ENABLED=true
N8N_INSTANCE_AI_SANDBOX_PROVIDER=n8n-sandbox
N8N_SANDBOX_SERVICE_URL=http://<docker-host-LAN-IP>:3200
N8N_SANDBOX_SERVICE_API_KEY=<N8N_SANDBOX_SERVICE_API_KEY from sandbox .env>
N8N_INSTANCE_AI_MODEL=anthropic/claude-sonnet-5-5
N8N_INSTANCE_AI_MODEL_API_KEY=<your model provider API key>
```

- `N8N_INSTANCE_AI_ENABLED=false` keeps n8n Assistant off while you run the
  sandbox check in step 4. You turn it on in step 5.
- Read the sandbox API key from the `.env` file on the Docker host. Do not
  write it into this folder or a document.
- Other model examples: `openai/gpt-5.5` or
  `openrouter/deepseek/deepseek-v4-pro`. Replace `N8N_INSTANCE_AI_MODEL_API_KEY`
  with the key for that provider.
- For a custom OpenAI-compatible endpoint, add
  `N8N_INSTANCE_AI_MODEL_URL=https://<host>/v1` and set
  `N8N_INSTANCE_AI_MODEL=openai/<model>`. Add
  `N8N_INSTANCE_AI_MODEL_API_FORMAT=chat` if the endpoint has no Responses API.
- Optional web search: set `SEARXNG_BIND` in the sandbox `.env` to the Docker
  host's LAN IP or `0.0.0.0`, run `./n8n_setup.sh up` again, then add
  `N8N_INSTANCE_AI_SEARXNG_URL=http://<docker-host-LAN-IP>:8081`. Or set
  `INSTANCE_AI_BRAVE_SEARCH_API_KEY` (no `N8N_` prefix).

For older self-hosted n8n (like 2.50.16), you can also add one JSON object
with all needed feature flags:

```text
N8N_FEATURE_FLAG_OVERRIDES={"114_instance_activity_context":true,"136_skill_sync":true,"130_attach_skills_to_assistant":true,"128_mcp_skills_extension":true}
```

Do not set `N8N_FEATURE_FLAG_OVERRIDES` twice. Put all flags in one object.
Do not list `instance-ai` or `agents` in `N8N_DISABLED_MODULES`.

### 4. Import and run the check workflows

Run the sandbox check before you turn on n8n Assistant in step 5.

**Check the sandbox from n8n.** Select **Import from File** and choose
`workflows/n8n_sandbox_health.json`. Then:

1. Open the **Check sandbox health** node.
2. Change the URL host `sandbox-host` to your Docker host's LAN IP address or
   name, and use your sandbox API host port (`SANDBOX_API_PORT`, default
   `3200`), for example `http://192.168.100.50:3200/healthz`.
3. Create a **Header Auth** credential in n8n (for example, name it
   `Sandbox API Key`). Set **Name** to `X-Api-Key` and **Value** to the
   `N8N_SANDBOX_SERVICE_API_KEY` value from the sandbox `.env` file.
4. Select that credential in the **Check sandbox health** node.
5. Run the workflow with the manual trigger.

The response should be `{"status":"ok"}`. This shows that n8n can reach the
sandbox on the port you set and that the credential is attached.

The sandbox health endpoint is public and does not check the API key. A 200
reply does not prove that the key is valid. To check the key, change the URL
path from `/healthz` to `/sandboxes` and run it again: a 200 reply means the
key is accepted, and a 401 reply means the key is missing or wrong. Set the
path back to `/healthz` after the check.

The workflow uses a Header Auth credential because n8n 2.50.16 blocks `$env`
in node expressions by default. Do not set `N8N_BLOCK_ENV_ACCESS_IN_NODE=false`
to work around this; keep the key in the credential instead.

**Check Ollama (WO4).** Select **Import from File** and choose
`workflows/n8n_setup.json`. Run it with the manual trigger. It sends a GET
request to `http://wo4-ollama_ollama_1:11434/api/tags` and should return the
local model list. This checks that n8n can reach Ollama (WO4).

### 5. Enable n8n Assistant in n8n

First, remove `N8N_INSTANCE_AI_ENABLED=false` from the n8n app settings (or
set it to `true`), then restart the n8n app. Sign in as an instance owner or
admin:

1. Open **Instance settings > Assistant**.
2. Turn n8n Assistant on if it is off.
3. Finish the prompts. Disable web search if you did not set it up.
4. Open n8n Assistant in a project and send a test message.

### 6. Add skills

Skills follow the Agent Skills format: one folder per skill with `SKILL.md`.

- On n8n 2.45+: open **Instance settings > Context > Skills** and create a
  skill from each file in `skills/`. Copy the name, description, and
  instructions into the form.
- On n8n 2.47+ with Skill Sync: push this folder to a Git repository and
  import the skills from GitHub.
- On older self-hosted n8n, turn on the skill feature flags above first.

The skills in this folder:

- `wo4-ollama-n8n`: addresses, ports, limits, and MCP rules for Ollama (WO4).
- `selfhosted-n8n-assistant`: sandbox, model, environment, and verification
  rules for n8n Assistant.
- `small-context-agent-design`: rules for agents on a 3072-token local model.

### 7. Add documents and datasets

- **n8n 3.7.0+:** open **Instance settings > Context > Collections**, create
  collections with clear names and descriptions, and upload the Markdown files
  from `documents/` and the CSV files from `datasets/`. Add a collection to an
  agent from the agent's **Knowledge** tab. Only agents read collections.
  n8n Assistant and MCP clients do not read collections yet.
- **n8n 2.50.16 on Umbrel:** Collections do not exist. Use the documents as
  agent knowledge or copy the facts into instructions or Data Tables.
- Collection limits: CSV, Markdown, PDF, and TXT only; 25 MB per file; 10 files
  per upload; 1.5 GB per collection. Agents search by matching text, so use the
  words users will use.

## Verify

```sh
# On the Docker host
./n8n_setup.sh verify

# From outside the Docker host, if the sandbox API port is open to the LAN
curl http://<docker-host-LAN-IP>:<SANDBOX_API_PORT>/healthz
```

Expected: `{"status":"ok"}`.

Also check:

- The runner appears in `docker compose logs sandbox-api`.
- n8n can reach `http://<docker-host-LAN-IP>:<SANDBOX_API_PORT>/healthz` from
  an HTTP Request node or the n8n container.
- The n8n sandbox API key matches `SANDBOX_API_KEYS` in the sandbox `.env`.
- **Instance settings > Assistant** is on and a test chat reply arrives.

## Troubleshooting

| Problem | Fix |
| --- | --- |
| `permission denied ... /var/run/docker.sock` | Your user cannot use Docker. Run `sudo usermod -aG docker $USER`, log out and sign in again, then run `./n8n_setup.sh up`. If you already ran the script with `sudo`, first clean up root-owned files and old containers (see step 1). |
| Port 3200 is used by another app | A non-sandbox reply such as `{"status":"expired","lastHeartbeat":...}` comes from another app (for example code-server), not the sandbox API. Set `SANDBOX_API_PORT=18080` (or another free port) in `.env`, then run `./n8n_setup.sh up`. Use the same port in n8n. |
| `.env does not set SANDBOX_API_PORT` | Add a line `SANDBOX_API_PORT=3200` (or another free port) to `.env`, then run `./n8n_setup.sh up` again. |
| `compose.yml does not use SANDBOX_API_PORT` | Your `compose.yml` is old or edited. Run `git pull`, then run `./n8n_setup.sh up` again. |
| `ENOTFOUND umbrel.local` in n8n | n8n is in a container. Use `http://wo4-ollama_ollama_1:11434`, not `umbrel.local`. |
| Sandbox is not healthy | Run `./n8n_setup.sh logs`. Check `.env` has no `change-me-` values. Wait for `sandbox-certs` to finish. |
| `SANDBOX_API_RUNNER_API_KEY must be set` in `sandbox-api` logs | Add `SANDBOX_API_RUNNER_API_KEY` to `.env` with the same value as `SANDBOX_RUNNER_API_KEYS` (or delete `.env` and run `./n8n_setup.sh up` again). |
| `searxng` image pull warning with `permission denied` | The script could not reach Docker, so no container started. Fix Docker access (see the first row), then run `./n8n_setup.sh up` again. |
| Runner has not registered yet | Wait about 1 minute after a fresh start while the runner pulls its sandbox image. Check `./n8n_setup.sh logs` and `docker compose logs sandbox-runner-1`. |
| n8n cannot reach the sandbox | Use the Docker host's LAN IP and `SANDBOX_API_PORT` (default `3200`). Check the sandbox host firewall allows the Umbrel IP. Do not use `sandbox-api` unless n8n is in the same Compose project. |
| API key error | `N8N_SANDBOX_SERVICE_API_KEY` in n8n must match `N8N_SANDBOX_SERVICE_API_KEY` and `SANDBOX_API_KEYS` in the sandbox `.env`. |
| Assistant is missing | Sign in as owner or admin. Check modules and version. Restart n8n after env changes. |
| Skills are missing | Check version (2.45+). Set feature flags on older versions. |
| Collections are missing | Needs n8n 3.7.0+. Umbrel n8n 2.50.16 does not have them. |
| Model cuts off or loops | Shorten prompts and tool output. Use one or two tools per Agent. On WO4, lower Ollama context to 2048 if free RAM is below about 1 GB. |
| Docker host runs out of memory | The runner needs at least 4 GB RAM and 2 vCPUs. Use a dedicated host. |

## Security checklist

- Run the sandbox runner only on a dedicated host or VM. It is privileged and
  runs Docker-in-Docker.
- Never expose the sandbox API port (default `3200`) or the runner to the
  internet. Allow it in the firewall only from the n8n host on the LAN.
- Keep the model API key in n8n settings or the Assistant settings page. Do
  not put it in the sandbox `.env` or in a collection.
- Keep `.env` out of Git. The included `.gitignore` ignores it.
- Keep the generated secrets unique; replace `change-me-...` placeholders.
- Keep `SANDBOX_API_RUNNER_API_KEY` and `SANDBOX_RUNNER_API_KEYS` the same
  value. The sandbox API needs the first one and the runner needs the second
  one. The setup script sets both.
- The certificates from `sandbox-certs` do not renew automatically. Plan to
  regenerate the `sandbox-tls` volume.

## What was checked

- The n8n Assistant facts and steps come from the official docs at
  https://docs.n8n.io/deploy/host-n8n/configure-n8n/set-up-n8n-assistant and
  https://docs.n8n.io/deploy/host-n8n/install-options/install-using-docker-compose
  (read on 2026-12-31).
- Version facts: n8n latest release `n8n@3.7.9`, n8n sandbox service latest
  release `service/v1.21.0` (image tag `1.21.0`), and the Umbrel n8n app
  `2.50.16` from the Umbrel API.
- Compose config passed with Docker Compose v5.8.1 (standalone binary) and
  with Docker Compose 2.40.3 in a real VM for both `.env.example` and a
  generated `.env`. The Compose file matches the official n8n sandbox
  services. The GHCR manifests for `n8n-sandbox-service-api:1.21.0`,
  `n8n-sandbox-service-runner-dind:1.21.0`, and
  `n8n-sandbox-service-sandbox:1.21.0` exist. The earlier `v1.21.0` tag was
  wrong and is fixed (HTTP 404 before, HTTP 200 now).
- `n8n_setup.sh` passed `bash -n`. I ran `up`, `verify`, `status`, `logs`, and
  `down` in a temp copy with a fake `docker` command and a local health
  server. `.env` had mode `600`, random secrets, and version `1.21.0`. No
  secret value appeared in the output.
- The port check uses `ss`, then `lsof`, then `netstat`, then `/proc/net/tcp`
  to find any listener on the host port, not only an HTTP reply. I tested it
  with a local listener that gives no HTTP reply: `up` stopped before Compose
  and told me to set `SANDBOX_API_PORT`. I also tested the healthy sandbox
  reply path.
- `check_config` makes `up` stop before Compose if `.env` has no
  `SANDBOX_API_PORT` line, if `compose.yml` does not use `SANDBOX_API_PORT`,
  or if the port is not a number from 1 to 65535. I tested these three cases
  with a fake `docker` command: Compose did not run, and each error was
  printed.
- I ran the stack on a temporary Ubuntu 24.04 VM (KVM, 3 vCPU, 4 GB RAM, 13 GB
  disk) on this workspace, separate from the WO4, with Docker 29.1.3 and
  Docker Compose 2.40.3. The first run failed: `sandbox-api` restarted with
  `SANDBOX_API_RUNNER_API_KEY must be set`. I added that variable to the script
  and `.env.example`, with the same value as `SANDBOX_RUNNER_API_KEYS`.
- I also fixed `verify`: it used `grep -q` in a pipeline with `pipefail`, so it
  could miss the runner log on a long log. `up` now waits up to 3 minutes for
  `runner registered` in the `sandbox-api` logs.
- After these fixes, in that VM: `up` exited 0, `sandbox-api` was healthy, the
  runner registered and showed `"healthy":true` in `GET /admin/runners`, and
  `GET /sandboxes` returned 200 with the key and a 401 without a key or with a
  wrong key. A second `up` kept the certificates and the runner stayed
  healthy. `down` then `up` worked and kept the volumes. No secret value
  appeared in the output.
- The test VM was temporary and was not on your LAN. Run the same steps on
  your own Docker host to use it from Umbrel.
- `workflows/n8n_setup.json` imported into n8n 2.50.16 (the Umbrel version)
  with `n8n import:workflow`. The export has both nodes and the connection
  intact. `manualTrigger` v1 and `httpRequest` v4.2 exist in that n8n version,
  and `options.timeout` is a valid HTTP Request option.
- `workflows/n8n_sandbox_health.json` also imported into n8n 2.50.16 with
  `n8n import:workflow`, and the export kept both nodes and the connection. I
  also ran a test copy with a test Header Auth credential and the URL pointed
  at a local fake sandbox endpoint. The request was `GET /healthz` with the
  `X-Api-Key` header, and the workflow returned `{"status":"ok"}`.
- Not checked here: a live n8n on Umbrel reaching this sandbox, a live
  Ollama (WO4), or the full Assistant flow. Follow the verify steps on your
  Docker host and n8n.
