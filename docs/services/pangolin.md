# Pangolin

Reverse proxy and tunnel server for every public service. Newt on trigkey and gmktec dials in; Traefik terminates TLS for all domains.

| | |
|---|---|
| Host | racknerd-pangolin `172.245.86.223` and racknerd `198.46.199.125` ([Pangolin nodes](../fleet/pangolin-nodes.md)) |
| Dashboard | <https://pangolin.ericsharma.xyz> |
| Module | `hosts/nixos/pangolin-node/cluster.nix` (both nodes) |
| Edition | Enterprise, two-node cluster ([plan](../plans/pangolin-cluster.md)) |
| Data | PostgreSQL + Valkey on trigkey over wg-pangolin (`hosts/nixos/trigkey/pangolin-db.nix`); per node `/var/lib/pangolin-cluster` |
| Secrets | `secrets/pangolin.yaml`: `pangolin.env` (`SERVER_SECRET`), `traefik.env` (`CLOUDFLARE_DNS_API_TOKEN`) |

## Use

- Resources (routes): one file per route in `pangolin/blueprints/`, applied through the Integration API with the `/pangolin-expose` skill. They live in the database, so the files are the record, not the source: `pangolin/check.sh` finds routes without a file, files without a route, and targets that no longer answer. It also runs daily on trigkey (`pangolin-routes-check`, alert `Pangolin route problem`).
- Sites and users: in the dashboard.
- Domains, ACME resolvers, ports, Traefik static config: in the module. A domain in Pangolin must name a resolver that exists in the module's `traefikStatic`.

## Upgrade

1. Read the release notes of every version between the current and the target tag.
2. Change `pangolinImage`, `gerbilImage`, `traefikImage` and `badgerSrc` (rev + hash) together. The installer (upstream `install/Makefile`) pairs each Pangolin release with the newest Gerbil and Badger tags.
3. Copy the database (`/var/lib/pangolin/db/db.sqlite`) before the deploy. A Pangolin database cannot go back a version.
4. Deploy. Migrations run at start: `journalctl -u podman-pangolin`.

Migrations that "update the version of Badger in your Traefik configuration" fail with `ENOENT … traefik_config.yml`. That is expected: the Traefik files come from Nix, so step 2 does that work.

## Fix

| Symptom | Check |
|---------|-------|
| All sites down | `systemctl status podman-pangolin podman-gerbil podman-traefik` |
| Gerbil does not start | It waits for Pangolin's health check in `preStart`: `podman healthcheck run pangolin` |
| Certificate errors | `journalctl -u podman-traefik \| grep -i acme`; the Cloudflare token in `traefik.env` must cover the zone |
| Sites in the dashboard stay offline | Gerbil's WireGuard key changed. `/var/lib/pangolin/key` must survive a reinstall |
| SSO-on resources load with no login (alert: **Pangolin SSO not enforced**) | Two middlewares named `badger` in `/var/dynamic`: `podman logs traefik \| grep "already configured"` on a node. Only Pangolin's `router_config.yml` may define `badger`; the Nix one is `badger-dashboard` (`pangolin-node/cluster.nix`). This left SSO off everywhere 2026-11-19 to 11-25. Checks: [nuclei.md](nuclei.md) |
| Sites offline after a reboot, Newt logs `Periodic ping failed` | Stale UDP conntrack entries without DNAT (`ss -ulpn \| grep 51820` shows a large Recv-Q). Gerbil's `postStart` deletes them; by hand: `systemctl restart podman-gerbil` |

## Clustering (planned)

Multi-node Pangolin is Enterprise-only and needs PostgreSQL, Valkey and DNS delegation. The plan, decisions and known gaps: [plans/pangolin-cluster.md](../plans/pangolin-cluster.md).
