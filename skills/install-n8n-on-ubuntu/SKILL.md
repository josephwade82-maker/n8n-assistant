---
name: install_n8n_on_ubuntu
description: Use when installing n8n manually on Ubuntu with Docker or Node.js, including setup, persistent data, service startup, and first access checks. Trigger on requests such as "install n8n on Ubuntu", "manual n8n setup", or "run n8n with Docker or npm on Ubuntu".
---

# Install n8n on Ubuntu

Use this skill to install n8n on an Ubuntu server with one of two methods. Prefer Docker for a server that must stay running.

Source: https://ownwebservers.com/kb/manually-install-n8n-on-ubuntu/
The source has unsafe defaults. This skill corrects them.

## Safety changes from the source

- Do not store data in `/root/n8n_data`. Use `/opt/n8n/data` and owner `1000:1000`.
- Do not use `N8N_BASIC_AUTH_*`. n8n 1.0 and later removed those variables. Use the first-run owner account and a reverse proxy with TLS.
- Do not use Node.js 18. It is too old for current n8n. Use a supported version: Node.js 20.19 to 24.x, inclusive.
- npm installs are deprecated from n8n 3.0. The npm package stays on n8n 2.x. Use Docker for n8n 3.0 or later.
- Do not publish port `5678` on all interfaces. Bind to `127.0.0.1` and put a reverse proxy in front of n8n.
- Do not put passwords or keys in shell history or committed files. Read them from a password manager or a private `.env` file with mode `600`.

## Prerequisites

- Ubuntu 20.04, 22.04, or 24.04.
- A non-root user with `sudo` rights.
- SSH access to the server.

## Step 1: Update the server

```sh
sudo apt update && sudo apt upgrade -y
```

```sh
sudo apt install -y ca-certificates curl
```

## Step 2: Choose one method

### Option A: Docker (recommended)

1. Install Docker Engine from the official Docker repository for Ubuntu. Follow the Docker docs for the current commands. Do not use an old fixed `amd64` line if the server is `arm64`.

2. Create the data folder:

```sh
sudo mkdir -p /opt/n8n/data
sudo chown -R 1000:1000 /opt/n8n/data
```

3. Create a private environment file:

```sh
sudo install -d -m 700 /opt/n8n
sudo tee /opt/n8n/n8n.env >/dev/null <<'EOF'
N8N_HOST=localhost
N8N_PORT=5678
N8N_PROTOCOL=http
N8N_SECURE_COOKIE=false
GENERIC_TIMEZONE=UTC
EOF
sudo chmod 600 /opt/n8n/n8n.env
```

For a public domain, set the real host name, use HTTPS, and remove `N8N_SECURE_COOKIE=false`.

4. Start n8n on the loopback interface only:

```sh
docker run -d --name n8n \
  -p 127.0.0.1:5678:5678 \
  -v /opt/n8n/data:/home/node/.n8n \
  --env-file /opt/n8n/n8n.env \
  --restart unless-stopped \
  n8nio/n8n:latest
```

5. Check the container:

```sh
docker ps --filter name=n8n
curl -fsS http://127.0.0.1:5678/healthz
```

6. Put Nginx or Caddy on the same host as a reverse proxy. Forward to `http://127.0.0.1:5678` and enable TLS. Do not open port `5678` in the firewall.

### Option B: Node.js and npm

Use this method for a quick test or a direct install without Docker.

1. Install a supported Node.js version. The n8n docs require Node.js 20.19 to 24.x, inclusive, for npm installs. Node.js 20.19 is the minimum. Use NodeSource or a version manager. Verify it:

```sh
node -v
npm -v
```

2. Install n8n globally:

```sh
sudo npm install -g n8n
```

3. Run it as a non-root user with persistent data. With `N8N_USER_FOLDER=/opt/n8n`, n8n stores its data in `/opt/n8n/.n8n`. Create and use that folder:

```sh
sudo mkdir -p /opt/n8n/.n8n
sudo chown -R "$USER":"$USER" /opt/n8n/.n8n
N8N_USER_FOLDER=/opt/n8n n8n start
```

4. Do not keep n8n in a terminal session. Create a systemd service that runs `n8n start` as a non-root user with `Restart=on-failure`, or use the Docker method for production.

## Step 3: Access n8n

Open `http://127.0.0.1:5678` through an SSH tunnel for local tests:

```sh
ssh -L 5678:127.0.0.1:5678 <user>@<server-ip>
```

Then open `http://localhost:5678` in your browser. Create the owner account on the first visit. Do not use a shared or weak password.

For a public site, open the HTTPS URL from your reverse proxy.

## Step 4: Check the install

- `docker ps` shows `n8n` as running, or `systemctl status <service>` shows the Node.js service as active.
- `curl -fsS http://127.0.0.1:5678/healthz` returns a healthy response.
- The browser shows the n8n sign-in or setup page.
- A test workflow saves and runs.

## Upgrade, backup, and restore

The data folder is `/opt/n8n/data` for Docker and `/opt/n8n/.n8n` for Node.js. Back up that folder before you upgrade.

To restore, stop n8n, put the folder back in the same place, and start n8n again.

- Docker backup: `sudo tar -C /opt/n8n -czf ~/n8n-data-backup.tar.gz data`
- Node.js backup: `sudo tar -C /opt/n8n -czf ~/n8n-data-backup.tar.gz .n8n`
- Docker restore: `sudo tar -C /opt/n8n -xzf ~/n8n-data-backup.tar.gz`
- Node.js restore: `sudo tar -C /opt/n8n -xzf ~/n8n-data-backup.tar.gz`

Keep backup files private. They contain credentials.

- For Docker, pull a pinned release tag, remove the old container, and start a new one with the same volume.
- For npm, run `sudo npm install -g n8n@<version>`, then restart the systemd service.
