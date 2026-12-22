# Plan 015: The Board, the Logbook and etd's keys are in the nightly backup

> **Executor instructions**: Follow this plan step by step. Run every
> verification command and confirm the expected result before you go to the
> next step. If something in "STOP conditions" occurs, stop and report. Do not
> improvise. When done, update the row of this plan in `plans/README.md`.
>
> **Drift check (run first)**: `git diff --stat 81ca3b4..HEAD -- hosts/nixos/trigkey/backup.nix hosts/nixos/trigkey/restore-drill.nix docs/services/backup.md`
> If one of these files changed, compare the "Current state" excerpts with the
> live code. On a mismatch, STOP.

## Status

- **Priority**: P1
- **Effort**: S
- **Risk**: LOW
- **Depends on**: none (the owner's yes for the deploy in step 5)
- **Category**: bug (data loss)
- **Planned at**: commit `81ca3b4`, 2026-12-22

## Why this matters

trigkey is the only machine that keeps etd's Board (every task and message of
the owner and the agents), the Logbook (415 MB of agent transcripts and
reports) and trigkey's etd identity. No restic job covers them. If the disk
dies, all of it is gone, and the owner's phone cannot connect: it knows trigkey
by the public half of `secret.key`. No document records this as a decision.

## Current state

- `hosts/nixos/trigkey/backup.nix`: the restic jobs. `services.restic.backups`
  has `databases`, `container-databases`, `immich`, `garage`,
  `docker-services` and `system-state`. The only path under `/home/eric` is
  `/home/eric/nam-shub/data`, at line 244 in `system-state`.
- The simplest job in the file is the pattern to copy:

  ```nix
  # ── 4. docker-services data (04:00) ────────────────────────────────────────
  docker-services = common // {
    paths = [ "/srv/docker-services" ];
    timerConfig = {
      OnCalendar = "04:00";
      Persistent = true;
    };
  };
  ```

- `common` sets the repository, the password file, `initialize`, and the
  arguments `--one-file-system --exclude-caches`. The units run as root, so
  they can read the 0700 directories below.
- Retention runs only in `system-state` (04:30), for the whole repository,
  with `--group-by host,paths`. A new job gets its own group with no more
  configuration. **Do not add the paths to `system-state`**: that changes its
  path set, starts a new group, and the last 7 daily, 4 weekly and 6 monthly
  snapshots of the old group then stay for ever.
- A `lib.mapAttrs'` in the same file makes each job write its last-success
  time. The alerts "restic backup failed" and "restic backup is stale" in
  `hosts/nixos/optional/monitoring.nix:875` and `:898` match every job by
  pattern. A new job needs no monitoring change.
- The data, all owned by `eric`:
  - `/home/eric/.local/share/etd`: `board.json` (104 KB, written with an
    atomic rename), `logbook/` (415 MB, files that only grow),
    `config-backups/`. A copy of the files is good enough. No dump is needed.
  - `/home/eric/.config/etd`: `secret.key` (this machine's identity),
    `network.key` (signs the member list), `network.json`, `rotations.json`,
    `logbook.json`.
  - `/home/eric/.local/state/etd` is **not** needed: sockets, status files and
    a transfer cache.
- `hosts/nixos/trigkey/restore-drill.nix`: a monthly drill that restores from
  both repositories. Its loop `for repo in local offsite; do` has lines like:

  ```sh
  check "restore vaultwarden ($repo)" restic restore latest \
    --path /var/lib/vaultwarden --include /var/lib/vaultwarden --target "$D/$repo"
  ...
  check "vaultwarden ciphers within 5% of live ($repo)" vw_count "$D/$repo/var/lib/vaultwarden/db.sqlite3"
  done
  ```

  `jq` is already in its `runtimeInputs`.
- `docs/services/backup.md` has the job table (`| Job | Time | Contents |`) and
  a "Not backed up, on purpose" table.

## Commands you will need

| Purpose | Command (in `~/nixos-config`) | Expected |
|---|---|---|
| Format check | `nix fmt -- --check .` | exit 0 |
| Read the job | `nix eval --json .#nixosConfigurations.trigkey.config.services.restic.backups.etd.paths` | the two paths |
| Build | `nix build --no-link --print-out-paths .#nixosConfigurations.trigkey.config.system.build.toplevel` | one store path |

The advisor tried steps 1 and 2 on a copy at `81ca3b4`: the job evaluates, the
drill builds, and the format check passes. No backup was run.

## Scope

**In scope**: `hosts/nixos/trigkey/backup.nix`,
`hosts/nixos/trigkey/restore-drill.nix`, `docs/services/backup.md`,
`plans/README.md`.

**Out of scope**: the other jobs, retention, `monitoring.nix`,
`home/optional/etd.nix`, and everything in `~/.config/etd` and
`~/.local/share/etd` (never change or print these files: `secret.key` and
`network.key` are private keys).

## Git workflow

Commit on `main` and push after the commit, as the owner wants. If your session
gave you a task branch, use that. Message style, from `git log`:
`feat: trigkey backs up etd's Board, Logbook and keys`.

## Steps

### Step 1: Add the job

In `backup.nix`, between the `docker-services` and `system-state` jobs, add:

```nix
# ── etd: the Board, the Logbook and this machine's identity (04:15) ─────────
# trigkey is the only machine that keeps them. A job of its own: another path
# in `system-state` would start a new retention group (host,paths) and leave
# the old group's snapshots for ever. The Logbook holds full agent
# transcripts, so secrets that a session printed are in it; both
# repositories are encrypted.
etd = common // {
  paths = [
    "/home/eric/.config/etd"
    "/home/eric/.local/share/etd"
  ];
  timerConfig = {
    OnCalendar = "04:15";
    Persistent = true;
  };
};
```

**Verify**: `nix eval --json .#nixosConfigurations.trigkey.config.services.restic.backups.etd.paths`
→ `["/home/eric/.config/etd","/home/eric/.local/share/etd"]`

### Step 2: Prove the restore in the monthly drill

In `restore-drill.nix`, next to the other helper functions, add:

```sh
# The Board is JSON with at least one task.
board_ok() {
  jq -e '.tasks | length > 0' "$1" > /dev/null
}
```

In the `for repo in local offsite` loop, just before its `done`, add:

```sh
check "restore etd board ($repo)" restic restore latest \
  --path /home/eric/.local/share/etd --include /home/eric/.local/share/etd/board.json --target "$D/$repo"
check "etd board is readable ($repo)" board_ok "$D/$repo/home/eric/.local/share/etd/board.json"
```

**Verify**: `nix build --no-link .#nixosConfigurations.trigkey.config.system.build.toplevel`
→ exit 0 (`writeShellApplication` runs shellcheck on the script).

### Step 3: Document it

In `docs/services/backup.md`:

1. Add this row to the job table, before `system-state`:
   `| \`etd\` | 04:15 | \`~/.local/share/etd\` (the Board, the Logbook) and \`~/.config/etd\` (keys, member list) |`
2. Under "Restore", after the database section, add "### etd": stop etd
   (`systemctl --user stop etd`), restore with
   `restic restore latest --path /home/eric/.local/share/etd --target /restore`,
   move the files back as user `eric`, start etd. State that `secret.key` may
   run on one machine only: never start a second etd with a restored key while
   the first one runs.
3. State that the off-site copy is never pruned, so a transcript that is
   deleted on trigkey stays in S3, encrypted.

**Verify**: `grep -c '04:15' docs/services/backup.md` → `1`

### Step 4: Format, build, commit, push

**Verify**: `nix fmt -- --check .` → exit 0. The build command → one store path.

### Step 5: Deploy (needs the owner's yes)

A deploy needs the owner's yes. If you do not have it, STOP here and ask. The
command, on trigkey: `deploy`. Then run the job once and check it:

```sh
sudo systemctl start restic-backups-etd.service
systemctl show restic-backups-etd.service -p Result
```

**Verify**: `Result=success`. Then:

```sh
sudo sh -c 'export RESTIC_PASSWORD_FILE=/run/secrets/restic/password RESTIC_REPOSITORY=$(cat /run/secrets/restic/repository); restic dump --path /home/eric/.local/share/etd latest /home/eric/.local/share/etd/board.json' | jq '.tasks | length'
```

→ a number of 81 or more. Print nothing else from the snapshot.

## Test plan

There is no unit test for this repository's modules. The checks are step 1
(eval), step 5 (one real run and a restored file), and the monthly drill from
step 2.

## Done criteria

- [ ] The `nix eval` of step 1 prints the two paths
- [ ] `nix fmt -- --check .` exits 0
- [ ] After the deploy: `Result=success`, and the restored Board has 81 tasks or more
- [ ] `git status` shows no changed file outside the scope
- [ ] The row in `plans/README.md` is updated

## STOP conditions

- `system-state` no longer runs the only prune, or retention is no longer
  grouped by `host,paths`.
- The job fails to read a path (the unit no longer runs as root).
- The owner has not said yes to the deploy.

## Maintenance notes

- The drill's off-site check needs one 07:00 `restic-offsite` run after the
  first `etd` snapshot. Before that, a drill started by hand reports a failure.
- If a second machine becomes a Logbook archive, or `ETD_BOARD` moves the
  Board, that machine needs the same job.
- The keys of the other machines are not covered. They can join again with a
  new invite; trigkey is different because the phone is paired to its key.
