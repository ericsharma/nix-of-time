{
  config,
  pkgs,
  daybook,
  ...
}:

# ── Daybook (plan 014) ───────────────────────────────────────────────────────
# One searchable timeline per day, built from Dawarich (where), Koito
# (listening), Endurain (runs, read from its .fit files), Immich (photos) and
# nam-shub (highlights). Source: github.com/ericsharma/daybook (private).
#
# Port:   127.0.0.1:4240. LAN: daybook.local (portless). Public:
#         daybook.ericsharma.xyz through Pangolin with SSO on every path:
#         Daybook has no login of its own (pangolin/blueprints/daybook.yaml).
# Data:   database `daybook` on trigkey's PostgreSQL, owned by the `daybook`
#         role (peer auth). Backed up by the `databases` restic job. Every row
#         except future summaries is derived: drop it and run daybook-backfill.
# Import: daybook-ingest.timer, hourly, last 3 h. A failing source is logged
#         and the rest still run; the alert "Daybook import failing" watches
#         daybook_last_ingest_success_timestamp_seconds.
# Keys:   read-only only. Dawarich API key, Immich key with asset.read and
#         asset.view (sops daybook/*). Koito and nam-shub need none.
# Privacy: no map tiles, no outside scripts, summaries (later) from the local
#         model only. Docs: docs/services/daybook.md.

let
  port = 4240;
  stateDir = "/var/lib/daybook";
  textfile = "/var/lib/node-exporter-textfile/daybook.prom";

  # pnpm 10: the lockfile's version. First build after a lockfile change
  # fails with a hash mismatch; copy the "got:" hash here.
  pnpmDeps = pkgs.fetchPnpmDeps {
    pnpm = pkgs.pnpm_10;
    pname = "daybook";
    version = "0.0.0";
    src = daybook;
    fetcherVersion = 3;
    hash = "sha256-/7CpeUmTjO9s8Fnh3XVirJf3Fi/CxEnldvh009rvOZM=";
  };

  # No build step: Node 22 runs the TypeScript sources directly.
  package = pkgs.stdenv.mkDerivation {
    pname = "daybook";
    version = "0.0.0";
    src = daybook;
    inherit pnpmDeps;
    nativeBuildInputs = [
      pkgs.nodejs_22
      pkgs.pnpm_10
      pkgs.pnpmConfigHook
      pkgs.makeWrapper
    ];
    dontBuild = true;
    installPhase = ''
      runHook preInstall
      mkdir -p $out/share/daybook $out/bin
      cp -r package.json src migrations node_modules $out/share/daybook/
      makeWrapper ${pkgs.nodejs_22}/bin/node $out/bin/daybook \
        --add-flags $out/share/daybook/src/cli.ts
      makeWrapper ${pkgs.nodejs_22}/bin/node $out/bin/daybook-serve \
        --add-flags $out/share/daybook/src/serve.ts
      runHook postInstall
    '';
  };

  common = {
    User = "daybook";
    Group = "daybook";
    EnvironmentFile = config.sops.templates."daybook.env".path;
    StateDirectory = "daybook";
    NoNewPrivileges = true;
    ProtectSystem = "strict";
    ProtectHome = true;
    PrivateTmp = true;
    PrivateDevices = true;
    ProtectKernelTunables = true;
    ProtectKernelModules = true;
    ProtectControlGroups = true;
    RestrictAddressFamilies = [
      "AF_INET"
      "AF_INET6"
      "AF_UNIX"
    ];
    RestrictNamespaces = true;
    LockPersonality = true;
    SystemCallArchitectures = "native";
  };

  environment = {
    PORT = toString port;
    NODE_ENV = "production";
    DAYBOOK_METRICS_FILE = "${stateDir}/ingest.prom";
    DAWARICH_URL = "http://127.0.0.1:3031";
    KOITO_URL = "http://127.0.0.1:4110";
    IMMICH_URL = "http://127.0.0.1:2283";
    NAMSHUB_URL = "http://127.0.0.1:4220";
    ENDURAIN_FIT_DIR = "/srv/docker-services/endurain/data/activity_files/processed";
  };

  # Root step after each import: publish the metric where node-exporter reads
  # it (that folder is root's; the daybook user writes only its own state).
  publishMetric = pkgs.writeShellScript "daybook-publish-metric" ''
    if [ -f ${stateDir}/ingest.prom ]; then
      cp ${stateDir}/ingest.prom ${textfile}.tmp && mv ${textfile}.tmp ${textfile}
    fi
  '';
in
{
  users.users.daybook = {
    isSystemUser = true;
    group = "daybook";
  };
  users.groups.daybook = { };

  services.postgresql = {
    ensureDatabases = [ "daybook" ];
    ensureUsers = [
      {
        name = "daybook";
        ensureDBOwnership = true;
      }
    ];
  };

  sops.secrets."daybook/dawarich-api-key" = { };
  sops.secrets."daybook/immich-api-key" = { };
  sops.templates."daybook.env" = {
    owner = "daybook";
    content = ''
      DAWARICH_API_KEY=${config.sops.placeholder."daybook/dawarich-api-key"}
      IMMICH_API_KEY=${config.sops.placeholder."daybook/immich-api-key"}
    '';
  };

  systemd.services.daybook = {
    description = "Daybook web (port ${toString port})";
    wantedBy = [ "multi-user.target" ];
    after = [
      "network.target"
      "postgresql.service"
      "postgresql-setup.service"
    ];
    requires = [ "postgresql.service" ];
    inherit environment;
    serviceConfig = common // {
      ExecStartPre = "${package}/bin/daybook migrate";
      ExecStart = "${package}/bin/daybook-serve";
      Restart = "on-failure";
      RestartSec = "5s";
    };
  };

  # Hourly import of the last 3 hours: overlapping windows are free, because
  # every row is keyed by its id in the source.
  systemd.services.daybook-ingest = {
    description = "Daybook: import the last 3 hours from every source";
    after = [ "daybook.service" ];
    # A deploy can stop a source during the import (Immich, 2026-12-29). Try 3
    # times, then stay failed so the unit-failed alert fires.
    startLimitIntervalSec = 600;
    startLimitBurst = 3;
    inherit environment;
    serviceConfig = common // {
      Type = "oneshot";
      Restart = "on-failure";
      RestartSec = "2m";
      ExecStart = "${package}/bin/daybook ingest --since 3h";
      ExecStopPost = "+${publishMetric}";
    };
  };
  systemd.timers.daybook-ingest = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "hourly";
      RandomizedDelaySec = "5m";
      Persistent = true;
    };
  };

  # Full history, run by hand: `sudo systemctl start daybook-backfill`
  # (~10 min: Dawarich month by month, the rest in one pass each).
  systemd.services.daybook-backfill = {
    description = "Daybook: import all history";
    after = [ "daybook.service" ];
    inherit environment;
    serviceConfig = common // {
      Type = "oneshot";
      ExecStart = [
        "${package}/bin/daybook ingest --since 5000d --source koito,immich,namshub,endurain"
        "${package}/bin/daybook backfill --from 2014-01-01 --source dawarich"
      ];
      ExecStopPost = "+${publishMetric}";
    };
  };
}
