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

For a **real virtual machine** per sandbox, use the **Firecracker runner**.
Each sandbox is a Firecracker microVM. The helper script builds the root
filesystem with a 4 GB disk and the golden snapshot with 2 vCPUs and 4 GB RAM:

```sh
chmod +x firecracker/setup-firecracker.sh
./firecracker/setup-firecracker.sh --dry-run
sudo ./firecracker/setup-firecracker.sh
```

It needs Ubuntu 22.04/24.04 (amd64), root, `/dev/kvm`, nested KVM off, Docker,
and a dedicated XFS volume with `reflink=1` at `/srv/firecracker`. It starts the
API on host port `3200` with `firecracker/compose.api.yml`, writes the runner
environment, and installs the `n8n-sandbox-firecracker` systemd unit. The host
needs at least 12 GB RAM for one 4 GB VM and the runner. Do not run the Docker
runner stack and the Firecracker setup on the same host and port at the same
time. See `documents/real-vm-options.md` and the official quickstart:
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

Official guide:
https://docs.n8n.io/deploy/host-n8n/configure-n8n/set-up-n8n-assistant

## Files

| Path | Use |
| --- | --- |
| `compose.yml` | Sandbox stack: `sandbox-certs`, `sandbox-api`, `sandbox-runner-1`, and optional `searxng` (profile `search`). |
| `compose.tls.yml`, `caddy/Caddyfile` | Optional Caddy TLS overlay for `https://vmservice.local:3200`. |
| `.env.example` | Example settings and secrets. The script generates a real `.env`; `.env` is ignored by Git. |
| `n8n_setup.sh` | Creates `.env`, starts the stack, checks it, and manages optional SearXNG. |
| `check_dns.sh` | Checks that `vmservice.local` resolves to the Docker host's LAN IP and prints the exact DNS or hosts fix if it does not. |
| `smoke_test.sh` | End-to-end API test: health, create sandbox, run a command, delete sandbox. |
| `verify_limits.sh` | Creates a temporary sandbox and proves 2 CPU cores, 4 GB RAM, and a 4 GB disk limit. |
| `host_report.sh` | Runs `verify`, `smoke_test.sh`, and `verify_limits.sh`, redacts secrets, and saves a timestamped log in `reports/`. |
| `backup.sh` | Stops the stack and backs up or restores the sandbox Docker volumes. |
| `watchdog.sh`, `deploy/` | Health, runner, disk-quota, and free-disk check, plus systemd service and timer units. |
| `firewall-ufw.sh` | Allows TCP port 3200 only from the n8n host IP with UFW. |
| `searxng-settings.yml` | SearXNG settings with the JSON API enabled for n8n. |
| `firecracker/` | Firecracker setup script and API Compose file (real microVM option). |
| `workflows/n8n_sandbox_health.json` | Optional n8n workflow that checks `http://vmservice.local:3200/healthz` from n8n. |
| `tests/test_scripts.sh`, `.github/workflows/ci.yml` | Local script tests and GitHub CI checks. |
| `documents/` | Self-hosting reference, real VM options, and troubleshooting. |
| `skills/selfhosted-n8n-assistant/SKILL.md` | Agent skill with the sandbox rules. |
| `skills/install-n8n-on-ubuntu/SKILL.md` | Agent skill for a manual n8n install on Ubuntu with Docker or Node.js. |

## Host requirements

Use a Linux host with:

- Docker Engine and Docker Compose v2.
- `curl`, `openssl`, `getent`, and `jq` (for the smoke and limits checks).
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

With UFW on the Docker host:

```sh
chmod +x firewall-ufw.sh
sudo ./firewall-ufw.sh <n8n-host-LAN-IP> 3200
```

It adds one allow rule for that IP and port. If UFW allows all incoming ports
by default, the script prints a warning with the next steps. See
"Firewall and bind hardening" below for nftables, firewalld, and bind options.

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
chmod +x n8n_setup.sh check_dns.sh smoke_test.sh verify_limits.sh host_report.sh backup.sh watchdog.sh firewall-ufw.sh
./n8n_setup.sh up
```

The script:

1. Checks that it can reach the Docker daemon.
2. Creates `.env` with random secrets and mode `600` if `.env` does not exist.
   It also adds missing keys to an older `.env`, such as `SEARXNG_SECRET`.
3. Checks the port, `.env`, TLS setting, and Compose file.
4. Checks that host port `3200` is free or already serves the healthy sandbox.
5. Starts `sandbox-certs`, `sandbox-api`, and `sandbox-runner-1`.
6. Waits for the health endpoint and the runner registration.
7. Runs `verify`: runner disk quota, DNS, `smoke_test.sh`, and `verify_limits.sh`.
8. Prints the n8n environment variables. It never prints secret values.

`verify` creates short-lived sandboxes to test the API and the live limits.
With `SANDBOX_RUNNER_CAPACITY_TOTAL=1`, it skips those checks when another
sandbox already uses the only slot. Set `VERIFY_SANDBOX_LIMITS=0` in `.env`
to skip the 4 GB disk write check. The disk check still runs when you call
`./verify_limits.sh` directly.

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

To save the check results for sharing, run:

```sh
./host_report.sh
```

It runs `./n8n_setup.sh verify`, `./smoke_test.sh`, and `./verify_limits.sh`.
It saves the output, exit codes, host name, and kernel to
`reports/host-report-YYYYMMDD-HHMMSS.log` with mode `600`. It replaces secret
values from `.env` and auth header values with `[REDACTED]`. The `reports/`
folder is ignored by Git. Review the file before you share it: it can contain
host IPs and names. Add the `OK` and `Sandbox limits` lines to the README
"What was checked" list.

Stop it with `./n8n_setup.sh down`. Named volumes stay. `./n8n_setup.sh init`
creates `.env` only, without starting containers.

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
   `http://vmservice.local:3200/healthz` (use `https` if you enabled TLS).
4. Create a **Header Auth** credential. Set **Name** to `X-Api-Key` and
   **Value** to `N8N_SANDBOX_SERVICE_API_KEY` from the sandbox `.env`.
5. Select that credential in the node and run the workflow with the manual
   trigger. The response must be `{"status":"ok"}`.

The health endpoint does not check the API key. To check the key, change the
path from `/healthz` to `/sandboxes` and run it again: `200` means the key is
valid, `401` means it is missing or wrong. Set the path back to `/healthz`.

For a full setup test on the real host and real n8n:

1. On the Docker host run `./smoke_test.sh` (DNS, health, create, exec, delete)
   and `./verify_limits.sh` (2 CPU cores, 4 GB RAM, 4 GB disk).
2. On the n8n host run `curl http://vmservice.local:3200/healthz`.
3. Run the n8n workflow above.
4. Turn on Assistant and send a test prompt that runs code in the sandbox.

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

## More than one sandbox at a time

`SANDBOX_RUNNER_CAPACITY_TOTAL` controls how many sandboxes the runner can
hold at the same time. Each sandbox keeps 2 CPU cores, 4 GB RAM, and a 4 GB
disk. Size the host for the worst case when all slots are busy:

| Sandboxes at once | `SANDBOX_RUNNER_CAPACITY_TOTAL` | Pool GB (`DISK_QUOTA_POOL_SIZE_GB`) | Host vCPUs | Host RAM | Host free disk |
| --- | --- | --- | --- | --- | --- |
| 1 | `1` | `6` (minimum 5) | 4 | 8 GB | 20 GB |
| 2 | `2` | `12` (minimum 10) | 6 | 16 GB | 40 GB |
| 3 | `3` | `15` (minimum 15) | 8 | 24 GB | 60 GB |

The pool minimum is `disk quota × capacity × 1.2` (4 GB × capacity × 1.2),
rounded up. Add more GB for image layers and logs if your workflows use large
packages.

Steps to raise capacity:

1. Stop the stack: `./n8n_setup.sh down`.
2. Back up first if you need the current sandbox data: `./backup.sh backup --full`.
3. Edit `.env`: set `SANDBOX_RUNNER_CAPACITY_TOTAL` and
   `SANDBOX_RUNNER_DISK_QUOTA_POOL_SIZE_GB` from the table. Keep the
   per-sandbox CPU, RAM, and disk values the same.
4. If the pool size changes, remove the old pool volume so the runner creates
   a larger XFS image. This deletes cached sandbox data in that pool:
   `docker volume rm n8n-sandbox_sandbox-runner-pool`
5. Start and check: `./n8n_setup.sh up`.

For the Firecracker runner, capacity is set with
`SANDBOX_RUNNER_CAPACITY_TOTAL=1` in `.firecracker/runner.env`. Raise the host
memory first: one 4 GB VM needs one 4 GB slot plus runner overhead. Rebuild
the runner environment with more memory before you raise its capacity.

## TLS with Caddy

To serve HTTPS on the same host port `3200`, the repo includes a Caddy overlay.
Caddy uses its own local CA and issues a certificate for `SANDBOX_HOSTNAME`
(`vmservice.local`). The sandbox API then listens only on `127.0.0.1:3201`.

On the Docker host:

1. Stop the stack before you change TLS settings: `./n8n_setup.sh down`.
2. Set `SANDBOX_TLS=1` in `.env`.
3. Start: `./n8n_setup.sh up`. Compose now uses `compose.yml` and
   `compose.tls.yml`.
4. Copy the Caddy root certificate out of the running proxy:

```sh
docker compose -f compose.yml -f compose.tls.yml cp \
  sandbox-proxy:/data/caddy/pki/authorities/local/root.crt ./caddy-root.crt
```

5. On the n8n host, make n8n trust that certificate. For example, mount
   `caddy-root.crt` into the n8n container at `/etc/ssl/certs/caddy-root.crt`
   and add this to n8n's environment:

```text
NODE_EXTRA_CA_CERTS=/etc/ssl/certs/caddy-root.crt
```

   If n8n runs directly on a host, install `caddy-root.crt` into that host's
   trust store instead, or use `NODE_EXTRA_CA_CERTS=/path/to/caddy-root.crt`.
6. On the n8n host, test with the certificate:

```sh
curl --cacert caddy-root.crt https://vmservice.local:3200/healthz
```

7. In n8n, change `N8N_SANDBOX_SERVICE_URL` to
   `https://vmservice.local:3200`, change the workflow node URL to
   `https://vmservice.local:3200/healthz`, then restart n8n.

`./n8n_setup.sh verify` and `smoke_test.sh` check the local HTTPS endpoint with
certificate checks off because they run on the Docker host. They still use the
public name for TLS SNI. To go back to HTTP, first run `./n8n_setup.sh down`
while `SANDBOX_TLS=1`, then set `SANDBOX_TLS=0` and run `./n8n_setup.sh up`.
Firewall port `3200` stays the same. `caddy-root.crt` is ignored by Git.

## Backup, restore, and upgrade

Back up before you upgrade or change volumes. `backup.sh` stops the stack
first so the copy is consistent.

```sh
./backup.sh backup                  # API data + TLS certificates
./backup.sh backup --full           # also runner Docker data and disk pool
./backup.sh backup /safe/place/backup.tar.gz
```

By default the archive is `backup-<UTC timestamp>.tar.gz` in this folder and
is ignored by Git. `--full` can be large because it includes the inner Docker
images and the disk-quota pool. Archives contain secrets and private keys.
Keep them private. The script uses the `alpine:3.20` helper image to read and
write named volumes.

Restore on the Docker host:

```sh
./backup.sh restore backup-<timestamp>.tar.gz
./n8n_setup.sh up
```

Restore stops the stack, creates any missing named volumes, extracts the
archive over them, and leaves the stack stopped. Test a restore on a spare host
if you can. Do not restore an old archive while a newer stack is running.

Upgrade the sandbox images:

1. Read the release notes and pick the new version:
   https://github.com/n8n-io/n8n-sandbox-service/releases
   Image tags have no `v` prefix (release `service/v1.21.0` is tag `1.21.0`).
2. Stop and back up:
   `./backup.sh backup --full` (this stops the stack).
3. Set `N8N_SANDBOX_VERSION=<new version>` in `.env`.
4. Start and check: `./n8n_setup.sh up`.
5. Run the n8n health workflow and a test prompt.

Volumes stay across an upgrade. If the upgrade notes ask for a schema or
volume change, follow them. For the Firecracker runner, rebuild the template
and snapshot with the new bundle for each release; remove the old snapshot
files in `/srv/firecracker/snapshots` first, because Firecracker cannot restore
a snapshot from another release.

## Health watchdog

`watchdog.sh` checks four things:

- The API health endpoint returns `{"status":"ok"}`.
- `sandbox-api` logs show `runner registered`.
- `sandbox-runner-1` logs show `disk quota enforcement: ENABLED`.
- Free disk in the repo folder is at least `WATCHDOG_MIN_FREE_GB` GB (default 10).

Run it by hand:

```sh
./watchdog.sh
```

Install the systemd timer to run it every 5 minutes on the Docker host:

```sh
sudo cp deploy/n8n-sandbox-watchdog.service deploy/n8n-sandbox-watchdog.timer /etc/systemd/system/
sudo sed -i "s#/opt/n8n-assistant#$PWD#" /etc/systemd/system/n8n-sandbox-watchdog.service
sudo systemctl daemon-reload
sudo systemctl enable --now n8n-sandbox-watchdog.timer
```

Check the timer and its last result:

```sh
systemctl list-timers n8n-sandbox-watchdog.timer
journalctl -u n8n-sandbox-watchdog.service -n 50
```

A failed check exits 1 and writes a `FAIL:` line to the journal. Change the
free-space threshold by editing the service and adding
`Environment=WATCHDOG_MIN_FREE_GB=20`, then run `sudo systemctl daemon-reload`.

## Firewall and bind hardening

Use both a narrow bind and a firewall rule:

1. In `.env`, set `SANDBOX_API_BIND` to the Docker host's LAN IP instead of
   `0.0.0.0`. With TLS on, Caddy uses this bind and the API stays on loopback.
2. Allow TCP port `3200` only from the n8n host's LAN IP. Do not forward this
   port on your router, and never expose the runner ports.

UFW:

```sh
sudo ./firewall-ufw.sh <n8n-host-LAN-IP> 3200
```

For nftables, add rules to your existing input chain. Keep the rule order:
allow the n8n host first, then drop other traffic to this port.

```sh
# Show your current ruleset first: sudo nft list ruleset
sudo nft add rule inet filter input ip saddr <n8n-host-LAN-IP> tcp dport 3200 accept
sudo nft add rule inet filter input tcp dport 3200 drop
```

If your table or chain has another name, use that name. Save the rules with
your distribution's nftables service so they survive a reboot.

firewalld:

```sh
sudo firewall-cmd --permanent --add-rich-rule='rule family="ipv4" source address="<n8n-host-LAN-IP>" port port="3200" protocol="tcp" accept'
sudo firewall-cmd --reload
```

Make sure no zone or public rule opens `3200` to all sources. Check the listen
address:

```sh
sudo ss -ltnp 'sport = :3200'
```

With TLS on, `docker-proxy` or Caddy should listen on the LAN IP or localhost,
not on a public interface. From a different host, TCP port 3200 must refuse or
time out.

## Optional web search

### SearXNG (self-hosted, no API key)

SearXNG is an optional Compose profile. It is not started by `./n8n_setup.sh up`.

1. In `.env`, set `SEARXNG_BIND` to the Docker host's LAN IP (or `0.0.0.0` if
   the firewalls limit access). The default `127.0.0.1` works only on the
   Docker host. `SEARXNG_SECRET` is generated and added to `.env` for you.
2. Start it:

```sh
./n8n_setup.sh search up
```

3. Allow TCP port `8081` only from the n8n host:

```sh
sudo ufw allow from <n8n-host-LAN-IP> to any port 8081 proto tcp comment 'SearXNG for n8n'
```

4. In n8n, add these environment variables and restart n8n:

```text
N8N_INSTANCE_AI_SEARXNG_URL=http://vmservice.local:8081
N8N_INSTANCE_AI_SEARCH_PROVIDER=searxng
```

The setting from the environment overrides the UI. `searxng-settings.yml`
enables the JSON API that n8n needs. Stop SearXNG with
`./n8n_setup.sh search down`; check it with `./n8n_setup.sh search status`.
If n8n is on the same host, use `http://<host-LAN-IP>:8081` or forward the
name to the host. Never expose SearXNG to the internet.

### Brave Search (API key)

Brave takes priority over SearXNG when both are set. Add the key in n8n's
environment and restart n8n:

```text
INSTANCE_AI_BRAVE_SEARCH_API_KEY=<your Brave Search API key>
```

The variable name has no `N8N_` prefix. To choose a provider explicitly, set
`N8N_INSTANCE_AI_SEARCH_PROVIDER=brave` (or `searxng`, or `disabled`).

## Real VM with Firecracker

The Firecracker helper runs on a separate Ubuntu host or VM with KVM. It does
not use the Docker runner stack or its volumes. It shares `.env` for secrets,
version, and port, and uses `firecracker/compose.api.yml` for the API.

Requirements:

- Ubuntu 24.04, or 22.04 with the HWE kernel, `amd64`, root, `/dev/kvm`.
- Kernel 5.16 or newer, nested KVM off, and a TSC clocksource.
- A dedicated XFS volume with `reflink=1` mounted at `/srv/firecracker`.
- Docker Engine and Docker Compose v2, `curl`, `jq`, `openssl`, `tar`.
- Outbound HTTPS to GitHub Releases, Docker Hub, and the Firecracker CI S3
  bucket. At least 12 GB RAM for one 4 GB VM with the runner.

Run:

```sh
chmod +x firecracker/setup-firecracker.sh
./firecracker/setup-firecracker.sh --dry-run
sudo ./firecracker/setup-firecracker.sh
```

The script:

- Downloads `firecracker-golden-build-<version>.tar.gz` for
  `N8N_SANDBOX_VERSION`.
- Installs host packages, Firecracker, jailer, and CI assets.
- Builds the template with `FIRECRACKER_ROOTFS_SIZE_MB=4096`.
- Builds the golden snapshot with `VCPUS=2` and `MEM_MIB=4096`.
- Creates mTLS certificates in `.tls` and starts `sandbox-api` on port `3200`.
- Writes `.firecracker/runner.env` with capacity `1` and installs the
  `n8n-sandbox-firecracker` systemd unit for the runner image.

Check it with `./smoke_test.sh` on the Firecracker host. `verify_limits.sh`
checks Docker cgroup limits, so it applies to the Docker runner, not the
Firecracker guest. Firecracker sizes are fixed at snapshot build time. The API
listen address is unauthenticated HTTP on the LAN, like the Docker runner; keep
it LAN-only. Snapshots are not portable across CPU generations.

## Verify

On the Docker host:

```sh
./n8n_setup.sh verify
```

Expected lines:

- `Sandbox API: {"status":"ok"}`
- `Runner registration: found in sandbox-api logs.`
- `Runner disk quota: enabled (4 GB per sandbox).`
- `OK: n8n-smoke-ok` and `Smoke test passed.`
- `Sandbox limits: 2 CPU cores, 4 GB RAM, 4 GB disk.`

The last two checks create and delete a temporary sandbox. If another sandbox
already uses the only slot, they print `skipped` instead of failing. Run them
by hand:

```sh
./smoke_test.sh              # includes the DNS check
./smoke_test.sh --skip-dns
./verify_limits.sh
./watchdog.sh
```

From the n8n host or container:

```sh
curl http://vmservice.local:3200/healthz
```

Expected: `{"status":"ok"}`.

Also check `docker compose logs sandbox-runner-1 | grep "disk quota"`. It must
show `disk quota enforcement: ENABLED`. If it says `DISABLED`, the sandbox has
no 4 GB disk limit; check the host kernel and the disk-quota section in
`documents/troubleshooting.md`.

## CI checks

`.github/workflows/ci.yml` runs on pull requests and pushes to `main`:

- `bash -n` and `shellcheck` on every script.
- `docker compose config` for the base stack, the TLS overlay, the `search`
  profile, and the Firecracker API.
- `jq empty` on the n8n workflow.
- `bash tests/test_scripts.sh` with a fake Docker command and a mock HTTP API.

Run the script tests locally:

```sh
bash tests/test_scripts.sh
```

## If you used an earlier copy

Stop the old stack from its folder first:

```sh
./n8n_setup.sh down
```

Then clone or pull this copy in a clean folder and run `./n8n_setup.sh up`.
`n8n_setup.sh` adds new keys to an existing `.env` without changing your API
keys. If you create a new `.env`, copy the new `N8N_SANDBOX_SERVICE_API_KEY`
into n8n. Run `chmod +x` on the new scripts listed in section 2.

## What was checked

Checked in the build workspace on 2026-12-31:

- `bash -n` and ShellCheck 0.12.0 passed on `n8n_setup.sh`, `check_dns.sh`,
  `smoke_test.sh`, `verify_limits.sh`, `host_report.sh`, `backup.sh`,
  `watchdog.sh`, `firewall-ufw.sh`, `firecracker/setup-firecracker.sh`, and
  `tests/test_scripts.sh`.
- `docker compose config` passed for `compose.yml`, the TLS overlay, the
  `search` profile, and `firecracker/compose.api.yml` with `.env.example`.
- `workflows/n8n_sandbox_health.json` is valid JSON.
- `bash tests/test_scripts.sh` passed: DNS fix output, `init`, `up`, `verify`,
  the live limits check against a mock API, `smoke_test.sh`,
  `verify_limits.sh`, `host_report.sh` redaction and log output, `watchdog.sh`,
  `backup.sh` and `restore.sh` with a fake Docker helper, and the Firecracker
  dry run. It also confirmed `.env` mode `600` and no API key in script output.
- `check_dns.sh` was tested earlier with fake `getent` for correct, missing,
  and wrong IP cases.

Not checked here, because this workspace has no Docker daemon access, no shell
on the target host, and no n8n instance:

- The real stack on your host, real XFS disk quotas, a live sandbox create and
  its 2 CPU / 4 GB RAM / 4 GB disk limits, real backup volumes, and the systemd
  watchdog timer.
- TLS with live Caddy certificates and trust in a real n8n container.
- A live SearXNG container and web search in n8n.
- `firewall-ufw.sh` and nftables/firewalld changes on the host.
- The Firecracker setup itself (root, KVM, XFS, downloads, snapshot build and
  systemd runner). Only the dry run and the API Compose config were checked.

Run `./host_report.sh` and the n8n health workflow on the real hosts to confirm
them. `./host_report.sh` runs `./n8n_setup.sh verify`, `./smoke_test.sh`, and
`./verify_limits.sh`, and saves a redacted log in `reports/`. Share the log,
and fix any host-specific issue before you turn on Assistant.
