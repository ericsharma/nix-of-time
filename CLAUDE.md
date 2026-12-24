# CLAUDE.md

Conventions for working in this repo. Depth lives in `docs/`.

## Deploy what you touched

`deploy` switches this machine. `deploy <host>...` deploys other hosts over
ssh; `deploy all` does every NixOS host (run it on trigkey). Hosts and
addresses: `deployTargets` in `inventory.nix`. m1-mini deploys itself:
`darwin-rebuild switch --flake .#m1-mini`. Through `etd-ssh`, start it detached
and read its log after that: it stops the etd that carries the connection, and
anything still tied to it ends there, before the new etd starts.

```sh
etd-ssh mac-mini -- '/usr/bin/perl -MPOSIX -e "fork and exit; setsid; exec @ARGV" /bin/sh -c "export PATH=/run/current-system/sw/bin:/nix/var/nix/profiles/default/bin:/usr/bin:/bin:/usr/sbin:/sbin; cd ~/nixos-config && sudo -n darwin-rebuild switch --flake .#m1-mini; echo exit \$?" > /tmp/m1-switch.log 2>&1 < /dev/null'
```

| Touched | Run |
|---------|-----|
| `hosts/nixos/trigkey/`, `hosts/nixos/common/`, `home/` | `deploy` on trigkey, plus `deploy gmktec` for `common/` and `home/common/` |
| `inventory.nix` | `deploy` and `deploy gmktec` |
| `hosts/nixos/optional/` | `deploy`, plus `deploy gmktec` if gmktec imports the changed module |
| `hosts/nixos/gmktec/` | `deploy gmktec` |
| `hosts/nixos/pangolin-node/`, `hosts/nixos/racknerd*/` | `deploy racknerd-pangolin racknerd` |
| `flake.lock` | Every host that uses the changed input. `nixpkgs`: `deploy all`. `ace-typer`: gmktec, plus trigkey while NXBT is on. `etd`: read [Bumping etd](#bumping-etd) first |

- `trigkey` and `gmktec` are separate `nixosConfigurations`. Editing one changes nothing elsewhere until you deploy it.
- `git add` new files before building. The flake ignores untracked files.
- Sudo is passwordless for `eric` on trigkey and gmktec, and for `ericsharma` on m1-mini, so `deploy`, `darwin-rebuild switch`, `systemctl` and `journalctl` run non-interactively.

## Bumping etd

Each etd deploy restarts etd and cuts other agents' `etd-ssh` connections. So
one bump carries all finished work, not one bump for each feature.

1. Bump only for an etd release, a fix that is needed live now, or a test that needs real machines. Else leave a note on your task: `etd task note <N> "on main, goes with the next bump"`.
2. First run `git fetch` and `etd board`. If another agent is about to bump or deploy etd, give it your commit (`etd tell <agent> "..."`) and make no second bump.
3. Take the newest commit of etd's main with green CI on Linux and macOS (`gh run list -R ericsharma/etd --workflow ci.yml --branch main`). Name every Board task it brings in the commit message.

## Where a service goes

Criteria: [docs/architecture.md](docs/architecture.md#when-to-use-which). First match wins:

1. Native NixOS module exists → `hosts/nixos/optional/<svc>.nix`
2. Single container, no sidecar DB → Podman module in `hosts/nixos/optional/`
3. Multi-container stack → Podman containers on one named network in `hosts/nixos/optional/<svc>.nix` (see `optional/koito.nix` and docs/architecture.md)
4. Bound to trigkey's hardware or storage (Immich, Garage, backup) → `hosts/nixos/trigkey/`
5. Meant for gmktec only → `hosts/nixos/gmktec/`

Modules in `hosts/nixos/optional/` have no enable flags: importing one turns its service on. Each host lists its imports by hand (see `hosts/nixos/trigkey/default.nix`); add the new module to the host's list.

Grafana dashboard JSON: `hosts/nixos/optional/dashboards/`. Exporters: `hosts/nixos/optional/monitoring/`.

## sops

- One file, `secrets/secrets.yaml`, decrypted by each system with its own age key (from its SSH host key).
- Keys under `docker-services:` belong to stacks that ran in the retired LXC; they keep that prefix, and trigkey's modules declare them.
- Env block, for `environmentFile` consumers: `service.env: |` then `KEY=value` lines.
- Scalar, for path-to-one-secret consumers: `service.<name>: <value>`.
- Declare in the module: `sops.secrets."service/env" = {};` (or `"service/<name>"`).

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
