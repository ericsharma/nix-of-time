{
  config,
  lib,
  pkgs,
  ...
}:

let
  # gmktec's own state. Re-downloadable media (/data) and model caches are not
  # here; see docs/services/backup.md.
  paths = [
    "/srv/papra/app-data" # documents + SQLite; no other copy exists
    "/srv/chaptarr/config"
    "/var/lib/jellyfin" # users, watch state
    "/var/lib/sonarr"
    "/var/lib/radarr"
    "/var/lib/private/prowlarr"
    "/var/lib/private/jellyseerr"
    "/var/lib/seerr-recs"
  ];

  # A copied live SQLite file (with its WAL) is not guaranteed to open. The
  # prepare step writes a consistent copy of each database here with SQLite's
  # online backup API, as <original path>.backup; the live files are excluded.
  stageDir = "/var/backup/sqlite";
  sqlite = "${pkgs.sqlite}/bin/sqlite3";
in
{
  # The same repository and password as trigkey. gmktec reaches its own REST
  # server over loopback, so the firewall rule for :8000 does not apply.
  # Snapshots carry host `gmktec`. trigkey's nightly `forget --prune` applies
  # the shared retention to them, and restic-offsite copies them to S3.
  sops.secrets."restic/repository" = { };
  sops.secrets."restic/password" = { };

  services.restic.backups.gmktec-state = {
    repositoryFile = config.sops.secrets."restic/repository".path;
    passwordFile = config.sops.secrets."restic/password".path;
    paths = paths ++ [ stageDir ];
    exclude = [
      "*.db"
      "*.db-wal"
      "*.db-shm"
      "*.db-journal"
      "*.sqlite"
      "*.sqlite-wal"
      "*.sqlite-shm"
      "*.sqlite3"
      "*.sqlite3-wal"
      "*.sqlite3-shm"
      # Re-created by the apps: thumbnails, fetched artwork, logs.
      "/var/lib/jellyfin/data/trickplay"
      "/var/lib/jellyfin/metadata"
      "/var/lib/jellyfin/log"
      "MediaCover"
      "logs"
    ];
    # 05:45: after trigkey's 04:30 prune, before restic-offsite at 07:00. The
    # retry covers a prune that runs late and still holds the exclusive lock.
    extraBackupArgs = [
      "--one-file-system"
      "--retry-lock=1h"
    ];
    timerConfig = {
      OnCalendar = "05:45";
      Persistent = true;
    };
    backupPrepareCommand = ''
      set -euo pipefail
      umask 077
      rm -rf ${stageDir}
      mkdir -p ${stageDir}
      find ${lib.escapeShellArgs paths} -type f \
        \( -name '*.db' -o -name '*.sqlite' -o -name '*.sqlite3' \) \
        -not -name 'logs.db' -not -path '*/SQLiteBackups/*' -print0 |
        while IFS= read -r -d "" db; do
          out="${stageDir}$db.backup"
          mkdir -p "$(dirname "$out")"
          ${sqlite} -cmd ".timeout 30000" "$db" ".backup '$out'"
          if [ "$(${sqlite} "$out" 'PRAGMA quick_check;')" != ok ]; then
            echo "copy of $db failed quick_check" >&2
            exit 1
          fi
        done
    '';
  };

  # Records the last success for the "restic backup is stale" alert
  # (optional/monitoring/alerts.nix). ExecStartPost runs only after a good
  # backup.
  systemd.services.restic-backups-gmktec-state.serviceConfig.ExecStartPost =
    pkgs.writeShellScript "restic-gmktec-state-stamp" ''
      f=/var/lib/node-exporter-textfile/restic_gmktec_state.prom
      echo "restic_last_success_timestamp_seconds{job=\"gmktec-state\"} $(date +%s)" > "$f.tmp"
      mv "$f.tmp" "$f"
    '';
}
