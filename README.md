# Self-hosted n8n sandbox for n8n Assistant

This stack runs the official n8n sandbox service on a plain Linux Docker host.
Remote n8n Assistant connects to it at:

```text
http://vmservice.local:3200
```

The host publishes TCP port `3200` for the sandbox API. Docker does not publish
a DNS name to other machines. You must map `vmservice.local` to the Docker
host's LAN IP in DNS, or in a hosts file on the n8n host.

## Containers or a real VM

This repo's `compose.yml` uses the **Docker runner**. It creates one sandbox
**container** per session. It does not create a virtual machine. The container
gets 2 CPU cores, 4 GB RAM, and a 4 GB writable disk from `.env`. The official
n8n docs list this bundled Docker runner for development and testing only,
because `sandbox-runner-1` runs with `privileged: true`.

For a **real virtual machine** per sandbox, use the official **Firecracker
runner**. Each sandbox is a Firecracker microVM. Set the size when you build
the golden snapshot and root filesystem:

```sh
# Build the root filesystem with a 4 GB disk
sudo env FIRECRACKER_CI_VMLINUX="$FIRECRACKER_CI_VMLINUX" \
  SANDBOX_IMAGE="$SANDBOX_IMAGE" FIRECRACKER_ROOTFS_SIZE_MB=4096 \
  TEMPLATE_DIR=/srv/firecracker/template \
  ./scripts/build-rootfs-template.sh

# Build the golden snapshot with 2 vCPUs and 4 GB RAM
sudo env VCPUS=2 MEM_MIB=4096 ./scripts/create-golden-snapshot.sh \
  --kernel /srv/firecracker/template/vmlinux \
  --ext4 /srv/firecracker/template/rootfs.ext4 \
  --daemon-bin ./bin/sandbox-daemon \
  --out /srv/firecracker/snapshots
```

The host needs Ubuntu 24.04 (amd64), `/dev/kvm`, kernel 5.16 or later, root,
and at least 12 GB RAM for one 4 GB VM. The Firecracker runner is not in
`compose.yml`. Follow the official quickstart:
https://github.com/n8n-io/n8n-sandbox-service/blob/main/docs/quickstart-firecracker-linux.md

For the **Sysbox** option (n8n-recommended for self-hosted production), use
Kubernetes with a dedicated Sysbox node pool. Sysbox gives stronger isolation
and does not need `privileged: true`, but each sandbox is still a container,
not a virtual machine. Set 2 CPU cores, 4 GB RAM, and a 4 GB disk in the Helm
values:

```yaml
runner:
  isolation: sysbox
  config:
    capacityTotal: "1"
    defaultMemoryMb: "4096"
    defaultCpuPercent: "200"
    defaultDiskQuotaMb: "4096"
    diskQuotaPoolSizeGb: "6"
```

It needs Kubernetes 1.32 to 1.35 and a dedicated Ubuntu worker node pool with
Sysbox (at least 4 CPUs and 4 GB RAM per node). Follow the official quickstart:
https://github.com/n8n-io/n8n-sandbox-service/blob/main/docs/quickstart-k8s.md

See `documents/real-vm-options.md` for the full Firecracker and Sysbox steps.
The scripts and `vmservice.local:3200` steps in this repo manage the Docker
runner stack only. For Firecracker or Sysbox, point n8n at the API URL from
that setup.

Official guide:
https://docs.n8n.io/deploy/host-n8n/configure-n8n/set-up-n8n-assistant

## Files

| Path | Use |
| --- | --- |
| `compose.yml` | Sandbox stack: `sandbox-certs`, `sandbox-api`, and `sandbox-runner-1`. |
| `.env.example` | Example settings and secrets. The script generates a real `.env`; `.env` is ignored by Git. |
| `n8n_setup.sh` | Creates `.env`, starts the stack, checks health and disk quota, and prints the n8n settings. |
| `check_dns.sh` | Checks that `vmservice.local` resolves to the Docker host's LAN IP and prints the exact DNS or hosts fix if it does not. |
| `workflows/n8n_sandbox_health.json` | Optional n8n workflow that checks `http://vmservice.local:3200/healthz` from n8n. |
| `documents/` | Self-hosting reference, real VM options (Firecracker and Sysbox), and troubleshooting. |
| `skills/selfhosted-n8n-assistant/SKILL.md` | Agent skill with the sandbox rules. |

## Host requirements

Use a Linux host with:

- Docker Engine and Docker Compose v2.
- `curl`, `openssl`, and `getent`.
- At least 4 vCPUs, 8 GB RAM, and 20 GB free disk for one 2-core, 4 GB
  sandbox plus the runner, images, and disk pool.
- A user that can run `docker` without `sudo`. If `docker info` says
  `permission denied`, run `sudo usermod -aG docker $USER`, log out, and sign
  in again.

The runner is privileged and uses Docker-in-Docker. Put it on a dedicated
host. Do not run Docker Desktop: its kernel lacks the XFS quota support that
the 4 GB sandbox disk limit needs.

## 1. Set the name and open the port

Point `vmservice.local` to the Docker host's LAN IP:

- Preferred: add an A record on your LAN DNS server:
  `vmservice.local -> <docker-host-LAN-IP>`.
- Or add this line to `/etc/hosts` on the n8n host:
  `<docker-host-LAN-IP> vmservice.local`.
- If n8n runs in a container, add `vmservice.local:<docker-host-LAN-IP>` to
  that container's `extra_hosts` setting, or use the LAN DNS server.

Then allow TCP port `3200` in the Docker host firewall only from the n8n
host's LAN IP. Do not forward port `3200` on your router.

Check the name on the Docker host:

```sh
chmod +x check_dns.sh
./check_dns.sh
```

It prints `OK` when `vmservice.local` resolves to the host's LAN IP. If the
name is missing or points to the wrong IP, it prints the exact fixes: the LAN
DNS A record, the `/etc/hosts` line for the n8n host, and the `extra_hosts`
setting for a containerized n8n.

To check from the n8n host, pass the Docker host's LAN IP:

```sh
./check_dns.sh vmservice.local <docker-host-LAN-IP>
```

## 2. Start the stack

On the Docker host:

```sh
git clone https://github.com/josephwade82-maker/n8n-assistant.git
cd n8n-assistant
chmod +x n8n_setup.sh check_dns.sh
./n8n_setup.sh up
```

The script:

1. Checks that it can reach the Docker daemon.
2. Creates `.env` with random secrets and mode `600` if `.env` does not exist.
3. Checks that `.env` has a valid `SANDBOX_API_PORT` and that `compose.yml`
   uses it.
4. Checks that host port `3200` is free or already serves the healthy sandbox.
5. Starts `sandbox-certs`, `sandbox-api`, and `sandbox-runner-1`.
6. Waits for `http://127.0.0.1:3200/healthz` to return `{"status":"ok"}`.
7. Waits up to 3 minutes for the runner to register.
8. Checks the runner disk quota and checks that `vmservice.local` resolves to
   the host's LAN IP. It prints the exact fix if it does not.
9. Prints the n8n environment variables. It never prints secret values.

If another app uses port `3200`, set another free port in `.env`:

```text
SANDBOX_API_PORT=3200
```

Then run `./n8n_setup.sh up` again. Use the same port in the URL and in n8n.

Check the stack at any time:

```sh
./n8n_setup.sh verify
./n8n_setup.sh status
./n8n_setup.sh hosts
./n8n_setup.sh logs
```

Stop it with `./n8n_setup.sh down`. Named volumes stay.

## 3. Add the n8n environment variables

Open your n8n instance's environment settings and add these variables. Fill
the angle-bracket values. Read the API key from `.env` on the Docker host. Do
not commit it or put it in a document.

```text
N8N_INSTANCE_AI_ENABLED=false
N8N_INSTANCE_AI_SANDBOX_ENABLED=true
N8N_INSTANCE_AI_SANDBOX_PROVIDER=n8n-sandbox
N8N_SANDBOX_SERVICE_URL=http://vmservice.local:3200
N8N_SANDBOX_SERVICE_API_KEY=<N8N_SANDBOX_SERVICE_API_KEY from sandbox .env>
N8N_INSTANCE_AI_MODEL=anthropic/claude-sonnet-5-5
N8N_INSTANCE_AI_MODEL_API_KEY=<your model provider API key>
```

- Keep `N8N_INSTANCE_AI_ENABLED=false` while you run the check workflow. Turn
  it on in step 5.
- Other model examples: `openai/gpt-5.5` or
  `openrouter/deepseek/deepseek-v4-pro`. Use the matching provider API key.
- Custom OpenAI-compatible endpoint: add
  `N8N_INSTANCE_AI_MODEL_URL=https://<host>/v1`, set
  `N8N_INSTANCE_AI_MODEL=openai/<model>`, and add
  `N8N_INSTANCE_AI_MODEL_API_FORMAT=chat` if the endpoint has no Responses API.
- Older self-hosted n8n feature flags (one JSON object, do not set it twice):

```text
N8N_FEATURE_FLAG_OVERRIDES={"114_instance_activity_context":true,"136_skill_sync":true,"130_attach_skills_to_assistant":true,"128_mcp_skills_extension":true}
```

Do not list `instance-ai` or `agents` in `N8N_DISABLED_MODULES`.

## 4. Run the sandbox check from n8n

1. Restart n8n after you add the environment variables.
2. In n8n, select **Import from File** and choose
   `workflows/n8n_sandbox_health.json`.
3. Open the **Check sandbox health** node. The URL is
   `http://vmservice.local:3200/healthz`.
4. Create a **Header Auth** credential. Set **Name** to `X-Api-Key` and
   **Value** to `N8N_SANDBOX_SERVICE_API_KEY` from the sandbox `.env`.
5. Select that credential in the node and run the workflow with the manual
   trigger. The response must be `{"status":"ok"}`.

The health endpoint does not check the API key. To check the key, change the
path from `/healthz` to `/sandboxes` and run it again: `200` means the key is
valid, `401` means it is missing or wrong. Set the path back to `/healthz`.

## 5. Turn on n8n Assistant

Remove `N8N_INSTANCE_AI_ENABLED=false` or set it to `true`, then restart n8n.
Sign in as an instance owner or admin, open **Instance settings > Assistant**,
turn n8n Assistant on, and finish the prompts. Send a test message from a
project.

## Sandbox size settings

The defaults in `.env` give one sandbox at a time 2 CPU cores, 4 GB RAM, and
4 GB writable disk:

| Variable | Default | Meaning |
| --- | --- | --- |
| `SANDBOX_RUNNER_CAPACITY_TOTAL` | `1` | Number of sandboxes the runner accepts at once. |
| `SANDBOX_RUNNER_DEFAULT_CPU_PERCENT` | `200` | CPU limit per sandbox. `100` is one core. |
| `SANDBOX_RUNNER_DEFAULT_MEMORY_MB` | `4096` | Memory limit per sandbox in MB. |
| `SANDBOX_RUNNER_DEFAULT_DISK_QUOTA_MB` | `4096` | Writable disk limit per sandbox in MB. |
| `SANDBOX_RUNNER_DISK_QUOTA_POOL_SIZE_GB` | `6` | Backing XFS pool for disk quotas. Keep it at or above the 4 GB disk plus 20 percent headroom. |
| `SANDBOX_HOSTNAME` | `vmservice.local` | Public DNS name for the sandbox API. |

If you raise capacity, raise memory and disk on the host too. The pool size
must cover `disk quota × capacity × 1.2`.

## Verify

On the Docker host:

```sh
./n8n_setup.sh verify
```

Expected:

- `Sandbox API: {"status":"ok"}`
- `Runner registration: found in sandbox-api logs.`
- `Runner disk quota: enabled (4 GB per sandbox).`

From the n8n host or container:

```sh
curl http://vmservice.local:3200/healthz
```

Expected: `{"status":"ok"}`.

Also check `docker compose logs sandbox-runner-1 | grep "disk quota"`. It must
show `disk quota enforcement: ENABLED`. If it says `DISABLED`, the sandbox has
no 4 GB disk limit; check the host kernel and the disk-quota section in
`documents/troubleshooting.md`.

## If you used an earlier copy

Stop the old stack from its folder first:

```sh
./n8n_setup.sh down
```

Then clone or pull this copy in a clean folder and run `./n8n_setup.sh up`.
A new `.env` gets new random API keys. Copy the new
`N8N_SANDBOX_SERVICE_API_KEY` into n8n.

## What was checked

- The Compose file passed `docker compose config` with `.env.example`.
- `n8n_setup.sh` and `check_dns.sh` passed `bash -n`.
- I tested `check_dns.sh` with a fake `getent` for three cases: correct IP
  (exit 0), missing name (exit 1 with the exact fixes), and wrong IP (exit 1
  with the exact fixes). I also tested it with a wrong IP and the host's real
  LAN IP on this workspace.
- I ran `up`, `verify`, `hosts`, `status`, and `down` in a temp copy with a
  fake `docker` command and a local health server on port 3200. `.env` had
  mode `600` and random secrets. No secret value appeared in the output.
- Not checked here: the stack on your real host, real XFS disk-quota
  enforcement, DNS resolution of `vmservice.local`, a live n8n instance, and a
  live sandbox create. Run `./check_dns.sh` and `./n8n_setup.sh verify` on the
  host.
