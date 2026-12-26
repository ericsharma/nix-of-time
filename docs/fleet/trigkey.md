# trigkey

The anchor of the fleet. Most services and all three runtime tiers run here.

```bash
deploy                                       # deploy
sudo nixos-rebuild test --flake .#trigkey    # try it without changing the boot default
```

| | |
|---|---|
| Address | `192.168.0.202` |
| Hardware | Trigkey mini PC, AMD x86_64, 32 GB RAM, ~15 W idle |
| Storage | 512 GB NVMe, plus an external drive for Immich |
| Config | `hosts/nixos/trigkey/` |

## Rules

- **`git add` new `.nix` files before `deploy`.** The flake skips untracked modules without any error.
- **trigkey lists its `hosts/nixos/optional/` imports by hand** in `hosts/nixos/trigkey/default.nix`. A new module does nothing until you add it there.
- **Editing `optional/` can change gmktec too.** If gmktec imports the module, deploy both.
- **Machine-agnostic services go in `optional/`**, even if only trigkey runs them. Hardware- or storage-bound ones (Immich, Garage, backup) go in `hosts/nixos/trigkey/`.
- **Sudo is passwordless** for `eric`. Run `systemctl` and `journalctl` directly.

## Tiers on this host

1. **Native:** Immich, Vaultwarden, Garage, Home Assistant, Prometheus, Grafana, Jellyfin, Icecast, EternaTV.
2. **Podman:** Kavita, Memos, Multi-Scrobbler, PiroueSync, Dreeve.
3. **Podman stacks:** app + database on one Podman network (Koito, Karakeep, Dawarich, Rybbit, Endurain).

To choose a tier: [Architecture](../architecture.md#when-to-use-which).

## Storage

| Path | Holds |
|------|-------|
| `/mnt/immich-data/immich` | Immich library, on the external drive |
| `/var/lib/garage/{data,meta}` | Every Garage bucket |
| `/srv/docker-services/` | Data of the Podman stacks that ran in the retired LXC (Koito, Karakeep, Dawarich, Rybbit, Endurain); the name stayed |
| `/srv/<service>/` | Podman service data |
| `/srv/jellyfin/media` | FUSE view of the `guitar` bucket, not real storage |
| `/srv/obsidian/` | Obsidian vaults, no longer synced (Syncthing removed 2026-12-16). Kept as an archive |
| `~/site-mirrors/` | Offline `wget` copies of websites. Not in a backup job |

## Backup

Nightly restic jobs push to gmktec between 01:30 and 04:30. The last job prunes the whole repository. See [Backup and restore](../services/backup.md).

The USB optical drive for `/dvd-rip` is at `/dev/sr0`. See [the guitar library](../media/guitar-library.md).

## PostgreSQL after a glibc change

One PostgreSQL serves Immich, Pangolin, PiroueSync, EternaTV and `eric_portfolio`. A nixpkgs update that changes glibc changes how text sorts. Postgres then prints `collation version mismatch` on every connection, and text indexes can give wrong results until they are rebuilt. Done last on 2026-12-16 (glibc 2.40 → 2.44). To fix:

1. Dump every database: `sudo -u postgres pg_dump -Fc <db> > <file>`.
2. In each database, rebuild the indexes that use the default collation (tables stay usable):
   ```sh
   echo "select format('REINDEX INDEX CONCURRENTLY %I.%I', n.nspname, c.relname) from pg_index i join pg_class c on c.oid=i.indexrelid join pg_namespace n on n.oid=c.relnamespace where 100::oid = any(i.indcollation::oid[]) and n.nspname not in ('pg_catalog','information_schema','pg_toast') \gexec" | sudo -u postgres psql -d <db>
   ```
3. Check: `select count(*) from pg_index where not indisvalid` gives `0` in each database.
4. Record the new version: `ALTER DATABASE "<db>" REFRESH COLLATION VERSION;` for each database, `template1` included. `template0` gives "invalid collation version change"; it has no version to change.

The Podman Postgres containers use their image's glibc, not trigkey's. On 2026-12-16 none had a mismatch; a new image can cause one there.

## tmux workspace

trigkey keeps one tmux session, `main`, with a shell window and a claude window for each host. You attach to it from the laptop or from E.T. on the iPhone.

| Window | Runs |
|--------|------|
| `trigkey`, `trigkey-claude` | a shell, `claude` |
| `gmktec`, `gmktec-claude` | `ssh gmktec`, then `claude` |
| `mac-mini`, `mac-mini-claude` | `ssh mac-mini`, then `claude` |

- **`ws`** makes the session, or attaches to it if it exists. It is safe to run again. Module: `home/trigkey/workspace.nix`.
- **To add a host**, add one entry to `remotes` in that module. It also becomes a `~/.ssh/config` alias.
- **`~/.ssh/config` is made by home-manager.** It is read-only. Change `remotes`, not the file.
- **Sessions come back after a reboot.** The workspace is manymux sessions on every machine (`ws`). A checkpoint every 15 minutes, restored when trigkey starts; Claude sessions come back with `claude --continue`. Module: `home/trigkey/manymux-checkpoint.nix`. (The tmux workspace and tmux-persist.nix were removed 2026-10-22.)
- **Only the newest Rust build of each repo stays, up to 20 GB.** Every hour, the `target/` folders of older checkouts of the same repo are emptied (`release/` stays). The next build makes them again. `cargo-target-cap -n` shows what it would remove. Module: `home/optional/cargo-target-cap.nix`; gmktec (10 GB) and m1-mini (20 GB) do the same.
