{ config, pkgs, ... }:

# ── Dreeve (formerly Statistics for Strava) ──────────────────────────────────
# Athletic activity analytics. Runs in `files` import mode: activity files are
# dropped into /srv/strava/watch and picked up by the daemon, which imports and
# rebuilds the static frontend every few minutes.
#
# Endurain (optional/endurain.nix) is the source of truth for new activities — it
# pulls them from Garmin Connect and keeps the original .fit files, which the
# dreeve-sync timer below copies into the watch folder. Strava is no longer
# used: its API went subscription-only on 2026-06-01.
#
# Port: 7080 (localhost only)
# Data: /srv/strava/{build,database,files,watch}
# The database file is still strava.db — v5 reads the v4 name as-is.
#
# Backed up: /srv/strava is in restic (`system-state` in trigkey/backup.nix).
# That matters: strava.db holds the only copy of the pre-2026-06-29 history
# (930 activities back to 2020-02-29); Strava's API is subscription-only now,
# so it cannot be re-imported.

let
  image = "docker.io/robiningelbrecht/dreeve:v5.3.2";

  # Shared by the app and daemon containers — upstream requires both to mount
  # exactly the same volumes.
  sharedVolumes = [
    # No config volume: v5 keeps all settings in the database (migrated out of
    # config.yaml on 2026-07-20) and edits them in the admin panel. The old
    # /srv/strava/config is left on disk, ignored, and is in the pre-v5 backup.
    "/srv/strava/build:/var/www/build"
    "/srv/strava/database:/var/www/storage/database"
    "/srv/strava/files:/var/www/storage/files"
    "/srv/strava/watch:/var/www/watch"
    # The LiveOpenMeteo patch mount was dropped at v5.3.2: upstream now catches
    # CorruptedData|ConnectException|RequestException there, so open-meteo 5xx
    # responses no longer abort the import. The stale patch file stays in
    # /srv/strava/patches but is not mounted.
  ];

  sharedEnvironment = {
    IMPORT_MODE = "files";
    APP_URL = "http://localhost:7080";
    TZ = "America/New_York";
  };

  dreeve-update = pkgs.writeShellScript "dreeve-update" ''
    set -euo pipefail
    OLD=$(podman image inspect ${image} --format '{{.Id}}' 2>/dev/null || true)
    podman pull ${image}
    NEW=$(podman image inspect ${image} --format '{{.Id}}')
    if [ "$OLD" != "$NEW" ]; then
      systemctl restart podman-dreeve.service podman-dreeve-daemon.service
    fi
  '';

  # Copy new .fit files from Endurain into dreeve's watch folder, each one time.
  # Dreeve empties the folder after every import, so the folder cannot show what
  # was already sent: without $STATE every run sent all files again, and dreeve
  # parsed them all (68 s for 165 files, every 15 min).
  #
  # $STATE is in /srv/strava so that a restore brings it back with strava.db.
  # Delete it to send everything again, e.g. after a dreeve update that supports
  # more FIT sports. Dreeve skips the activities it already has.
  dreeve-sync = pkgs.writeShellScript "dreeve-sync" ''
    set -euo pipefail
    SRC=/srv/docker-services/endurain/data/activity_files/processed
    DST=/srv/strava/watch
    STATE=/srv/strava/endurain-synced
    TMP=/srv/strava/.dreeve-sync.tmp
    if [ ! -d "$SRC" ]; then
      echo "endurain activity_files not present at $SRC — nothing to sync"
      exit 0
    fi
    # Prefix with endurain- so the names can't collide with anything else
    # dropped into the watch folder by hand.
    count=0
    touch "$STATE"
    for f in "$SRC"/*.fit; do
      [ -e "$f" ] || continue
      # Name, size and mtime: a file that changes is sent again.
      key=$(stat -c '%n %s %Y' "$f")
      if ! grep -qxF -- "$key" "$STATE"; then
        # Rename into place, so dreeve never imports a half-written file.
        cp "$f" "$TMP"
        mv "$TMP" "$DST/endurain-$(basename "$f")"
        echo "$key" >> "$STATE"
        count=$((count + 1))
      fi
    done
    echo "synced $count new activity file(s) into $DST"

    # Time Endurain last pulled an activity from Garmin, for the "Garmin sync
    # is stale" alert in monitoring/alerts.nix. Endurain does not fail when its
    # Garmin token is lost — it logs "not linked" and skips — so this caught nothing
    # for five days in 2026-12 before the alert existed.
    newest=$(find "$SRC" -maxdepth 1 -name '*.fit' -printf '%T@\n' | sort -n | tail -1)
    if [ -n "$newest" ]; then
      f=/var/lib/node-exporter-textfile/endurain.prom
      echo "endurain_newest_activity_file_timestamp_seconds ''${newest%.*}" > "$f.tmp"
      mv "$f.tmp" "$f"
    fi
  '';
in
{
  sops.secrets."strava/env" = { };

  # ── App ────────────────────────────────────────────────────────────────────
  virtualisation.oci-containers.containers.dreeve = {
    inherit image;
    ports = [ "127.0.0.1:7080:8080" ];
    volumes = sharedVolumes;
    environmentFiles = [ config.sops.secrets."strava/env".path ];
    environment = sharedEnvironment;
  };

  # ── Daemon (required in v5; runs the recurring import/build) ───────────────
  virtualisation.oci-containers.containers.dreeve-daemon = {
    inherit image;
    volumes = sharedVolumes;
    environmentFiles = [ config.sops.secrets."strava/env".path ];
    environment = sharedEnvironment;
    cmd = [
      "bin/console"
      "app:daemon:run"
    ];
  };

  # ── Daily image update ─────────────────────────────────────────────────────
  systemd.services.dreeve-update = {
    description = "Pull latest dreeve image and restart if updated";
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    path = [ config.virtualisation.podman.package ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = dreeve-update;
    };
  };

  systemd.timers.dreeve-update = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "daily";
      Persistent = true;
      RandomizedDelaySec = "1h";
    };
  };

  # ── Endurain → watch folder sync ───────────────────────────────────────────
  systemd.services.dreeve-sync = {
    description = "Copy new Endurain activity files into dreeve's watch folder";
    serviceConfig = {
      Type = "oneshot";
      ExecStart = dreeve-sync;
    };
  };

  systemd.timers.dreeve-sync = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "*:0/15";
      Persistent = true;
      RandomizedDelaySec = "2m";
    };
  };

  systemd.tmpfiles.rules = [
    "d /srv/strava 0755 root root -"
    "d /srv/strava/build 0755 root root -"
    "d /srv/strava/database 0755 root root -"
    "d /srv/strava/files 0755 root root -"
    "d /srv/strava/watch 0755 root root -"
    "d /srv/strava/patches 0755 root root -"
  ];
}
