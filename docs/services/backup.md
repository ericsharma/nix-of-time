# Backup and restore

trigkey backs up nightly with restic to a REST server on gmktec's T7 SSD. Every morning at 07:00, `restic-offsite` copies that repository to an S3 bucket in AWS. That is the only copy outside the house. See [Off-site copy](#off-site-copy-s3).

## Set up a shell (on trigkey)

Every command below needs this first:

```bash
export RESTIC_PASSWORD_FILE=/run/secrets/restic/password
export RESTIC_REPOSITORY=$(sudo cat /run/secrets/restic/repository)
```

## Check last night's run

```bash
systemctl list-timers 'restic-backups-*'
restic snapshots                                   # newest per job should be from last night
journalctl -u restic-backups-immich.service -n 50  # one job's log
ssh eric@192.168.0.51 'df -h /mnt/backup'          # T7 free space
```

Deeper: `restic stats latest`, `restic check`.

A failed `restic-backups-*` unit, or an unmounted `/mnt/immich-data`, raises a Grafana alert (folder `alerts`, group `backups`), delivered as a Home Assistant notification.

## Restore

1. **Find the snapshot for one job path.** `latest` alone means the newest snapshot of *any* job, usually `system-state`. An empty-looking restore is almost always this.
   ```bash
   restic snapshots --path /var/lib/garage/data
   restic ls <snapshot-id> | head
   ```
2. **Restore into `/restore`, never over live data.**
   ```bash
   restic restore latest --path /mnt/immich-data/immich --target /restore
   restic restore latest --target /restore --include /srv/memos/memos_prod.db   # one file
   ```
3. **Stop the service, verify the files, move them into place.**

### A database

```bash
# trigkey's Postgres (all roles and databases), job `databases`
restic restore latest --target /restore --path /var/backup/dumps/trigkey
zstd -dc /restore/var/backup/dumps/trigkey/postgresql.sql.zst | runuser -u postgres -- psql

# a container's Postgres, job `container-databases` (koito-db, endurain-postgres, dawarich-db, rybbit-postgres)
# snapshots before 2026-12-18: --path /var/backup/dumps/lxc
restic restore latest --target /restore --path /var/backup/dumps/containers
zstd -dc /restore/var/backup/dumps/containers/koito-db.sql.zst \
  | podman exec -i koito-db psql -U postgres
```

Dumps use `--clean` (drop and recreate), so stop the consuming service first.

Snapshots taken before the October 2026 split used one job with path `/var/backup/dumps` and files `trigkey-postgresql.sql.zst` and `lxc-<container>.sql.zst`. Restore those with `--path /var/backup/dumps`.

### Garage

The backup holds `data/` and a consistent metadata snapshot, not the live LMDB file.

```bash
systemctl stop garage
restic restore latest --target /restore --path /var/lib/garage/data
# copy data/ into place, then:
#   rm -rf /var/lib/garage/meta/db.lmdb
#   cp -a /restore/.../meta/snapshots/<timestamp>/* /var/lib/garage/meta/db.lmdb/
systemctl start garage
```

`node_key` and `cluster_layout` are included, so the node keeps its identity.

### etd (the Board, the Logbook, trigkey's identity)

With the repository variables from above set, in a root shell:

```bash
restic restore latest --path /home/eric/.local/share/etd --target /restore
sudo -u eric XDG_RUNTIME_DIR=/run/user/1000 systemctl --user stop etd
cp -a /restore/home/eric/.local/share/etd/. /home/eric/.local/share/etd/
cp -a /restore/home/eric/.config/etd/. /home/eric/.config/etd/
sudo -u eric XDG_RUNTIME_DIR=/run/user/1000 systemctl --user start etd
```

- `secret.key` is the identity that the phone is paired with. Only one running etd may use it: never start a second machine with it while trigkey runs.
- The S3 copy is never pruned. A transcript that is deleted on trigkey stays there, encrypted.

### Traps

- **Losing `restic/password` makes every backup unreadable.** Keep a copy outside this repo. A machine that can't decrypt sops can't restore.
- **`restic ls latest --path A B`** treats `B` as a directory filter, and `--path` takes one value. Pass an explicit snapshot ID.
- **ClickHouse** (Rybbit, a few MB since its system logs were turned off on 2026-12-18) is backed up as files. Stop the container first if you need a guaranteed-consistent copy.
- **Prometheus WAL** may be partial, so a restore can lose the last scrape window.

## Off-site copy (S3)

| Item | Value |
|------|-------|
| Unit | `restic-offsite.service`, timer daily 07:00. On Sundays it also reads back 2% of the data (`check --read-data-subset=2%`). |
| Repository | `s3:s3.us-east-2.amazonaws.com/trigkey-restic-offsite-6dfab2`. Uploads are Standard-IA; the lifecycle rule `to-glacier-ir-30d` moves them to Glacier Instant Retrieval after 30 days. |
| Password | `restic/password`, the same as the gmktec repository |
| Credentials | `restic/offsite-env`, IAM user `restic-offsite` |
| AWS account | 297681904755, profile `personal` (admin; sign in with `aws login --remote --profile personal`, then `aws logout --profile personal`), made through the new (GitHub) sign-up. Paid plan since 2026-12-09. |
| Cost | About $4 per TB per month (Glacier IR), paid from the remaining sign-up credit until it expires on 2027-12-09. The budget `Monthly-5-USD` emails at $5. A full restore costs $0.03/GB to read plus $0.09/GB of transfer out after the first 100 GB a month. |

`restic copy` adds every gmktec snapshot that S3 does not have yet. The IAM user can put and get objects, but it can delete only under `locks/`, and the bucket is versioned: an overwritten or deleted object keeps its old version for 30 days. A compromised trigkey cannot erase this copy without you having 30 days to notice and restore the old versions. The repository is never pruned.

### Check it

```bash
systemctl list-timers restic-offsite
journalctl -u restic-offsite -n 50
```

A failed unit raises the same critical alert as the nightly jobs. So does a failed Sunday read-check. No success for 36 h raises "trigkey restic backup is stale" for job `offsite`.

### Restore from it

Use this only when gmktec's copy is gone.

```bash
export RESTIC_REPOSITORY=s3:s3.us-east-2.amazonaws.com/trigkey-restic-offsite-6dfab2
export RESTIC_PASSWORD_FILE=/run/secrets/restic/password
export AWS_DEFAULT_REGION=us-east-2
set -a; . /run/secrets/restic/offsite-env; set +a

restic snapshots --path /var/lib/garage/data
restic restore <snapshot-id> --target /restore
```

If trigkey is gone, decrypt `restic/password` and `restic/offsite-env` from `secrets/secrets.yaml` with the personal age key on any machine.

### Restore drill (last run 2026-12-16)

Proves the S3 copy alone is enough. Run it on gmktec, which can decrypt sops with its host key. It never touches live data.

```bash
D=/var/tmp/restore-drill; sudo mkdir -m 700 -p $D; cd ~/nixos-config
sudo nix shell nixpkgs#sops nixpkgs#ssh-to-age -c sh -c '
  export SOPS_AGE_KEY="$(ssh-to-age -private-key -i /etc/ssh/ssh_host_ed25519_key)"; umask 077
  sops -d --extract "[\"restic\"][\"offsite-env\"]" secrets/secrets.yaml > '$D'/offsite-env
  sops -d --extract "[\"restic\"][\"password\"]"    secrets/secrets.yaml > '$D'/password'
sudo -s   # then, in the root shell:
export RESTIC_REPOSITORY=s3:s3.us-east-2.amazonaws.com/trigkey-restic-offsite-6dfab2 \
  RESTIC_PASSWORD_FILE=$D/password AWS_DEFAULT_REGION=us-east-2
set -a; . $D/offsite-env; set +a
restic snapshots --latest 1                     # pick the dumps and system-state IDs
restic restore <dumps-id> --target $D/out
restic restore <state-id> --target $D/out --include /var/lib/vaultwarden
```

Verify, then `rm -rf $D` (it holds the vault and the decrypted keys):

- `zstd -t` on `postgresql.sql.zst`; its last line is `-- PostgreSQL database cluster dump complete`.
- Copy `vaultwarden/` aside, then `sqlite3 db.sqlite3 'pragma integrity_check'` returns `ok`.
- Row counts match live: `count(*) from ciphers` (Vaultwarden), `count(*) from asset` and `album` in the `immich` database.

Result on 2026-12-16, from the 01:30 and 04:30 snapshots:

| Step | Time | Result |
|------|------|--------|
| Decrypt both secrets from `secrets.yaml` | ~1 min (nix shell) | password identical to `/run/secrets/restic/password` |
| `restic snapshots` against S3 | 3 s | 12 path sets, newest from that night |
| Restore Postgres dumps (65 MB) | 6 s | zstd OK, all 8 databases, `asset` 8812 and `album` 40 = live |
| Restore Vaultwarden (1.3 MB) | 2 s | integrity `ok`, 1 user, 49 ciphers = live |

#### Automated (monthly)

`restore-drill` (`hosts/nixos/trigkey/restore-drill.nix`) repeats the drill on the 8th at 10:00, against both the gmktec repository and the S3 copy. It never writes to a live path; its temp dir under `/var/tmp` is always deleted.

- Dumps: `zstd -t` passes and the last line says the cluster dump is complete.
- Postgres: the local dump loads into a throwaway Postgres (same package, with `vchord` and `vector`), every live database exists in it, and Immich `asset` and `album` counts are within 5% of live.
- Vaultwarden: `pragma integrity_check` is `ok` and the `ciphers` count is within 5% of live.
- etd: `board.json` restores and has at least one task.
- Immich originals: 5 random files from the local repository checksum equal to the live files.

Run it now: `sudo systemctl start restore-drill` (a few minutes). Results: `journalctl -u restore-drill` (`PASS` and `FAIL` lines). Metrics: `restore_drill_success{repo}` and `restore_drill_last_success_timestamp_seconds{repo}`. A failed run fails the unit; the Grafana alert "Restore drill failing or not run" also fires if no run passed in 35 days.

Not covered by the manual drill: the Immich originals (103 GB; the automated drill samples 5) and Garage (53 GB). At S3 rates, a full restore of both costs about $10 ($0.03/GB read, plus $0.09/GB transfer past the first 100 GB) and is bounded by the home download speed.

### Traps

- **Buckets work only in us-east-2.** The AWS-managed SCP of the new (GitHub) sign-up allows buckets only in the account's home region.
- **`prune` and `forget` fail here on purpose.** The key cannot delete data. Prune with the `personal` profile if the bucket ever needs it.

## What is backed up

| Job | Time | Contents |
|-----|------|----------|
| `databases` | 01:30 | `pg_dumpall` of trigkey Postgres (`/var/backup/dumps/trigkey`) |
| `container-databases` | 01:40 | Dumps of the four Podman Postgres containers (`/var/backup/dumps/containers`; `.../lxc` before 2026-12-18). A failed container keeps its last good dump and is named in `FAILED`. |
| `immich` | 02:00 | `/mnt/immich-data/immich` (~104 GB) |
| `garage` | 03:00 | `/var/lib/garage/data` + a metadata snapshot |
| `docker-services` | 04:00 | `/srv/docker-services`: Rybbit, Dawarich, Karakeep, Koito, Endurain |
| `etd` | 04:15 | `~/.local/share/etd` (the Board, the Logbook) and `~/.config/etd` (keys, member list) |
| `system-state` | 04:30 | Home Assistant, Grafana, Hermes, Vaultwarden, both Prometheus TSDBs, `/srv` service dirs |
| `gmktec-state` (on gmktec) | 05:45 | Papra documents, Jellyfin users and watch state, Sonarr, Radarr, Prowlarr, Chaptarr, Seerr, seerr-recs. SQLite databases are stored as consistent copies under `/var/backup/sqlite/<original path>.backup`. Host `gmktec`, same repository. |

- One repository: `/mnt/backup/restic/trigkey`, encrypted. Port 8000 admits trigkey only; gmktec-state connects over loopback with the same credentials.
- Retention: `--keep-daily 7 --keep-weekly 4 --keep-monthly 6`, grouped by host and paths.
- Only `system-state` prunes, so pruning runs once a night. It also runs `restic check --read-data-subset=2%`, covering the whole repo in about 50 days.
- Config: `hosts/nixos/trigkey/backup.nix`, `hosts/nixos/gmktec/backup.nix`, `hosts/nixos/gmktec/backup-server.nix`.

Not backed up, on purpose:

| Path | Why |
|------|-----|
| `/var/lib/private/ollama` | 13 GB of re-downloadable model weights |
| `/var/lib/containers` | Podman image cache, rebuilt from pinned tags |
| `/var/lib/incus` | The stopped docker-services LXC; its data lives in `/srv/docker-services` |
| `/srv/jellyfin`, `/var/lib/radio*/…` | rclone views of Garage, already in the `garage` job (skipped by `--one-file-system`) |

On gmktec, only `gmktec-state` is backed up. Media in `/data` and model caches are re-downloadable. See [gmktec](../fleet/gmktec.md#storage-rules).

To restore a gmktec database, stop the service, restore `/var/backup/sqlite/<path>.backup` from a `--host gmktec` snapshot, and copy it over `<path>`. Delete the old `-wal` and `-shm` files first.

## Decisions

- **No Garage cluster.** At `replication_factor = 2` every write fails while gmktec is down, and changing it on a live cluster is unsupported. Replication also copies deletes. Revisit at three nodes.
- **Append-only is off.** It would protect against a compromised trigkey but blocks `forget --prune`. Turning it on is one line in `backup-server.nix`, plus manual pruning on gmktec.
- **Off-site is a daily `restic copy`, not a second backup.** It sends exactly the gmktec snapshots, database dumps and Garage metadata snapshots included, and trigkey reads its disks only once a night.
