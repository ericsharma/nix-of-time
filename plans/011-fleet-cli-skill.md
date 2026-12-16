# Plan 011: One `fleet` command answers "how is the fleet?", and a `/fleet` skill tells Claude to use it

> **Executor instructions**: Follow this plan step by step. Run every
> verification command and confirm the expected result before moving to the
> next step. If anything in the "STOP conditions" section occurs, stop and
> report — do not improvise. When done, update the status row for this plan
> in `plans/README.md`.
>
> **Drift check (run first)**: `git diff --stat fe95471..HEAD -- home/trigkey/ home/common/deploy.nix inventory.nix hosts/nixos/optional/monitoring.nix docs/claude-skills.md docs/services/README.md`
> If any of these changed, compare the "Current state" excerpts against the
> live files before proceeding; on a mismatch, treat it as a STOP condition.

## Status

- **Priority**: P1
- **Effort**: M (about one day)
- **Risk**: LOW (read-only command, new files only, one import line)
- **Depends on**: none
- **Category**: direction / dx
- **Planned at**: commit `fe95471`, 2026-12-16

## Why this matters

Every Claude session, every skill (`/gmktec`, `/add-book`, `/sync-show`, …) and
the owner on the phone (E.T. opens a real bash session on trigkey) answer
"is anything broken?" by working out the same ssh, `systemctl --failed`,
`journalctl` and Prometheus `curl` commands from scratch. One read-only CLI,
`fleet`, makes those answers one command, and a `/fleet` skill tells Claude to
use it instead of improvising. Plan 012 (alerts that diagnose themselves)
calls `fleet diagnose`, so this plan comes first.

Decision already made with the owner: **a skill plus a CLI, not an MCP
server.** Every client (Claude Code, E.T. bash sessions, Hermes) has a shell on
trigkey, so an MCP server would duplicate Bash. Do not build an MCP server.

## Current state

- `inventory.nix` — fleet facts. Two maps matter:
  ```nix
  # inventory.nix (hosts.<name>.address = how trigkey reaches the host)
  hosts.trigkey.address = "127.0.0.1";
  hosts.docker-services.address = "10.0.100.10";
  hosts.gmktec.address = "192.168.0.51";
  ...
  deployTargets = {
    trigkey = null;                          # this machine
    docker-services = "root@10.0.100.10";
    gmktec = "eric@192.168.0.51";
    racknerd-pangolin = "root@172.245.86.223";
    racknerd = "root@198.46.199.125";
  };
  ```
  `fleet` uses `deployTargets` as its host list and ssh targets, exactly like
  `deploy`. `null` means "run locally".
- `home/common/deploy.nix` — **the exemplar to copy.** A
  `pkgs.writeShellApplication` that reads `inventory.deployTargets` (the
  module gets `inventory` as an argument: `{ pkgs, lib, inventory, ... }:`) and
  bakes it into a bash associative array:
  ```nix
  declare -A target=(
    ${lib.concatStrings (lib.mapAttrsToList (h: t: "[${h}]=\"${toString t}\" ") targets)}
  )
  ```
  It also refuses `docker-services` from anywhere but trigkey (10.0.100.10 is
  reachable only from trigkey).
- `home/trigkey/et-notify.nix` — exemplar for a Python program in Nix:
  `pkgs.writers.writePython3Bin "et-notify" { libraries = [...]; flakeIgnore = [ "E501" ]; } '' ...python... ''`.
  Tool paths are interpolated (`CURL = "${pkgs.curl}/bin/curl"`).
- `home/trigkey/default.nix` — trigkey's home-manager imports list
  (`./et-notify.nix`, `./cargo-target-cap.nix`, …). Add `./fleet.nix` here.
  `fleet` lives on trigkey only: trigkey reaches every host, and E.T. sessions
  run on trigkey.
- Prometheus: `hosts/nixos/optional/monitoring.nix:402-405`, port `9090`,
  `listenAddress = "127.0.0.1"` on trigkey. Every scrape target has label
  `instance = <host name>` (`mkTargets`, monitoring.nix:320-330), e.g.
  `node_systemd_unit_state{instance="gmktec",state="failed"}`.
- Backups: restic units on trigkey are named `restic-backups-<job>.service`
  plus `restic-offsite*.service` (see `hosts/nixos/trigkey/backup.nix`);
  gmktec has its own in `hosts/nixos/gmktec/backup.nix`.
- SSH: from trigkey, `ssh eric@192.168.0.51` and the `root@` targets work
  non-interactively (deploy uses them). Sudo is passwordless for `eric` on
  trigkey and gmktec.
- Skills live outside this repo in `~/.claude/skills/<name>/SKILL.md`, a clone
  of the private repo `ericsharma/claude-skills`. Index table:
  `docs/claude-skills.md` ("## Skills"). Exemplar skill:
  `~/.claude/skills/gmktec/SKILL.md` (read its frontmatter format).

## Commands you will need

| Purpose | Command | Expected on success |
|---|---|---|
| Build trigkey | `nix build .#nixosConfigurations.trigkey.config.system.build.toplevel --no-link` | exit 0 |
| Format | `nix fmt -- --check home/trigkey/fleet.nix` (if `nix fmt` is not set up, `nix shell nixpkgs#nixfmt-rfc-style -c nixfmt --check home/trigkey/fleet.nix`) | exit 0 |
| Deploy | `deploy` (on trigkey) | switch succeeds |
| Flake check | `nix flake check -L` | exit 0 |

New `.nix` files must be `git add`ed before building — the flake ignores untracked files.

## Scope

**In scope**
- `home/trigkey/fleet.nix` (create)
- `home/trigkey/default.nix` (one import line)
- `docs/services/fleet.md` (create), one row in `docs/services/README.md` table "trigkey — native", module `home/trigkey/fleet.nix` (repo root), port `—`
- `~/.claude/skills/fleet/SKILL.md` (create, in the claude-skills repo), one row in `docs/claude-skills.md`

**Out of scope**
- Any write action in `fleet` (restart, deploy, kill). It is read-only. Fixes stay with `deploy` and the human.
- Changing `deploy.nix`, `inventory.nix`, or the existing skills. Rewriting other skills to call `fleet` is a later, separate change.
- Grafana API access (needs a token; not worth it here).
- An MCP server (decided against, see "Why").

## Git workflow

Commit on `main` (the owner's rule), conventional commits, push after each commit:
`feat(trigkey): fleet command for status, logs, metrics, backups`,
`docs: fleet command and /fleet skill`. In `~/.claude/skills`:
`feat: /fleet skill`, push (its pre-commit hook runs gitleaks).
Before committing in nixos-config: `git pull --rebase` (other agents commit here too).

## Steps

### Step 1: Write `home/trigkey/fleet.nix` with five subcommands

A Python program (`pkgs.writers.writePython3Bin "fleet"`, pattern from
`et-notify.nix`), stdlib only. Bake the host map in from Nix:
`TARGETS = json.loads('${builtins.toJSON inventory.deployTargets}')`
(module args `{ pkgs, inventory, ... }:`). A `None` target runs the command
locally; otherwise `ssh -o BatchMode=yes -o ConnectTimeout=5 <target> <cmd>`.
Wrap remote commands in `sudo -n` only for non-root targets, only where
needed (journalctl of system units works for `eric` in group
`systemd-journal`? — test it in Step 2; if not, use `sudo -n`).

Subcommands (output is plain text, one host per block, short; `--json` flag on
`status` for machines):

1. `fleet status [host...]` — default every host in `TARGETS`, queried in
   parallel (`concurrent.futures.ThreadPoolExecutor`). Per host: reachable
   yes/no; `systemctl --failed --no-legend --plain` (unit names); uptime
   (`uptime -p`); root fs use (`df --output=pcent / | tail -1`). An
   unreachable host prints `unreachable` and the command continues. Exit code
   1 if any host is unreachable or has a failed unit, else 0.
2. `fleet logs <host> <unit> [-n 100] [--since "1 hour ago"]` — runs
   `journalctl -u <unit> -n <n> --no-pager [--since ...]` on that host.
3. `fleet metrics '<promql>'` — GET
   `http://127.0.0.1:9090/api/v1/query?query=<urlencoded>`, print one line per
   series: `labels  value`. Error text from Prometheus is printed as is, exit 1.
4. `fleet backups` — on trigkey and gmktec: `systemctl list-timers --all --no-legend 'restic-*'`
   and, per `restic-*.service`, `systemctl show -p Result,ExecMainExitTimestamp <unit>`.
   Print unit, last run, result.
5. `fleet diagnose <host> [unit]` — the bundle plan 012 feeds to Claude.
   Sections, each headed `## <name>`: status of that host (as in 1); for the
   unit, or for each failed unit if none given, `systemctl status <u> --no-pager -n 0`
   and the last 60 journal lines; `git -C ~/nixos-config log --oneline -5`
   and the files changed in those commits (`git log --stat -5 --format=%h`),
   because a recent deploy is the most common cause. Cap total output at
   ~400 lines.

Unknown host → `fleet: unknown host 'x' (known: ...)`, exit 2 (same wording
style as `deploy`). `docker-services` is only reachable from trigkey; the
command only exists on trigkey, so no guard needed.

Add `./fleet.nix` to `home/trigkey/default.nix` imports, after `./et-notify.nix`.

**Verify**: `git add home/trigkey/fleet.nix && nix build .#nixosConfigurations.trigkey.config.system.build.toplevel --no-link` → exit 0.

### Step 2: Deploy and try every subcommand

`deploy`, then:

**Verify** (all on trigkey, in a fresh shell):
- `fleet status` → a block for each of the 5 hosts; exit 0 if all are healthy.
- `fleet status gmktec --json | python3 -m json.tool` → valid JSON.
- `fleet logs gmktec sonarr -n 5` → 5 journal lines.
- `fleet metrics 'up{job="node"}'` → one line per host, value `1`.
- `fleet backups` → restic units listed for trigkey and gmktec with a result.
- `fleet diagnose trigkey | head -50` → `## status`, then git log section present.
- `fleet logs nope x; echo $?` → error naming known hosts, `2`.

### Step 3: Write the `/fleet` skill

`~/.claude/skills/fleet/SKILL.md`, frontmatter in the same format as
`~/.claude/skills/gmktec/SKILL.md`. Description must trigger on: "is anything
broken", "check the fleet", "why is <service> down", "fleet status",
"what failed", any health question about trigkey, gmktec, docker-services or
the Pangolin nodes. Body, short:
1. Runs on trigkey (it reads `inventory.nix` hosts). On another machine: `ssh trigkey fleet ...`.
2. Start with `fleet status`. Then `fleet logs` / `fleet diagnose` for what it shows.
3. Use `fleet metrics` for questions about trends (disk, memory, up).
4. `fleet` is read-only; any fix goes through editing nixos-config and `deploy` (see repo CLAUDE.md).
5. The subcommand list with one line each.

Commit and push in `~/.claude/skills`.

**Verify**: `git -C ~/.claude/skills log -1 --format=%s` → `feat: /fleet skill`; `git -C ~/.claude/skills status --short` → empty.

### Step 4: Docs

- `docs/services/fleet.md`: what it is, the five subcommands with one example each, "read-only by design", where the host list comes from (`inventory.nix` `deployTargets`).
- One row in `docs/services/README.md` (trigkey — native).
- One row in `docs/claude-skills.md` Skills table: `/fleet` | trigkey | Fleet health: status, logs, metrics, backups, diagnose bundle.

**Verify**: `grep -c fleet docs/services/README.md docs/claude-skills.md` → each ≥ 1. `nix flake check -L` → exit 0 (docs-site builds from `docs/`).

## Test plan

No test framework exists for home-manager scripts in this repo. Step 2 is the
test: run every subcommand against the live fleet. Also test failure paths:
`fleet status` while one target is unreachable (simulate with
`fleet status nope` → exit 2; and confirm a ssh timeout prints `unreachable`
by temporarily testing against `root@192.0.2.1` in a Python REPL, not in the
committed code).

## Done criteria

- [ ] `nix flake check -L` exits 0
- [ ] `fleet status` on trigkey lists 5 hosts and finishes in under 20 s
- [ ] `fleet metrics 'up{job="node"}'` prints one line per host
- [ ] `fleet diagnose trigkey` prints the status, unit and git sections
- [ ] `grep -rn "subprocess.run" home/trigkey/fleet.nix` shows no `shell=True`
- [ ] `~/.claude/skills/fleet/SKILL.md` exists and is pushed
- [ ] `docs/services/fleet.md` exists; README and claude-skills rows added
- [ ] `plans/README.md` row 011 updated

## STOP conditions

- `inventory.deployTargets` no longer exists or has a different shape.
- `inventory` is not available as a home-manager module argument on trigkey (build error "called without required argument 'inventory'").
- Any subcommand would need a write action or a new secret to work.
- `ssh` to a host asks for a password or host-key confirmation.
- `fleet status` takes over 60 s even in parallel.

## Maintenance notes

- New host in `inventory.deployTargets` → `fleet` picks it up on the next deploy. No other change.
- Plan 012 parses `fleet diagnose` output as text for Claude; keep the `## <section>` headings stable.
- Later, separate change: rewrite `/gmktec` and other skills' health checks to call `fleet`.
- Reviewer: check every remote command is built as a list (no shell string interpolation of user arguments except through `shlex.quote` for the ssh remote side).
