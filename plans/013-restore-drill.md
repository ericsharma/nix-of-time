# Plan 013: A monthly restore drill proves trigkey's backups restore, and alerts when they don't

> **Executor instructions**: Follow this plan step by step. Run every
> verification command and confirm the expected result before moving on. If a
> STOP condition occurs, stop and report — do not improvise. When done, update
> the status row for this plan in `plans/README.md`.
>
> **Drift check (run first)**: `git diff --stat 772256e..HEAD -- hosts/nixos/trigkey/backup.nix hosts/nixos/trigkey/default.nix hosts/nixos/optional/monitoring.nix docs/services/backup.md`
> If any changed, compare the "Current state" excerpts against the live files;
> on a mismatch, treat it as a STOP condition.

## Status

- **Priority**: P1
- **Effort**: M (about one day)
- **Risk**: LOW–MED (reads backups and live data read-only; writes only to a temp dir it deletes; runs a throwaway Postgres on a private socket)
- **Depends on**: none
- **Category**: direction / reliability
- **Planned at**: commit `772256e`, 2026-12-16

## Why this matters

trigkey backs up nightly to a restic repository on gmktec's T7 disk, copied daily to S3. Backups that are never restored are a hope, not a backup. On 2026-12-16 the owner ran a restore drill by hand (documented in `docs/services/backup.md`, "Restore drill"): the Postgres dumps and Vaultwarden restored and their row counts matched live. That proved it once. This plan runs the same checks **monthly, automatically**, goes one step further (load the Postgres dump into a real throwaway Postgres, and checksum a sample of Immich originals), and raises a Grafana alert when the drill fails or stops running. The existing fleet agent diagnoses that alert and pushes it to the owner's phone with no extra work.

## Current state

- `hosts/nixos/trigkey/backup.nix` — all restic jobs. Facts the drill needs:
  ```nix
  repositoryFile = config.sops.secrets."restic/repository".path;   # rest: URL to gmktec's T7
  passwordFile = config.sops.secrets."restic/password".path;       # same password for local AND S3 repos
  offsiteRepository = "s3:s3.us-east-2.amazonaws.com/trigkey-restic-offsite-6dfab2";
  # S3 credentials: EnvironmentFile = config.sops.secrets."restic/offsite-env".path
  # plus AWS_DEFAULT_REGION = "us-east-2" (see the restic-offsite unit, ~line 290)
  trigkeyDumpDir = "/var/backup/dumps/trigkey";   # job `databases`, file postgresql.sql.zst (pg_dumpall --clean, zstd)
  ```
  Jobs and paths: `databases` → `/var/backup/dumps/trigkey`; `immich` → `/mnt/immich-data/immich` (~104 GB); `system-state` → many paths incl. `/var/lib/vaultwarden` (SQLite `db.sqlite3`). Nightly jobs run 01:30–04:30; `restic-offsite` runs 07:00.
- **Metric pattern to copy** (`backup.nix` ~line 268): each job writes a node-exporter textfile:
  ```nix
  f=/var/lib/node-exporter-textfile/restic_${...}.prom
  echo "restic_last_success_timestamp_seconds{job=\"${job}\"} $(date +%s)" > "$f.tmp"
  mv "$f.tmp" "$f"
  ```
  **Do not reuse the metric name `restic_last_success_timestamp_seconds`**: the alert `trigkey-restic-stale` (`monitoring.nix` ~line 908) fires on any series of that name older than 36 h, and a monthly drill would trip it. Use the new names below.
- **Alerts**: `hosts/nixos/optional/monitoring.nix`, group `backups`, built with the helper `backupRule { uid; title; expr; forDuration; summary; }` (~line 128; severity critical, noDataState OK). Example (~line 907):
  ```nix
  (backupRule {
    uid = "trigkey-restic-stale";
    title = "trigkey restic backup is stale";
    expr = "time() - restic_last_success_timestamp_seconds{instance=~\"trigkey|gmktec\"} > 36 * 3600";
    forDuration = "30m";
    summary = "restic job {{ index .Labels \"exported_job\" }} has not succeeded on {{ index .Labels \"instance\" }} for over 36 h.";
  })
  ```
  Summaries use `{{ index .Labels \"x\" }}`, never `$labels` (comment at ~line 120 explains why). A failed systemd unit on any host already alerts (`unit-failed`), and every alert already reaches the fleet agent and the phone.
- **Postgres on trigkey**: version 17. Immich's database uses extensions `vchord` and `vector`; `shared_preload_libraries` is `vchord.so`. A throwaway cluster must use the same package with extensions (`config.services.postgresql.finalPackage`) and preload `vchord.so`, or the Immich restore fails.
- **Live counts on 2026-12-16** (from the manual drill): Immich `asset` 8812, `album` 40; Vaultwarden 1 user, 49 `ciphers`. Immich uploads have been near zero since 2026-08 (new phone): counts should match closely.
- **Space**: `/var/tmp` on trigkey's root fs has ~193 GB free; `/var/lib/postgresql` is 526 MB. The drill needs < 5 GB.
- **Module conventions**: trigkey modules are listed by hand in `hosts/nixos/trigkey/default.nix` (e.g. `./pangolin-routes.nix # daily check of Pangolin routes against pangolin/blueprints/`). Exemplar of a small trigkey timer module that writes a textfile metric: `hosts/nixos/trigkey/pangolin-routes.nix` — read it and match its shape (let-bound paths, a `systemd.services.<name>` oneshot with `script`/`path`, a `systemd.timers.<name>`, comments that say *why*).

## Commands you will need

| Purpose | Command | Expected on success |
|---|---|---|
| Build trigkey | `nix build .#nixosConfigurations.trigkey.config.system.build.toplevel --no-link` | exit 0 |
| Flake check | `nix flake check -L` | exit 0 |
| Deploy | `deploy` **on trigkey** (`ssh eric@192.168.0.202`; from gmktec the name `trigkey` resolves to gmktec itself) | switch succeeds |
| Run drill | `sudo systemctl start restore-drill` then `journalctl -u restore-drill -n 80` | `Result=success` |
| Metric | `fleet-prom 'restore_drill_success'` (on trigkey) | series with value 1 |

`git add` new files before building. Before deploying, `git pull --rebase` and check `git status --short` is clean on trigkey: other sessions edit this checkout, and `deploy` builds the working tree. If trigkey's checkout has someone else's uncommitted changes, STOP.

## Scope

**In scope**
- `hosts/nixos/trigkey/restore-drill.nix` (create)
- `hosts/nixos/trigkey/default.nix` (one import line, after `./pangolin-routes.nix`)
- `hosts/nixos/optional/monitoring.nix`: ONE new `backupRule` in the `backups` group
- `docs/services/backup.md`: a short "Automated drill" subsection under "Restore drill"; `docs/services/README.md` untouched (not a service with a port)

**Out of scope**
- Any change to existing restic jobs, retention, `restic-offsite`, or existing alerts.
- Restoring Garage or the full Immich library (Garage restore needs the node stopped; full Immich is 104 GB). The sample covers Immich originals.
- Writing anywhere except the drill's temp dir and its textfile metric. Never restore over a live path.

## Git workflow

Commit on `main`, conventional commits, `git pull --rebase` before committing, push after:
`feat(trigkey): monthly restore drill with a staleness alert`, then `docs(backup): automated restore drill`.

## Steps

### Step 1: Write the drill script in `hosts/nixos/trigkey/restore-drill.nix`

A `systemd.services.restore-drill` oneshot running as root, `path = [ pkgs.restic pkgs.zstd pkgs.sqlite pkgs.coreutils pkgs.findutils pkgs.jq pkgs.util-linux pg ]` where `pg = config.services.postgresql.finalPackage`. `serviceConfig`: `Type = "oneshot"`, `PrivateTmp = true`, `Nice = 10`, `IOSchedulingClass = "idle"`, `TimeoutStartSec = "2h"`, `EnvironmentFile = config.sops.secrets."restic/offsite-env".path` (declared already in backup.nix; do not declare it again). Environment: `RESTIC_PASSWORD_FILE = <passwordFile>`, `AWS_DEFAULT_REGION = "us-east-2"`, `RESTIC_CACHE_DIR = "%C/restore-drill"` with `CacheDirectory = "restore-drill"`.

The `script` (bash, `set -uo pipefail`, NOT `-e`: every check runs and is reported):

1. `D=$(mktemp -d /var/tmp/restore-drill.XXXX)`; `chmod 700 $D`; `trap 'pg_ctl ... stop -m immediate 2>/dev/null; rm -rf "$D"' EXIT`. The dir holds the vault: it must always be deleted.
2. A `check NAME CMD...` helper that runs the command, prints `PASS NAME` or `FAIL NAME: <why>`, and increments a per-repo failure counter.
3. For `repo` in `local` and `offsite`:
   - `local`: `export RESTIC_REPOSITORY_FILE=<repositoryFile>`; unset `RESTIC_REPOSITORY`.
   - `offsite`: `export RESTIC_REPOSITORY=<offsiteRepository>`; unset `RESTIC_REPOSITORY_FILE`.
   - Restore the newest dumps: `restic restore latest --path /var/backup/dumps/trigkey --target $D/$repo`.
   - Restore Vaultwarden: `restic restore latest --path /var/lib/vaultwarden --include /var/lib/vaultwarden --target $D/$repo`. If `--path` with a multi-path snapshot matches nothing, use `restic snapshots --json --path /var/lib/vaultwarden` → newest id instead (the manual drill used ids). Record which worked in a comment.
   - Checks:
     a. `zstd -t $D/$repo/var/backup/dumps/trigkey/postgresql.sql.zst`
     b. last line of the decompressed dump contains `PostgreSQL database cluster dump complete`
     c. `sqlite3 $D/$repo/var/lib/vaultwarden/db.sqlite3 'pragma integrity_check'` → `ok`
     d. restored `select count(*) from ciphers` within ±5% of live (read live with `sqlite3 'file:/var/lib/vaultwarden/db.sqlite3?mode=ro' ...`): `restored >= live*0.95 && restored <= live*1.05`. Use integer math, e.g. `restored*100 >= live*95`.
4. **Load the dump into a throwaway Postgres** (local repo's dump only; the offsite dump passed checks a–b, and is the same data):
   - `install -d -o postgres -m 700 $D/pg $D/sock`
   - `runuser -u postgres -- initdb -D $D/pg -A trust --no-sync`
   - `runuser -u postgres -- pg_ctl -D $D/pg -w -o "-p 5499 -k $D/sock -c listen_addresses='' -c shared_preload_libraries=vchord.so -c fsync=off" start`
   - `zstd -dc <dump> | runuser -u postgres -- psql -h $D/sock -p 5499 -q -X -o /dev/null postgres 2> $D/load.err` — `--clean` dumps emit DROP errors on a fresh cluster; that is expected. Count `ERROR:` lines that are NOT `does not exist` and NOT `current user cannot be dropped`; check that count is 0 (print the first 5 such lines on failure).
   - Checks: the restored `immich` database has `count(*) from asset` and `from album` within ±5% of live (live: `runuser -u postgres -- psql -Atc ... immich`, same queries). And every database name in live `pg_database` (excluding templates) exists in the restored cluster.
   - Stop it: `pg_ctl -D $D/pg stop -m fast`.
5. **Immich originals sample** (local repo only): `restic ls latest --path /mnt/immich-data/immich --json` → pick 5 random file paths under `/mnt/immich-data/immich/library/` (use `shuf -n 5`); `restic restore latest --path /mnt/immich-data/immich --target $D/immich` with one `--include <path>` per file; for each, if the live file exists, check `sha256sum` matches. A live file missing (deleted since) is skipped, not failed. 0 files compared → FAIL (the listing is wrong).
6. **Metrics**: write `/var/lib/node-exporter-textfile/restore_drill.prom` via `.tmp` + `mv` (pattern above):
   ```
   restore_drill_success{repo="local"} 1|0
   restore_drill_success{repo="offsite"} 1|0
   restore_drill_last_run_timestamp_seconds <now>
   restore_drill_duration_seconds <secs>
   ```
   Keep the last success time across runs: read the previous file, and write `restore_drill_last_success_timestamp_seconds{repo="..."}` = now if that repo passed, else the previous value (0 if none).
7. Exit 1 if any check failed (the unit then fails, which raises the existing `unit-failed` alert and reaches the fleet agent), else 0.

Timer `systemd.timers.restore-drill`: `OnCalendar = "*-*-08 10:00"` (monthly, after the 07:00 off-site copy), `Persistent = true`, `RandomizedDelaySec = "30m"`, `wantedBy = [ "timers.target" ]`. Add `restartIfChanged = false` on the service (a deploy must not kill a running drill, same as `restic-offsite`).

Comment at the top: what it proves, that it never writes to live paths, the cost (S3: ~70 MB read each month, under $0.01).

Add `./restore-drill.nix # monthly restore drill of the restic backups` to `hosts/nixos/trigkey/default.nix` after `./pangolin-routes.nix`.

**Verify**: `git add hosts/nixos/trigkey/restore-drill.nix && nix build .#nixosConfigurations.trigkey.config.system.build.toplevel --no-link` → exit 0.

### Step 2: Deploy and run it once by hand

On trigkey: `git pull --rebase`, confirm `git status --short` is clean (else STOP), `deploy`, then `sudo systemctl start restore-drill` (takes a few minutes).

**Verify**:
- `systemctl show -p Result restore-drill` → `Result=success`
- `journalctl -u restore-drill -n 80 --no-pager | grep -c '^.*PASS '` ≥ 10 and `grep -c FAIL` → 0
- `ls /var/tmp | grep restore-drill` → nothing (temp dir removed)
- `cat /var/lib/node-exporter-textfile/restore_drill.prom` → both repos `1`
- `systemctl list-timers restore-drill` → next run on the 8th

### Step 3: Prove a failure is caught

Run the drill script once with a wrong password, so every restore fails, without touching backups. Do NOT use `systemctl set-environment` (it changes every unit). Instead:
`sudo systemd-run --wait --collect -p PrivateTmp=yes -E RESTIC_PASSWORD_FILE=/dev/null -E RESTIC_REPOSITORY_FILE=<repositoryFile path, from systemctl cat restore-drill> <script path, from systemctl cat restore-drill>`
For this to work, the script must take `RESTIC_PASSWORD_FILE` and `RESTIC_REPOSITORY_FILE` from its environment, never hard-code them. Build Step 1 that way. This run must NOT write `restore_drill.prom`: write the metric only when `$INVOCATION_ID` matches the `restore-drill.service` unit (check `systemctl show -p InvocationID --value restore-drill`), or simpler, only when an env var `RESTORE_DRILL_METRICS=1` is set, which the unit sets and this test run does not.

**Verify**: exit status non-zero; output contains `FAIL`; the temp dir is gone; `restore_drill.prom` still shows `1` for both repos (the test run did not write it).

### Step 4: Add the alert

In `hosts/nixos/optional/monitoring.nix`, group `backups`, after `trigkey-restic-stale`, add:

```nix
# The monthly restore drill (trigkey/restore-drill.nix). A failed drill
# also fails its unit (unit-failed alert); this catches a drill that stopped
# running, or one whose last run failed.
(backupRule {
  uid = "restore-drill-stale";
  title = "Restore drill failing or not run";
  expr = "(time() - restore_drill_last_success_timestamp_seconds > 35 * 86400) or (restore_drill_success == 0)";
  forDuration = "1h";
  summary = "The {{ index .Labels \"repo\" }} restore drill has not passed in 35 days, or its last run failed. Read: journalctl -u restore-drill";
})
```

**Verify**: build passes; after `deploy`, in Prometheus on trigkey `fleet-prom 'restore_drill_last_success_timestamp_seconds'` → two series; Grafana UI → Alerting → "Restore drill failing or not run" is Normal.

### Step 5: Docs

In `docs/services/backup.md`, under "### Restore drill", add "#### Automated (monthly)": what it checks (one line each: dumps intact, dump loads into Postgres with Immich's extensions, Immich and Vaultwarden counts within 5% of live, 5 Immich originals checksum-equal, both local and S3), when (8th, 10:00), how to run it now (`sudo systemctl start restore-drill`), where to read results (`journalctl -u restore-drill`), the alert name. Keep the manual drill text as is.

**Verify**: `nix flake check -L` → exit 0.

## Test plan

No test harness exists for NixOS service scripts here. Step 2 (success path on real backups) and Step 3 (failure path) are the tests. Also confirm the temp dir is gone after both.

## Done criteria

- [ ] `nix flake check -L` exits 0
- [ ] `systemctl show -p Result restore-drill` → `Result=success` on trigkey
- [ ] `restore_drill.prom` shows `restore_drill_success{repo="local"} 1` and `{repo="offsite"} 1`
- [ ] Step 3 failure run exited non-zero with `FAIL`
- [ ] `ls /var/tmp | grep -c restore-drill` → 0
- [ ] `grep -n restic_last_success_timestamp_seconds hosts/nixos/trigkey/restore-drill.nix` → no matches
- [ ] Grafana rule `restore-drill-stale` exists and is Normal
- [ ] `plans/README.md` row 013 updated

## STOP conditions

- trigkey's `~/nixos-config` has uncommitted changes from someone else when you are about to deploy.
- The dump does not load because of an extension other than `vchord`/`vector` (e.g. a missing `.so`): report the exact error.
- Live and restored counts differ by more than 5% on the first run: report the numbers — this may be a real backup problem, not a plan problem.
- `restic restore` from S3 asks for a storage-class restore (Glacier): report; do not change storage classes.
- The drill would need to write anywhere but `$D` and the textfile metric.

## Maintenance notes

- New Postgres extension in any trigkey database → add it to the throwaway cluster's `shared_preload_libraries` if it needs preloading.
- A Postgres major upgrade needs no change: the drill uses `services.postgresql.finalPackage`.
- If a backup job's paths change (`backup.nix`), update the `--path` arguments here.
- Reviewer: check the trap always deletes `$D` (it holds the vault), and that nothing in the script writes outside `$D` and the `.prom` file.
- Deferred: Garage restore (needs a second Garage node or stopping the live one).
