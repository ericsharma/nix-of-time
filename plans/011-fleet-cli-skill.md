# Plan 011: A `/fleet` skill points every Claude session at the fleet agent's read-only tools

> **Executor instructions**: Follow this plan step by step. Run every
> verification command and confirm the expected result before moving on. If a
> STOP condition occurs, stop and report — do not improvise. When done, update
> the status row for this plan in `plans/README.md`.
>
> **Drift check (run first)**: `git -C ~/nixos-config diff --stat bcd17e0..HEAD -- home/trigkey/fleet-agent.nix docs/services/fleet-agent.md docs/claude-skills.md`
> If `fleet-agent.nix` changed, re-read the `fleet-ro` command list and
> `fleet-prom` usage in it and make the skill text match before installing.

## Status

- **Priority**: P2
- **Effort**: S (about 30 minutes)
- **Risk**: LOW (one new Markdown file in the skills repo, one docs row)
- **Depends on**: none (the fleet agent from `aa7d769` is live on trigkey)
- **Category**: dx
- **Planned at**: commit `bcd17e0`, 2026-12-16 (rewritten: the first version of this plan, a whole `fleet` CLI, was mostly superseded by the fleet agent)

## Why this matters

Commit `aa7d769` added two read-only helpers on trigkey: `fleet-ro <host>
<command>` (an allow-list of read-only commands on every host) and
`fleet-prom` (Prometheus queries). Only the fleet agent's own prompt knows
they exist. Interactive Claude sessions on trigkey, gmktec, m1-mini or an E.T.
bash session still improvise raw `ssh`/`journalctl`/`curl` commands for every
health question. A `/fleet` skill tells them to use the helpers: one safe,
known command instead of a new ssh pipeline each time.

A one-screen `fleet status` summary was considered and dropped: the 07:30
sweep and `fleet-ro <host> systemctl --failed` cover it.

## Current state

- `home/trigkey/fleet-agent.nix` installs `fleet-ro` and `fleet-prom` in
  eric's profile **on trigkey only** (`/etc/profiles/per-user/eric/bin/`).
- `fleet-ro <host> <command> [args...]`. Hosts: `trigkey gmktec docker-services racknerd-pangolin racknerd`
  (from `inventory.deployTargets`). Allowed commands, as of `bcd17e0`:
  - `journalctl` (no `-f`, no vacuum/rotate/flush)
  - `systemctl` verbs `status show cat list-units list-timers list-unit-files is-active is-failed is-enabled`, or `systemctl --failed`; `--user` only on trigkey
  - `df free uptime findmnt lsblk uname`, `ss` (no kill), `ip` (show forms only)
  - `docker`/`podman` `ps logs inspect images top port`, `stats --no-stream` (no `logs -f`)
  - `wg show`, `nft list`
  - Anything else exits 3: `fleet-ro: refused: ...`. Output is capped at 3000 lines, 60 s timeout.
- `fleet-prom [--range 6h] '<promql>'`: queries `127.0.0.1:9090` on trigkey; one JSON line per series. Every series has label `instance=<host name>`.
- The agent itself: `docs/services/fleet-agent.md`. Run the sweep now: `systemctl --user start fleet-agent-sweep` (on trigkey; about 1 minute, about $0.50). Reports in `~/.local/state/fleet-agent/reports/`.
- **Trap**: on gmktec, the name `trigkey` resolves to `127.0.0.2` (gmktec itself), so `ssh trigkey` fails with "Host key verification failed". From gmktec use `ssh eric@192.168.0.202`. Check the m1-mini the same way before writing its line (Step 2).
- Skills: `~/.claude/skills/<name>/SKILL.md`, a clone of the private repo `ericsharma/claude-skills` on trigkey, gmktec and m1-mini. Frontmatter format (from `~/.claude/skills/gmktec/SKILL.md`):
  ```
  ---
  name: gmktec
  description: <when to use it>
  trigger: /gmktec
  ---
  ```
  The repo's pre-commit hook runs gitleaks. Index table: `docs/claude-skills.md` in nixos-config, section "## Skills".

## Scope

**In scope**: `~/.claude/skills/fleet/SKILL.md` (create); one row in `~/nixos-config/docs/claude-skills.md`; plan 011's row in `plans/README.md`.

**Out of scope**: `fleet-agent.nix` (adding commands to `fleet-ro` widens what every alert can run; that is the owner's call); installing the helpers on other hosts; changing other skills.

## Steps

### Step 1: Find how each host reaches trigkey

On trigkey: `hostname` → `trigkey`, helpers local. On gmktec:
`ssh -o BatchMode=yes eric@192.168.0.202 fleet-ro trigkey uptime` → an uptime line.
On the m1-mini, if you can reach it: `ssh -o BatchMode=yes trigkey fleet-ro trigkey uptime`, and if that fails, try `eric@192.168.0.202`. Record the working form for each host.

**Verify**: one working command per reachable host. If none works from gmktec → STOP.

### Step 2: Write `~/.claude/skills/fleet/SKILL.md`

Keep it under 60 lines. Content, in this order:

1. Frontmatter: `name: fleet`, `trigger: /fleet`, a description that triggers on: "is anything broken", "check the fleet", "why is <service> down/slow", "what failed", "disk/memory on <host>", any health question about trigkey, gmktec, docker-services or the Pangolin nodes (racknerd, racknerd-pangolin).
2. **Where to run**: on trigkey directly; elsewhere prefix `ssh eric@192.168.0.202` (from Step 1; include the `trigkey`→127.0.0.2 trap on gmktec).
3. **Start here**: `fleet-ro <host> systemctl --failed` for each host the question concerns; for "everything", loop over the 5 hosts.
4. **Then**: `fleet-ro <host> journalctl -u <unit> -n 100 --no-pager`; `fleet-ro <host> docker ps` / `docker logs --tail 100 <c>` (docker-services is the LXC); `fleet-prom '<promql>'` for trends with 2–3 example queries (`up`, `node_filesystem_avail_bytes{mountpoint="/"}`, `node_systemd_unit_state{state="failed"} == 1`).
5. **The allow-list** from "Current state", compressed to a few lines, and: a `refused` exit 3 means the command is not allowed. Do not get around it with raw ssh unless the user asks.
6. **Deeper check**: `systemctl --user start fleet-agent-sweep` on trigkey, then read the newest file in `~/.local/state/fleet-agent/reports/`. Mention the cost (about $0.50, about 1 minute).
7. **Fixes are not in this skill**: edit `~/nixos-config` and `deploy` (see that repo's CLAUDE.md). Never `systemctl restart` without the user's yes.

**Verify**: `head -5 ~/.claude/skills/fleet/SKILL.md` shows the frontmatter; `wc -l` < 60; every command in it was run once in Step 1 or by hand, with no `refused`.

### Step 3: Commit and push the skill

`cd ~/.claude/skills && git pull --rebase && git add fleet && git commit -m "feat: /fleet skill" && git push`

**Verify**: `git -C ~/.claude/skills status --short` → empty; `git -C ~/.claude/skills log -1 --format=%s` → `feat: /fleet skill`.

### Step 4: Index row

In `~/nixos-config/docs/claude-skills.md`, Skills table, add:
`| /fleet | trigkey (ssh from others) | Fleet health with the fleet agent's read-only tools: failed units, logs, containers, Prometheus, the sweep |`
Commit on `main`: `docs: /fleet skill`, `git pull --rebase`, push.

**Verify**: `grep -c '/fleet' docs/claude-skills.md` → 1.

## Done criteria

- [ ] `~/.claude/skills/fleet/SKILL.md` exists, under 60 lines, pushed
- [ ] From gmktec: `ssh -o BatchMode=yes eric@192.168.0.202 fleet-ro gmktec systemctl --failed` prints a result (not "Host key verification failed")
- [ ] A new Claude Code session given "is anything broken on gmktec?" runs `fleet-ro`, not a raw `ssh ... journalctl`
- [ ] `docs/claude-skills.md` row added and pushed; `plans/README.md` row 011 updated

## STOP conditions

- `fleet-ro` or `fleet-prom` is not on trigkey's PATH (`ssh eric@192.168.0.202 command -v fleet-ro` prints nothing).
- The skill would need a command `fleet-ro` refuses: write it down in the report, do not change `fleet-agent.nix`.

## Maintenance notes

- When `fleet-ro`'s allow-list changes in `home/trigkey/fleet-agent.nix`, update the skill's list (section 5) in the same commit day.
- If trigkey's LAN IP changes (192.168.0.202), update section 2.
