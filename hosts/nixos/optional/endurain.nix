{ config, pkgs, ... }:

# ── Endurain ─────────────────────────────────────────────────────────────────
# Self-hosted fitness tracking app with a native Garmin Connect integration
# (polls for new activities hourly, body composition every 4h).
# Upstream: https://codeberg.org/endurain-project/endurain
#
# Podman on trigkey (moved out of the docker-services LXC on 2026-12-18).
# Port: 127.0.0.1:8080. Public: endurain.ericsharma.xyz (Pangolin, Endurain's
# own login; pangolin/blueprints/endurain.yaml).
# Data: /srv/docker-services/endurain/{postgres,redis,data,logs}, where the
# LXC kept it. dreeve reads data/activity_files from there (optional/dreeve.nix).
# Backed up: the folder by the `docker-services` restic job, Postgres by a
# dump in `container-databases` (trigkey/backup.nix).
#
# Endurain is the source of truth for new activities, which dreeve consumes
# as .fit files. Its Postgres holds activity data that exists nowhere else.
#
# Garmin credentials are sent frontend→backend in plaintext, so this must be
# reached over HTTPS (Pangolin) before linking an account — never over :8080.

let
  image = "codeberg.org/endurain-project/endurain:v0.18.3";
  podman = "${config.virtualisation.podman.package}/bin/podman";
  dataDir = "/srv/docker-services/endurain";
  # Fixed so TRUSTED_PROXIES below can name the gateway: a request published
  # on 127.0.0.1:8080 reaches the app from the network's gateway address.
  subnet = "10.89.10.0/24";
  gateway = "10.89.10.1";
in
{
  virtualisation.oci-containers.containers = {

    endurain-postgres = {
      image = "docker.io/library/postgres:18";
      volumes = [ "${dataDir}/postgres:/var/lib/postgresql/data" ];
      environment = {
        POSTGRES_DB = "endurain";
        POSTGRES_USER = "endurain";
        PGDATA = "/var/lib/postgresql/data/pgdata";
      };
      environmentFiles = [ config.sops.secrets."docker-services/endurain/env".path ];
      extraOptions = [ "--network=endurain" ];
    };

    endurain-redis = {
      image = "docker.io/library/redis:8-alpine";
      cmd = [
        "redis-server"
        "--appendonly"
        "yes"
      ];
      volumes = [ "${dataDir}/redis:/data" ];
      extraOptions = [ "--network=endurain" ];
    };

    endurain = {
      inherit image;
      ports = [ "127.0.0.1:8080:8080" ];
      volumes = [
        "${dataDir}/data:/app/backend/data"
        "${dataDir}/logs:/app/backend/logs"
      ];
      environment = {
        TZ = "America/New_York";
        ENDURAIN_HOST = "https://endurain.ericsharma.xyz";
        BEHIND_PROXY = "true";
        # Defaults to [] in production, which breaks client-IP detection (and
        # therefore rate limiting / auth security) behind a proxy. Newt on
        # trigkey reaches 127.0.0.1:8080, which arrives from the gateway.
        TRUSTED_PROXIES = gateway;
        # Upstream defaults assume compose service names; these containers are
        # prefixed to stay unique on the host.
        DB_HOST = "endurain-postgres";
        DB_USER = "endurain";
        DB_DATABASE = "endurain";
        RATE_LIMIT_STORAGE_URI = "redis://endurain-redis:6379/0";
        AUTH_SECURITY_STORAGE_URI = "redis://endurain-redis:6379/0";
      };
      environmentFiles = [ config.sops.secrets."docker-services/endurain/env".path ];
      dependsOn = [
        "endurain-postgres"
        "endurain-redis"
      ];
      extraOptions = [ "--network=endurain" ];
    };

  };

  systemd.services.podman-endurain-postgres.preStart = ''
    ${podman} network exists endurain || ${podman} network create --subnet ${subnet} endurain
  '';
  systemd.services.podman-endurain-redis = {
    after = [ "podman-endurain-postgres.service" ];
    requires = [ "podman-endurain-postgres.service" ];
  };

  # Wait for Postgres and Redis before starting the app. Bounded:
  # oci-containers sets TimeoutStartSec=0, so an endless wait never fails.
  systemd.services.podman-endurain.preStart = ''
    timeout 300 ${pkgs.runtimeShell} -c "until ${podman} exec endurain-postgres pg_isready -q -U endurain; do sleep 2; done"
    timeout 300 ${pkgs.runtimeShell} -c "until ${podman} exec endurain-redis redis-cli ping | grep -q PONG; do sleep 2; done"
  '';

  # Podman will not create a missing bind-mount source (Docker did), so each
  # data dir is declared. Postgres/Redis images fix their own ownership.
  systemd.tmpfiles.rules = [
    "d ${dataDir} 0755 root root -"
    "d ${dataDir}/postgres 0755 root root -"
    "d ${dataDir}/redis 0755 999 1000 -"
    # The app runs as uid 1000; it writes activity files, images and logs.
    "d ${dataDir}/data 0755 1000 1000 -"
    "d ${dataDir}/logs 0755 1000 1000 -"
  ];

  # The key keeps its docker-services/ prefix: one sops file serves every host.
  sops.secrets."docker-services/endurain/env" = { };
}
