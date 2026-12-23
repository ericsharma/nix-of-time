# Architecture

One flake builds three NixOS systems. Each deploys on its own, so a change to one does nothing to the others until you deploy it.

| Host | Address | What it is | Deploy |
|------|---------|------------|--------|
| `trigkey` | 192.168.0.202 | Trigkey mini PC. Most services. | `deploy` |
| `gmktec` | 192.168.0.51 | GMKtec mini PC. Backup target, media library, inference. | `deploy gmktec` |

The same flake also builds `m1-mini`, a nix-darwin host in `hosts/darwin/`.

## The import rule

- Each host, trigkey included, lists the files it imports from `hosts/nixos/optional/` by hand.
- Those modules have no enable flags. Importing one starts its service.
- Every other host lists its imports by name. Copy `hosts/nixos/gmktec/default.nix`, never trigkey's.
- A service meant for one host only goes in that host's directory, not `optional/`. Example: `hosts/nixos/gmktec/papra.nix`.

## When to use which

Check in order. Take the first match.

1. **A native NixOS module exists** → use it, in `hosts/nixos/optional/`.
2. **One container, no sidecar database** → Podman through `virtualisation.oci-containers`, in `hosts/nixos/optional/`.
3. **App + database + worker (a stack)** → Podman containers on one named network, in `hosts/nixos/optional/<svc>.nix`. Podman's DNS (`dns_enabled` in `optional/podman.nix`) lets them find each other by container name. Exemplar: `optional/koito.nix` (network made in the first container's `preStart`, bounded `podman exec` waits instead of Docker health checks).

The docker-services LXC that used to hold these stacks was retired on 2026-12-18 and deleted on 2026-12-23: Podman already had container DNS. Podman differs from Docker in four ways that bit during the move: image names must be fully qualified (`docker.io/library/postgres:16`), a missing bind-mount source is an error (declare it in `systemd.tmpfiles.rules`), tmpfs takes `mode=` not `uid=`, and a non-root process can bind a port below 1024 only with `--sysctl=net.ipv4.ip_unprivileged_port_start=0`. A container that fetches URLs users supply gets its own subnet and a forward drop to private networks (`optional/karakeep.nix`).

## More

- Firewall, Pangolin, `*.local` names: [Networking](networking.md)
- A new host: [Adding a machine](adding-a-machine.md)
