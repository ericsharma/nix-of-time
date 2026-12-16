# CLAUDE.md

Conventions for working in this repo. Depth lives in `docs/`.

## Deploy what you touched

`deploy` switches this machine. `deploy <host>...` deploys other hosts over
ssh; `deploy all` does every NixOS host (run it on trigkey). Hosts and
addresses: `deployTargets` in `inventory.nix`. m1-mini deploys itself:
`darwin-rebuild switch --flake .#m1-mini`.

| Touched | Run |
|---------|-----|
| `hosts/nixos/trigkey/`, `hosts/nixos/common/`, `home/` | `deploy` on trigkey, plus `deploy gmktec` for `common/` and `home/common/` |
| `inventory.nix` | `deploy` and `deploy gmktec` |
| `hosts/nixos/optional/` | `deploy`, plus `deploy gmktec` if gmktec imports the changed module |
| `hosts/nixos/docker-services/` | `deploy docker-services` |
| `hosts/nixos/gmktec/` | `deploy gmktec` |
| `hosts/nixos/pangolin-node/`, `hosts/nixos/racknerd*/` | `deploy racknerd-pangolin racknerd` |
| New stateful docker-services service | `deploy trigkey docker-services`, in that order (host dir + Incus disk mount first) |
| `flake.lock` | Every host that uses the changed input. `nixpkgs`: `deploy all`. `ace-typer`: gmktec, plus trigkey while NXBT is on |

- `trigkey`, `docker-services`, and `gmktec` are separate `nixosConfigurations`. Editing one changes nothing elsewhere until you deploy it.
- `git add` new files before building. The flake ignores untracked files.
- Sudo is passwordless for `eric` on trigkey and gmktec, so `deploy`, `systemctl` and `journalctl` run non-interactively.

## Where a service goes

Criteria: [docs/architecture.md](docs/architecture.md#when-to-use-which). First match wins:

1. Native NixOS module exists → `hosts/nixos/optional/<svc>.nix`
2. Single container, no sidecar DB → Podman module in `hosts/nixos/optional/`
3. Multi-container, needs inter-container DNS → Docker stack in `hosts/nixos/docker-services/services/<svc>.nix`
4. Bound to trigkey's hardware or storage (Immich, Garage, backup, the Incus launcher) → `hosts/nixos/trigkey/`
5. Meant for gmktec only → `hosts/nixos/gmktec/`

Modules in `hosts/nixos/optional/` have no enable flags: importing one turns its service on. Each host lists its imports by hand (see `hosts/nixos/trigkey/default.nix`); add the new module to the host's list.

Grafana dashboard JSON: `hosts/nixos/optional/dashboards/`. Exporters: `hosts/nixos/optional/monitoring/`.

## sops

- One file, `secrets/secrets.yaml`, decrypted by each system with its own age key (from its SSH host key).
- LXC secrets live under the `docker-services:` namespace.
- Env block, for `environmentFile` consumers: `service.env: |` then `KEY=value` lines.
- Scalar, for path-to-one-secret consumers: `service.<name>: <value>`.
- Declare in the module: `sops.secrets."service/env" = {};` (or `"service/<name>"`). LXC secrets are declared in `hosts/nixos/docker-services/sops.nix`.

## Networking

Bind services to `127.0.0.1`. Public exposure goes through Newt → Pangolin, with zero open ports. Open a firewall port only when LAN access is truly needed.

## Docs

Each fact has one home. Other places link to it.

- Why a line of config exists → a comment in the module.
- How to use a service and how to fix it → `docs/services/<svc>.md`.
- A fact that changes other services on the host → `docs/fleet/<host>.md`.
- An index row (`docs/services/README.md`, the tables in `docs/fleet/`) → one line: what, port, module, data. No explanation.

## Commits

Conventional commits, lowercase prefix: `feat:`, `fix:`, `chore:`, `refactor:`, `docs:`. Subject-only is fine; add a body when *why* matters.

## Claude Code skills

- Custom skills live in `~/.claude/skills/<name>/SKILL.md` (in `$HOME`, not this repo). Index: [docs/claude-skills.md](docs/claude-skills.md).
- `/garage` is the recipe for adding Garage S3 storage to a service.
- `~/.claude/skills` is a git clone of the private `ericsharma/claude-skills`, synced to every host. After creating or editing a skill, commit and push there. See [docs/claude-skills.md](docs/claude-skills.md#sync-across-hosts).
