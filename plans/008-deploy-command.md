# Plan 008: One `deploy [host…]` command deploys any NixOS host

> **Executor instructions**: Follow this plan step by step. Run every
> verification command and confirm the expected result before moving to the
> next step. If anything in the "STOP conditions" section occurs, stop and
> report — do not improvise. When done, update the status row for this plan
> in `plans/README.md` — unless a reviewer dispatched you and told you they
> maintain the index.
>
> **Drift check (run first)**: `git diff --stat e59c897..HEAD -- inventory.nix home/common/ CLAUDE.md README.md docs/architecture.md docs/fleet/ docs/secrets.md docs/adding-a-service.md docs/adding-a-machine.md hosts/nixos/optional/incus.nix`
> If any in-scope file changed since this plan was written, compare the
> "Current state" excerpts against the live files before you continue; on a
> mismatch, treat it as a STOP condition.

## Status

- **Priority**: P1
- **Effort**: S (about 2 hours, most of it doc lines)
- **Risk**: LOW — a new script; the commands it runs are the ones used today.
- **Depends on**: plans/006-flake-inputs-mknixos.md (it gives every home-manager module the `inventory` argument; before 006, gmktec's home-manager does not get it and Step 2 fails to evaluate on gmktec)
- **Category**: dx
- **Planned at**: commit `e59c897`, 2026-12-15

## Why this matters

There are five different deploy commands today: the `rebuild` alias
(trigkey, gmktec), the `rebuild-docker` alias (the LXC), and three long
`nixos-rebuild ... --target-host ...` lines (gmktec from trigkey, two
Pangolin VPSs). They live in shell aliases, in `CLAUDE.md`, in `README.md`,
in four `docs/fleet/*.md` pages and in `flake.nix` comments, and some of the
copies are out of date. Shell aliases also do not expand in a
non-interactive shell, so `rebuild` fails when an agent runs it. After this
plan: `deploy` (this machine), `deploy gmktec`, `deploy docker-services`,
`deploy all`. The host-to-address map lives once, in `inventory.nix`.
`rebuild` stays as a second name for `deploy`, as a real program, because
many docs say "rebuild".

## Current state

- `home/common/shell.nix:47-51` — the aliases to remove:
  ```nix
  shellAliases = {
    # NixOS management (nh = Nix Helper; shows nvd diff before activation)
    rebuild = "nh os switch";
    rebuild-docker = "nixos-rebuild switch --flake ~/nixos-config#docker-services --target-host root@10.0.100.10";
  ```
- `home/common/default.nix` — imports `./packages.nix ./git.nix ./shell.nix ./nano.nix ./prompt.nix ./tmux.nix`. home/common is used by trigkey and gmktec only (the Pangolin nodes use `home/pangolin-node`, m1-mini has no home-manager).
- `inventory.nix` — "Single source of truth for facts about the homelab that
  more than one module needs to agree on." Top-level keys: `hosts` and
  `portlessPort`. **Do not add the Pangolin nodes to `hosts`**:
  `hosts/nixos/optional/monitoring.nix` turns every `inventory.hosts` entry
  into Prometheus scrape targets. Add a new top-level key instead.
- The deploy commands in use today (all verified working):
  | Host | Command (run on trigkey unless noted) |
  |---|---|
  | trigkey | `nh os switch` (on trigkey) |
  | gmktec | `nixos-rebuild switch --flake .#gmktec --target-host eric@192.168.0.51 --sudo`, or `nh os switch` on gmktec |
  | docker-services | `nixos-rebuild switch --flake ~/nixos-config#docker-services --target-host root@10.0.100.10` (trigkey only: 10.0.100.10 is on trigkey's `incusbr0` bridge) |
  | racknerd-pangolin | `nixos-rebuild switch --flake .#racknerd-pangolin --target-host root@172.245.86.223` |
  | racknerd | `nixos-rebuild switch --flake .#racknerd --target-host root@198.46.199.125` |
- trigkey trusts only `root` in `nix.settings.trusted-users`, so a push
  *to* trigkey from another machine fails ("lacks a valid signature"). trigkey
  is deployed on trigkey only.
- `nh` 4.5.2 is installed system-wide by `programs.nh` (`hosts/nixos/common/default.nix`); `nixos-rebuild` is on the system PATH.
- Style exemplar for a script module: `home/trigkey/cargo-target-cap.nix`
  (a `let` with `pkgs.writeShellApplication`, a header comment saying what
  and why).

## Commands you will need

| Purpose | Command | Expected on success |
|---|---|---|
| Format | `nix fmt -- <file>` then `nix fmt -- --check .` | exit 0 |
| Build trigkey | `nix build .#nixosConfigurations.trigkey.config.system.build.toplevel --no-link` | exit 0 |
| Build gmktec | `nix build .#nixosConfigurations.gmktec.config.system.build.toplevel --no-link` | exit 0 |
| First deploy of trigkey (before `deploy` exists) | `nh os switch` in `~/nixos-config` | exit 0 |

## Scope

**In scope**:
- `inventory.nix` (add `deployTargets`)
- `home/common/deploy.nix` (create)
- `home/common/default.nix` (import it)
- `home/common/shell.nix` (remove the two aliases)
- Doc lines listed in Step 5: `CLAUDE.md`, `README.md`, `docs/architecture.md`,
  `docs/fleet/{trigkey,gmktec,docker-services,pangolin-nodes}.md`,
  `docs/secrets.md`, `docs/adding-a-service.md`, `docs/adding-a-machine.md`,
  and one comment in `hosts/nixos/optional/incus.nix`
- Optional Step 7, a separate repo: `~/.claude/skills/new-service/SKILL.md`,
  `~/.claude/skills/gmktec/SKILL.md`

**Out of scope** (do NOT touch):
- `flake.nix`. (Plan 006 already removed its "Apply with" comments.)
- `inventory.hosts` — see "Current state".
- m1-mini. It is a nix-darwin host and deploys itself with
  `darwin-rebuild switch --flake .#m1-mini`. Do not add it to `deployTargets`.
- Generated docs under `docs-site/src/content/` (built from `docs/`).

## Git workflow

Commit on `main`, then push. Two commits:
1. `feat: deploy command for every nixos host` (Steps 1–4)
2. `docs: one deploy command` (Step 5)

## Steps

### Step 1: Add the deploy targets to `inventory.nix`

Add a top-level key after `portlessPort`:

```nix
  # Where `deploy <host>` (home/common/deploy.nix) sends each
  # nixosConfiguration. null: deploy only on the host itself — trigkey does
  # not trust pushed closures. A user other than root gets --sudo.
  # Not in `hosts` above on purpose: monitoring.nix scrapes every entry there.
  deployTargets = {
    trigkey = null;
    docker-services = "root@10.0.100.10";
    gmktec = "eric@192.168.0.51";
    racknerd-pangolin = "root@172.245.86.223";
    racknerd = "root@198.46.199.125";
  };
```

**Verify**: `nix eval --json -f inventory.nix deployTargets` → a JSON object
with those five keys.

### Step 2: Create `home/common/deploy.nix`

```nix
{
  pkgs,
  lib,
  inventory,
  ...
}:

# `deploy [-n] [host...]` switches NixOS hosts from ~/nixos-config.
#   deploy                 this machine (nh os switch, with its diff)
#   deploy gmktec racknerd those hosts, over ssh (nixos-rebuild --target-host)
#   deploy all             every host in inventory.deployTargets, in name order
#   deploy -n ...          print the commands, run nothing
# Targets: inventory.nix `deployTargets`. A real program, not an alias, so a
# non-interactive shell (an agent, ssh host cmd) can run it.
# `rebuild` is the same program under its old name.
let
  targets = inventory.deployTargets;
  deploy = pkgs.writeShellApplication {
    name = "deploy";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      flake=''${DEPLOY_FLAKE:-$HOME/nixos-config}
      self=$(uname -n)
      dry=()
      if [ "''${1:-}" = "-n" ]; then
        dry=(echo)
        shift
      fi

      declare -A target=(
        ${lib.concatStrings (lib.mapAttrsToList (h: t: "[${h}]=\"${toString t}\" ") targets)}
      )

      hosts=("$@")
      if [ ''${#hosts[@]} -eq 0 ]; then
        hosts=("$self")
      elif [ "''${hosts[0]}" = all ]; then
        hosts=(${lib.concatStringsSep " " (lib.attrNames targets)})
      fi

      for h in "''${hosts[@]}"; do
        if [ "$h" = "$self" ]; then
          "''${dry[@]}" nh os switch "$flake"
          continue
        fi
        if [[ ! -v target[$h] ]]; then
          echo "deploy: unknown host '$h' (known: ''${!target[*]})" >&2
          exit 1
        fi
        t=''${target[$h]}
        if [ -z "$t" ]; then
          echo "deploy: run 'deploy' on $h itself" >&2
          exit 1
        fi
        if [ "$h" = docker-services ] && [ "$self" != trigkey ]; then
          echo "deploy: docker-services (10.0.100.10) is reachable from trigkey only" >&2
          exit 1
        fi
        sudo=(--sudo)
        if [[ $t == root@* ]]; then
          sudo=()
        fi
        "''${dry[@]}" nixos-rebuild switch --flake "$flake#$h" --target-host "$t" "''${sudo[@]}"
      done
    '';
  };
in
{
  home.packages = [
    deploy
    (pkgs.writeShellScriptBin "rebuild" ''exec ${deploy}/bin/deploy "$@"'')
  ];
}
```

Notes:
- In a Nix `''…''` string a literal bash `${` is written `''${`. Every bash
  expansion above is escaped; `${lib...}`, `${toString t}` and
  `${deploy}` are Nix interpolations and stay unescaped.
- `"''${dry[@]}"` with an empty array expands to nothing, so the command
  runs; with `-n` it becomes `echo …`.
- If shellcheck (run by `writeShellApplication` at build time) rejects a
  line, fix only that line in the smallest way (for example add
  `# shellcheck disable=SC2xxx` with a reason) — see STOP conditions.

Then add `./deploy.nix` to the `imports` list in `home/common/default.nix`
(after `./shell.nix`).

**Verify**: `nix fmt -- home/common/deploy.nix home/common/default.nix` then
`nix build .#nixosConfigurations.trigkey.config.system.build.toplevel --no-link`
→ exit 0, and the same for `gmktec` → exit 0.

### Step 3: Remove the aliases

In `home/common/shell.nix`, delete the comment line
`# NixOS management (nh = Nix Helper; shows nvd diff before activation)` and
the `rebuild = ...;` and `rebuild-docker = ...;` lines. An alias named
`rebuild` would hide the new `rebuild` program in interactive shells. Keep
the other aliases (`cat`, `gs`, `gd`, `gl`).

**Verify**: `grep -n "rebuild" home/common/shell.nix` → no output;
`nix fmt -- --check .` → exit 0.

### Step 4: Deploy trigkey and test the command

1. Run `nh os switch` in `~/nixos-config` (the last time you need it by name).
2. In a new login shell (`bash -lc '...'`), run each line and compare:

| Command | Expected stdout (exact) | Exit |
|---|---|---|
| `deploy -n` | `nh os switch /home/eric/nixos-config` | 0 |
| `deploy -n gmktec` | `nixos-rebuild switch --flake /home/eric/nixos-config#gmktec --target-host eric@192.168.0.51 --sudo` | 0 |
| `deploy -n docker-services` | `nixos-rebuild switch --flake /home/eric/nixos-config#docker-services --target-host root@10.0.100.10` | 0 |
| `deploy -n all` | 5 lines: docker-services, gmktec, racknerd, racknerd-pangolin (each `nixos-rebuild …`), then `nh os switch /home/eric/nixos-config` | 0 |
| `deploy -n nosuch` | nothing on stdout; stderr starts `deploy: unknown host 'nosuch'` | 1 |
| `rebuild -n gmktec` | same as `deploy -n gmktec` | 0 |
| `type rebuild` | `rebuild is /home/eric/.nix-profile/bin/rebuild` (or `/etc/profiles/per-user/eric/bin/rebuild`) — not "aliased" | 0 |

3. Run `deploy gmktec` for real. This installs `deploy` on gmktec too.

**Verify**: every row of the table matches; `deploy gmktec` exits 0;
`ssh eric@192.168.0.51 'bash -lc "deploy -n"'` prints
`nh os switch /home/eric/nixos-config`.

Commit and push (commit 1).

### Step 5: Point the docs at `deploy`

Change only these lines (line numbers at `e59c897`):

1. `CLAUDE.md:5-18`, section "Deploy what you touched": replace the table and
   the sudo bullet with:

   ```markdown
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
   ```

   Keep the two bullets about separate `nixosConfigurations` and `git add`.
   Replace the sudo bullet with: "Sudo is passwordless for `eric` on trigkey
   and gmktec, so `deploy`, `systemctl` and `journalctl` run non-interactively."
2. `README.md:7-13`, section "## Deploy": replace the table with a fenced
   `bash` code block holding these three lines:
   ~~~
   deploy                     # this machine
   deploy gmktec              # another host, over ssh (targets: inventory.nix)
   deploy all                 # every NixOS host; run on trigkey
   ~~~
   Keep the "Try a change on trigkey without changing the boot default" line.
3. `docs/architecture.md:7-9`: the last column of the three host rows becomes
   `` `deploy` `` (trigkey), `` `deploy docker-services` ``, `` `deploy gmktec` ``.
4. `docs/fleet/trigkey.md:6` `rebuild` → `deploy`; leave line 19 ("before
   `rebuild`") or change it to "before `deploy`".
5. `docs/fleet/gmktec.md:6-7` → `deploy gmktec    # from trigkey` and
   `deploy           # on gmktec itself`.
6. `docs/fleet/docker-services.md:6` → `deploy docker-services    # works from trigkey only`;
   `:36` `rebuild` → `deploy`; `:37` `rebuild-docker` → `deploy docker-services`;
   `:42` keep (it explains the mechanism); `:51` `rebuild-docker` → `deploy docker-services`.
7. `docs/fleet/pangolin-nodes.md:6-7` → `deploy racknerd-pangolin   # node 1, from trigkey`
   and `deploy racknerd           # node 2`.
8. `docs/secrets.md:72` `rebuild` → `deploy`; `:74` `rebuild-docker` → `deploy docker-services`.
9. `docs/adding-a-service.md:66` → `deploy                  # or deploy docker-services, or deploy gmktec`.
10. `docs/adding-a-machine.md:155-161`: after the bootstrap block, replace
    "Later deploys from trigkey need no copy:" and the `nixos-rebuild …` code
    block with: "Add the host to `deployTargets` in `inventory.nix`. Later
    deploys from trigkey: `deploy <name>`." Change "Run `rebuild` on trigkey
    last" to "Run `deploy` on trigkey last".
11. `hosts/nixos/optional/incus.nix:24` comment: `rebuild-docker` → `deploy docker-services`.

**Verify**: `grep -rn "rebuild-docker" CLAUDE.md README.md docs/ hosts/ home/` → no output;
`grep -rn "target-host eric@192.168.0.51\|target-host root@" CLAUDE.md README.md docs/fleet/` → only `docs/fleet/docker-services.md:42`;
`nix fmt -- --check .` → exit 0.

Commit and push (commit 2). Then run `deploy` once more on trigkey (the
docs site is built from `docs/`).

### Step 6 (verification only): clean shell check

`bash -c 'deploy -n gmktec'` (non-interactive, no `-l`) → prints the gmktec
line from Step 4. This is the case the old alias failed.

### Step 7 (optional, separate repo): update the skills

`~/.claude/skills` is a clone of the private `ericsharma/claude-skills` repo.
In `new-service/SKILL.md` (lines ~62, ~122–123) replace `rebuild-docker` with
`deploy docker-services` and `rebuild` with `deploy`. In `gmktec/SKILL.md`
(line ~57) replace the `nixos-rebuild switch --flake .#gmktec --target-host
eric@192.168.0.51 --sudo` line with `deploy gmktec`, and in line ~231 replace
`rebuild-docker` with `deploy docker-services`. Commit there with
`docs: use the deploy command` and push.

**Verify**: `grep -rn "rebuild-docker" ~/.claude/skills` → no output.

## Test plan

Step 4's table is the test: dry-run output for each path through the
script (local host, `--sudo` target, root target, `all`, unknown host), plus
the `rebuild` name and a non-interactive shell (Step 6). One real remote
deploy (`deploy gmktec`) proves the non-dry path.

## Done criteria

- [ ] Every row in Step 4's table matches
- [ ] `bash -c 'deploy -n gmktec'` prints the gmktec command
- [ ] `grep -rn "rebuild-docker" CLAUDE.md README.md docs/ hosts/ home/` prints nothing
- [ ] `nix fmt -- --check .` exits 0
- [ ] `git status --short` is clean after the two commits (except `plans/README.md` if not yet committed)
- [ ] `plans/README.md` status row for 008 updated

## STOP conditions

Stop and report back (do not improvise) if:

- Step 2's build fails because `inventory` is not an argument of home-manager
  modules (plan 006 has not landed).
- shellcheck rejects the script and the fix is more than one
  `# shellcheck disable=` line with a reason.
- `deploy gmktec` fails with a signature or permission error (the gmktec
  trust settings changed; do not add `trusted-users` anywhere).
- `deploy -n all` lists m1-mini or misses a NixOS host.

## Maintenance notes

- New NixOS host: one line in `inventory.deployTargets`. `deploy all` picks
  it up. A host that must not receive pushes gets `null`.
- `deploy all` stops at the first failure (`set -e` from
  `writeShellApplication`); hosts after it are not deployed. Re-run with the
  remaining names.
- `deploy all` from gmktec stops at docker-services by design. Run it on trigkey.
- After this lands, the auto-memory note "`rebuild` alias fails in agent
  shells" (`~/.claude/projects/-home-eric/memory/rebuild-alias-noninteractive.md`)
  is obsolete; delete it and its line in `MEMORY.md`.
