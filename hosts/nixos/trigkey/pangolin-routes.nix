{
  config,
  pkgs,
  ...
}:

# Daily check of every public Pangolin route against pangolin/blueprints/:
# a route without a file, a file without a route, and a target on trigkey
# that no longer answers (its service was removed or is down). Ten routes
# outlived their services before this check existed (removed 2026-12-16).
#
# The script is pangolin/check.sh, the same file you run by hand. Here it
# reads the route list from the `pangolin` database, as nuclei.nix does (no
# API key, no ssh to the nodes), reads the blueprints from the live checkout,
# skips targets on other sites (no ssh keys), and writes metrics for
# node_exporter. Alert rules: optional/monitoring/alerts.nix, group "pangolin".
let
  textfileDir = "/var/lib/node-exporter-textfile";
  stateDir = "/var/lib/pangolin-routes";
  psql = "${config.services.postgresql.package}/bin/psql";

  # Runs as root (the `+` prefix): only the postgres role can read the
  # pangolin database over the socket.
  listRoutes = pkgs.writeShellScript "pangolin-routes-list" ''
    set -euo pipefail
    ${pkgs.util-linux}/bin/runuser -u postgres -- ${psql} -d pangolin -AtX \
      -c 'select "fullDomain" from resources where "fullDomain" is not null order by 1' \
      > ${stateDir}/routes.txt.tmp
    mv ${stateDir}/routes.txt.tmp ${stateDir}/routes.txt
  '';
in
{
  systemd.services.pangolin-routes-check = {
    description = "Check Pangolin routes against pangolin/blueprints/";
    after = [
      "network-online.target"
      "postgresql.service"
    ];
    wants = [ "network-online.target" ];
    path = [
      pkgs.bash
      pkgs.coreutils
      pkgs.curl
      pkgs.gnugrep
      pkgs.jq
      pkgs.yq-go
    ];
    environment = {
      PANGOLIN_ROUTES_FILE = "${stateDir}/routes.txt";
      PANGOLIN_BLUEPRINTS = "/run/pangolin-blueprints";
      PROM_OUT = "${stateDir}/pangolin_routes.prom";
    };
    serviceConfig = {
      Type = "oneshot";
      DynamicUser = true;
      StateDirectory = "pangolin-routes";
      ExecStartPre = "+${listRoutes}";
      ExecStart = "${pkgs.bash}/bin/bash ${../../../pangolin/check.sh}";
      ExecStartPost = "+${pkgs.coreutils}/bin/mv ${stateDir}/pangolin_routes.prom ${textfileDir}/pangolin_routes.prom";
      # The live checkout, not the deployed copy: a file added with
      # /pangolin-expose counts at once, before the next deploy.
      ProtectHome = "tmpfs";
      BindReadOnlyPaths = [ "/home/eric/nixos-config/pangolin/blueprints:/run/pangolin-blueprints" ];
      NoNewPrivileges = true;
      ProtectSystem = "strict";
      PrivateTmp = true;
      PrivateDevices = true;
      ProtectKernelTunables = true;
      ProtectKernelModules = true;
      ProtectControlGroups = true;
      RestrictSUIDSGID = true;
    };
  };

  systemd.timers.pangolin-routes-check = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "06:15";
      RandomizedDelaySec = "10min";
      Persistent = true;
    };
  };
}
