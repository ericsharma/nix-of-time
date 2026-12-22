{
  config,
  lib,
  pkgs,
  ...
}:

let
  # Single repository on gmktec's T7, served by restic-rest-server.
  # `restic forget` groups snapshots by host+paths, so one repo holds every job
  # and each job's snapshots are pruned against their own group.
  repositoryFile = config.sops.secrets."restic/repository".path;
  passwordFile = config.sops.secrets."restic/password".path;

  dumpDir = "/var/backup/dumps";
  # One directory per job, so neither job's prepare step can delete the
  # other's dumps.
  trigkeyDumpDir = "${dumpDir}/trigkey";
  # Snapshots before 2026-12-18 hold these dumps under ${dumpDir}/lxc, from
  # when the containers ran in the docker-services LXC.
  containerDumpDir = "${dumpDir}/containers";

  # Postgres containers on Podman. POSTGRES_USER is read from each
  # container's own environment, so credentials stay out of the store.
  podmanPostgres = [
    "koito-db"
    "endurain-postgres"
    "dawarich-db"
    "rybbit-postgres"
  ];

  podman = "${config.virtualisation.podman.package}/bin/podman";
  zstd = "${pkgs.zstd}/bin/zstd";

  common = {
    inherit repositoryFile passwordFile;
    initialize = true;
    # --one-file-system keeps the rclone FUSE mounts (Jellyfin media, radio
    # music, radio-video captures) out of the snapshot. Those are views of
    # Garage buckets and are already covered by the `garage` job.
    extraBackupArgs = [
      "--one-file-system"
      "--exclude-caches"
    ];
  };

  retention = [
    "--group-by host,paths"
    "--keep-daily 7"
    "--keep-weekly 4"
    "--keep-monthly 6"
  ];

  # Off-site copy of the gmktec repository: an S3 bucket in us-east-2. restic
  # uploads in Standard-IA; a bucket lifecycle rule moves objects to Glacier
  # Instant Retrieval after 30 days (IA's minimum). The AWS account was made
  # through the new (GitHub) sign-up, so an AWS-managed SCP allows buckets
  # only in its home region (us-east-2).
  offsiteRepository = "s3:s3.us-east-2.amazonaws.com/trigkey-restic-offsite-6dfab2";
in
{
  # ── Secrets ──────────────────────────────────────────────────────────────────
  # restic/repository — rest:http://trigkey:<pass>@192.168.0.51:8000/trigkey
  #   The HTTP password is part of the URL, so the whole URL is a secret.
  # restic/password   — the repository encryption password. Losing this makes
  #   every backup permanently unreadable. Its off-machine copy is sops: any
  #   surviving age key that can decrypt secrets.yaml (the personal key)
  #   recovers it. Do not count the password manager as that copy. The
  #   manager is Vaultwarden on this host, and its vault is restored from
  #   this repository.
  # restic/offsite-env — AWS_ACCESS_KEY_ID and AWS_SECRET_ACCESS_KEY of the IAM
  #   user `restic-offsite`. Its policy allows put and get, but delete only
  #   under locks/, so this host cannot erase the off-site copy.
  sops.secrets."restic/repository" = { };
  sops.secrets."restic/password" = { };
  sops.secrets."restic/offsite-env" = { };

  systemd.tmpfiles.rules = [
    "d /var/backup   0700 root root -"
    "d ${dumpDir}    0700 root root -"
    "d ${trigkeyDumpDir} 0700 root root -"
    "d ${containerDumpDir} 0700 root root -"
  ];

  # restic needs to reach gmktec; make failures visible in the journal.
  environment.systemPackages = [ pkgs.restic ];

  services.restic.backups = {

    # ── 1. Databases (01:30 trigkey, 01:40 LXC) ────────────────────────────────
    # Logical dumps, not file copies. A copied live Postgres data directory is
    # not guaranteed to restore; a dump is.
    #
    # Two jobs, not one. When they shared one `set -e` script, a single stopped
    # LXC container ended the script before the backup ran, so trigkey's own
    # dump (Immich, Pangolin) was not stored that night either.
    #
    # Each dump goes to a .tmp file and replaces the previous dump only when
    # it succeeds. A failed dump leaves the last good one in place.
    databases = common // {
      paths = [ trigkeyDumpDir ];
      timerConfig = {
        OnCalendar = "01:30";
        Persistent = true;
      };
      # trigkey's own Postgres: immich, pangolin, eternatv, pirousync,
      # eric_portfolio, options-ledger. --clean makes the dump self-contained
      # on restore. Any failure fails the unit before restic runs.
      backupPrepareCommand = ''
        set -euo pipefail
        umask 077
        out=${trigkeyDumpDir}/postgresql.sql.zst
        ${pkgs.util-linux}/bin/runuser -u postgres -- \
          ${config.services.postgresql.package}/bin/pg_dumpall --clean \
          | ${zstd} -q -T0 -6 -o "$out.tmp" -f
        mv -f "$out.tmp" "$out"
      '';
    };

    # Postgres containers on Podman. One container that fails is recorded in
    # FAILED and skipped; the others are still dumped and backed up. The
    # cleanup step then exits non-zero, which marks the unit failed (an
    # ExecStopPost failure does that), so the restic alert in
    # optional/monitoring/alerts.nix fires.
    container-databases = common // {
      paths = [ containerDumpDir ];
      timerConfig = {
        OnCalendar = "01:40";
        Persistent = true;
      };
      backupPrepareCommand = ''
        set -uo pipefail
        umask 077
        rm -f ${containerDumpDir}/FAILED
        for c in ${lib.escapeShellArgs podmanPostgres}; do
          out=${containerDumpDir}/$c.sql.zst
          if ${podman} exec "$c" sh -c 'pg_dumpall -U "$POSTGRES_USER"' \
               | ${zstd} -q -T0 -6 -o "$out.tmp" -f; then
            mv -f "$out.tmp" "$out"
          else
            rm -f "$out.tmp"
            echo "dump of $c failed; keeping the previous $out" >&2
            echo "$c" >> ${containerDumpDir}/FAILED
          fi
        done
      '';
      backupCleanupCommand = ''
        if [ -s ${containerDumpDir}/FAILED ]; then
          echo "container dumps failed: $(tr '\n' ' ' < ${containerDumpDir}/FAILED)" >&2
          exit 1
        fi
      '';
    };

    # ── 2. Immich media (02:00) ────────────────────────────────────────────────
    # 104 GB on the external 1.8 TB disk. The immich database is covered by the
    # `databases` job above — both are needed for a working restore.
    immich = common // {
      paths = [ "/mnt/immich-data/immich" ];
      timerConfig = {
        OnCalendar = "02:00";
        Persistent = true;
      };
    };

    # ── 3. Garage object storage (03:00) ───────────────────────────────────────
    # data/ holds immutable content-addressed blocks and is safe to copy live.
    # The live LMDB metadata is not, so it is excluded and replaced by a
    # consistent snapshot taken in the prepare step.
    garage = common // {
      paths = [
        "/var/lib/garage/data"
        "/var/lib/garage/meta"
      ];
      exclude = [ "/var/lib/garage/meta/db.lmdb" ];
      timerConfig = {
        OnCalendar = "03:00";
        Persistent = true;
      };
      backupPrepareCommand = ''
        set -euo pipefail
        # Drop previous snapshots so the backup carries exactly one, then take
        # a fresh consistent copy of the metadata database.
        ${pkgs.findutils}/bin/find /var/lib/garage/meta/snapshots \
          -mindepth 1 -maxdepth 1 -type d -exec rm -rf {} +
        ${config.services.garage.package}/bin/garage meta snapshot

        # Fail loudly rather than ship a data-only backup. Without the metadata
        # snapshot the blocks in data/ cannot be restored to a working node,
        # and a silent `garage meta snapshot` failure would be invisible until
        # the day it mattered.
        snap=$(${pkgs.findutils}/bin/find /var/lib/garage/meta/snapshots \
                 -mindepth 2 -maxdepth 2 -name db.lmdb -type f -size +0 2>/dev/null | head -1)
        if [ -z "$snap" ]; then
          echo "garage meta snapshot produced no metadata file; refusing to" >&2
          echo "take a data-only backup that could not be restored" >&2
          exit 1
        fi
      '';
    };

    # ── 4. docker-services data (04:00) ────────────────────────────────────────
    # Data of the Podman stacks that used to run in the docker-services LXC
    # (the folder kept its name): rybbit, dawarich, karakeep, koito, endurain.
    # Their Postgres dumps ride in the `container-databases` job.
    # ClickHouse (rybbit analytics) is file-level only — see docs/services/backup.md.
    docker-services = common // {
      paths = [ "/srv/docker-services" ];
      timerConfig = {
        OnCalendar = "04:00";
        Persistent = true;
      };
    };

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

    # ── 5. System and service state (04:30) ────────────────────────────────────
    # Runs last and carries the retention pass for the whole repository, so
    # `forget --prune` walks the ~250 GB repo once per night rather than five
    # times. runCheck verifies a rolling 2% of the data each night.
    system-state = common // {
      paths = [
        "/var/lib/hass"
        "/var/lib/grafana"
        "/var/lib/hermes"
        # The password vault: SQLite DB, attachments, and rsa_key.pem (the JWT
        # signing key). Clients cache the vault offline, but nothing else holds
        # a second copy.
        "/var/lib/vaultwarden"
        "/var/lib/prometheus2"
        # The 100y air quality store. Small (about 20 MB a year) and the only
        # copy of a record that is meant to outlive the machine, unlike
        # prometheus2, which ages out after 90 days anyway.
        "/var/lib/prometheus-airgradient"
        "/var/lib/private/newt"
        "/srv/kavita"
        "/srv/memos"
        # Obsidian vaults and old transcripts. Nothing syncs or writes them since
        # Syncthing and WhisperX went (2026-12-16); this keeps the archive copy.
        "/srv/obsidian"
        "/srv/strava"
        "/srv/multi-scrobbler"
        "/srv/transcription"
        # nam-shub's SQLite index. It lives in the checkout because the import
        # commands write it; see optional/nam-shub.nix.
        "/home/eric/nam-shub/data"
      ];
      timerConfig = {
        OnCalendar = "04:30";
        Persistent = true;
      };
      pruneOpts = retention;
      runCheck = true;
      checkOpts = [ "--read-data-subset=2%" ];
    };
  };

  # The Immich disk is mounted `nofail`. Without it, --one-file-system snapshots
  # the empty mountpoint, and those empty snapshots take the immich group's
  # retention slots from the real library. With the mount required, a missing
  # disk stops the job instead; the "Immich disk not mounted" alert in
  # optional/monitoring/alerts.nix reports it.
  #
  # Every job also records its last-success time, for the "restic backup is
  # stale" alert there. ExecStartPost runs only when the backup succeeded.
  systemd.services = lib.mkMerge [
    { restic-backups-immich.unitConfig.RequiresMountsFor = "/mnt/immich-data"; }
    (lib.mapAttrs' (
      job: _:
      lib.nameValuePair "restic-backups-${job}" {
        serviceConfig.ExecStartPost = pkgs.writeShellScript "restic-${job}-stamp" ''
          f=/var/lib/node-exporter-textfile/restic_${lib.replaceStrings [ "-" ] [ "_" ] job}.prom
          echo "restic_last_success_timestamp_seconds{job=\"${job}\"} $(date +%s)" > "$f.tmp"
          mv "$f.tmp" "$f"
        '';
      }
    ) config.services.restic.backups)
    # ── Off-site copy (daily 07:00) ─────────────────────────────────────────────
    # `restic copy` adds every snapshot from gmktec that S3 does not have yet.
    # Same password as the gmktec repository, so restic/password restores both.
    # --copy-chunker-params keeps deduplication between the two repositories.
    #
    # Never prune this repository. The IAM key cannot delete anything outside
    # locks/, and the bucket is versioned (old versions expire after 30 days),
    # so a compromised trigkey that overwrites packs leaves 30 days to recover.
    # The repository only grows, by each day's new blobs (about $4 per TB
    # per month).
    #
    # 07:00: the 04:30 system-state job (prune + check) has finished, so the
    # read lock on gmktec does not block the prune. A daily copy takes minutes.
    #
    # On Sundays, read back 2% of the data packs, so the whole off-site copy is
    # verified in about 50 weeks (about $0.15 of Glacier IR retrieval per run).
    {
      restic-offsite = {
        description = "restic copy from gmktec to S3";
        # A deploy must not kill a copy in progress; the first one runs ~14 h.
        restartIfChanged = false;
        wants = [ "network-online.target" ];
        after = [ "network-online.target" ];
        path = [ pkgs.restic ];
        environment = {
          RESTIC_REPOSITORY = offsiteRepository;
          RESTIC_PASSWORD_FILE = passwordFile;
          RESTIC_FROM_REPOSITORY_FILE = repositoryFile;
          RESTIC_FROM_PASSWORD_FILE = passwordFile;
          RESTIC_CACHE_DIR = "%C/restic-offsite";
          AWS_DEFAULT_REGION = "us-east-2";
        };
        serviceConfig = {
          Type = "oneshot";
          EnvironmentFile = config.sops.secrets."restic/offsite-env".path;
          CacheDirectory = "restic-offsite";
          CacheDirectoryMode = "0700";
          Nice = 10;
          IOSchedulingClass = "idle";
          ExecStartPost = pkgs.writeShellScript "restic-offsite-stamp" ''
            f=/var/lib/node-exporter-textfile/restic_offsite.prom
            echo "restic_last_success_timestamp_seconds{job=\"offsite\"} $(date +%s)" > "$f.tmp"
            mv "$f.tmp" "$f"
          '';
        };
        script = ''
          opts="-o s3.storage-class=STANDARD_IA"
          restic $opts cat config >/dev/null 2>&1 \
            || restic $opts init --copy-chunker-params
          restic $opts copy
          if [ "$(date +%u)" = 7 ]; then
            restic $opts check --read-data-subset=2%
          fi
        '';
      };
    }
  ];

  systemd.timers.restic-offsite = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "07:00";
      Persistent = true;
    };
  };

  # ── Deliberately not backed up ───────────────────────────────────────────────
  #   /var/lib/private/ollama  13 GB of re-downloadable model weights
  #   /var/lib/containers      Podman image cache, rebuilt from pinned tags
  #   /var/lib/incus           the stopped docker-services LXC; its data was in /srv/docker-services
  #   /srv/jellyfin            rclone view of the Garage `guitar` bucket
  #   /srv/komodo              leftovers of a removed service; in snapshots until 2027-05
}
