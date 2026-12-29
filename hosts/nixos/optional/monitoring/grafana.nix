# Grafana: server settings, the two Prometheus datasources and the dashboards.
# The alert rules and where they are sent are in alerts.nix.
{
  config,
  lib,
  ...
}:

let
  dashboards = {
    node-exporter = ../dashboards/node-exporter.json;
    airgradient = ../dashboards/airgradient.json;
    trigkey-overview = ../dashboards/trigkey-overview.json;
    media-storage = ../dashboards/media-storage.json;
    portless-services = ../dashboards/portless-services.json;
    ericsharma-votes = ../dashboards/ericsharma-votes.json;
  };

  airgradientPort = import ./airgradient-port.nix;
in
{
  # ── Grafana ───────────────────────────────────────────────────────────────
  services.grafana = {
    enable = true;

    settings = {
      # Nothing scrapes Grafana's own /metrics, and graf.ericsharma.xyz is
      # public, so it leaked internals (Nuclei: grafana-metrics-exposure).
      metrics.enabled = false;
      server = {
        http_addr = "127.0.0.1";
        http_port = 3000;
      };

      security = {
        admin_user = "admin";
        admin_password = "$__env{GF_SECURITY_ADMIN_PASSWORD}";
        # Grafana's old built-in default, set explicitly because NixOS 26.05
        # removed the default. It is public, not a secret. The key encrypts
        # the data keys in grafana.db, so a new key would make every stored
        # secret unreadable, and Grafana has no official rotation. The 26.05
        # release notes call keeping it acceptable for a single node where
        # only Grafana can read the database. Rotating is a separate change
        # (see the notes: grafana-secretkey-rotation-tool).
        secret_key = "SW2YcwTIb9zpOOhoPsMm";
      };
    };

    provision = {
      # ── Datasources ───────────────────────────────────────────────────────
      datasources.settings.datasources = [
        {
          name = "Prometheus";
          # Pinned, not left to Grafana. Without an explicit uid Grafana mints a
          # random one (PBFA97CFB590B2093 here), and everything that addresses
          # the datasource by uid stops resolving. Dashboards survive that
          # because the frontend falls back to a lookup by name; the alert
          # rules (alerts.nix) do NOT — they are evaluated server-side, where
          # the uid is the only key. All three rules sat in health=error, "data source not
          # found", from the day they were provisioned, so the disk-full alerts
          # had never once been able to fire. Keep this value in step with
          # `datasourceUid` in the rules and with the dashboard JSON.
          #
          # Pinning this on a Grafana that ALREADY holds a datasource of the
          # same name under a different uid does not migrate — the provisioner
          # exits with "Datasource provisioning error: data source not found"
          # and grafana.service then fails to start at all. A fresh install is
          # fine. The existing box was migrated once, by hand, on 2026-09-10:
          #   systemctl stop grafana
          #   sqlite3 /var/lib/grafana/data/grafana.db \
          #     "update data_source set uid='Prometheus' where name='Prometheus'"
          #   systemctl start grafana
          # Do the same before changing this value again, or add the datasource
          # to `deleteDatasources` for one deploy.
          uid = "Prometheus";
          type = "prometheus";
          url = "http://127.0.0.1:${toString config.services.prometheus.port}";
          isDefault = true;
        }
        {
          # The 100y air quality store. The AirGradient dashboard addresses
          # this uid on every panel; nothing else does. Keep the uid pinned for
          # the same reason as above — it is the only key the server side has.
          name = "Prometheus AirGradient";
          uid = "PrometheusAirGradient";
          type = "prometheus";
          url = "http://127.0.0.1:${toString airgradientPort}";
          isDefault = false;
        }
        {
          # Read-only Unix-socket connection (peer auth as user `grafana`) to
          # the ericsharma.xyz rendition votes table.
          name = "PostgreSQL (ericsharma-votes)";
          uid = "EricsharmaVotesPG";
          type = "postgres";
          url = "/run/postgresql";
          user = "grafana";
          access = "proxy";
          isDefault = false;
          jsonData = {
            database = "ericsharma-votes";
            sslmode = "disable";
            postgresVersion = 1700;
          };
        }
      ];

      # ── Dashboards ────────────────────────────────────────────────────────
      # Put the JSON file in hosts/nixos/optional/dashboards/ and add it to `dashboards` above.
      # allowUiUpdates = false keeps Grafana from drifting from the declared state.
      dashboards.settings.providers = [
        {
          name = "default";
          options.path = "/etc/grafana/dashboards";
          allowUiUpdates = false;
          disableDeletion = true;
        }
      ];

    };
  };

  environment.etc = lib.mapAttrs' (
    name: src: lib.nameValuePair "grafana/dashboards/${name}.json" { source = src; }
  ) dashboards;

  # Grafana must start after sops has decrypted the admin password
  sops.secrets."grafana/env" = {
    owner = "grafana";
    group = "grafana";
  };

  systemd.services.grafana = {
    after = [
      "postgresql.service"
      "postgresql-setup.service"
    ];
    serviceConfig.EnvironmentFile = config.sops.secrets."grafana/env".path;
  };
}
