# The AirGradient ONE sensor: the JSON exporter that turns its readings into
# gauges, and the second Prometheus that keeps them for 100 years. The main
# instance (prometheus.nix) scrapes the exporter and watches this TSDB; Grafana
# reads it as the "Prometheus AirGradient" datasource (grafana.nix).
{ lib, pkgs, ... }:

let
  # ── AirGradient JSON exporter config ─────────────────────────────────────
  jsonExporterConfig = pkgs.writeText "json-exporter-config.yml" (
    builtins.toJSON {
      modules.airgradient.metrics = [
        {
          name = "airgradient_pm01";
          path = "{ .pm01 }";
          help = "PM1.0 µg/m³";
          valuetype = "gauge";
        }
        {
          name = "airgradient_pm02";
          path = "{ .pm02 }";
          help = "PM2.5 µg/m³";
          valuetype = "gauge";
        }
        {
          name = "airgradient_pm10";
          path = "{ .pm10 }";
          help = "PM10 µg/m³";
          valuetype = "gauge";
        }
        {
          name = "airgradient_rco2";
          path = "{ .rco2 }";
          help = "CO2 ppm";
          valuetype = "gauge";
        }
        {
          name = "airgradient_atmp";
          path = "{ .atmp }";
          help = "Temperature °C";
          valuetype = "gauge";
        }
        {
          name = "airgradient_rhum";
          path = "{ .rhum }";
          help = "Relative humidity %";
          valuetype = "gauge";
        }
        {
          name = "airgradient_tvoc_index";
          path = "{ .tvocIndex }";
          help = "VOC index";
          valuetype = "gauge";
        }
        {
          name = "airgradient_nox_index";
          path = "{ .noxIndex }";
          help = "NOx index";
          valuetype = "gauge";
        }
        {
          name = "airgradient_wifi";
          path = "{ .wifi }";
          help = "WiFi signal strength";
          valuetype = "gauge";
        }
      ];
    }
  );

  # ── AirGradient long-term store ───────────────────────────────────────────
  # Prometheus retention is a property of the TSDB, not of a metric: one
  # instance cannot keep air quality for a century and node_exporter for a
  # quarter. So the air quality data lives in a second, tiny Prometheus of its
  # own, and the main one drops to 90d.
  #
  # Nine gauges at 30s cost roughly 20 MB a year, so a century of them is about
  # 2 GB. The main TSDB is 19 GB after three months, which is the whole reason
  # for the split.
  #
  # The NixOS module models a single instance, so this one is a plain unit.
  # It runs as the `prometheus` user that `services.prometheus` already
  # creates, and it does NOT scrape itself — its own ~1000 process metrics kept
  # for 100y would cost more than the air quality data. The main instance
  # scrapes it instead, at 90d, in the `prometheus-airgradient` job (prometheus.nix).
  airgradientPort = import ./airgradient-port.nix;
  airgradientStateDir = "prometheus-airgradient";

  # The scrape job is identical in both files: the JSON exporter turns the
  # sensor's /measures/current into gauges, so the probe target is the sensor
  # and the address is rewritten to the exporter.
  airgradientScrapeConfig = {
    job_name = "airgradient";
    scrape_interval = "30s";
    metrics_path = "/probe";
    params = {
      module = [ "airgradient" ];
    };
    static_configs = [
      {
        targets = [ "http://192.168.0.96/measures/current" ];
        labels = {
          instance = "airgradient-one";
        };
      }
    ];
    relabel_configs = [
      {
        source_labels = [ "__address__" ];
        target_label = "__param_target";
      }
      {
        target_label = "__address__";
        replacement = "127.0.0.1:7979";
      }
    ];
  };

  airgradientPrometheusConfig = pkgs.writeText "prometheus-airgradient.yml" (
    builtins.toJSON {
      global.scrape_interval = "30s";
      scrape_configs = [ airgradientScrapeConfig ];
    }
  );
in
{
  services.prometheus.exporters.json = {
    enable = true;
    port = 7979;
    configFile = jsonExporterConfig;
  };

  # ── The 100y AirGradient TSDB ─────────────────────────────────────────────
  # See the comment on airgradientPort above for why this is a second instance
  # and not a retention setting. Data lives in
  # /var/lib/prometheus-airgradient/data and is never pruned by time.
  systemd.services.prometheus-airgradient = {
    description = "Prometheus (AirGradient long-term store)";
    wantedBy = [ "multi-user.target" ];
    after = [
      "network-online.target"
      "prometheus-json-exporter.service"
    ];
    wants = [
      "network-online.target"
      "prometheus-json-exporter.service"
    ];
    serviceConfig = {
      ExecStart = lib.concatStringsSep " " [
        "${pkgs.prometheus}/bin/prometheus"
        "--config.file=${airgradientPrometheusConfig}"
        "--storage.tsdb.path=/var/lib/${airgradientStateDir}/data"
        # A century, expressed the same way as the old main instance did it:
        # Prometheus reads "0" as "unset" and silently falls back to 15d.
        "--storage.tsdb.retention.time=100y"
        "--web.listen-address=127.0.0.1:${toString airgradientPort}"
        # Grafana talks to it directly on the loopback address, so there is no
        # proxy prefix to declare.
        "--web.external-url=http://127.0.0.1:${toString airgradientPort}/"
        # Nothing writes to this TSDB except the scrape loop, and neither the
        # admin API nor the lifecycle API is enabled — both are off by default,
        # and naming them here is not possible: these are kingpin boolean flags,
        # which reject `=false` and take `--no-<name>` instead. Do not add
        # `--web.enable-admin-api` or `--web.enable-lifecycle`: with the admin
        # API on, one HTTP request can delete a decade of readings.
      ];
      ExecReload = "${pkgs.coreutils}/bin/kill -HUP $MAINPID";
      User = "prometheus";
      Group = "prometheus";
      StateDirectory = airgradientStateDir;
      StateDirectoryMode = "0700";
      Restart = "always";
      TimeoutStopSec = "10m";

      # Hardening, matching the upstream NixOS prometheus unit.
      NoNewPrivileges = true;
      PrivateTmp = true;
      PrivateDevices = true;
      ProtectSystem = "strict";
      ProtectHome = true;
      ProtectKernelTunables = true;
      ProtectKernelModules = true;
      ProtectControlGroups = true;
      RestrictAddressFamilies = [
        "AF_INET"
        "AF_INET6"
        "AF_UNIX"
      ];
      RestrictNamespaces = true;
      RestrictRealtime = true;
      LockPersonality = true;
      MemoryDenyWriteExecute = true;
      SystemCallArchitectures = "native";
      SystemCallFilter = [
        "@system-service"
        "~@privileged"
      ];
    };
  };
}
