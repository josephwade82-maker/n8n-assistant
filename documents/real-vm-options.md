# Sandbox options: containers or a real VM

n8n Assistant needs a sandbox to run code. The sandbox type depends on the
runner you use.

| Option | What each sandbox is | 2 CPU cores and 4 GB | n8n recommendation |
| --- | --- | --- | --- |
| Docker runner (this repo) | A container | Set in `.env`: `SANDBOX_RUNNER_DEFAULT_CPU_PERCENT=200`, `SANDBOX_RUNNER_DEFAULT_MEMORY_MB=4096`, `SANDBOX_RUNNER_DEFAULT_DISK_QUOTA_MB=4096`. | Development and testing only. The runner is privileged. |
| Firecracker runner | A real microVM | Fixed when you build the snapshot: `VCPUS=2`, `MEM_MIB=4096`, `FIRECRACKER_ROOTFS_SIZE_MB=4096`. | Supported Linux runner. Good when you need a VM boundary. |
| Sysbox runner on Kubernetes | A container with stronger isolation | Helm values: `defaultCpuPercent: "200"`, `defaultMemoryMb: "4096"`, `defaultDiskQuotaMb: "4096"`. | Recommended for self-hosted production. It is not a VM. |

## Docker runner in this repo

`compose.yml` uses `sandbox-runner-1` with the Docker runner. It creates one
sandbox **container** per session. It does not create a virtual machine. The
container gets 2 CPU cores, 4 GB RAM, and a 4 GB writable disk from the values
in `.env`.

This is the bundled sandbox from the official n8n docs. Use it for development
and testing only. The runner has `privileged: true`, so code that escapes the
sandbox reaches the host. Keep it on a dedicated host and on the LAN.

## Firecracker runner: a real VM per sandbox

The Firecracker runner starts each sandbox as a Firecracker microVM. The CPU
count, memory, and root disk are fixed when you build the golden snapshot and
root filesystem. They are not set by runner environment variables after the
build.

### Set 2 CPU cores, 4 GB RAM, and a 4 GB disk

When you build the root filesystem, set `FIRECRACKER_ROOTFS_SIZE_MB=4096`:

```sh
sudo env \
  FIRECRACKER_CI_VMLINUX="$FIRECRACKER_CI_VMLINUX" \
  SANDBOX_IMAGE="$SANDBOX_IMAGE" \
  FIRECRACKER_ROOTFS_SIZE_MB=4096 \
  TEMPLATE_DIR=/srv/firecracker/template \
  ./scripts/build-rootfs-template.sh
```

When you build the golden snapshot, set `VCPUS=2` and `MEM_MIB=4096`:

```sh
sudo env \
  VCPUS=2 \
  MEM_MIB=4096 \
  ./scripts/create-golden-snapshot.sh \
  --kernel /srv/firecracker/template/vmlinux \
  --ext4 /srv/firecracker/template/rootfs.ext4 \
  --daemon-bin ./bin/sandbox-daemon \
  --out /srv/firecracker/snapshots
```

To change these sizes later, rebuild the template and snapshot on the host.
Snapshots do not move between hosts with different CPU generations.

### Host requirements

- Ubuntu 24.04, or 22.04 with the HWE kernel. `amd64` only.
- Root access, `/dev/kvm`, and Linux kernel 5.16 or later with a TSC-based
  clocksource (`tsc`).
- Nested KVM off (`nested` is `N` or `0`).
- At least 12 GB RAM for one 4 GB VM with the runner. The runner keeps 4 GiB,
  and each VM needs 4096 MiB plus 64 MiB of overhead.
- A dedicated XFS data volume with `reflink=1` for the template, snapshot, and
  sandbox data.
- Outbound HTTPS for the release bundle and images.

Set `SANDBOX_RUNNER_CAPACITY_TOTAL=1` to allow one 4 GB VM at a time.

### Setup

This repo includes a Firecracker helper. It builds the template with
`FIRECRACKER_ROOTFS_SIZE_MB=4096` and the snapshot with `VCPUS=2` and
`MEM_MIB=4096`, starts the API on host port `3200` with
`firecracker/compose.api.yml`, and installs a systemd unit for the Firecracker
runner:

```sh
chmod +x firecracker/setup-firecracker.sh
./firecracker/setup-firecracker.sh --dry-run
sudo ./firecracker/setup-firecracker.sh
```

The host must have a dedicated XFS volume with `reflink=1` at
`/srv/firecracker`. The helper shares `.env` with the Docker runner setup for
secrets, version, and port. Do not run the Docker runner stack and the
Firecracker API on the same host and port at the same time.

Run `./smoke_test.sh` on the Firecracker host to check health, create, exec,
and delete. `verify_limits.sh` checks Docker cgroup limits and applies to the
Docker runner, not the Firecracker guest.

For the underlying upstream steps, see the official quickstart:
https://github.com/n8n-io/n8n-sandbox-service/blob/main/docs/quickstart-firecracker-linux.md

For remote n8n, point `vmservice.local` at the host's LAN IP and use
`http://vmservice.local:3200`. Keep port `3200` on the LAN only. Snapshots are
not portable across CPU generations; rebuild them on each runner host and on
each upgrade.

## Sysbox runner on Kubernetes: stronger container isolation

Sysbox is the n8n-recommended option for self-hosted production. It uses
Sysbox nodes on Kubernetes. Runners do not need `privileged: true`. Each
sandbox is still a container, not a virtual machine. Choose Firecracker when
you need a real VM boundary.

### Requirements

- Kubernetes 1.32 to 1.35.
- A dedicated Ubuntu worker node pool with Sysbox installed.
- At least 4 CPUs and 4 GB RAM per node in that pool.
- The `br_netfilter` kernel module loaded on those nodes.
- containerd 2.0.5 or newer, or CRI-O. Kubernetes user namespaces need the
  matching configuration.

### Set 2 CPU cores, 4 GB RAM, and a 4 GB disk

Deploy the official Helm chart with values like these. Keep
`capacityTotal` within the node memory. The disk-quota pool must fit the chart
volume.

```yaml
dataPlane:
  mode: in-cluster

runner:
  isolation: sysbox
  config:
    capacityTotal: "1"
    defaultMemoryMb: "4096"
    defaultCpuPercent: "200"
    defaultDiskQuotaMb: "4096"
    diskQuotaPoolSizeGb: "6"
  sysbox:
    runtime:
      runtimeClassName: sysbox-runc
      hostUsers: false
```

If your nodes use CRI-O for user namespaces, omit `hostUsers` and use the
CRI-O annotation from the quickstart instead.

For full steps, install Sysbox, label the node pool, and deploy the chart:
https://github.com/n8n-io/n8n-sandbox-service/blob/main/docs/quickstart-k8s.md

The Helm chart exposes the sandbox API through its Service or an Ingress. Point
`N8N_SANDBOX_SERVICE_URL` at that address. If you need
`http://vmservice.local:3200`, add a reverse proxy or TCP route from that name
and port to the sandbox API.

## Official n8n guide

https://docs.n8n.io/deploy/host-n8n/configure-n8n/set-up-n8n-assistant

The guide lists Kubernetes with Sysbox as the recommended self-hosted
production setup, Daytona as a managed option, and the bundled Docker sandbox
for development and testing only.
