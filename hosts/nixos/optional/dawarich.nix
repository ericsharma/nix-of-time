{ config, pkgs, ... }:

# ── Dawarich (location history: Rails + PostGIS + Redis + Sidekiq) ───────────
# Podman on trigkey (moved out of the docker-services LXC on 2026-12-18).
# App: 127.0.0.1:3031. Public: d.ericsharma.xyz (Pangolin, Dawarich's own
# login: its phone app cannot pass SSO; pangolin/blueprints/d.yaml).
# LAN: http://trigkey:3030 through nginx below, so the firewall's LAN-only
# rule applies (a Podman-published port would skip nixos-fw).
# Data: /srv/docker-services/dawarich/*, where the LXC kept it. Backed up by
# the `docker-services` restic job, Postgres by a dump in `container-databases`.

let
  podman = "${config.virtualisation.podman.package}/bin/podman";
  dataDir = "/srv/docker-services/dawarich";
  port = 3031;
  sharedEnv = {
    RAILS_ENV = "development";
    REDIS_URL = "redis://dawarich-redis:6379";
    DATABASE_HOST = "dawarich-db";
    DATABASE_NAME = "dawarich_development";
    DATABASE_USERNAME = "postgres";
    APPLICATION_HOSTS = "localhost,d.ericsharma.xyz";
    APPLICATION_PROTOCOL = "http";
    PROMETHEUS_EXPORTER_ENABLED = "false";
    PROMETHEUS_EXPORTER_HOST = "0.0.0.0";
    PROMETHEUS_EXPORTER_PORT = "9394";
    SELF_HOSTED = "true";
    STORE_GEODATA = "true";
  };
  appVolumes = [
    "${dataDir}/public:/var/app/public"
    "${dataDir}/watched:/var/app/tmp/imports/watched"
    "${dataDir}/storage:/var/app/storage"
  ];
in
{
  virtualisation.oci-containers.containers = {

    dawarich-redis = {
      image = "docker.io/library/redis:7.4-alpine";
      cmd = [ "redis-server" ];
      volumes = [ "${dataDir}/redis:/data" ];
      extraOptions = [ "--network=dawarich" ];
    };

    dawarich-db = {
      image = "docker.io/postgis/postgis:17-3.5-alpine";
      volumes = [
        "${dataDir}/db:/var/lib/postgresql/data"
        "${dataDir}/shared:/var/shared"
      ];
      environmentFiles = [ config.sops.secrets."docker-services/dawarich/env".path ];
      environment = {
        POSTGRES_DB = "dawarich_development";
      };
      extraOptions = [
        "--network=dawarich"
        "--shm-size=1g"
      ];
    };

    dawarich-app = {
      image = "docker.io/freikin/dawarich:1.11.0";
      entrypoint = "web-entrypoint.sh";
      cmd = [
        "bin/rails"
        "server"
        "-p"
        "3000"
        "-b"
        "::"
      ];
      ports = [ "127.0.0.1:${toString port}:3000" ];
      volumes = appVolumes ++ [ "${dataDir}/db:/dawarich_db_data" ];
      environmentFiles = [ config.sops.secrets."docker-services/dawarich/env".path ];
      environment = sharedEnv // {
        MIN_MINUTES_SPENT_IN_CITY = "60";
        TIME_ZONE = "Europe/London";
      };
      dependsOn = [
        "dawarich-db"
        "dawarich-redis"
      ];
      extraOptions = [ "--network=dawarich" ];
    };

    dawarich-sidekiq = {
      image = "docker.io/freikin/dawarich:1.11.0";
      entrypoint = "sidekiq-entrypoint.sh";
      cmd = [ "sidekiq" ];
      volumes = appVolumes;
      environmentFiles = [ config.sops.secrets."docker-services/dawarich/env".path ];
      environment = sharedEnv // {
        BACKGROUND_PROCESSING_CONCURRENCY = "10";
        PROMETHEUS_EXPORTER_HOST = "dawarich-app";
      };
      dependsOn = [
        "dawarich-db"
        "dawarich-redis"
        "dawarich-app"
      ];
      extraOptions = [ "--network=dawarich" ];
    };

  };

  systemd.services.podman-dawarich-redis.preStart = ''
    ${podman} network exists dawarich || ${podman} network create dawarich
  '';
  systemd.services.podman-dawarich-db = {
    after = [ "podman-dawarich-redis.service" ];
    requires = [ "podman-dawarich-redis.service" ];
  };

  # Bounded waits: oci-containers sets TimeoutStartSec=0, so an endless wait
  # would never fail the unit.
  systemd.services.podman-dawarich-app.preStart = ''
    timeout 300 ${pkgs.runtimeShell} -c "until ${podman} exec dawarich-db pg_isready -q -U postgres -d dawarich_development; do sleep 2; done"
    timeout 300 ${pkgs.runtimeShell} -c "until ${podman} exec dawarich-redis redis-cli ping | grep -q PONG; do sleep 2; done"
  '';
  systemd.services.podman-dawarich-sidekiq.preStart = ''
    timeout 600 ${pkgs.runtimeShell} -c "until ${pkgs.curl}/bin/curl -sf http://127.0.0.1:${toString port}/api/v1/health | grep -q '\"status\":\"ok\"'; do sleep 3; done"
  '';

  # Podman will not create a missing bind-mount source (Docker did), so each
  # data dir is declared. Postgres/Redis images fix their own ownership.
  systemd.tmpfiles.rules = [
    "d ${dataDir} 0755 root root -"
    "d ${dataDir}/db 0755 root root -"
    "d ${dataDir}/shared 0755 root root -"
    # Redis runs as uid 999:1000 inside its container.
    "d ${dataDir}/redis 0755 999 1000 -"
    "d ${dataDir}/public 0755 root root -"
    "d ${dataDir}/watched 0755 root root -"
    "d ${dataDir}/storage 0755 root root -"
  ];

  # LAN proxy. LAN only; public access is d.ericsharma.xyz through Pangolin.
  networking.firewall.extraInputRules = ''
    ip saddr 192.168.0.0/24 tcp dport 3030 accept comment "dawarich lan proxy from LAN"
  '';
  services.nginx = {
    enable = true;
    virtualHosts."dawarich-lan" = {
      listen = [
        {
          addr = "0.0.0.0";
          port = 3030;
        }
      ];
      locations."/" = {
        proxyPass = "http://127.0.0.1:${toString port}";
        extraConfig = ''
          proxy_http_version 1.1;
          proxy_set_header Host $host;
          proxy_set_header X-Forwarded-For $remote_addr;
          proxy_set_header Upgrade $http_upgrade;
          proxy_set_header Connection "upgrade";
        '';
      };
    };
  };

  # The key keeps its docker-services/ prefix: one sops file serves every host.
  sops.secrets."docker-services/dawarich/env" = { };
}
