# n8n sandbox troubleshooting

## n8n cannot connect to the sandbox

Check:

1. `./n8n_setup.sh verify` on the Docker host returns `{"status":"ok"}`.
2. `vmservice.local` resolves to the Docker host's LAN IP from the n8n host.
   Run `./check_dns.sh` on the Docker host, or
   `./check_dns.sh vmservice.local <docker-host-LAN-IP>` on the n8n host. It
   prints the exact DNS record, `/etc/hosts` line, or `extra_hosts` setting
   when the name is missing or points to the wrong IP.
3. `N8N_SANDBOX_SERVICE_URL` is `http://vmservice.local:3200`. Do not use
   `sandbox-api`; that name works only inside the Compose network.
4. `N8N_SANDBOX_SERVICE_API_KEY` in n8n matches `N8N_SANDBOX_SERVICE_API_KEY`
   (and `SANDBOX_API_KEYS`) in the sandbox `.env`.
5. The firewall on the Docker host lets the n8n host reach TCP port 3200.
6. Nothing protects port 3200. Keep port 3200 on the LAN only.

## n8n Assistant is missing from Instance settings

Check:

1. You are signed in as an instance owner or admin.
2. `N8N_DISABLED_MODULES` does not include `instance-ai` or `agents`.
3. On self-hosted Business and Enterprise plans, use n8n 3.6.0 or later.
4. Restart n8n after changing environment variables.

## Disk quota is not active

Run:

```sh
docker compose logs sandbox-runner-1 | grep -i "disk quota"
```

Expected: `disk quota enforcement: ENABLED`.

If it says `DISABLED`, the host kernel lacks XFS quota support or the loop
mount failed. Use a Linux host with `CONFIG_XFS_QUOTA` (standard on most Linux
distributions) and do not use Docker Desktop. Without the quota, sandboxes run
without the 4 GB disk limit.

## Port 3200 is already in use

Find the process:

```sh
sudo ss -ltnp 'sport = :3200'
sudo lsof -iTCP:3200 -sTCP:LISTEN -P -n
```

A reply such as `{"status":"expired","lastHeartbeat":...}` comes from another
app (for example code-server), not the sandbox API. Stop that app, or set
`SANDBOX_API_PORT` to another free port in `.env` and run
`./n8n_setup.sh up` again. Use the same port in the URL and in n8n.

## `SANDBOX_API_RUNNER_API_KEY must be set` in sandbox-api logs

Add `SANDBOX_API_RUNNER_API_KEY` to `.env` with the same value as
`SANDBOX_RUNNER_API_KEYS`, or remove `.env` and run `./n8n_setup.sh up` again.

## Permission denied for Docker

Run `docker info` as your user. If it says `permission denied`, add your user
to the `docker` group, log out, and sign in again:

```sh
sudo usermod -aG docker $USER
```

## Stack is not healthy

Run `./n8n_setup.sh logs` and `docker compose ps`. Wait for `sandbox-certs`
to finish. Check that `.env` has no `change-me-` values.

## Runner has not registered yet

Wait about 1 minute after a fresh start while the runner pulls its sandbox
image. Run `./n8n_setup.sh logs` and
`docker compose logs sandbox-runner-1`.
