{ config, pkgs, ... }:

# Rybbit — self-hosted web analytics, wired for Pangolin.
# Reference: https://rybbit.com/docs/self-hosting-guides/pangolin
#
# No Caddy, no in-network Newt: USE_WEBSERVER=false and the backend/client
# ports are exposed to the LXC. Trigkey's host-level Newt (hosts/trigkey/
# newt.nix) routes Pangolin traffic to 10.0.100.10:{3001,3002}.
#
# Pangolin dashboard setup required (configure in the Pangolin UI):
#   Client resource  → target: 10.0.100.10, port: 3002
#   Backend resource → target: 10.0.100.10, port: 3001
#   Both resources MUST set these headers:
#     X-Forwarded-Proto: https
#     X-Forwarded-Host:  <DOMAIN_NAME>
#   Without them, client→backend API calls fail CORS/origin checks.

let
  domain = "tracking.ericsharma.xyz";
  baseUrl = "https://${domain}";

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
      image = "clickhouse/clickhouse-server:25.4.2";
      volumes = [
        "/srv/rybbit/clickhouse:/var/lib/clickhouse"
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
        "--health-cmd=wget -qO- http://127.0.0.1:8123/ping || exit 1"
        "--health-interval=10s"
        "--health-timeout=5s"
        "--health-retries=5"
        "--health-start-period=30s"
      ];
    };

    rybbit-postgres = {
      image = "postgres:17.4";
      volumes = [ "/srv/rybbit/postgres:/var/lib/postgresql/data" ];
      environmentFiles = [ config.sops.secrets."docker-services/rybbit/env".path ];
      environment = {
        POSTGRES_DB = sharedDbEnv.POSTGRES_DB;
      };
      extraOptions = [
        "--network=rybbit"
        "--network-alias=postgres"
        "--health-cmd=pg_isready -U $POSTGRES_USER -d $POSTGRES_DB"
        "--health-interval=10s"
        "--health-timeout=5s"
        "--health-retries=5"
        "--health-start-period=30s"
      ];
    };

    rybbit-backend = {
      # v2.5.0, pinned by digest. Bump with rybbit-client: they ship together.
      image = "ghcr.io/rybbit-io/rybbit-backend@sha256:fd00f61abe592f872a0e4ac13f8c7b190ab2810e72f898faea4809d7ced46eef";
      ports = [ "3001:3001" ];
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
        "--health-cmd=wget -qO- http://127.0.0.1:3001/api/health || exit 1"
        "--health-interval=10s"
        "--health-timeout=5s"
        "--health-retries=10"
        "--health-start-period=30s"
      ];
    };

    rybbit-client = {
      # v2.5.0, pinned by digest. Bump with rybbit-backend.
      image = "ghcr.io/rybbit-io/rybbit-client@sha256:741908be311a23ee4e58c5f82c6740bf75bbe4f7430ff2aec420f6189b1378b8";
      ports = [ "3002:3002" ];
      environmentFiles = [ config.sops.secrets."docker-services/rybbit/env".path ];
      environment = {
        NEXT_PUBLIC_BACKEND_URL = baseUrl;
        NEXT_PUBLIC_DISABLE_SIGNUP = "false";
      };
      dependsOn = [ "rybbit-backend" ];
      extraOptions = [ "--network=rybbit" ];
    };

  };

  # ── Docker network ────────────────────────────────────────────────────────
  systemd.services.docker-rybbit-clickhouse.preStart = ''
    docker network create rybbit 2>/dev/null || true
  '';

  # ── Wait for DBs healthy before starting backend ──────────────────────────
  systemd.services.docker-rybbit-backend.preStart = ''
    # Bounded: oci-containers sets TimeoutStartSec=0, so an endless wait would never fail the unit.
    timeout 300 ${pkgs.runtimeShell} -c "until docker inspect --format '{{.State.Health.Status}}' rybbit-clickhouse 2>/dev/null | grep -q healthy; do sleep 2; done"
    timeout 300 ${pkgs.runtimeShell} -c "until docker inspect --format '{{.State.Health.Status}}' rybbit-postgres 2>/dev/null | grep -q healthy; do sleep 2; done"
  '';

  # ── Wait for backend healthy before starting client ───────────────────────
  systemd.services.docker-rybbit-client.preStart = ''
    timeout 300 ${pkgs.runtimeShell} -c "until docker inspect --format '{{.State.Health.Status}}' rybbit-backend 2>/dev/null | grep -q healthy; do sleep 2; done"
  '';
}
