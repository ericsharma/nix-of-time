{ config, pkgs, ... }:

# Rybbit — self-hosted web analytics, wired for Pangolin.
# Reference: https://rybbit.com/docs/self-hosting-guides/pangolin
#
# Podman on trigkey (moved out of the docker-services LXC on 2026-12-18).
# No Caddy, no in-network Newt: USE_WEBSERVER=false, backend on
# 127.0.0.1:3001 and client on 127.0.0.1:3002. Pangolin routes
# tracking.ericsharma.xyz /api → 3001 and / → 3002 and sets the
# X-Forwarded-Proto/Host headers; without them, client→backend API calls fail
# CORS/origin checks (pangolin/blueprints/tracking.yaml).
# Data: /srv/docker-services/rybbit/{clickhouse,postgres}, where the LXC kept
# it. Backed up by the `docker-services` restic job, Postgres by a dump in
# `container-databases`.

let
  domain = "tracking.ericsharma.xyz";
  baseUrl = "https://${domain}";
  podman = "${config.virtualisation.podman.package}/bin/podman";
  dataDir = "/srv/docker-services/rybbit";

  sharedDbEnv = {
    POSTGRES_DB = "analytics";
    POSTGRES_HOST = "postgres";
    CLICKHOUSE_DB = "analytics";
    CLICKHOUSE_HOST = "http://clickhouse:8123";
  };

  # ClickHouse logs itself into system.* tables by default. Here those grew to
  # 20.7 GB (text_log, trace_log, metric_log, asynchronous_metric_log) next to
  # 1.9 MiB of analytics, cost ~10% CPU at idle, and went into restic nightly.
  # Nobody reads them. Remove them, and log only warnings to stderr.
  lowLogging = pkgs.writeText "clickhouse-low-logging.xml" ''
    <clickhouse>
      <logger>
        <level>warning</level>
        <console>true</console>
      </logger>
      <query_log remove="1"/>
      <query_thread_log remove="1"/>
      <query_views_log remove="1"/>
      <query_metric_log remove="1"/>
      <part_log remove="1"/>
      <text_log remove="1"/>
      <trace_log remove="1"/>
      <metric_log remove="1"/>
      <asynchronous_metric_log remove="1"/>
      <latency_log remove="1"/>
      <error_log remove="1"/>
      <session_log remove="1"/>
      <opentelemetry_span_log remove="1"/>
      <processors_profile_log remove="1"/>
      <asynchronous_insert_log remove="1"/>
      <backup_log remove="1"/>
      <s3queue_log remove="1"/>
      <blob_storage_log remove="1"/>
    </clickhouse>
  '';
in
{
  virtualisation.oci-containers.containers = {

    rybbit-clickhouse = {
      image = "docker.io/clickhouse/clickhouse-server:25.4.2";
      volumes = [
        "${dataDir}/clickhouse:/var/lib/clickhouse"
        "${lowLogging}:/etc/clickhouse-server/config.d/low-logging.xml:ro"
      ];
      environmentFiles = [ config.sops.secrets."docker-services/rybbit/env".path ];
      environment = {
        CLICKHOUSE_DB = sharedDbEnv.CLICKHOUSE_DB;
      };
      extraOptions = [
        "--network=rybbit"
        "--network-alias=clickhouse"
        "--ulimit=nofile=262144:262144"
      ];
    };

    rybbit-postgres = {
      image = "docker.io/library/postgres:17.4";
      volumes = [ "${dataDir}/postgres:/var/lib/postgresql/data" ];
      environmentFiles = [ config.sops.secrets."docker-services/rybbit/env".path ];
      environment = {
        POSTGRES_DB = sharedDbEnv.POSTGRES_DB;
      };
      extraOptions = [
        "--network=rybbit"
        "--network-alias=postgres"
      ];
    };

    rybbit-backend = {
      # v2.5.0, pinned by digest. Bump with rybbit-client: they ship together.
      image = "ghcr.io/rybbit-io/rybbit-backend@sha256:fd00f61abe592f872a0e4ac13f8c7b190ab2810e72f898faea4809d7ced46eef";
      ports = [ "127.0.0.1:3001:3001" ];
      environmentFiles = [ config.sops.secrets."docker-services/rybbit/env".path ];
      environment = sharedDbEnv // {
        USE_WEBSERVER = "false";
        DOMAIN_NAME = domain;
        BASE_URL = baseUrl;
        DISABLE_TELEMETRY = "true";
      };
      dependsOn = [
        "rybbit-clickhouse"
        "rybbit-postgres"
      ];
      extraOptions = [
        "--network=rybbit"
      ];
    };

    rybbit-client = {
      # v2.5.0, pinned by digest. Bump with rybbit-backend.
      image = "ghcr.io/rybbit-io/rybbit-client@sha256:741908be311a23ee4e58c5f82c6740bf75bbe4f7430ff2aec420f6189b1378b8";
      ports = [ "127.0.0.1:3002:3002" ];
      environmentFiles = [ config.sops.secrets."docker-services/rybbit/env".path ];
      environment = {
        NEXT_PUBLIC_BACKEND_URL = baseUrl;
        NEXT_PUBLIC_DISABLE_SIGNUP = "false";
      };
      dependsOn = [ "rybbit-backend" ];
      extraOptions = [ "--network=rybbit" ];
    };

  };

  systemd.services.podman-rybbit-clickhouse.preStart = ''
    ${podman} network exists rybbit || ${podman} network create rybbit
  '';
  systemd.services.podman-rybbit-postgres = {
    after = [ "podman-rybbit-clickhouse.service" ];
    requires = [ "podman-rybbit-clickhouse.service" ];
  };

  # Bounded waits: oci-containers sets TimeoutStartSec=0, so an endless wait
  # would never fail the unit.
  systemd.services.podman-rybbit-backend.preStart = ''
    timeout 300 ${pkgs.runtimeShell} -c "until ${podman} exec rybbit-clickhouse clickhouse-client -q 'select 1' >/dev/null 2>&1; do sleep 2; done"
    timeout 300 ${pkgs.runtimeShell} -c "until ${podman} exec rybbit-postgres pg_isready -q; do sleep 2; done"
  '';
  systemd.services.podman-rybbit-client.preStart = ''
    timeout 300 ${pkgs.runtimeShell} -c "until ${pkgs.curl}/bin/curl -sf http://127.0.0.1:3001/api/health >/dev/null; do sleep 2; done"
  '';

  # Podman will not create a missing bind-mount source (Docker did), so each
  # data dir is declared. Postgres/Redis images fix their own ownership.
  systemd.tmpfiles.rules = [
    "d ${dataDir} 0755 root root -"
    "d ${dataDir}/postgres 0755 root root -"
    "d ${dataDir}/clickhouse 0755 root root -"
  ];

  # The key keeps its docker-services/ prefix: one sops file serves every host.
  sops.secrets."docker-services/rybbit/env" = { };
}
